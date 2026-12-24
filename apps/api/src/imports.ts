/**
 * Library imports: what a person saves on Spotify (saved episodes), YouTube (their "Zine"
 * playlist) or X (bookmarks) lands in their Zine library as a save, dated when they saved it
 * there. Each import belongs to one owner and reads that owner's own connection.
 *
 * Polls run as `sync` jobs whose payload names the import, about hourly at a stable minute per
 * import so many users spread across the hour. Design and costs: docs/imports.md.
 */
import { Hono } from 'hono';
import { z } from 'zod4';
import { providerToken } from './connections';
import { isDelegated } from './permissions';
import { personalContentIdentity } from './identity';
import {
  all,
  ApiError,
  atomicItemWrite,
  atomicOwnerWrite,
  digest,
  id,
  now,
  ownerGeneration,
  parseBody,
  stableId,
  stmt,
} from './lib';
import { ProviderError, providerJson } from './remote';
import { spotifyFeedEntry, type SpotifyItem } from './providers/spotify';
import { youtubePlaylistEntry } from './providers/youtube-api';
import {
  xPostParams,
  xPostText,
  xPostTitle,
  type XPost,
  type XResult,
  type XUser,
} from './providers/x';
import { creatorImageReference } from './identity';
import type { FeedEntry } from './providers/feed';
import type { AppEnv, Env } from './types';

export type ImportProvider = 'spotify' | 'youtube' | 'x';
export const IMPORT_PROVIDERS: readonly ImportProvider[] = ['spotify', 'youtube', 'x'];
export const IMPORT_INTERVAL_SECONDS = 3600;
/** Imports with nothing new for this long poll every QUIET_INTERVAL_SECONDS instead. */
export const QUIET_AFTER_DAYS = 14;
export const QUIET_INTERVAL_SECONDS = 3 * 3600;
/** First X page: small, because X bills each post returned (once per UTC day). */
export const X_PROBE_SIZE = 5;
const YOUTUBE_PLAYLIST_TITLE = 'Zine';
const MAX_PAGES_PER_RUN = 20;

export interface ImportRow {
  id: string;
  owner_id: string;
  provider: ImportProvider;
  target: string;
  status: 'active' | 'paused' | 'reauthorization_required';
  backfill: 'none' | 'pending' | 'done';
  cursor_json: string | null;
  next_poll_at: string;
  sync_lease_token: string | null;
  sync_lease_until: string | null;
  last_success_at: string | null;
  last_error_code: string | null;
  imported_count: number;
  revision: number;
  created_at: string;
  updated_at: string;
}
interface ImportCursor {
  /** The first poll has run. Without backfill it only records what is already saved. */
  initialized?: boolean;
  /** Where an unfinished backfill resumes. */
  backfillPage?: string | number | null;
  lastNewAt?: string;
}
/** One saved thing, with the time the person saved it on the platform. */
export interface ImportEntry {
  key: string;
  url: string;
  savedAt: string;
  feedEntry: FeedEntry;
}
export interface ImportPage {
  entries: ImportEntry[];
  next: string | number | null;
}
/** Loads one page of the import's saves, newest first where the platform allows. */
export type ImportPageLoader = (
  env: Env,
  row: ImportRow,
  page: string | number | null,
  options: { probe: boolean }
) => Promise<ImportPage>;

const connectionFor = (provider: ImportProvider) => (provider === 'youtube' ? 'google' : provider);

async function token(env: Env, row: Pick<ImportRow, 'owner_id' | 'provider'>, force = false) {
  const value = await providerToken(env, row.owner_id, connectionFor(row.provider), force);
  if (!value) throw new ProviderError(`${row.provider}_connection_required`, false);
  return value;
}
/** A provider read with the owner's token, retried once with a refreshed token. */
export async function ownerJson<T>(
  env: Env,
  row: Pick<ImportRow, 'owner_id' | 'provider'>,
  url: URL,
  init: RequestInit = {}
) {
  try {
    return await providerJson<T>(url, `Bearer ${await token(env, row)}`, init);
  } catch (error) {
    if (error instanceof ProviderError && error.code === 'provider_credentials_expired')
      return providerJson<T>(url, `Bearer ${await token(env, row, true)}`, init);
    throw error;
  }
}
const iso = (value: string | undefined) => {
  const time = value ? Date.parse(value) : NaN;
  return Number.isFinite(time) ? new Date(time).toISOString() : null;
};

const spotifyPage: ImportPageLoader = async (env, row, page) => {
  const url = new URL('https://api.spotify.com/v1/me/episodes');
  url.searchParams.set('limit', '50');
  url.searchParams.set('offset', String(page ?? 0));
  const result = await ownerJson<{
    items: { added_at?: string; episode?: SpotifyItem | null }[];
    next: string | null;
    offset: number;
  }>(env, row, url);
  const entries: ImportEntry[] = [];
  for (const item of result.items ?? []) {
    const episode = item.episode;
    const savedAt = iso(item.added_at);
    if (!episode?.id || !/^[A-Za-z0-9]{22}$/.test(episode.id) || !savedAt) continue;
    const feedEntry = spotifyFeedEntry({ ...episode, type: 'episode' });
    // Spotify dropped `publisher` in February 2026; the show's name is the creator.
    if (!feedEntry.creator && episode.show?.name) feedEntry.creator = episode.show.name;
    entries.push({ key: feedEntry.id, url: feedEntry.url, savedAt, feedEntry });
  }
  return {
    entries,
    next: result.next ? (result.offset ?? Number(page ?? 0)) + (result.items?.length ?? 0) : null,
  };
};

const youtubePage: ImportPageLoader = async (env, row, page) => {
  const playlistId = row.target.replace(/^youtube:playlist:/, '');
  const url = new URL('https://www.googleapis.com/youtube/v3/playlistItems');
  url.searchParams.set('part', 'snippet,contentDetails');
  url.searchParams.set('playlistId', playlistId);
  url.searchParams.set('maxResults', '50');
  if (page) url.searchParams.set('pageToken', String(page));
  let result: { items?: Record<string, unknown>[]; nextPageToken?: string };
  try {
    result = await ownerJson(env, row, url);
  } catch (error) {
    if (error instanceof ProviderError && error.code === 'source_not_found')
      throw new ProviderError('youtube_playlist_missing', false);
    throw error;
  }
  const entries: ImportEntry[] = [];
  for (const item of result.items ?? []) {
    const snippet = (item.snippet ?? {}) as Record<string, unknown>;
    const details = (item.contentDetails ?? {}) as Record<string, unknown>;
    // Private and deleted videos stay in a playlist with no publish date and no owner.
    if (!details.videoPublishedAt) continue;
    const savedAt = iso(snippet.publishedAt as string | undefined);
    const feedEntry = youtubePlaylistEntry(item);
    if (!feedEntry || !savedAt) continue;
    entries.push({ key: feedEntry.id, url: feedEntry.url, savedAt, feedEntry });
  }
  return { entries, next: result.nextPageToken ?? null };
};

const xPage: ImportPageLoader = async (env, row, page, { probe }) => {
  const userId = await stmt(
    env.DB,
    "SELECT provider_user_id FROM connections WHERE owner_id=? AND provider='x'",
    row.owner_id
  ).first<string>('provider_user_id');
  if (!userId) throw new ProviderError('x_connection_required', false);
  const url = new URL(`https://api.x.com/2/users/${encodeURIComponent(userId)}/bookmarks`);
  // No expansions: every user object returned is billed. Authors are looked up only for new
  // bookmarks, in `xDetails`.
  url.searchParams.set('max_results', String(probe ? X_PROBE_SIZE : 100));
  url.searchParams.set('tweet.fields', 'created_at,author_id,note_tweet');
  if (page) url.searchParams.set('pagination_token', String(page));
  const result = await ownerJson<XResult>(env, row, url);
  // X has no bookmarked-at time. A bookmark is dated when Zine first sees it.
  const seenAt = now();
  const entries = (Array.isArray(result.data) ? result.data : []).map((post) => ({
    key: `x:post:${post.id}`,
    url: `https://x.com/i/status/${post.id}`,
    savedAt: seenAt,
    feedEntry: xFeedEntry(post),
  }));
  return { entries, next: result.meta?.next_token ?? null };
};
function xFeedEntry(post: XPost, author?: XUser, media: Record<string, unknown>[] = []): FeedEntry {
  const text = xPostText(post);
  const keys = post.attachments?.media_keys ?? [];
  const own = media.filter((value) => keys.includes(String(value.media_key)));
  const picture = own.find((value) => value.preview_image_url ?? value.url);
  return {
    id: `x:post:${post.id}`,
    url: `https://x.com/i/status/${post.id}`,
    title: xPostTitle(post),
    text,
    ...(picture ? { thumbnail: String(picture.preview_image_url ?? picture.url) } : {}),
    ...(author
      ? {
          thread: {
            selectedId: post.id,
            conversationId: post.conversation_id,
            posts: [{ ...post, text }],
            users: [author],
            media: own,
            // Each parent or quoted post would be another billed read.
            coverage: { parentsAndQuotes: 'not_requested', authoredReplies: 'not_requested' },
          },
        }
      : {}),
    publishedAt: post.created_at,
    creator: author?.name,
    creatorImageUrl: creatorImageReference(author?.profile_image_url),
    kind: 'post',
    enclosures: [],
    transcripts: [],
  };
}
/**
 * Full post, author and media for new bookmarks only, so enrichment needs no second paid
 * lookup. The posts were already returned today, so X's same-day dedupe leaves only the authors
 * and media billed.
 */
export async function xDetails(env: Env, row: ImportRow, entries: ImportEntry[]) {
  for (let start = 0; start < entries.length; start += 100) {
    const batch = entries.slice(start, start + 100);
    const url = new URL('https://api.x.com/2/tweets');
    url.searchParams.set('ids', batch.map((entry) => entry.key.slice('x:post:'.length)).join(','));
    url.searchParams.set('tweet.fields', xPostParams['tweet.fields']);
    url.searchParams.set('expansions', 'author_id,attachments.media_keys');
    url.searchParams.set('user.fields', xPostParams['user.fields']);
    url.searchParams.set('media.fields', xPostParams['media.fields']);
    try {
      const result = await ownerJson<XResult>(env, row, url);
      const users = new Map((result.includes?.users ?? []).map((user) => [user.id, user]));
      const posts = new Map(
        (Array.isArray(result.data) ? result.data : []).map((post) => [post.id, post])
      );
      for (const entry of batch) {
        const post = posts.get(entry.key.slice('x:post:'.length));
        if (!post) continue;
        const author = post.author_id ? users.get(post.author_id) : undefined;
        entry.feedEntry = xFeedEntry(post, author, result.includes?.media);
        if (author?.username)
          entry.feedEntry.url = `https://x.com/${author.username}/status/${post.id}`;
      }
    } catch (error) {
      // Authors are optional; the bookmark itself is already known.
      if (error instanceof ProviderError && error.code === 'rate_limited') throw error;
    }
  }
}

export const IMPORT_LOADERS: Record<ImportProvider, ImportPageLoader> = {
  spotify: spotifyPage,
  youtube: youtubePage,
  x: xPage,
};
/** Platforms that date each save; only these can import what was saved before connecting. */
export const BACKFILL_SUPPORTED: Record<ImportProvider, boolean> = {
  spotify: true,
  youtube: true,
  x: false,
};

/**
 * Finds the owner's playlist named "Zine", creating a private one when the grant allows it
 * (`youtube` scope). Watch Later cannot be read through the API, so this playlist stands in.
 */
export async function zinePlaylist(env: Env, owner: string) {
  const row = { owner_id: owner, provider: 'youtube' as const };
  let page: string | undefined;
  for (let index = 0; index < 10; index++) {
    const url = new URL('https://www.googleapis.com/youtube/v3/playlists');
    url.searchParams.set('part', 'snippet');
    url.searchParams.set('mine', 'true');
    url.searchParams.set('maxResults', '50');
    if (page) url.searchParams.set('pageToken', page);
    const result = await ownerJson<{
      items?: { id: string; snippet?: { title?: string } }[];
      nextPageToken?: string;
    }>(env, row, url);
    const found = result.items?.find(
      (item) => item.snippet?.title?.trim().toLowerCase() === YOUTUBE_PLAYLIST_TITLE.toLowerCase()
    );
    if (found) return { playlistId: found.id, created: false };
    page = result.nextPageToken;
    if (!page) break;
  }
  const scopes = await stmt(
    env.DB,
    "SELECT scopes FROM connections WHERE owner_id=? AND provider='google'",
    owner
  ).first<string | null>('scopes');
  const canWrite = scopes
    ?.split(/[ ,]+/)
    .some((scope) =>
      [
        'https://www.googleapis.com/auth/youtube',
        'https://www.googleapis.com/auth/youtube.force-ssl',
      ].includes(scope)
    );
  if (!canWrite)
    throw new ApiError(
      422,
      'youtube_playlist_missing',
      'Create a YouTube playlist named "Zine", or reconnect YouTube and allow Zine to create it'
    );
  const url = new URL('https://www.googleapis.com/youtube/v3/playlists');
  url.searchParams.set('part', 'snippet,status');
  const created = await ownerJson<{ id?: string }>(env, row, url, {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({
      snippet: {
        title: YOUTUBE_PLAYLIST_TITLE,
        description: 'Videos saved here are added to your Zine library.',
      },
      status: { privacyStatus: 'private' },
    }),
  });
  if (!created.id) throw new ProviderError('youtube_playlist_create_failed', true);
  return { playlistId: created.id, created: true };
}

/** A stable minute in the hour per import, so a thousand owners do not all poll at :00. */
export async function nextPollAt(
  importId: string,
  from = Date.now(),
  intervalSeconds = IMPORT_INTERVAL_SECONDS
) {
  const phase = parseInt((await digest(importId)).slice(0, 8), 16) % intervalSeconds;
  const earliest = Math.floor(from / 1000) + intervalSeconds - 300;
  const slot = Math.ceil((earliest - phase) / intervalSeconds) * intervalSeconds + phase;
  return new Date(slot * 1000).toISOString();
}

function importView(row: ImportRow) {
  return {
    id: row.id,
    provider: row.provider,
    target: row.target,
    status: row.status,
    backfill: row.backfill,
    importedCount: row.imported_count,
    lastSuccessAt: row.last_success_at,
    lastErrorCode: row.last_error_code,
    nextPollAt: row.next_poll_at,
    createdAt: row.created_at,
  };
}
async function importOwned(env: Env, owner: string, provider: ImportProvider) {
  return stmt(
    env.DB,
    'SELECT * FROM library_imports WHERE owner_id=? AND provider=?',
    owner,
    provider
  ).first<ImportRow>();
}

/** Writes one saved entry into the owner's library, once. */
async function ingestImportEntry(env: Env, row: ImportRow, lease: string, entry: ImportEntry) {
  const owner = row.owner_id;
  const { content, itemId } = await personalContentIdentity(env, owner, entry.url);
  const timestamp = now();
  // A platform clock ahead of ours must not put a save in the future.
  const savedAt = entry.savedAt < timestamp ? entry.savedAt : timestamp;
  const epoch = await ownerGeneration(env, owner);
  return atomicItemWrite(env, owner, itemId, async (existing) => {
    const seen = await stmt(
      env.DB,
      'SELECT 1 AS seen FROM library_import_seen WHERE import_id=? AND entry_key=?',
      row.id,
      entry.key
    ).first();
    if (seen) return { statements: [], result: { created: false } };
    const generation = existing?.generation ?? (await ownerGeneration(env, owner));
    const guard = id('guard');
    const statements = [
      stmt(
        env.DB,
        "INSERT INTO write_guards(id,valid) SELECT ?,EXISTS(SELECT 1 FROM library_imports WHERE id=? AND owner_id=? AND status='active' AND revision=? AND sync_lease_token=? AND sync_lease_until>?) AND COALESCE((SELECT generation FROM owner_generations WHERE owner_id=?),0)=?",
        guard,
        row.id,
        owner,
        row.revision,
        lease,
        timestamp,
        owner,
        epoch
      ),
      stmt(
        env.DB,
        'INSERT OR IGNORE INTO content_items(id,identity_key,canonical_url,platform,kind,created_at) VALUES(?,?,?,?,?,?)',
        content.id,
        content.key,
        content.url,
        content.platform,
        content.kind,
        timestamp
      ),
      // An existing item keeps its decision, including a deletion (blueprint invariant 5).
      stmt(
        env.DB,
        "INSERT OR IGNORE INTO personal_items(id,owner_id,content_id,status,created_at,saved_at,updated_at,content_type,generation,decision_at,decision_origin) VALUES(?,?,?,'saved',?,?,?,?,?,?,'automatic')",
        itemId,
        owner,
        content.id,
        timestamp,
        savedAt,
        timestamp,
        entry.feedEntry.kind,
        generation,
        savedAt
      ),
      stmt(
        env.DB,
        'INSERT OR IGNORE INTO library_import_seen(import_id,entry_key) VALUES(?,?)',
        row.id,
        entry.key
      ),
      stmt(env.DB, 'UPDATE personal_items SET revision=revision+1 WHERE id=?', itemId),
    ];
    if (existing?.status !== 'deleted') {
      statements.push(
        stmt(
          env.DB,
          'INSERT OR IGNORE INTO save_occurrences(id,owner_id,item_id,contributor,route,subscription_id,created_at,input_url,platform_saved_at,import_id) VALUES(?,?,?,?,?,NULL,?,?,?,?)',
          await stableId('sav', row.id, entry.key),
          owner,
          itemId,
          `zine:import:${row.provider}`,
          'import',
          timestamp,
          entry.url,
          savedAt,
          row.id
        ),
        stmt(
          env.DB,
          `INSERT OR IGNORE INTO jobs(id,owner_id,item_id,kind,payload_json,status,available_at,created_at,updated_at) VALUES(?,?,?,'enrich',?,'pending',?,?,?)`,
          await stableId('job', row.id, entry.key),
          owner,
          itemId,
          JSON.stringify({
            contentId: content.id,
            url: content.url,
            generation,
            // X posts arrive complete from the bookmark read; a second lookup would be billed.
            metadataOnly: !!existing || row.provider === 'x',
            feedSourceUrl: entry.url,
            feedEntry: { ...entry.feedEntry, text: entry.feedEntry.text?.slice(0, 20000) },
          }),
          timestamp,
          timestamp,
          timestamp
        ),
        stmt(
          env.DB,
          'UPDATE library_imports SET imported_count=imported_count+1 WHERE id=? AND ?=1',
          row.id,
          existing ? 0 : 1
        )
      );
    }
    statements.push(stmt(env.DB, 'DELETE FROM write_guards WHERE id=?', guard));
    return { statements, result: { created: !existing } };
  });
}

async function unseen(env: Env, importId: string, entries: ImportEntry[]) {
  if (!entries.length) return [];
  const rows = await all<{ entry_key: string }>(
    env.DB,
    'SELECT entry_key FROM library_import_seen WHERE import_id=? AND entry_key IN(SELECT value FROM json_each(?))',
    importId,
    JSON.stringify(entries.map((entry) => entry.key))
  );
  const seen = new Set(rows.map((row) => row.entry_key));
  return entries.filter((entry) => !seen.has(entry.key));
}

/**
 * One poll. Newest-first platforms (Spotify, X) stop at the first page holding something
 * already seen; YouTube playlists keep their own order, so the whole playlist is read
 * (1 quota unit per 50 videos). The first poll without backfill only records what is already
 * saved, so nothing old shows up as new.
 */
export async function syncImport(
  env: Env,
  importId: string,
  owner: string,
  loaders: Record<ImportProvider, ImportPageLoader> = IMPORT_LOADERS
) {
  const lease = id('importlease');
  const timestamp = now();
  const claimed = await stmt(
    env.DB,
    "UPDATE library_imports SET sync_lease_token=?,sync_lease_until=? WHERE id=? AND owner_id=? AND status='active' AND (sync_lease_until IS NULL OR sync_lease_until<?)",
    lease,
    new Date(Date.now() + 5 * 60000).toISOString(),
    importId,
    owner,
    timestamp
  ).run();
  if (!claimed.meta.changes) return { imported: 0, status: 'busy_or_inactive' as const };
  try {
    const row = await stmt(
      env.DB,
      'SELECT * FROM library_imports WHERE id=? AND owner_id=?',
      importId,
      owner
    ).first<ImportRow>();
    if (!row) throw new ApiError(404, 'not_found', 'Import not found');
    const cursor = JSON.parse(row.cursor_json ?? '{}') as ImportCursor;
    const load = loaders[row.provider];
    const backfilling = row.backfill === 'pending';
    const recordOnly = !cursor.initialized && !backfilling;
    const newestFirst = row.provider !== 'youtube';
    let page: string | number | null = backfilling ? (cursor.backfillPage ?? null) : null;
    let fresh: ImportEntry[] = [];
    let complete = false;
    for (let index = 0; index < MAX_PAGES_PER_RUN; index++) {
      const result = await load(env, row, page, {
        probe: row.provider === 'x' && index === 0 && !backfilling,
      });
      const pageFresh = await unseen(env, row.id, result.entries);
      fresh = fresh.concat(pageFresh);
      page = result.next;
      const reachedSeen = pageFresh.length < result.entries.length;
      if (page === null || (newestFirst && !backfilling && (reachedSeen || recordOnly))) {
        complete = true;
        break;
      }
    }
    let imported = 0;
    if (recordOnly) {
      for (let start = 0; start < fresh.length; start += 50)
        await atomicOwnerWrite(
          env,
          owner,
          fresh
            .slice(start, start + 50)
            .map((entry) =>
              stmt(
                env.DB,
                'INSERT OR IGNORE INTO library_import_seen(import_id,entry_key) VALUES(?,?)',
                row.id,
                entry.key
              )
            )
        );
    } else {
      if (row.provider === 'x') await xDetails(env, row, fresh);
      // Oldest first, so an interrupted run leaves the newest unseen for the next one.
      const ordered = [...fresh].sort((a, b) => a.savedAt.localeCompare(b.savedAt));
      for (const entry of ordered) {
        for (let attempt = 0; ; attempt++) {
          try {
            if ((await ingestImportEntry(env, row, lease, entry)).created) imported++;
            break;
          } catch (error) {
            if (error instanceof ApiError && error.code === 'identity_changed' && attempt < 7)
              continue;
            // A link Zine cannot represent is skipped rather than blocking the rest.
            if (
              error instanceof ApiError &&
              ['unsupported_reference', 'invalid_url', 'unsafe_url'].includes(error.code)
            )
              break;
            throw error;
          }
        }
      }
    }
    const next: ImportCursor = {
      initialized: true,
      backfillPage: backfilling && !complete ? page : null,
      lastNewAt: imported ? timestamp : (cursor.lastNewAt ?? row.created_at),
    };
    const quiet =
      Date.parse(next.lastNewAt!) < Date.now() - QUIET_AFTER_DAYS * 86400000 && !backfilling;
    const nextPoll =
      backfilling && !complete
        ? new Date(Date.now() + 60000).toISOString()
        : await nextPollAt(
            row.id,
            Date.now(),
            quiet ? QUIET_INTERVAL_SECONDS : IMPORT_INTERVAL_SECONDS
          );
    await stmt(
      env.DB,
      `UPDATE library_imports SET cursor_json=?,backfill=CASE WHEN backfill='pending' AND ?=1 THEN 'done' ELSE backfill END,
      last_success_at=?,last_error_code=NULL,next_poll_at=?,updated_at=? WHERE id=? AND sync_lease_token=?`,
      JSON.stringify(next),
      backfilling && complete ? 1 : 0,
      now(),
      nextPoll,
      now(),
      row.id,
      lease
    ).run();
    return { imported, status: recordOnly ? ('initialized' as const) : ('synced' as const) };
  } catch (error) {
    if (
      error instanceof ProviderError &&
      [
        'youtube_playlist_missing',
        'x_connection_required',
        'spotify_connection_required',
        'youtube_connection_required',
      ].includes(error.code)
    )
      await stmt(
        env.DB,
        "UPDATE library_imports SET status='paused',last_error_code=?,updated_at=? WHERE id=? AND sync_lease_token=?",
        error.code,
        now(),
        importId,
        lease
      ).run();
    throw error;
  } finally {
    await stmt(
      env.DB,
      'UPDATE library_imports SET sync_lease_token=NULL,sync_lease_until=NULL WHERE id=? AND sync_lease_token=?',
      importId,
      lease
    ).run();
  }
}

/** Queues a poll for each due import, at most one pending or running per import. */
export async function scheduleImports(env: Env, limit = 100) {
  const timestamp = now();
  const due = await all<{ id: string; owner_id: string }>(
    env.DB,
    "SELECT id,owner_id FROM library_imports WHERE status='active' AND next_poll_at<=? ORDER BY next_poll_at,id LIMIT ?",
    timestamp,
    limit
  );
  for (const row of due) await queueImportSync(env, row.owner_id, row.id, timestamp);
  return due.length;
}
async function queueImportSync(env: Env, owner: string, importId: string, timestamp = now()) {
  const result = await stmt(
    env.DB,
    `INSERT OR IGNORE INTO jobs(id,owner_id,kind,payload_json,status,available_at,created_at,updated_at)
    SELECT ?,?,'sync',?,'pending',?,?,? WHERE NOT EXISTS(SELECT 1 FROM jobs WHERE owner_id=? AND kind='sync' AND json_extract(payload_json,'$.importId')=? AND status IN ('pending','running'))`,
    `job_import_${importId}_${Math.floor(Date.now() / 300000)}`,
    owner,
    JSON.stringify({ importId }),
    timestamp,
    timestamp,
    timestamp,
    owner,
    importId
  ).run();
  return result.meta.changes > 0;
}
/** Rate-limit lane for an import poll (see provider_budgets). */
export async function importBudgetScope(env: Env, owner: string, importId: string) {
  const provider = await stmt(
    env.DB,
    'SELECT provider FROM library_imports WHERE id=? AND owner_id=?',
    importId,
    owner
  ).first<string>('provider');
  // Spotify limits per app; YouTube spends the project's daily quota; X limits per user.
  return provider === 'spotify'
    ? 'provider:spotify:library'
    : provider === 'youtube'
      ? 'provider:youtube:imports'
      : provider === 'x'
        ? `provider:x:user:${owner}`
        : null;
}

export const importSettingsSchema = z
  .object({
    /** Import what is already saved, at its original date. Spotify and YouTube only. */
    backfill: z.boolean().optional(),
    /** YouTube only: a specific playlist instead of the "Zine" one. */
    playlistId: z
      .string()
      .regex(/^[A-Za-z0-9_-]{2,64}$/)
      .optional(),
  })
  .strict();
const providerParam = (value: string): ImportProvider => {
  if (!(IMPORT_PROVIDERS as readonly string[]).includes(value))
    throw new ApiError(404, 'not_found', 'Unknown import provider');
  return value as ImportProvider;
};

export const importRoutes = new Hono<AppEnv>();
importRoutes.use('/imports/*', async (c, next) => {
  // Imports act with the person's own provider accounts (and may create a YouTube playlist).
  if (c.req.method !== 'GET' && isDelegated(c.get('principal')))
    throw new ApiError(
      403,
      'interactive_login_required',
      'Manage imports through interactive sign-in'
    );
  await next();
});
importRoutes.get('/imports', async (c) => {
  const rows = await all<ImportRow>(
    c.env.DB,
    'SELECT * FROM library_imports WHERE owner_id=? ORDER BY provider',
    c.get('principal').userId
  );
  return c.json({ imports: rows.map(importView) });
});
/** Starts (or restarts) the owner's import for a provider. Needs that provider's connection. */
importRoutes.put('/imports/:provider', async (c) => {
  const provider = providerParam(c.req.param('provider'));
  const input = await parseBody(c.req.raw, importSettingsSchema);
  const owner = c.get('principal').userId;
  if (input.backfill && !BACKFILL_SUPPORTED[provider])
    throw new ApiError(
      422,
      'backfill_unavailable',
      'X does not say when a post was bookmarked, so only new bookmarks are imported'
    );
  if (input.playlistId && provider !== 'youtube')
    throw new ApiError(400, 'invalid_request', 'playlistId applies to YouTube only');
  const connection = await stmt(
    c.env.DB,
    'SELECT status FROM connections WHERE owner_id=? AND provider=?',
    owner,
    connectionFor(provider)
  ).first<string>('status');
  if (connection !== 'active')
    throw new ApiError(
      409,
      'connection_required',
      `Connect ${provider === 'youtube' ? 'YouTube' : provider === 'x' ? 'X' : 'Spotify'} first`
    );
  let target = provider === 'spotify' ? 'spotify:saved-episodes' : 'x:bookmarks';
  let playlistCreated = false;
  if (provider === 'youtube') {
    const playlist = input.playlistId
      ? { playlistId: input.playlistId, created: false }
      : await zinePlaylist(c.env, owner);
    target = `youtube:playlist:${playlist.playlistId}`;
    playlistCreated = playlist.created;
  }
  const previous = await importOwned(c.env, owner, provider);
  const backfill = (input.backfill ?? BACKFILL_SUPPORTED[provider]) ? 'pending' : 'none';
  const timestamp = now();
  const importId = previous?.id ?? id('imp');
  const sameTarget = previous?.target === target;
  await atomicOwnerWrite(c.env, owner, [
    stmt(
      c.env.DB,
      `INSERT INTO library_imports(id,owner_id,provider,target,status,backfill,cursor_json,next_poll_at,created_at,updated_at)
      VALUES(?,?,?,?,'active',?,NULL,?,?,?)
      ON CONFLICT(owner_id,provider) DO UPDATE SET target=excluded.target,status='active',
        backfill=CASE WHEN library_imports.target=excluded.target AND library_imports.backfill='done' AND excluded.backfill='pending' THEN 'done' ELSE excluded.backfill END,
        cursor_json=CASE WHEN library_imports.target=excluded.target THEN library_imports.cursor_json ELSE NULL END,
        next_poll_at=excluded.next_poll_at,last_error_code=NULL,sync_lease_token=NULL,sync_lease_until=NULL,
        revision=library_imports.revision+1,updated_at=excluded.updated_at`,
      importId,
      owner,
      provider,
      target,
      backfill,
      timestamp,
      timestamp,
      timestamp
    ),
    // A different playlist is a different list: what was seen in the old one no longer counts.
    ...(previous && !sameTarget
      ? [stmt(c.env.DB, 'DELETE FROM library_import_seen WHERE import_id=?', importId)]
      : []),
  ]);
  await queueImportSync(c.env, owner, importId);
  const row = (await importOwned(c.env, owner, provider))!;
  return c.json({
    import: importView(row),
    ...(provider === 'youtube' ? { playlistCreated } : {}),
  });
});
/** Polls now (for example when the app opens), unless a poll is already queued. */
importRoutes.post('/imports/:provider/sync', async (c) => {
  const provider = providerParam(c.req.param('provider'));
  const owner = c.get('principal').userId;
  const row = await importOwned(c.env, owner, provider);
  if (!row || row.status !== 'active') throw new ApiError(404, 'not_found', 'No active import');
  const queued = await queueImportSync(c.env, owner, row.id);
  return c.json({ queued }, 202);
});
/** Stops importing. Everything already imported stays in the library. */
importRoutes.delete('/imports/:provider', async (c) => {
  const provider = providerParam(c.req.param('provider'));
  const owner = c.get('principal').userId;
  const [removed] = await atomicOwnerWrite(c.env, owner, [
    stmt(c.env.DB, 'DELETE FROM library_imports WHERE owner_id=? AND provider=?', owner, provider),
  ]);
  if (!removed.meta.changes) throw new ApiError(404, 'not_found', 'Import not found');
  return c.body(null, 204);
});
