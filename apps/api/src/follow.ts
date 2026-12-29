import { Hono } from 'hono';
import { z } from 'zod4';
import { ApiError, all, atomicOwnerWrite, id, now, parseBody, stmt } from './lib';
import { ProviderError } from './remote';
import { ownerJson } from './imports';
import { identify } from './identity';
import { resolveSource } from './subscriptions';
import type { AppEnv, Env } from './types';

/**
 * Following many sources at once (friends alpha, stage 2, Erik 14 Dec 2026): the creators in a
 * zine someone sent, the shows in an Overcast OPML export, the channels a reader subscribes to on
 * YouTube. Each is the creator page's Follow (resolve, then subscribe on the feed route) done on
 * the server, skipping sources already followed. Rules: docs/following.md.
 */

/** Most sources one request follows; an OPML export of a big podcast app can list hundreds. */
export const FOLLOW_LIMIT = 150;
const CONCURRENCY = 6;

export type FollowOutcome = {
  url: string;
  status: 'followed' | 'already' | 'failed';
  sourceId?: string;
  subscriptionId?: string;
  name?: string;
  code?: string;
};

/**
 * Subscribes the owner to a resolved source's route and queues a poll. A route already followed
 * keeps its one active subscription (and its settings): following twice, from two screens or a
 * double tap, never makes a second one (Erik, 24 Dec 2026). `send` delivers the job (waitUntil
 * in a request).
 */
export async function createSubscription(
  env: Env,
  owner: string,
  input: { sourceId: string; routeId: string; autoSave?: boolean; filters?: unknown },
  send: (work: Promise<unknown>) => void
) {
  const jobId = id('job');
  const timestamp = now();
  const active =
    "FROM subscriptions WHERE owner_id=? AND source_id=? AND route_id=? AND status='active'";
  const key = [owner, input.sourceId, input.routeId];
  await atomicOwnerWrite(env, owner, [
    stmt(
      env.DB,
      `INSERT INTO subscriptions(id,owner_id,source_id,route_id,auto_save,filters_json,status,next_poll_at,created_at,updated_at)
        SELECT ?,?,?,?,?,?,'active',?,?,? WHERE NOT EXISTS(SELECT 1 ${active})`,
      id('sub'),
      ...key,
      input.autoSave ? 1 : 0,
      JSON.stringify(input.filters ?? {}),
      timestamp,
      timestamp,
      timestamp,
      ...key
    ),
    stmt(
      env.DB,
      `INSERT INTO jobs(id,owner_id,kind,payload_json,status,available_at,created_at,updated_at)
        SELECT ?,?,'sync',json_object('subscriptionId',id),'pending',?,?,? ${active} ORDER BY created_at,id LIMIT 1`,
      jobId,
      owner,
      timestamp,
      timestamp,
      timestamp,
      ...key
    ),
  ]);
  const subscription = await stmt(
    env.DB,
    `SELECT id,auto_save,filters_json ${active} ORDER BY created_at,id LIMIT 1`,
    ...key
  ).first<{ id: string; auto_save: number; filters_json: string }>();
  if (!subscription) throw new ApiError(409, 'subscription_changed', 'The subscription ended');
  send(
    env.JOBS.send({ jobId }).catch(() =>
      console.warn(JSON.stringify({ event: 'outbox_delivery_failed', jobId }))
    )
  );
  return {
    subscriptionId: subscription.id,
    jobId,
    autoSave: !!subscription.auto_save,
    filters: JSON.parse(subscription.filters_json) as Record<string, unknown>,
  };
}

export const OPEN_WEB = new Set(['web', 'rss', 'substack']);
/** An address without its scheme, "www.", query and trailing slash, or a feed file's name. */
function place(input: string) {
  try {
    const url = new URL(input);
    const host = url.hostname.toLowerCase().replace(/^www\./, '');
    const path = url.pathname
      .replace(/\/+$/, '')
      .replace(/\/(?:feed|rss|atom|index)(?:\.xml|\.json)?$/i, '');
    return { host, key: host + path };
  } catch {
    return null;
  }
}

type Followed = { url: string; platform: string; feedUrl?: string | null };
/** Whether following `source` follows what is at `url`: the same address, or on the open web a
 * page under it (a blog's post, its author page). The feed's own address counts too, for a feed
 * that names a home page on another host. */
export function sourceCovers(source: Followed, url: string, platform: string) {
  const page = place(url);
  if (!page) return false;
  const openWeb = OPEN_WEB.has(source.platform) && OPEN_WEB.has(platform);
  return [source.url, source.feedUrl].some((address) => {
    const from = address ? place(address) : null;
    return !!from && (from.key === page.key || (openWeb && page.key.startsWith(`${from.key}/`)));
  });
}

/**
 * The follow behind a creator, by address: `url` is their page, `posts` their items' addresses on
 * the open web. A feed often credits its posts to another name than the site does ("rands" and
 * "Rands in Repose"), so what a subscription delivered cannot say by itself whether the site is
 * followed. Posts count only on the creator's own site: a guest post elsewhere is not theirs.
 */
export function followsOf<T extends Followed>(
  follows: readonly T[],
  creator: { url: string | null; platform: string | null; posts: readonly string[] }
) {
  const home = creator.url ?? creator.posts[0];
  const host = home ? place(home)?.host : undefined;
  if (!home || !host) return [];
  const platform = creator.platform ?? 'web';
  const addresses = OPEN_WEB.has(platform)
    ? [home, ...creator.posts.filter((post) => place(post)?.host === host)]
    : [home];
  return follows.filter((follow) => addresses.some((at) => sourceCovers(follow, at, platform)));
}

/** Resolves one address and follows it unless the owner already follows that source. */
export async function followUrl(
  env: Env,
  owner: string,
  url: string,
  send: (work: Promise<unknown>) => void
): Promise<FollowOutcome> {
  try {
    const source = await resolveSource(env, owner, url);
    const route = source.routes.find((candidate) => candidate.kind === 'feed') ?? source.routes[0];
    if (!route) return { url, status: 'failed', code: 'no_delivery_route' };
    const existing = await stmt(
      env.DB,
      "SELECT id FROM subscriptions WHERE owner_id=? AND source_id=? AND status='active' LIMIT 1",
      owner,
      source.id
    ).first<string>('id');
    if (existing)
      return {
        url,
        status: 'already',
        sourceId: source.id,
        subscriptionId: existing,
        name: source.name,
      };
    const { subscriptionId } = await createSubscription(
      env,
      owner,
      { sourceId: source.id, routeId: route.id },
      send
    );
    return { url, status: 'followed', sourceId: source.id, subscriptionId, name: source.name };
  } catch (error) {
    const code =
      error instanceof ApiError || error instanceof ProviderError ? error.code : 'unavailable';
    if (error instanceof ApiError && error.code === 'account_data_erased') throw error;
    return { url, status: 'failed', code };
  }
}

/** Follows each distinct address, a few at a time; the result lists every one in order. */
export async function followUrls(
  env: Env,
  owner: string,
  urls: readonly string[],
  send: (work: Promise<unknown>) => void
) {
  const distinct = [...new Set(urls.map((url) => url.trim()).filter(Boolean))].slice(
    0,
    FOLLOW_LIMIT
  );
  const results: FollowOutcome[] = new Array(distinct.length);
  let next = 0;
  await Promise.all(
    Array.from({ length: Math.min(CONCURRENCY, distinct.length) }, async () => {
      while (next < distinct.length) {
        const index = next++;
        results[index] = await followUrl(env, owner, distinct[index]!, send);
      }
    })
  );
  return summarize(results);
}

export function summarize(results: FollowOutcome[]) {
  const count = (status: FollowOutcome['status']) =>
    results.filter((result) => result.status === status).length;
  return {
    followed: count('followed'),
    already: count('already'),
    failed: count('failed'),
    results,
  };
}

const XML_ENTITIES: Record<string, string> = {
  amp: '&',
  lt: '<',
  gt: '>',
  quot: '"',
  apos: "'",
};
const decodeXml = (value: string) =>
  value.replace(/&(#x[0-9a-f]+|#\d+|[a-z]+);/gi, (whole, entity: string) => {
    if (entity[0] === '#')
      return String.fromCodePoint(
        entity[1]?.toLowerCase() === 'x' ? parseInt(entity.slice(2), 16) : parseInt(entity.slice(1))
      );
    return XML_ENTITIES[entity.toLowerCase()] ?? whole;
  });

/**
 * The feed addresses in an OPML file (Overcast, Pocket Casts, Apple Podcasts and feed readers
 * all export one): every `outline` element's `xmlUrl`, http(s) only, in file order, once each.
 */
export function opmlFeeds(opml: string) {
  const feeds: string[] = [];
  for (const [outline] of opml.matchAll(/<outline\b[^>]*>/gi)) {
    const match = /\bxmlUrl\s*=\s*("([^"]*)"|'([^']*)')/i.exec(outline);
    const raw = match ? decodeXml(match[2] ?? match[3] ?? '').trim() : '';
    if (!raw) continue;
    try {
      const url = new URL(raw);
      if (url.protocol === 'http:' || url.protocol === 'https:') feeds.push(url.toString());
    } catch {
      /* Not an address. */
    }
  }
  return [...new Set(feeds)];
}

const followSchema = z
  .object({ urls: z.array(z.string().url()).min(1).max(FOLLOW_LIMIT) })
  .strict();
const opmlSchema = z
  .object({
    opml: z.string().min(1).max(2_000_000),
    // Where this batch starts in the file's feed list: a reader export can list more feeds than
    // one request follows, so the app sends the same file again from `next` until it is null.
    offset: z.number().int().min(0).max(100_000).optional(),
  })
  .strict();

export const followRoutes = new Hono<AppEnv>();
const sender = (c: { executionCtx: { waitUntil(work: Promise<unknown>): void } }) => {
  return (work: Promise<unknown>) => c.executionCtx.waitUntil(work);
};

/** Follows several sources by address (a creator page, a channel, a feed). */
followRoutes.post('/sources/follow', async (c) => {
  const { urls } = await parseBody(c.req.raw, followSchema);
  return c.json(await followUrls(c.env, c.get('principal').userId, urls, sender(c)));
});

/** The slice of an OPML file's feeds one request follows, and where the next one starts. */
export function opmlBatch(feeds: readonly string[], offset = 0) {
  const batch = feeds.slice(offset, offset + FOLLOW_LIMIT);
  const end = offset + batch.length;
  return { batch, next: end < feeds.length ? end : null };
}

/**
 * Follows the feeds in an OPML export (Overcast's "Export OPML", NetNewsWire's "Export
 * Subscriptions"), up to 150 from `offset`. `next` is where the following batch starts, or null.
 */
followRoutes.post('/sources/opml', async (c) => {
  const { opml, offset = 0 } = await parseBody(c.req.raw, opmlSchema);
  const feeds = opmlFeeds(opml);
  if (!feeds.length)
    throw new ApiError(422, 'no_feeds', 'This file lists no podcast or feed addresses');
  const { batch, next } = opmlBatch(feeds, offset);
  return c.json({
    total: feeds.length,
    offset,
    next,
    ...(await followUrls(c.env, c.get('principal').userId, batch, sender(c))),
  });
});

/** Addresses of sources the owner follows now, to mark what is already followed. */
export async function followedSourceUrls(env: Env, owner: string) {
  const rows = await all<{ url: string }>(
    env.DB,
    `SELECT DISTINCT s.url FROM subscriptions u JOIN sources s ON s.id=u.source_id
      WHERE u.owner_id=? AND u.status='active'`,
    owner
  );
  return new Set(rows.map((row) => row.url));
}

type YouTubeSubscription = {
  snippet?: {
    title?: string;
    resourceId?: { channelId?: string };
    thumbnails?: Record<string, { url?: string }>;
  };
};

/**
 * The channels the reader subscribes to on YouTube (`subscriptions.list?mine=true`, the
 * `youtube.readonly` grant the YouTube import already asks for), alphabetical, with whether Zine
 * already follows each. At most 500 (10 pages); 1 quota unit a page.
 */
export async function youtubeSubscriptions(env: Env, owner: string) {
  const row = { owner_id: owner, provider: 'youtube' as const };
  const channels: { channelId: string; title: string; url: string; imageUrl: string | null }[] = [];
  let page: string | undefined;
  for (let index = 0; index < 10; index++) {
    const url = new URL('https://www.googleapis.com/youtube/v3/subscriptions');
    url.searchParams.set('part', 'snippet');
    url.searchParams.set('mine', 'true');
    url.searchParams.set('maxResults', '50');
    url.searchParams.set('order', 'alphabetical');
    if (page) url.searchParams.set('pageToken', page);
    const result = await ownerJson<{ items?: YouTubeSubscription[]; nextPageToken?: string }>(
      env,
      row,
      url
    );
    for (const item of result.items ?? []) {
      const channelId = item.snippet?.resourceId?.channelId;
      if (!channelId || !/^UC[\w-]{22}$/.test(channelId)) continue;
      const thumbs = item.snippet?.thumbnails ?? {};
      channels.push({
        channelId,
        title: item.snippet?.title ?? channelId,
        url: `https://www.youtube.com/channel/${channelId}`,
        imageUrl: thumbs.medium?.url ?? thumbs.default?.url ?? null,
      });
    }
    page = result.nextPageToken;
    if (!page) break;
  }
  const followed = await followedSourceUrls(env, owner);
  return {
    channels: channels.map((channel) => ({ ...channel, following: followed.has(channel.url) })),
  };
}

followRoutes.get('/youtube/subscriptions', async (c) =>
  c.json(await youtubeSubscriptions(c.env, c.get('principal').userId))
);

/**
 * What the reader follows, one row per active subscription with its source's name and address,
 * newest first, and how many of its arrivals still wait in the inbox. The app's "Your sources".
 */
export async function following(env: Env, owner: string) {
  const rows = await all<{
    subscriptionId: string;
    sourceId: string;
    name: string | null;
    url: string;
    platform: string;
    createdAt: string;
    lastSuccessAt: string | null;
    lastErrorCode: string | null;
    waiting: number;
    podcast: number;
  }>(
    env.DB,
    `SELECT u.id AS subscriptionId,s.id AS sourceId,s.name,s.url,s.platform,u.created_at AS createdAt,
      u.last_success_at AS lastSuccessAt,u.last_error_code AS lastErrorCode,
      (SELECT COUNT(*) FROM save_occurrences o JOIN personal_items p ON p.id=o.item_id
        WHERE o.subscription_id=u.id AND o.owner_id=u.owner_id AND p.status='received' AND p.starter=0 AND p.archived=0) AS waiting,
      EXISTS(SELECT 1 FROM save_occurrences o JOIN personal_items p ON p.id=o.item_id
        WHERE o.subscription_id=u.id AND o.owner_id=u.owner_id AND p.content_type='podcast_episode') AS podcast
    FROM subscriptions u JOIN sources s ON s.id=u.source_id
    WHERE u.owner_id=? AND u.status='active'
    ORDER BY u.created_at DESC LIMIT 500`,
    owner
  );
  // `podcast`: something that arrived from it was an audio episode, which tells a podcast feed
  // from a blog's feed (both are platform `rss`). False until its first arrival.
  return { sources: rows.map((row) => ({ ...row, podcast: Boolean(row.podcast) })) };
}

/** The active subscription that brings what `url` (a post or a site) comes from, or null. */
export async function followFor(env: Env, owner: string, url: string) {
  const { platform } = identify(url);
  const rows = await all<{
    id: string;
    sourceId: string;
    createdAt: string;
    url: string;
    platform: string;
    feedUrl: string | null;
  }>(
    env.DB,
    `SELECT u.id,u.source_id AS sourceId,u.created_at AS createdAt,s.url,s.platform,r.url AS feedUrl
      FROM subscriptions u JOIN sources s ON s.id=u.source_id LEFT JOIN source_routes r ON r.id=u.route_id
      WHERE u.owner_id=? AND u.status='active' ORDER BY u.created_at,u.id`,
    owner
  );
  const found = rows.find((row) => sourceCovers(row, url, platform));
  return found ? { id: found.id, sourceId: found.sourceId, createdAt: found.createdAt } : null;
}

followRoutes.get('/following/site', async (c) => {
  const url = z.string().url().max(8192).parse(c.req.query('url'));
  return c.json({ subscription: await followFor(c.env, c.get('principal').userId, url) });
});

followRoutes.get('/following', async (c) =>
  c.json(await following(c.env, c.get('principal').userId))
);
