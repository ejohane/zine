import { all, stmt, stableId } from './lib';
import { contentIdentity } from './identity';
import { withSharedYouTubeApi } from './creators';
import { isoDuration } from './providers/youtube-api';
import { fullName, joinKey, notAPerson } from './people-derive';
import type { PoolItem } from './people-lately';
import type { Env } from './types';

/**
 * The appearance finder (docs/people.md, "Follow a person"): for every person anyone follows,
 * at most once a day, public directories are searched for their full name, and the episodes and
 * videos whose titles name them are kept in `person_appearances`. Shared and public: a name, a
 * link and what the directory says about it, never who follows them.
 *
 * - **Podcasts:** the iTunes Search API (free, no key), and Podcast Index `search/byperson` when
 *   the `PODCAST_INDEX_KEY` and `PODCAST_INDEX_SECRET` Worker secrets exist.
 * - **YouTube:** `search.list` with the app's own key, at most `YOUTUBE_SEARCHES_PER_DAY` calls a
 *   UTC day across everyone (each costs 100 of the project's 10,000 daily quota units), names that
 *   went longest without a YouTube search first; then one `videos.list` for their lengths.
 * - **Matching:** a result is kept only when its title names the person by full name (or a name
 *   they were joined from) as whole words. On their own show or channel it is theirs, not a guest
 *   spot, and is left to the subscription. Talks, keynotes, lectures and conferences are `talk`.
 */

const DAY = 86_400_000;
/** Names searched per cron run. */
export const FINDER_NAMES_PER_RUN = 6;
/** YouTube `search.list` calls per UTC day across everyone (100 units each). */
export const YOUTUBE_SEARCHES_PER_DAY = 90;
/** How far back a result is kept; the Inbox takes the last 14 days. */
export const APPEARANCE_DAYS = 15;
/** How long appearances are kept before they are forgotten. */
const KEEP_DAYS = 60;
/** Videos shorter than this are clips, brought only to those who ask for clips. */
export const CLIP_SECONDS = 180;

export type AppearanceKind = 'guest' | 'talk';
export type FoundVia = 'itunes' | 'podcastindex' | 'youtube' | 'pool';

/** One result, before it is stored. */
export interface Found {
  url: string;
  title: string;
  show: string | null;
  publishedAt: string | null;
  durationSeconds: number | null;
  thumbnail: string | null;
  audioUrl: string | null;
  via: FoundVia;
}

export interface AppearanceRow {
  id: string;
  name_key: string;
  content_id: string;
  url: string;
  platform: string;
  title: string;
  show_name: string | null;
  published_at: string | null;
  duration_seconds: number | null;
  thumbnail: string | null;
  audio_url: string | null;
  kind: AppearanceKind;
  found_via: FoundVia;
  first_seen: string;
}

/** What one person is searched and matched by. */
export interface Searched {
  key: string;
  name: string;
  /** Other full names they were joined from. */
  aliases: string[];
  /** Their own shows and channels, by the name the library shows. */
  makes: string[];
}

type YouTubeCall = (
  path: string,
  params: Record<string, string>
) => Promise<{ items: Record<string, unknown>[] }>;

/** The network, injectable so tests use fixtures. */
export interface FinderNet {
  fetch: typeof fetch;
  /** Runs YouTube Data API calls with the app's own key; undefined without one. */
  youtube?: <T>(work: (call: YouTubeCall) => Promise<T>) => Promise<T | undefined>;
}

export const defaultNet = (env: Env): FinderNet => ({
  fetch: (input, init) => fetch(input, init),
  youtube: env.YOUTUBE_API_KEY
    ? (work) =>
        withSharedYouTubeApi(env, (request) =>
          work(async (path, params) => {
            const page = await request(path, params);
            return {
              items: page.items.filter(
                (item): item is Record<string, unknown> => !!item && typeof item === 'object'
              ),
            };
          })
        )
    : undefined,
});

/** Lowercase words without accents, one space apart. */
export const words = (value: string) =>
  value
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();

/** The full names a title has to contain, as whole words. */
export function matchNames(person: Pick<Searched, 'name' | 'aliases'>) {
  return [
    ...new Set(
      [person.name, ...person.aliases]
        .filter((name) => fullName(name) && !notAPerson(name))
        .map(words)
        .filter((name) => name.split(' ').length >= 2)
    ),
  ];
}

/** Whether the title names them by a full name, as whole words. */
export function namesThem(title: string, person: Pick<Searched, 'name' | 'aliases'>) {
  const padded = ` ${words(title)} `;
  return matchNames(person).some((name) => padded.includes(` ${name} `));
}

const TALK = /\b(talks?|keynote|lectures?|conference)\b/i;
export const appearanceKind = (title: string): AppearanceKind =>
  TALK.test(title) ? 'talk' : 'guest';

/** Whether a show or channel is one of their own (or carries their name): theirs, not a spot. */
export function theirOwn(show: string | null, person: Pick<Searched, 'key' | 'makes'>) {
  if (!show) return false;
  const key = joinKey(show);
  return key === person.key || person.makes.some((make) => joinKey(make) === key);
}

const https = (value: unknown) =>
  typeof value === 'string' && value.startsWith('https://') ? value : null;
const str = (value: unknown) => (typeof value === 'string' && value.trim() ? value.trim() : null);
const iso = (value: unknown) => {
  const time =
    typeof value === 'number' ? value * 1000 : typeof value === 'string' ? Date.parse(value) : NaN;
  return Number.isFinite(time) ? new Date(time).toISOString() : null;
};

/** An Apple Podcasts link without its tracking parameter. */
function applePodcastUrl(raw: unknown) {
  const url = https(raw);
  if (!url) return null;
  try {
    const parsed = new URL(url);
    parsed.searchParams.delete('uo');
    return parsed.toString();
  } catch {
    return null;
  }
}

/** iTunes Search API podcast episodes for a name. */
export async function searchItunes(net: FinderNet, name: string): Promise<Found[]> {
  const url = new URL('https://itunes.apple.com/search');
  url.searchParams.set('media', 'podcast');
  url.searchParams.set('entity', 'podcastEpisode');
  url.searchParams.set('term', `"${name}"`);
  url.searchParams.set('limit', '25');
  const response = await net.fetch(url.toString(), {
    headers: { accept: 'application/json', 'user-agent': 'Zine/1.0' },
  });
  if (!response.ok) throw new Error(`itunes_http_${response.status}`);
  const body = (await response.json()) as { results?: Record<string, unknown>[] };
  return (body.results ?? []).flatMap((row) => {
    const link = applePodcastUrl(row.trackViewUrl);
    const title = str(row.trackName);
    if (!link || !title) return [];
    const millis = typeof row.trackTimeMillis === 'number' ? row.trackTimeMillis : null;
    return [
      {
        url: link,
        title,
        show: str(row.collectionName),
        publishedAt: iso(row.releaseDate),
        durationSeconds: millis ? Math.round(millis / 1000) : null,
        thumbnail: https(row.artworkUrl600) ?? https(row.artworkUrl160),
        audioUrl: https(row.episodeUrl),
        via: 'itunes' as const,
      },
    ];
  });
}

async function sha1(value: string) {
  const hash = await crypto.subtle.digest('SHA-1', new TextEncoder().encode(value));
  return Array.from(new Uint8Array(hash), (n) => n.toString(16).padStart(2, '0')).join('');
}

/** Podcast Index episodes that name a person, when the app has its keys. */
export async function searchPodcastIndex(
  env: Env,
  net: FinderNet,
  name: string,
  at = Date.now()
): Promise<Found[]> {
  const key = env.PODCAST_INDEX_KEY;
  const secret = env.PODCAST_INDEX_SECRET;
  if (!key || !secret) return [];
  const date = String(Math.floor(at / 1000));
  const url = new URL('https://api.podcastindex.org/api/1.0/search/byperson');
  url.searchParams.set('q', name);
  url.searchParams.set('max', '40');
  const response = await net.fetch(url.toString(), {
    headers: {
      'user-agent': 'Zine/1.0',
      'x-auth-key': key,
      'x-auth-date': date,
      authorization: await sha1(key + secret + date),
      accept: 'application/json',
    },
  });
  if (!response.ok) throw new Error(`podcastindex_http_${response.status}`);
  const body = (await response.json()) as { items?: Record<string, unknown>[] };
  return (body.items ?? []).flatMap((row) => {
    const link = https(row.link);
    const title = str(row.title);
    if (!link || !title) return [];
    return [
      {
        url: link,
        title,
        show: str(row.feedTitle),
        publishedAt: iso(row.datePublished),
        durationSeconds:
          typeof row.duration === 'number' && row.duration > 0 ? Math.round(row.duration) : null,
        thumbnail: https(row.image) ?? https(row.feedImage),
        audioUrl: https(row.enclosureUrl),
        via: 'podcastindex' as const,
      },
    ];
  });
}

/** One YouTube search for a name, with each video's length from one `videos.list`. */
export async function searchYouTube(
  call: YouTubeCall,
  name: string,
  since: string
): Promise<(Found & { channel: string | null })[]> {
  const page = await call('search', {
    part: 'snippet',
    type: 'video',
    q: `"${name}"`,
    order: 'date',
    publishedAfter: since,
    maxResults: '25',
  });
  const results = page.items.flatMap((row) => {
    const id = (row.id as { videoId?: unknown } | undefined)?.videoId;
    const snippet = (row.snippet ?? {}) as Record<string, unknown>;
    const title = str(snippet.title);
    if (typeof id !== 'string' || !/^[\w-]{11}$/.test(id) || !title) return [];
    const thumbnails = (snippet.thumbnails ?? {}) as Record<string, { url?: unknown }>;
    return [
      {
        id,
        url: `https://www.youtube.com/watch?v=${id}`,
        // Titles come back HTML-escaped.
        title: title
          .replace(/&amp;/g, '&')
          .replace(/&#39;/g, "'")
          .replace(/&quot;/g, '"')
          .replace(/&lt;/g, '<')
          .replace(/&gt;/g, '>'),
        show: str(snippet.channelTitle),
        channel: str(snippet.channelTitle),
        publishedAt: iso(snippet.publishedAt),
        durationSeconds: null as number | null,
        thumbnail: https(thumbnails.high?.url) ?? https(thumbnails.medium?.url),
        audioUrl: null,
        via: 'youtube' as const,
      },
    ];
  });
  if (results.length) {
    const details = await call('videos', {
      part: 'contentDetails',
      id: results.map((result) => result.id).join(','),
      maxResults: '50',
    });
    const lengths = new Map(
      details.items.map((video) => [
        video.id as string,
        isoDuration(
          String((video.contentDetails as { duration?: unknown } | undefined)?.duration ?? '')
        ),
      ])
    );
    for (const result of results) result.durationSeconds = lengths.get(result.id) ?? null;
  }
  return results;
}

/** Keeps the results that are this person's guest spots or talks, newest window only. */
export function matchFound(
  person: Searched,
  found: (Found & { channel?: string | null })[],
  at = Date.now()
) {
  const since = at - APPEARANCE_DAYS * DAY;
  const seen = new Set<string>();
  return found.filter((result) => {
    const published = result.publishedAt ? Date.parse(result.publishedAt) : NaN;
    if (!Number.isFinite(published) || published < since || published > at + DAY) return false;
    if (!namesThem(result.title, person)) return false;
    if (theirOwn(result.show, person) || theirOwn(result.channel ?? null, person)) return false;
    if (seen.has(result.url)) return false;
    seen.add(result.url);
    return true;
  });
}

async function store(env: Env, key: string, found: Found[], at: string) {
  const statements = [];
  for (const result of found) {
    const content = await contentIdentity(result.url);
    statements.push(
      stmt(
        env.DB,
        `INSERT OR IGNORE INTO person_appearances(id,name_key,content_id,url,platform,title,show_name,published_at,
          duration_seconds,thumbnail,audio_url,kind,found_via,first_seen) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
        await stableId('app', key, content.id),
        key,
        content.id,
        content.url,
        content.platform,
        result.title.slice(0, 500),
        result.show?.slice(0, 300) ?? null,
        result.publishedAt,
        result.durationSeconds,
        result.thumbnail,
        result.audioUrl,
        appearanceKind(result.title),
        result.via,
        at
      )
    );
  }
  if (statements.length) await env.DB.batch(statements);
  return statements.length;
}

/** Spends one of today's YouTube searches, if any are left. */
async function takeYouTubeSearch(env: Env, at: number) {
  const day = new Date(at).toISOString().slice(0, 10);
  const taken = await stmt(
    env.DB,
    `INSERT INTO person_finder_days(day,youtube_searches) VALUES(?,1)
      ON CONFLICT(day) DO UPDATE SET youtube_searches=youtube_searches+1 WHERE youtube_searches<?`,
    day,
    YOUTUBE_SEARCHES_PER_DAY
  ).run();
  return taken.meta.changes > 0;
}

const parseList = (value: string | null) => {
  try {
    const list = JSON.parse(value ?? '[]') as unknown;
    return Array.isArray(list) ? list.filter((v): v is string => typeof v === 'string') : [];
  } catch {
    return [];
  }
};

/**
 * One cron run of the finder: names anyone follows that were not searched in the last day, those
 * longest without a YouTube search first, `limit` of them. Returns what it did, for ops.
 */
export async function findAppearances(
  env: Env,
  options: { at?: number; limit?: number; net?: FinderNet } = {}
) {
  const at = options.at ?? Date.now();
  const net = options.net ?? defaultNet(env);
  const stamp = new Date(at).toISOString();
  // Names anyone follows, once each; names nobody follows any more are forgotten.
  await env.DB.batch([
    stmt(
      env.DB,
      `INSERT OR IGNORE INTO person_finder_names(name_key,name)
        SELECT follow_key,MIN(name) FROM person_follows GROUP BY follow_key`
    ),
    stmt(
      env.DB,
      'DELETE FROM person_finder_names WHERE name_key NOT IN (SELECT follow_key FROM person_follows)'
    ),
    stmt(
      env.DB,
      'DELETE FROM person_appearances WHERE name_key NOT IN (SELECT follow_key FROM person_follows) OR first_seen<?',
      new Date(at - KEEP_DAYS * DAY).toISOString()
    ),
  ]);
  const due = await all<{
    name_key: string;
    name: string;
    youtube_checked_at: string | null;
  }>(
    env.DB,
    `SELECT name_key,name,youtube_checked_at FROM person_finder_names WHERE checked_at IS NULL OR checked_at<?
      ORDER BY youtube_checked_at IS NOT NULL,youtube_checked_at,checked_at IS NOT NULL,checked_at,name_key LIMIT ?`,
    new Date(at - DAY).toISOString(),
    options.limit ?? FINDER_NAMES_PER_RUN
  );
  const result = { searched: 0, stored: 0, youtubeSearches: 0, failed: 0 };
  for (const row of due) {
    // What the person is matched by: every follower's names for them and their own shows.
    const follows = await all<{ aliases_json: string; makes_json: string }>(
      env.DB,
      'SELECT aliases_json,makes_json FROM person_follows WHERE follow_key=? LIMIT 50',
      row.name_key
    );
    const person: Searched = {
      key: row.name_key,
      name: row.name,
      aliases: [...new Set(follows.flatMap((f) => parseList(f.aliases_json)))].slice(0, 12),
      makes: [...new Set(follows.flatMap((f) => parseList(f.makes_json)))].slice(0, 24),
    };
    const found: (Found & { channel?: string | null })[] = [];
    const errors: string[] = [];
    let youtubeChecked = false;
    for (const search of [
      () => searchItunes(net, person.name),
      () => searchPodcastIndex(env, net, person.name, at),
    ])
      try {
        found.push(...(await search()));
      } catch (error) {
        errors.push(error instanceof Error ? error.message.slice(0, 60) : 'search_failed');
      }
    if (net.youtube) {
      const last = row.youtube_checked_at ? Date.parse(row.youtube_checked_at) : NaN;
      const since = new Date(
        Number.isFinite(last) && last > at - 14 * DAY ? last : at - 14 * DAY
      ).toISOString();
      // A search is counted against today's cap only once the shared key is ours to use.
      const videos = await net
        .youtube(async (call) => {
          if (!(await takeYouTubeSearch(env, at))) return 'capped' as const;
          result.youtubeSearches++;
          return searchYouTube(call, person.name, since);
        })
        .catch(() => undefined);
      if (Array.isArray(videos)) {
        found.push(...videos);
        youtubeChecked = true;
      } else if (videos === undefined) errors.push('youtube_failed');
    }
    const kept = matchFound(person, found, at);
    result.searched++;
    result.stored += await store(env, person.key, kept, stamp);
    if (errors.length) result.failed++;
    await stmt(
      env.DB,
      `UPDATE person_finder_names SET checked_at=?,youtube_checked_at=CASE WHEN ? THEN ? ELSE youtube_checked_at END,
        attempts=CASE WHEN ? THEN attempts+1 ELSE 0 END,error=? WHERE name_key=?`,
      stamp,
      youtubeChecked ? 1 : 0,
      stamp,
      errors.length ? 1 : 0,
      errors[0] ?? null,
      row.name_key
    ).run();
  }
  return result;
}

/** What the finder has done, for ops: counts only, never names. */
export async function finderHealth(env: Env, at = Date.now()) {
  const day = new Date(at).toISOString().slice(0, 10);
  const [names, appearances, today] = await Promise.all([
    stmt(
      env.DB,
      `SELECT COUNT(*) AS total,COALESCE(SUM(checked_at IS NOT NULL),0) AS checked,
        COALESCE(SUM(attempts>0),0) AS failing FROM person_finder_names`
    ).first<{ total: number; checked: number; failing: number }>(),
    stmt(env.DB, 'SELECT COUNT(*) AS n FROM person_appearances').first<{ n: number }>(),
    stmt(env.DB, 'SELECT youtube_searches AS n FROM person_finder_days WHERE day=?', day).first<{
      n: number;
    }>(),
  ]);
  return {
    names: { total: names?.total ?? 0, checked: names?.checked ?? 0, failing: names?.failing ?? 0 },
    appearances: appearances?.n ?? 0,
    youtubeSearchesToday: today?.n ?? 0,
    youtubeSearchCap: YOUTUBE_SEARCHES_PER_DAY,
  };
}

/** The type of thing an appearance is, as items say it. */
export const appearanceType = (row: Pick<AppearanceRow, 'found_via'>) =>
  row.found_via === 'youtube' ? 'video' : 'podcast_episode';

/**
 * The finder's appearances for the people this owner follows, from the Lately window, as pool
 * items marked `found`. Only their own follows: what was searched for someone else stays theirs.
 */
export async function appearancePool(env: Env, owner: string, at = Date.now()) {
  const rows = await all<AppearanceRow>(
    env.DB,
    `SELECT a.* FROM person_appearances a JOIN person_follows f ON f.follow_key=a.name_key AND f.owner_id=?
      WHERE a.published_at>=? ORDER BY a.published_at DESC LIMIT 400`,
    owner,
    new Date(at - APPEARANCE_DAYS * DAY).toISOString()
  );
  const seen = new Set<string>();
  const items: PoolItem[] = [];
  for (const row of rows) {
    if (seen.has(row.content_id)) continue;
    seen.add(row.content_id);
    items.push({
      contentId: row.content_id,
      url: row.url,
      platform: row.platform,
      type: appearanceType(row),
      title: row.title,
      creator: row.show_name,
      publishedAt: row.published_at,
      seenAt: row.first_seen,
      durationSeconds: row.duration_seconds,
      thumbnail: row.thumbnail?.startsWith('https://') ? row.thumbnail : null,
      people: [],
      found: true,
    });
  }
  return items;
}
