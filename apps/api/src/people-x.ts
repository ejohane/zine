import { all, digest, now, stmt } from './lib';
import { KEEP_DAYS, worthKeeping, type FetchedPost, type PostLink } from './people-posts';
import { ProviderError } from './remote';
import type { Env } from './types';

/**
 * In their own words, from X (docs/people.md, "X posts"). Zine does not read X itself: X's API is
 * paid per post. Instead Erik's browser collector (`apps/x-collector`, the Claude skill
 * `.claude/skills/zine-x-people`) captures an X List of the people he follows into the X archive
 * (`apps/x-archive`), and this copies the posts of people with a known X account from there into
 * `person_posts` with platform `x`. Shown only to the owners in `X_POSTS_OWNERS`.
 */

export const X_ARCHIVE_URL = 'https://x-archive-api.myzine.app';
/** The archive is read at most this often. */
const SYNC_EVERY_MS = 30 * 60_000;
/** Pages of 100 read per sync, newest seen first. */
const MAX_PAGES = 10;
/** Posts the archive saw this long before the last sync are read again, in case a run lagged. */
const OVERLAP_MS = 6 * 60 * 60_000;
const TEXT_MAX = 1000;
const DAY = 86_400_000;

/** Who sees X posts: `X_POSTS_OWNERS`, comma-separated owner ids. */
export function xPostsFor(env: Env, owner: string) {
  return (env.X_POSTS_OWNERS ?? '')
    .split(',')
    .map((value) => value.trim())
    .filter(Boolean)
    .includes(owner);
}

/** An X handle as the archive and the socials lookup both write it: lowercase, no `@`. */
export const xHandle = (value: string) => value.trim().replace(/^@/, '').toLowerCase();

type Obj = Record<string, unknown>;
const obj = (value: unknown): Obj => (value && typeof value === 'object' ? (value as Obj) : {});
const str = (value: unknown) => (typeof value === 'string' ? value : null);

export interface ArchivedXPost extends FetchedPost {
  handle: string;
  lastSeenAt: string | null;
}

function shared(links: unknown): PostLink | null {
  for (const value of Array.isArray(links) ? links : []) {
    const entry = obj(value);
    const card = obj(entry.card);
    const href = str(entry.url) ?? str(entry.normalizedUrl);
    if (!href || !/^https?:\/\/[^\s]+$/.test(href)) continue;
    let domain: string;
    try {
      domain = new URL(href).hostname.toLowerCase().replace(/^www\./, '');
    } catch {
      continue;
    }
    // A bare t.co link says nothing about where it goes.
    if (domain === 't.co' && !str(card.title)) continue;
    const title = str(card.title)?.trim();
    const image = str(card.imageUrl) ?? str(card.image);
    return {
      url: href,
      title: title ? title.slice(0, 300) : null,
      image: image && /^https:\/\/[^\s]+$/.test(image) ? image : null,
      domain:
        str(card.domain)
          ?.toLowerCase()
          .replace(/^www\./, '') || domain,
    };
  }
  return null;
}

const trimText = (text: string) =>
  text
    .replace(/\r/g, '')
    .replace(/[ \t\f\v]+/g, ' ')
    .replace(/ *\n */g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim()
    .slice(0, TEXT_MAX);

/**
 * Posts from the archive's `GET /api/v1/x-timeline/posts`: their own posts and quote posts (no
 * replies, and reposts are the original author's post), kept by the same rule as other platforms.
 */
export function archivedPosts(body: unknown): ArchivedXPost[] {
  const posts: ArchivedXPost[] = [];
  for (const value of Array.isArray(obj(body).posts) ? (obj(body).posts as unknown[]) : []) {
    const post = obj(value);
    const kind = str(post.kind);
    if (kind !== 'POST' && kind !== 'QUOTE') continue;
    const id = str(post.tweetId);
    const handle = str(obj(post.author).username);
    const at = Date.parse(str(post.publishedAt) ?? '');
    if (!id || !/^\d{1,25}$/.test(id) || !handle || !Number.isFinite(at)) continue;
    const text = trimText(str(post.text) ?? '');
    const link = shared(post.links);
    const media = Array.isArray(post.media) && post.media.length > 0;
    if (!worthKeeping(text, link, media || kind === 'QUOTE')) continue;
    const url = str(post.url);
    posts.push({
      handle: xHandle(handle),
      postId: id,
      url:
        url && /^https:\/\/(x|twitter)\.com\//.test(url)
          ? url.replace('//twitter.com/', '//x.com/')
          : `https://x.com/${xHandle(handle)}/status/${id}`,
      text,
      createdAt: new Date(at).toISOString(),
      link,
      kind: 'post',
      lastSeenAt: str(post.lastSeenAt),
    });
  }
  return posts;
}

/** Reads one page of the archive. Injectable so tests never reach the network. */
export type ArchiveFetcher = (
  path: string,
  params: Record<string, string>
) => Promise<{ posts?: unknown[]; nextCursor?: string | null }>;

function archiveFetcher(env: Env): ArchiveFetcher {
  return async (path, params) => {
    const url = new URL(path, X_ARCHIVE_URL);
    for (const [key, value] of Object.entries(params)) url.searchParams.set(key, value);
    const response = await fetch(url, {
      redirect: 'manual',
      headers: {
        authorization: `Bearer ${env.X_ARCHIVE_TOKEN}`,
        accept: 'application/json',
        'user-agent': 'ZineApi/0.1 (+https://myzine.app)',
      },
      signal: AbortSignal.timeout(20000),
    });
    if (!response.ok) {
      await response.body?.cancel();
      throw new ProviderError(`x_archive_http_${response.status}`, response.status >= 500);
    }
    return (await response.json()) as { posts?: unknown[]; nextCursor?: string | null };
  };
}

/** Each known X handle's people (`people_profiles.key`), from the socials lookup. */
async function xAccounts(env: Env) {
  const rows = await all<{ key: string; handle: string }>(
    env.DB,
    `SELECT p.key,json_extract(s.value,'$.handle') AS handle
      FROM people_profiles p, json_each(p.profile_json,'$.socials') s
      WHERE p.profile_json IS NOT NULL AND json_extract(s.value,'$.platform')='x'`
  );
  const byHandle = new Map<string, string[]>();
  for (const row of rows) {
    if (typeof row.handle !== 'string' || !row.handle) continue;
    const handle = xHandle(row.handle);
    byHandle.set(handle, [...(byHandle.get(handle) ?? []), row.key]);
  }
  return byHandle;
}

const state = async (env: Env, name: string) =>
  (await stmt(env.DB, 'SELECT value FROM service_state WHERE name=?', name).first<string>(
    'value'
  )) ?? null;
const setState = (env: Env, name: string, value: string) =>
  stmt(
    env.DB,
    'INSERT INTO service_state(name,value) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET value=excluded.value',
    name,
    value
  );

const postId = async (key: string, id: string) =>
  `pst_${(await digest(`${key}\nx\n${id}`)).slice(0, 32)}`;

/**
 * Copies newly archived X posts of people with a known X account into `person_posts`, at most
 * every half hour. Pages newest-seen first until it reaches what the last sync saw.
 */
export async function syncXArchive(
  env: Env,
  options: { fetcher?: ArchiveFetcher; at?: number } = {}
) {
  if (!env.X_ARCHIVE_TOKEN && !options.fetcher) return null;
  const at = options.at ?? Date.now();
  const checked = await state(env, 'x_archive_checked');
  if (checked && Date.parse(checked) > at - SYNC_EVERY_MS) return null;
  await setState(env, 'x_archive_checked', new Date(at).toISOString()).run();
  const seen = await state(env, 'x_archive_seen');
  const stopAt = seen ? Date.parse(seen) - OVERLAP_MS : at - KEEP_DAYS.post * DAY;
  const fetcher = options.fetcher ?? archiveFetcher(env);
  const accounts = await xAccounts(env);
  let newest = seen ? Date.parse(seen) : 0;
  let cursor: string | null = null;
  let read = 0;
  let kept = 0;
  for (let page = 0; page < MAX_PAGES; page++) {
    const answer = await fetcher('/api/v1/x-timeline/posts', {
      limit: '100',
      ...(cursor ? { cursor } : {}),
    });
    const raw = Array.isArray(answer.posts) ? answer.posts : [];
    read += raw.length;
    let oldest = Infinity;
    for (const value of raw) {
      const lastSeen = Date.parse(str(obj(value).lastSeenAt) ?? '');
      if (Number.isFinite(lastSeen)) {
        oldest = Math.min(oldest, lastSeen);
        newest = Math.max(newest, lastSeen);
      }
    }
    const fresh = archivedPosts({ posts: raw }).filter(
      (post) =>
        accounts.has(post.handle) &&
        Date.parse(post.createdAt) >= at - KEEP_DAYS.post * DAY &&
        Date.parse(post.createdAt) <= at + DAY
    );
    const fetchedAt = now();
    const writes = [];
    for (const post of fresh)
      for (const key of accounts.get(post.handle) ?? []) {
        kept++;
        writes.push(
          stmt(
            env.DB,
            `INSERT INTO person_posts(id,person_key,platform,handle,post_id,url,text,created_at,link_json,kind,fetched_at)
              VALUES(?,?,'x',?,?,?,?,?,?,'post',?)
              ON CONFLICT(person_key,platform,post_id) DO UPDATE SET handle=excluded.handle,url=excluded.url,
                text=excluded.text,created_at=excluded.created_at,
                link_json=COALESCE(excluded.link_json,person_posts.link_json),fetched_at=excluded.fetched_at`,
            await postId(key, post.postId),
            key,
            post.handle,
            post.postId,
            post.url,
            post.text,
            post.createdAt,
            post.link ? JSON.stringify(post.link) : null,
            fetchedAt
          )
        );
      }
    for (let start = 0; start < writes.length; start += 50)
      await env.DB.batch(writes.slice(start, start + 50));
    cursor = answer.nextCursor ?? null;
    if (!cursor || !raw.length || oldest < stopAt) break;
  }
  if (newest) await setState(env, 'x_archive_seen', new Date(newest).toISOString()).run();
  console.log(JSON.stringify({ event: 'people_x_synced', read, kept, accounts: accounts.size }));
  return { read, kept };
}
