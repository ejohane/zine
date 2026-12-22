import { parseHTML } from 'linkedom';
import { z } from 'zod4';
import { acquireBudget, releaseBudget } from './budgets';
import { all, digest, now, stmt } from './lib';
import { normName, type CreatorFacts, type Person, type SocialPlatform } from './people-derive';
import type { LatelyEntry } from './people-lately';
import { parseFeed, type Feed } from './providers/feed';
import { fetchPublic, ProviderError } from './remote';
import type { Env } from './types';

/**
 * In their own words (docs/people.md): the public posts and writing of people someone follows,
 * from the accounts the socials lookup found for them on platforms open to read (Bluesky,
 * Mastodon, their blog's or newsletter's feed). Kept once for everyone in `person_posts`, keyed by
 * the person's profile key; public content only, never whose People they are in. Threads,
 * Instagram, LinkedIn and TikTok are not read; X posts come from the X archive (`people-x.ts`).
 */

export const READABLE = ['bluesky', 'mastodon', 'blog'] as const;
export type Readable = (typeof READABLE)[number];
/** Platforms a person may have whose posts Zine cannot read. */
export const UNREADABLE = ['x', 'threads', 'instagram', 'linkedin', 'tiktok'] as const;
const readable = (platform: string): platform is Readable =>
  (READABLE as readonly string[]).includes(platform);
/** Readable here, or X: copied from the X archive by `people-x.ts`, never read by this file. */
type Shown = Readable | 'x';

const DAY = 86_400_000;
/** How long posts and writing are kept, by when they were published. */
export const KEEP_DAYS = { post: 30, writing: 180 } as const;
/** A person's accounts are read at most this often. */
const FETCH_EVERY_MS = 60 * 60_000;
/** Someone counts as followed while a build that follows them is this recent. */
const FOLLOWED_WITHIN_MS = 30 * DAY;
/** People read per cron run. */
export const POSTS_PER_RUN = 8;
const TEXT_MAX = 1000;
/** A post with no link or embed is kept only when it says this much. */
export const MIN_TEXT = 80;

export interface PostLink {
  url: string;
  title: string | null;
  image: string | null;
  domain: string;
}
export interface FetchedPost {
  postId: string;
  url: string;
  text: string;
  createdAt: string;
  link: PostLink | null;
  kind: 'post' | 'writing';
}
/** A readable account, as the socials lookup stored it. */
export interface PostSource {
  platform: Readable;
  handle: string;
  url: string;
  /** Bluesky: the account's DID, from `resolveHandle`. */
  did?: string;
  /** Blog: its RSS or Atom feed. */
  feed?: string;
}

export interface FetchedText {
  url: string;
  text: string;
  contentType: string | null;
}
/** Fetches a public URL as text. Injectable so tests never reach the network. */
export type PostsFetcher = (url: string, accept: string) => Promise<FetchedText>;
export const publicFetcher: PostsFetcher = async (url, accept) => {
  const response = await fetchPublic(url, { accept, maxBytes: 3 * 1024 * 1024 });
  return {
    url: response.url,
    text: response.text,
    contentType: response.headers.get('content-type'),
  };
};

const JSON_ACCEPT = 'application/json';
const FEED_ACCEPT =
  'application/rss+xml,application/atom+xml,application/feed+json,application/xml,text/xml';
const BSKY = 'https://public.api.bsky.app/xrpc';

// MARK: Finding the feed and checking accounts

const looksLikeFeed = (page: FetchedText) =>
  /xml|rss|atom|feed\+json/i.test(page.contentType ?? '') ||
  /^\s*(<\?xml|<rss\b|<feed\b)/i.test(page.text);

function feedWithEntries(page: FetchedText): Feed | null {
  try {
    const feed = parseFeed(page.text, page.url);
    return feed.entries.length ? feed : null;
  } catch {
    return null;
  }
}

/**
 * The RSS or Atom feed of a blog or newsletter: the page itself when it is one, else the page's
 * `<link rel="alternate">` feeds, else Substack's `/feed`. Only a feed that parses with entries
 * counts.
 */
export async function discoverFeed(home: string, fetcher: PostsFetcher = publicFetcher) {
  const page = await fetcher(home, `text/html,application/xhtml+xml,${FEED_ACCEPT}`);
  if (looksLikeFeed(page)) return feedWithEntries(page) ? page.url : null;
  const { document } = parseHTML(page.text);
  const candidates: string[] = [];
  const add = (href: string | null | undefined) => {
    if (!href) return;
    try {
      const url = new URL(href, page.url);
      if (url.protocol === 'https:' || url.protocol === 'http:')
        if (!candidates.includes(url.toString())) candidates.push(url.toString());
    } catch {
      /* Not a URL. */
    }
  };
  for (const link of document.querySelectorAll('link[rel][href]')) {
    const rel = (link.getAttribute('rel') ?? '').toLowerCase().split(/\s+/);
    if (rel.includes('alternate') && /rss|atom|feed\+json/i.test(link.getAttribute('type') ?? ''))
      add(link.getAttribute('href'));
  }
  const host = new URL(page.url).hostname;
  if (host.endsWith('.substack.com') || page.text.includes('substackcdn.com'))
    add(new URL('/feed', page.url).toString());
  for (const candidate of candidates.slice(0, 3)) {
    try {
      const feed = await fetcher(candidate, FEED_ACCEPT);
      if (feedWithEntries(feed)) return feed.url;
    } catch {
      /* A broken alternate is not their feed. */
    }
  }
  return null;
}

/** A Bluesky handle's DID, from Bluesky's public API; null when it does not resolve. */
export async function resolveBlueskyHandle(handle: string, fetcher: PostsFetcher = publicFetcher) {
  const answer = await fetcher(
    `${BSKY}/com.atproto.identity.resolveHandle?handle=${encodeURIComponent(handle)}`,
    JSON_ACCEPT
  );
  const did = (JSON.parse(answer.text) as { did?: unknown }).did;
  return typeof did === 'string' && /^did:(plc|web):[A-Za-z0-9._:%-]{3,200}$/.test(did)
    ? did
    : null;
}

/**
 * The second check on accounts the lookup found on readable platforms: a Bluesky handle must
 * resolve to an account (its DID is kept), and a blog must have a feed (kept). Others pass as
 * they are. Anything that fails is dropped and counted.
 */
export async function confirmOwnWords<T extends { platform: SocialPlatform; handle: string }>(
  socials: T[],
  fetcher: PostsFetcher = publicFetcher
): Promise<{ socials: (T & { did?: string; feed?: string })[]; dropped: number }> {
  const kept: (T & { did?: string; feed?: string })[] = [];
  let dropped = 0;
  for (const social of socials) {
    try {
      if (social.platform === 'bluesky') {
        const did = await resolveBlueskyHandle(social.handle, fetcher);
        if (did) kept.push({ ...social, did });
        else dropped++;
      } else if (social.platform === 'blog') {
        const feed = await discoverFeed(`https://${social.handle}`, fetcher);
        if (feed) kept.push({ ...social, feed });
        else dropped++;
      } else kept.push(social);
    } catch {
      dropped++;
    }
  }
  return { socials: kept, dropped };
}

// MARK: Reading posts

const domainOf = (url: string) => {
  try {
    return new URL(url).hostname.toLowerCase().replace(/^www\./, '');
  } catch {
    return null;
  }
};
const https = (value: unknown) =>
  typeof value === 'string' && /^https:\/\/[^\s]+$/.test(value) ? value : null;
function link(url: unknown, title: unknown, image: unknown): PostLink | null {
  const href = typeof url === 'string' && /^https?:\/\/[^\s]+$/.test(url) ? url : null;
  const domain = href ? domainOf(href) : null;
  if (!href || !domain) return null;
  return {
    url: href,
    title: typeof title === 'string' && title.trim() ? title.trim().slice(0, 300) : null,
    image: https(image),
    domain,
  };
}
const trimText = (text: string) =>
  text
    .replace(/\r/g, '')
    .replace(/[ \t\f\v]+/g, ' ')
    .replace(/ *\n */g, '\n')
    .replace(/\n{3,}/g, '\n\n')
    .trim()
    .slice(0, TEXT_MAX);
const isoDate = (value: unknown) => {
  const at = typeof value === 'string' ? Date.parse(value) : NaN;
  return Number.isFinite(at) ? new Date(at).toISOString() : null;
};

/** A post worth showing: one that shares a link or an embed, or says something at length. */
export const worthKeeping = (text: string, link: PostLink | null, embed = false) =>
  !!link || embed || text.length >= MIN_TEXT;

type Obj = Record<string, unknown>;
const obj = (value: unknown): Obj => (value && typeof value === 'object' ? (value as Obj) : {});

/** Posts from Bluesky's `getAuthorFeed`: their own posts only, no reposts and no replies. */
export function blueskyPosts(body: unknown, did: string): FetchedPost[] {
  const posts: FetchedPost[] = [];
  for (const value of Array.isArray(obj(body).feed) ? (obj(body).feed as unknown[]) : []) {
    const item = obj(value);
    // A repost carries `reason`; a reply carries `reply`.
    if (item.reason || item.reply) continue;
    const post = obj(item.post);
    const author = obj(post.author);
    const record = obj(post.record);
    const uri = typeof post.uri === 'string' ? post.uri : '';
    const rkey = uri.split('/').pop() ?? '';
    if (author.did !== did || !uri.startsWith('at://') || !/^[A-Za-z0-9._~:-]{1,64}$/.test(rkey))
      continue;
    if (record.reply) continue;
    const createdAt = isoDate(record.createdAt) ?? isoDate(post.indexedAt);
    if (!createdAt) continue;
    const text = trimText(typeof record.text === 'string' ? record.text : '');
    const embed = obj(post.embed);
    const type = typeof embed.$type === 'string' ? embed.$type : '';
    // A link card, or one inside a post that also quotes another (`recordWithMedia`).
    const external = obj(embed.external ?? obj(embed.media).external);
    let shared = link(external.uri, external.title, external.thumb);
    if (!shared)
      for (const facet of Array.isArray(record.facets) ? (record.facets as unknown[]) : []) {
        const features = obj(facet).features;
        for (const feature of Array.isArray(features) ? (features as unknown[]) : []) {
          const f = obj(feature);
          if (!shared && f.$type === 'app.bsky.richtext.facet#link')
            shared = link(f.uri, null, null);
        }
      }
    const embedded = /^app\.bsky\.embed\.(images|video|record|recordWithMedia)#view$/.test(type);
    if (!worthKeeping(text, shared, embedded)) continue;
    const handle = typeof author.handle === 'string' ? author.handle : did;
    posts.push({
      postId: uri,
      url: `https://bsky.app/profile/${handle}/post/${rkey}`,
      text,
      createdAt,
      link: shared,
      kind: 'post',
    });
  }
  return posts;
}

/** Mastodon's HTML as text: paragraphs and line breaks kept, tags gone. */
export function stripHtml(html: string) {
  const marked = html
    .replace(/<br\s*\/?>/gi, '\n')
    .replace(/<\/p>\s*<p[^>]*>/gi, '\n\n')
    .replace(/<\/?p[^>]*>/gi, '');
  const { document } = parseHTML(`<html><body>${marked}</body></html>`);
  for (const node of document.querySelectorAll('script,style')) node.remove();
  return trimText(document.body.textContent ?? '');
}

/** Posts from Mastodon's `accounts/:id/statuses`: their own, no boosts and no replies. */
export function mastodonPosts(body: unknown): FetchedPost[] {
  const posts: FetchedPost[] = [];
  for (const value of Array.isArray(body) ? body : []) {
    const status = obj(value);
    if (status.reblog || status.in_reply_to_id) continue;
    if (status.visibility && status.visibility !== 'public') continue;
    const id = typeof status.id === 'string' ? status.id : '';
    const url = https(status.url) ?? https(status.uri);
    const createdAt = isoDate(status.created_at);
    if (!id || !url || !createdAt) continue;
    const html = typeof status.content === 'string' ? status.content : '';
    const text = stripHtml(html);
    const card = obj(status.card);
    let shared = link(card.url, card.title, card.image);
    if (!shared) {
      // The first plain link in the post (not a mention or a hashtag).
      const { document } = parseHTML(`<html><body>${html}</body></html>`);
      for (const anchor of document.querySelectorAll('a[href]')) {
        if (/\b(mention|hashtag)\b/.test(anchor.getAttribute('class') ?? '')) continue;
        shared = link(anchor.getAttribute('href'), null, null);
        if (shared) break;
      }
    }
    const media = Array.isArray(status.media_attachments) && status.media_attachments.length > 0;
    if (!worthKeeping(text, shared, media)) continue;
    posts.push({ postId: id, url, text, createdAt, link: shared, kind: 'post' });
  }
  return posts;
}

/** A blog's or newsletter's feed as writing: each entry's title, with the article as its link. */
export function feedWriting(feed: Feed): FetchedPost[] {
  return feed.entries.flatMap((entry) => {
    const createdAt = isoDate(entry.publishedAt);
    const shared = link(entry.url, entry.title, entry.thumbnail);
    if (!createdAt || !shared) return [];
    const text = trimText(entry.title && entry.title !== 'Untitled' ? entry.title : '');
    if (!text) return [];
    return [
      {
        postId: (entry.id || entry.url).slice(0, 500),
        url: shared.url,
        text,
        createdAt,
        link: shared,
        kind: 'writing' as const,
      },
    ];
  });
}

/** Reads one account's recent posts or writing. */
export async function readSource(
  source: PostSource,
  fetcher: PostsFetcher = publicFetcher
): Promise<FetchedPost[]> {
  if (source.platform === 'bluesky') {
    if (!source.did) return [];
    const answer = await fetcher(
      `${BSKY}/app.bsky.feed.getAuthorFeed?actor=${encodeURIComponent(source.did)}&filter=posts_no_replies&limit=30`,
      JSON_ACCEPT
    );
    return blueskyPosts(JSON.parse(answer.text), source.did);
  }
  if (source.platform === 'mastodon') {
    const [user, instance] = source.handle.split('@');
    if (!user || !instance) return [];
    const account = await fetcher(
      `https://${instance}/api/v1/accounts/lookup?acct=${encodeURIComponent(user)}`,
      JSON_ACCEPT
    );
    const accountId = (JSON.parse(account.text) as { id?: unknown }).id;
    if (typeof accountId !== 'string' || !/^[A-Za-z0-9]{1,40}$/.test(accountId)) return [];
    const statuses = await fetcher(
      `https://${instance}/api/v1/accounts/${accountId}/statuses?exclude_replies=true&exclude_reblogs=true&limit=30`,
      JSON_ACCEPT
    );
    return mastodonPosts(JSON.parse(statuses.text));
  }
  if (!source.feed) return [];
  const feed = await fetcher(source.feed, FEED_ACCEPT);
  return feedWriting(parseFeed(feed.text, feed.url));
}

/** The host whose provider budget a source's reads count against. */
export function sourceHost(source: PostSource) {
  if (source.platform === 'bluesky') return 'public.api.bsky.app';
  if (source.platform === 'mastodon') return source.handle.split('@')[1] ?? '';
  try {
    return new URL(source.feed ?? `https://${source.handle}`).hostname;
  } catch {
    return '';
  }
}

const StoredSocial = z.object({
  platform: z.string(),
  handle: z.string(),
  url: z.string(),
  did: z.string().optional(),
  feed: z.string().optional(),
});
const StoredSocials = z.object({ socials: z.array(StoredSocial) });
type ShownSource = Omit<PostSource, 'platform'> & { platform: Shown };
/**
 * The readable accounts in a stored profile (`people_profiles.profile_json`); with `x`, also its
 * X account, whose posts come from the X archive (`people-x.ts`).
 */
export function sourcesOf(profileJson: string | null): PostSource[];
export function sourcesOf(profileJson: string | null, options: { x: boolean }): ShownSource[];
export function sourcesOf(profileJson: string | null, options = { x: false }): ShownSource[] {
  if (!profileJson) return [];
  try {
    const parsed = StoredSocials.safeParse(JSON.parse(profileJson));
    if (!parsed.success) return [];
    return parsed.data.socials.flatMap((social) =>
      readable(social.platform) || (options.x && social.platform === 'x')
        ? [{ ...social, platform: social.platform as Shown }]
        : []
    );
  } catch {
    return [];
  }
}

/**
 * Who some owner follows, as SQL over `people_profiles p` (bound to the "since" parameter `?1`).
 * One clause per way of following someone; any one is enough.
 */
const FOLLOWED = [
  // A creator they subscribe to names them (recorded when a People build sees it).
  'p.followed_at>?1',
  // Following the person themselves, by any owner (`person_follows`): the profile keys (`normName`)
  // of their name and the names they were joined from, bound as a JSON array (`?4`, `followedKeys`).
  'p.key IN (SELECT value FROM json_each(?4))',
];

/**
 * Profile keys (`normName`, as `people_profiles` keys people) of everyone someone follows
 * everywhere: their name and the names they were joined from. `person_follows` keys by `joinKey`,
 * which differs for middle initials and quoted nicknames, so the names are keyed again here.
 */
export async function followedKeys(env: Env) {
  const rows = await all<{ name: string; aliases_json: string | null }>(
    env.DB,
    'SELECT DISTINCT name,aliases_json FROM person_follows'
  );
  const keys = new Set<string>();
  for (const row of rows) {
    let aliases: unknown = [];
    try {
      aliases = JSON.parse(row.aliases_json ?? '[]');
    } catch {
      aliases = [];
    }
    for (const name of [row.name, ...(Array.isArray(aliases) ? aliases : [])])
      if (typeof name === 'string' && normName(name)) keys.add(normName(name));
  }
  return [...keys];
}

const postId = async (key: string, platform: string, id: string) =>
  `pst_${(await digest(`${key}\n${platform}\n${id}`)).slice(0, 32)}`;

/**
 * Reads the accounts of people someone follows, a few people per cron run and each at most
 * hourly, least recently read first. Each host's provider budget is respected: a busy host is
 * left for the next hour. Posts older than they are kept are removed, and so are posts of people
 * and accounts no longer known.
 */
export async function fetchPeoplePosts(
  env: Env,
  options: { fetcher?: PostsFetcher; limit?: number; at?: number } = {}
) {
  const fetcher = options.fetcher ?? publicFetcher;
  const at = options.at ?? Date.now();
  const followed = await followedKeys(env);
  const rows = await all<{ key: string; profile_json: string }>(
    env.DB,
    `SELECT p.key,p.profile_json FROM people_profiles p
      WHERE p.profile_json IS NOT NULL
        AND EXISTS(SELECT 1 FROM json_each(p.profile_json,'$.socials') s
          WHERE json_extract(s.value,'$.platform') IN ('bluesky','mastodon','blog'))
        AND (${FOLLOWED.join(' OR ')})
        AND (p.posts_checked_at IS NULL OR p.posts_checked_at<?2)
      ORDER BY p.posts_checked_at IS NOT NULL, p.posts_checked_at, p.key
      LIMIT ?3`,
    new Date(at - FOLLOWED_WITHIN_MS).toISOString(),
    new Date(at - FETCH_EVERY_MS).toISOString(),
    options.limit ?? POSTS_PER_RUN,
    JSON.stringify(followed)
  );
  let read = 0;
  let failed = 0;
  let kept = 0;
  if (rows.length) {
    // Claimed first, so an overlapping run leaves them alone.
    const checkedAt = new Date(at).toISOString();
    await env.DB.batch(
      rows.map((row) =>
        stmt(
          env.DB,
          'UPDATE people_profiles SET posts_checked_at=? WHERE key=?',
          checkedAt,
          row.key
        )
      )
    );
  }
  for (const row of rows) {
    const sources = sourcesOf(row.profile_json);
    const errors: string[] = [];
    for (const source of sources) {
      const host = sourceHost(source);
      if (!host) continue;
      const scope = `host:${host}`;
      const token = crypto.randomUUID();
      const lease = await acquireBudget(env, scope, token);
      if (!lease.acquired) continue;
      let posts: FetchedPost[];
      try {
        posts = await readSource(source, fetcher);
        await releaseBudget(env, scope, token);
      } catch (error) {
        failed++;
        errors.push(`${source.platform}:${error instanceof Error ? error.message : 'unknown'}`);
        await releaseBudget(
          env,
          scope,
          token,
          error instanceof ProviderError && error.code === 'rate_limited'
            ? error.retryAfterSeconds
            : undefined
        );
        continue;
      }
      read++;
      const fresh = posts.filter(
        (post) =>
          Date.parse(post.createdAt) >= at - KEEP_DAYS[post.kind] * DAY &&
          Date.parse(post.createdAt) <= at + DAY
      );
      kept += fresh.length;
      const fetchedAt = now();
      const writes = await Promise.all(
        fresh.map(async (post) =>
          stmt(
            env.DB,
            `INSERT INTO person_posts(id,person_key,platform,handle,post_id,url,text,created_at,link_json,kind,fetched_at)
              VALUES(?,?,?,?,?,?,?,?,?,?,?)
              ON CONFLICT(person_key,platform,post_id) DO UPDATE SET handle=excluded.handle,url=excluded.url,
                text=excluded.text,created_at=excluded.created_at,link_json=excluded.link_json,fetched_at=excluded.fetched_at`,
            await postId(row.key, source.platform, post.postId),
            row.key,
            source.platform,
            source.handle,
            post.postId,
            post.url,
            post.text,
            post.createdAt,
            post.link ? JSON.stringify(post.link) : null,
            post.kind,
            fetchedAt
          )
        )
      );
      for (let start = 0; start < writes.length; start += 50)
        await env.DB.batch(writes.slice(start, start + 50));
    }
    // Accounts the lookup no longer backs take their posts with them. X posts are not read here.
    await stmt(
      env.DB,
      `DELETE FROM person_posts WHERE person_key=? AND platform<>'x'
        AND platform||'|'||handle NOT IN (SELECT value FROM json_each(?))`,
      row.key,
      JSON.stringify(sources.map((source) => `${source.platform}|${source.handle}`))
    ).run();
    await stmt(
      env.DB,
      'UPDATE people_profiles SET posts_error=? WHERE key=?',
      errors.length ? errors.join('; ').slice(0, 300) : null,
      row.key
    ).run();
  }
  await collectPersonPosts(env, at);
  if (rows.length)
    console.log(
      JSON.stringify({ event: 'people_posts_read', people: rows.length, read, failed, kept })
    );
  return { people: rows.length, read, failed, kept };
}

/** Removes posts past their keeping time, and those of people no longer known. */
export async function collectPersonPosts(env: Env, at = Date.now()) {
  await env.DB.batch([
    stmt(
      env.DB,
      `DELETE FROM person_posts WHERE (kind='post' AND created_at<?) OR (kind='writing' AND created_at<?)`,
      new Date(at - KEEP_DAYS.post * DAY).toISOString(),
      new Date(at - KEEP_DAYS.writing * DAY).toISOString()
    ),
    stmt(
      env.DB,
      'DELETE FROM person_posts WHERE person_key NOT IN (SELECT key FROM people_profiles)'
    ),
  ]);
}

// MARK: Showing them

/**
 * The profile keys a person's own socials are looked up under (as "Look again" finds them): their
 * name, the hosts they were joined from and the people their own sources name as them.
 */
export function personKeys(person: Person, creators: Map<string, CreatorFacts>) {
  const keys = new Set<string>([normName(person.name)]);
  for (const part of person.parts) if (part.startsWith('h:')) keys.add(part.slice(2));
  for (const make of person.makes) {
    const creator = creators.get(make.creator);
    for (const named of creator?.resolution?.people ?? [])
      if (
        creator?.resolution?.kind === 'person' ||
        person.parts.includes(`h:${normName(named.name)}`) ||
        named.name === person.name
      )
        keys.add(normName(named.name));
  }
  keys.delete('');
  return [...keys];
}

type Account = { platform: string; handle: string };
const sameAccount = (a: Account, b: Account) =>
  a.platform === b.platform && a.handle.toLowerCase() === b.handle.toLowerCase();

/**
 * The person's readable accounts that Zine reads: found by the lookup under one of their keys and
 * still among their links (an owner's removal hides one).
 */
async function readSources(env: Env, person: Person, keys: string[], x: boolean) {
  const rows = await all<{ key: string; profile_json: string | null }>(
    env.DB,
    `SELECT p.key,p.profile_json FROM json_each(?) j JOIN people_profiles p ON p.key=j.value`,
    JSON.stringify(keys)
  );
  const sources: (ShownSource & { key: string })[] = [];
  for (const row of rows)
    for (const source of sourcesOf(row.profile_json, { x }))
      if (
        person.links.some((social) => sameAccount(source, social)) &&
        !sources.some(
          (known) => known.platform === source.platform && known.handle === source.handle
        )
      )
        sources.push({ ...source, key: row.key });
  return sources;
}

interface PostRow {
  id: string;
  person_key: string;
  platform: Shown;
  handle: string;
  url: string;
  text: string;
  created_at: string;
  link_json: string | null;
  kind: 'post' | 'writing';
}
const parseLink = (value: string | null): PostLink | null => {
  if (!value) return null;
  try {
    return JSON.parse(value) as PostLink;
  } catch {
    return null;
  }
};
function postJson(row: PostRow) {
  const shared = parseLink(row.link_json);
  return {
    id: row.id,
    platform: row.platform,
    handle: row.handle,
    url: row.url,
    text: row.text,
    createdAt: row.created_at,
    kind: row.kind,
    ...(shared ? { link: shared } : {}),
  };
}

async function postRows(
  env: Env,
  keys: string[],
  options: { at: number; since?: number; kind?: 'post' | 'writing'; linked?: boolean }
) {
  return all<PostRow>(
    env.DB,
    `SELECT id,person_key,platform,handle,url,text,created_at,link_json,kind FROM person_posts
      WHERE person_key IN (SELECT value FROM json_each(?))
        AND ((kind='post' AND created_at>=?) OR (kind='writing' AND created_at>=?))
        AND created_at>=? AND (? IS NULL OR kind=?)
        AND (?=0 OR kind='writing' OR link_json IS NOT NULL)
      ORDER BY created_at DESC,id LIMIT 500`,
    JSON.stringify(keys),
    new Date(options.at - KEEP_DAYS.post * DAY).toISOString(),
    new Date(options.at - KEEP_DAYS.writing * DAY).toISOString(),
    new Date(options.since ?? 0).toISOString(),
    options.kind ?? null,
    options.kind ?? null,
    options.linked ? 1 : 0
  );
}

/** `GET /v1/people/{personId}/posts`: their posts and writing, newest first, with where from. */
export async function personPosts(
  env: Env,
  person: Person,
  creators: Map<string, CreatorFacts>,
  query: { kind?: 'post' | 'writing'; limit: number; cursor?: string },
  at = Date.now(),
  options: { x?: boolean } = {}
) {
  const x = !!options.x;
  const keys = personKeys(person, creators);
  const sources = await readSources(env, person, keys, x);
  const rows = sources.length ? await postRows(env, keys, { at, kind: query.kind }) : [];
  const shown = rows.filter((row) => sources.some((source) => sameAccount(row, source)));
  const start = Number(query.cursor ?? 0);
  const end = start + query.limit;
  const unsupported = UNREADABLE.filter(
    (platform) =>
      !(x && platform === 'x') && person.links.some((social) => social.platform === platform)
  );
  return {
    posts: shown.slice(start, end).map(postJson),
    sources: sources.map(({ platform, handle, url }) => ({ platform, handle, url })),
    unsupported,
    nextCursor: end < shown.length ? String(end) : null,
  };
}

const PLATFORM_NAME: Record<Shown, string> = {
  x: 'X',
  bluesky: 'Bluesky',
  mastodon: 'Mastodon',
  blog: 'Blog',
};

/**
 * Lately's `posted` entries: the writing, and the posts that share a link, of people the owner
 * follows, at most one per person a day (writing first, else the newest).
 */
export async function postedLately(
  env: Env,
  people: Person[],
  creators: Map<string, CreatorFacts>,
  options: {
    at?: number;
    days?: number;
    /** People followed everywhere (`personFollows`), besides those whose sources they follow. */
    followed?: (person: Person) => boolean;
    /** Whether X posts (`people-x.ts`) are shown. */
    x?: boolean;
  } = {}
): Promise<LatelyEntry[]> {
  const at = options.at ?? Date.now();
  const followed = people.filter((person) => person.following || options.followed?.(person));
  const byKey = new Map<string, Person>();
  for (const person of followed)
    for (const key of personKeys(person, creators)) if (!byKey.has(key)) byKey.set(key, person);
  if (!byKey.size) return [];
  const rows = await postRows(env, [...byKey.keys()], {
    at,
    since: at - (options.days ?? 14) * DAY,
    linked: true,
  });
  const best = new Map<string, { person: Person; row: PostRow }>();
  for (const row of rows) {
    const person = byKey.get(row.person_key);
    if (!person) continue;
    // X posts only for the owners allowed them (`people-x.ts`).
    if (row.platform === 'x' && !options.x) continue;
    // Only accounts still among their links.
    if (!person.links.some((social) => sameAccount(row, social))) continue;
    const day = `${person.key}\u0000${row.created_at.slice(0, 10)}`;
    const known = best.get(day);
    // Rows come newest first: a day keeps its newest writing, else its newest post.
    if (!known || (known.row.kind !== 'writing' && row.kind === 'writing'))
      best.set(day, { person, row });
  }
  return [...best.values()].map(({ person, row }) => {
    const shared = parseLink(row.link_json);
    const writing = row.kind === 'writing';
    return {
      contentId: `post:${row.id}`,
      person: person.key,
      kind: 'posted' as const,
      at: row.created_at,
      more: 0,
      item: {
        contentId: `post:${row.id}`,
        url: row.url,
        platform: row.platform,
        type: writing ? 'article' : 'post',
        title: writing ? row.text : row.text || shared?.title || null,
        creator: writing ? (shared?.domain ?? PLATFORM_NAME.blog) : PLATFORM_NAME[row.platform],
        publishedAt: row.created_at,
        seenAt: row.created_at,
        durationSeconds: null,
        thumbnail: shared?.image ?? null,
        people: [],
      },
    };
  });
}
