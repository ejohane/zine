import { separatePeople } from './authors';
import { all } from './lib';
import { youtubeRequest } from './providers/youtube-api';
import { appearancePool } from './people-appearances';
import {
  fullName,
  joinKey,
  normName,
  notAPerson,
  personNames,
  type CreatorFacts,
  type Person,
} from './people-derive';
import type { Env } from './types';

/**
 * People "Lately" (docs/people.md, "Lately"): where the people in your People tab turned up in
 * the last two weeks, from what Zine already ingests for you. No X, no new fetching.
 *
 * - **The pool** is your own items from the window (your Inbox and saves, with the fields you
 *   may see), plus what anyone's subscriptions brought in from public sources (YouTube and
 *   feeds anyone can read), with only the fields Zine took from the source itself and never
 *   who has it (`buildPublicPool`).
 * - **Matching** is against your People: a person's full name (as People joins names), the
 *   names they were joined from, and their social handles run together.
 * - **What it was:** `made` when it comes from something they make; `appeared` when the title
 *   names them (a guest); `mentioned` when only the item's summary names them.
 * - **Folding:** a guest's clips from the same show fold into the full episode, and a person's
 *   other mentions on one show, or their own things past the newest two, fold into `more`.
 */

export const LATELY_DAYS = 14;
const DAY = 86_400_000;
/** A person's own things shown per show before the rest fold away. */
const MADE_SHOWN = 2;

export interface PoolItem {
  contentId: string;
  url: string;
  platform: string | null;
  type: string | null;
  title: string | null;
  creator: string | null;
  publishedAt: string | null;
  /** When it reached you. */
  seenAt: string;
  durationSeconds: number | null;
  thumbnail: string | null;
  /** The people its summary names, as written. */
  people: string[];
  /** Found by the appearance finder for someone the owner follows (`people-appearances.ts`). */
  found?: boolean;
}

const parse = (value: string | null) => {
  if (value == null) return null;
  try {
    return JSON.parse(value) as unknown;
  } catch {
    return null;
  }
};
const text = (value: unknown) => (typeof value === 'string' && value.trim() ? value.trim() : null);

interface Row {
  content_id: string;
  seen: string;
  canonical_url: string;
  platform: string | null;
  kind: string | null;
  entities: string | null;
  title: string | null;
  creator: string | null;
  published: string | null;
  duration: string | null;
  thumbnail: string | null;
}
const COLUMNS = (field: (name: string) => string) =>
  `${field('entities')} AS entities,${field('title')} AS title,${field('creator')} AS creator,
  ${field('publishedAt')} AS published,${field('durationSeconds')} AS duration,
  ${field('thumbnail')} AS thumbnail`;

function poolItem(row: Row, shared = false): PoolItem | null {
  const entities = parse(row.entities);
  const people = Array.isArray(entities)
    ? separatePeople(
        entities.filter(
          (entity): entity is { name: string; kind: string } =>
            typeof entity?.name === 'string' &&
            typeof entity?.kind === 'string' &&
            entity.kind.trim().toLowerCase() === 'person'
        )
      )
        .map((entity) => entity.name.trim().replace(/\s+/g, ' '))
        .filter(Boolean)
    : [];
  const creatorValue = parse(row.creator);
  const creator =
    creatorValue && typeof creatorValue === 'object' && !Array.isArray(creatorValue)
      ? text((creatorValue as { name?: unknown }).name)
      : text(creatorValue);
  // Nothing to match without people, unless it is someone's own thing (matched by creator).
  if (!people.length && !creator && !shared) return null;
  const duration = parse(row.duration);
  const thumbnail = text(parse(row.thumbnail));
  return {
    contentId: row.content_id,
    url: row.canonical_url,
    platform: row.platform,
    type: row.kind,
    title: text(parse(row.title)),
    creator,
    publishedAt: text(parse(row.published)),
    seenAt: row.seen,
    durationSeconds: typeof duration === 'number' && Number.isFinite(duration) ? duration : null,
    thumbnail: thumbnail?.startsWith('https://') ? thumbnail : null,
    people: [...new Set(people)].slice(0, 20),
  };
}

/**
 * The owner's items from the window (saved, in the Inbox or dismissed, so a dismissal can be
 * honoured), with the people their summaries name. Fields are read as the owner sees them:
 * public ones and their own, their corrections first.
 */
export async function ownPool(env: Env, owner: string, at = Date.now()): Promise<PoolItem[]> {
  const since = new Date(at - (LATELY_DAYS + 1) * DAY).toISOString();
  const field = (name: string) =>
    `(SELECT d.value_json FROM contributions d WHERE d.content_id=p.content_id AND d.field='${name}' AND (d.owner_id IS NULL OR d.owner_id=p.owner_id) ORDER BY CASE WHEN d.category='correction' THEN 1 ELSE 0 END DESC,d.priority DESC,d.created_at,d.id LIMIT 1)`;
  const rows = await all<Row>(
    env.DB,
    `SELECT p.content_id,COALESCE(p.ingested_at,p.saved_at,p.created_at) AS seen,c.canonical_url,c.platform,c.kind,
      ${COLUMNS(field)}
    FROM personal_items p JOIN content_items c ON c.id=p.content_id
    WHERE p.owner_id=? AND p.status IN ('saved','received','dismissed')
      AND COALESCE(p.ingested_at,p.saved_at,p.created_at)>=?`,
    owner,
    since
  );
  return rows.map((row) => poolItem(row)).filter((item): item is PoolItem => !!item);
}

/**
 * Whether a subscription route is a public source, known from what it is rather than how its
 * address looks (an address can hide a key in any shape): a YouTube channel's feed or uploads,
 * or a Spotify show. Podcast and newsletter feeds stay out, since a paid or personal feed can look
 * like any other. A playlist that is not a channel's uploads (`UU…`) may be private, so it stays
 * out too.
 */
export function publicRoute(raw: string, kind: string) {
  let url: URL;
  try {
    url = new URL(raw);
  } catch {
    return false;
  }
  if (url.protocol !== 'https:' || url.username || url.password || url.hash) return false;
  const host = url.hostname.replace(/^www\./, '');
  const params = [...url.searchParams.keys()];
  if (kind === 'youtube_feed')
    return (
      host === 'youtube.com' &&
      url.pathname === '/feeds/videos.xml' &&
      params.length === 1 &&
      /^UC[\w-]{10,}$/.test(url.searchParams.get('channel_id') ?? '')
    );
  if (kind === 'youtube_playlist')
    return (
      host === 'youtube.com' &&
      url.pathname === '/playlist' &&
      params.length === 1 &&
      /^UU[\w-]{10,}$/.test(url.searchParams.get('list') ?? '')
    );
  if (kind === 'spotify_show')
    return (
      host === 'open.spotify.com' && !url.search && /^\/show\/[A-Za-z0-9]+$/.test(url.pathname)
    );
  return false;
}

/** How long the shared public pool is reused before it is worked out again. */
export const PUBLIC_POOL_FRESH_MS = 60 * 60_000;
const PUBLIC_POOL_KEY = 'people-lately/public-v2.json';
const PUBLIC_PLATFORMS = ['youtube', 'spotify'];

/** A YouTube watch link's video id. */
export function youtubeVideoId(raw: string) {
  try {
    const url = new URL(raw);
    const id = url.searchParams.get('v');
    return url.hostname.replace(/^(www|m)\./, '') === 'youtube.com' && id && /^[\w-]{11}$/.test(id)
      ? id
      : null;
  } catch {
    return null;
  }
}

/**
 * Which of these videos YouTube calls public, asked with the app's own key and nobody's
 * sign-in (1 quota unit per 50). Without a key, or when YouTube can't answer, none are.
 */
export async function publicVideos(env: Env, ids: string[]): Promise<Set<string>> {
  const visible = new Set<string>();
  if (!env.YOUTUBE_API_KEY) return visible;
  const unique = [...new Set(ids)];
  for (let start = 0; start < unique.length; start += 50) {
    try {
      const page = await youtubeRequest(env, undefined, 'videos', {
        part: 'status',
        id: unique.slice(start, start + 50).join(','),
        maxResults: '50',
      });
      for (const video of page.items) {
        const status = video.status as { privacyStatus?: unknown } | undefined;
        if (typeof video.id === 'string' && status?.privacyStatus === 'public')
          visible.add(video.id);
      }
    } catch {
      // Not known to be public: left out.
    }
  }
  return visible;
}

/** A subscription route whose items may join the public pool: a public feed on a public platform. */
const publicPoolRoute = (route: { platform: string | null; url: string; kind: string }) =>
  !!route.platform &&
  PUBLIC_PLATFORMS.includes(route.platform) &&
  publicRoute(route.url, route.kind);

/**
 * SQL for one provider field of a public item, as the public pool reads it: only what the source
 * published (`zine:provider`, category `source`), recorded for no account or for an account whose
 * public subscription brought the item in. `content` is the content id's SQL, `owners` a JSON
 * array of those accounts (`publicPoolOwners`).
 */
export const providerField = (name: string, content: string, owners: string) =>
  `(SELECT d.value_json FROM contributions d WHERE d.content_id=${content} AND d.field='${name}' AND d.contributor='zine:provider' AND d.category='source' AND (d.owner_id IS NULL OR d.owner_id IN (SELECT value FROM json_each(${owners}))) ORDER BY CASE WHEN d.owner_id IS NULL THEN 0 ELSE 1 END,d.priority DESC,d.created_at,d.id LIMIT 1)`;

/**
 * The accounts whose public subscriptions brought each of these items in (as `buildPublicPool`
 * counts them, at any time): whose provider fields the public pool may read.
 */
export async function publicPoolOwners(env: Env, contentIds: string[]) {
  const owners = new Map<string, Set<string>>();
  for (let start = 0; start < contentIds.length; start += 200) {
    const routes = await all<{
      content_id: string;
      owner_id: string;
      url: string;
      kind: string;
      platform: string | null;
    }>(
      env.DB,
      `SELECT p.content_id,p.owner_id,r.url,r.kind,c.platform
      FROM personal_items p
      JOIN content_items c ON c.id=p.content_id
      JOIN save_occurrences o ON o.item_id=p.id AND o.route='subscription'
      JOIN subscriptions s ON s.id=o.subscription_id AND s.owner_id=p.owner_id
      JOIN source_routes r ON r.id=s.route_id
      WHERE p.status!='deleted' AND p.content_id IN (SELECT value FROM json_each(?))`,
      JSON.stringify(contentIds.slice(start, start + 200))
    );
    for (const route of routes) {
      if (!publicPoolRoute(route)) continue;
      owners.set(route.content_id, (owners.get(route.content_id) ?? new Set()).add(route.owner_id));
    }
  }
  return owners;
}

/**
 * What any account's subscriptions brought in from public sources in the window
 * (`publicRoute`), and never who has it. Only what the source itself published is read: Zine's
 * provider fields (`zine:provider`, category `source`) recorded for an account whose public
 * subscription brought the item in, or for no account. Summaries and their people
 * (`zine:understanding`) stay out, since they can be drawn from a person's private copy, so a
 * public item is matched by its title and creator only. Items people saved by hand, and anything
 * from a feed that is not known to be public, stay out.
 */
export async function buildPublicPool(
  env: Env,
  at = Date.now(),
  /** An older stretch instead of the window (`people-edges.ts` backfill): from ≤ seen < to. */
  window?: { from: string; to: string }
): Promise<PoolItem[]> {
  const since = window?.from ?? new Date(at - (LATELY_DAYS + 1) * DAY).toISOString();
  const routes = await all<{
    content_id: string;
    owner_id: string;
    seen: string;
    url: string;
    kind: string;
    platform: string | null;
    canonical_url: string;
  }>(
    env.DB,
    `SELECT p.content_id,p.owner_id,COALESCE(p.ingested_at,p.created_at) AS seen,r.url,r.kind,c.platform,c.canonical_url
    FROM personal_items p
    JOIN content_items c ON c.id=p.content_id
    JOIN save_occurrences o ON o.item_id=p.id AND o.route='subscription'
    JOIN subscriptions s ON s.id=o.subscription_id AND s.owner_id=p.owner_id
    JOIN source_routes r ON r.id=s.route_id
    WHERE p.status!='deleted' AND COALESCE(p.ingested_at,p.created_at)>=? AND COALESCE(p.ingested_at,p.created_at)<?`,
    since,
    window?.to ?? '9999'
  );
  const found = new Map<
    string,
    { seen: string; owners: Set<string>; signedOut: boolean; url: string }
  >();
  for (const route of routes) {
    if (!publicPoolRoute(route)) continue;
    const entry = found.get(route.content_id) ?? {
      seen: route.seen,
      owners: new Set<string>(),
      signedOut: false,
      url: route.canonical_url,
    };
    if (route.seen < entry.seen) entry.seen = route.seen;
    entry.owners.add(route.owner_id);
    // The channel feed and Spotify are always read signed out. An uploads playlist may have
    // been read with someone's Google sign-in, which lists their own private videos too.
    if (route.kind !== 'youtube_playlist') entry.signedOut = true;
    found.set(route.content_id, entry);
  }
  // So a video only a playlist brought in shows once YouTube says, signed out, it is public.
  const unchecked = [...found].filter(([, entry]) => !entry.signedOut);
  const visible = await publicVideos(
    env,
    unchecked.map(([, entry]) => youtubeVideoId(entry.url)).filter((id): id is string => !!id)
  );
  for (const [contentId, entry] of unchecked) {
    const video = youtubeVideoId(entry.url);
    if (!video || !visible.has(video)) found.delete(contentId);
  }
  // Never a summary's people: see above.
  const field = (name: string) =>
    name === 'entities' ? 'NULL' : providerField(name, 'q.cid', 'q.owners');
  const wanted = [...found].map(([cid, entry]) => ({ c: cid, o: [...entry.owners] }));
  const items: PoolItem[] = [];
  for (let start = 0; start < wanted.length; start += 200) {
    const rows = await all<Omit<Row, 'seen'>>(
      env.DB,
      `WITH q AS (SELECT json_extract(value,'$.c') AS cid,json_extract(value,'$.o') AS owners FROM json_each(?))
      SELECT c.id AS content_id,c.canonical_url,c.platform,c.kind,${COLUMNS(field)}
      FROM q JOIN content_items c ON c.id=q.cid`,
      JSON.stringify(wanted.slice(start, start + 200))
    );
    for (const row of rows) {
      const item = poolItem({ ...row, seen: found.get(row.content_id)!.seen }, true);
      // A public item needs its own title to be shown.
      if (item?.title) items.push(item);
    }
  }
  return items;
}

/** The shared public pool, worked out again when it is over an hour old. */
export async function publicPool(env: Env, at = Date.now()): Promise<PoolItem[]> {
  const object = await env.ARTIFACTS.get(PUBLIC_POOL_KEY);
  if (object) {
    const pool = await object.json<{ builtAt: string; items: PoolItem[] }>().catch(() => null);
    if (pool && at - Date.parse(pool.builtAt) < PUBLIC_POOL_FRESH_MS && Array.isArray(pool.items))
      return pool.items;
  }
  const items = await buildPublicPool(env, at);
  await env.ARTIFACTS.put(
    PUBLIC_POOL_KEY,
    JSON.stringify({ builtAt: new Date(at).toISOString(), items }),
    { httpMetadata: { contentType: 'application/json' } }
  );
  return items;
}

/**
 * The owner's pool: their own items, then public items they don't have. Their own copy wins.
 */
export async function lately(env: Env, owner: string, at = Date.now()): Promise<PoolItem[]> {
  const [own, everyone, found] = await Promise.all([
    ownPool(env, owner, at),
    publicPool(env, at),
    appearancePool(env, owner, at),
  ]);
  // What the finder found for people they follow (docs/people.md, "Follow a person"), marked
  // `found` where no public subscription brought it in.
  const known = new Set(everyone.map((item) => item.contentId));
  const finder = new Set(found.map((item) => item.contentId));
  const shared = [...everyone, ...found.filter((item) => !known.has(item.contentId))];
  for (const item of own)
    if (finder.has(item.contentId) && !known.has(item.contentId)) item.found = true;
  // Anything the owner has a copy of in any state (deleted, or from before the window) is
  // theirs to show or not: a public copy never brings it back.
  const theirs = new Set(own.map((item) => item.contentId));
  const ids = shared.map((item) => item.contentId).filter((id) => !theirs.has(id));
  for (let start = 0; start < ids.length; start += 400) {
    const rows = await all<{ content_id: string }>(
      env.DB,
      'SELECT p.content_id FROM json_each(?) j JOIN personal_items p ON p.content_id=j.value AND p.owner_id=?',
      JSON.stringify(ids.slice(start, start + 400)),
      owner
    );
    for (const row of rows) theirs.add(row.content_id);
  }
  return [...own, ...shared.filter((item) => !theirs.has(item.contentId))];
}

/** `posted`: their own post or writing (`people-posts.ts`), added by the route, not by `latelyEntries`. */
export type LatelyKind = 'appeared' | 'made' | 'mentioned' | 'posted';
export interface LatelyEntry {
  contentId: string;
  /** The person's naming part key (`Person.key`). */
  person: string;
  kind: LatelyKind;
  at: string;
  item: PoolItem;
  /** Clips, other mentions on the same show, or more of their own, folded into this one. */
  more: number;
}

/** Where `at` sits: its publication date when that is plausible, else when Zine first got it. */
function when(item: PoolItem, at: number) {
  const published = item.publishedAt ? Date.parse(item.publishedAt) : NaN;
  if (Number.isFinite(published) && published <= at + DAY && published >= at - 60 * DAY)
    return new Date(published).toISOString();
  return item.seenAt;
}

/** Lowercase words without accents, one space apart. */
const spaced = (value: string) =>
  value
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();
const squash = (value: string) => value.toLowerCase().replace(/[^a-z0-9]/g, '');

/**
 * The owner's Lately, newest first. Pure. `skip` holds content the owner dismissed.
 */
export function latelyEntries(
  pool: PoolItem[],
  people: Person[],
  options: { at?: number; skip?: Set<string>; days?: number } = {}
): LatelyEntry[] {
  const at = options.at ?? Date.now();
  const since = at - (options.days ?? LATELY_DAYS) * DAY;
  // Names → people: their shown name and the names they were joined from, full names only.
  const byName = new Map<string, Person>();
  const byHandle = new Map<string, Person>();
  const fullNames = new Map<string, Person>();
  const makers = new Map<string, Person[]>();
  for (const person of people) {
    for (const name of personNames(person)) {
      if (!fullName(name) || notAPerson(name)) continue;
      const key = joinKey(name);
      if (key && !byName.has(key)) byName.set(key, person);
      const words = spaced(name);
      if (words.length >= 6 && !fullNames.has(words)) fullNames.set(words, person);
    }
    for (const link of person.links) {
      const handle = squash(link.handle);
      if (handle.length >= 5 && !byHandle.has(handle)) byHandle.set(handle, person);
    }
    for (const make of person.makes)
      makers.set(make.creator, [...(makers.get(make.creator) ?? []), person]);
  }

  const found: LatelyEntry[] = [];
  for (const item of pool) {
    if (options.skip?.has(item.contentId)) continue;
    const time = when(item, at);
    if (Date.parse(time) < since) continue;
    const own = item.creator ? (makers.get(item.creator) ?? []) : [];
    const named = new Map<string, { person: Person; name: string }>();
    for (const name of item.people) {
      if (notAPerson(name)) continue;
      const person =
        (fullName(name) ? byName.get(joinKey(name)) : undefined) ?? byHandle.get(squash(name));
      if (person && !named.has(person.key)) named.set(person.key, { person, name });
    }
    // A public item has no summary's people (`buildPublicPool`): look for whole full names in
    // its title instead.
    if (!item.people.length && item.title) {
      const words = ` ${spaced(item.title)} `;
      for (const [name, person] of fullNames)
        if (!named.has(person.key) && words.includes(` ${name} `))
          named.set(person.key, { person, name: person.name });
    }
    const title = normName(item.title ?? '');
    const seen = new Set<string>();
    for (const person of own) {
      if (seen.has(person.key)) continue;
      seen.add(person.key);
      found.push({
        contentId: item.contentId,
        person: person.key,
        kind: 'made',
        at: time,
        item,
        more: 0,
      });
    }
    for (const { person, name } of named.values()) {
      if (seen.has(person.key)) continue;
      seen.add(person.key);
      const inTitle =
        !!title &&
        [person.name, name].some((value) => {
          const key = normName(value);
          return key.length >= 6 && title.includes(key);
        });
      found.push({
        contentId: item.contentId,
        person: person.key,
        kind: inTitle ? 'appeared' : 'mentioned',
        at: time,
        item,
        more: 0,
      });
    }
  }

  // Fold per person and show. A guest spot takes the show's other entries for them (its clips)
  // under the longest one; otherwise mentions fold under the newest, and their own things past
  // the newest two fold under the last one shown.
  const groups = new Map<string, LatelyEntry[]>();
  for (const entry of found) {
    const key = `${entry.person}\u0000${entry.kind === 'made' ? 'm' : 'o'}\u0000${entry.item.creator ?? entry.contentId}`;
    groups.set(key, [...(groups.get(key) ?? []), entry]);
  }
  const shown: LatelyEntry[] = [];
  const newest = (a: LatelyEntry, b: LatelyEntry) =>
    b.at.localeCompare(a.at) || a.contentId.localeCompare(b.contentId);
  for (const group of groups.values()) {
    group.sort(newest);
    if (group[0].kind === 'made') {
      const kept = group.slice(0, MADE_SHOWN);
      kept[kept.length - 1].more = group.length - kept.length;
      shown.push(...kept);
      continue;
    }
    const guest = group.filter((entry) => entry.kind === 'appeared');
    const lead = guest.length
      ? [...guest].sort(
          (a, b) => (b.item.durationSeconds ?? 0) - (a.item.durationSeconds ?? 0) || newest(a, b)
        )[0]
      : group[0];
    shown.push({ ...lead, at: group[0].at, more: group.length - 1 });
  }
  return shown.sort(newest);
}

/** One thing and everyone on it: a Lately card (`latelyCards`). */
export interface LatelyCard {
  /** Who leads the card: a guest before a mention before its maker, followed people first. */
  lead: LatelyEntry;
  /** Everyone else on the same thing, in the same order. */
  others: LatelyEntry[];
}

const KIND_ORDER: Record<LatelyKind, number> = { appeared: 0, mentioned: 1, made: 2, posted: 3 };

/**
 * Entries folded into one card per thing, newest first (Erik, 19 Dec 2026: the same video once,
 * with everyone on it). Without `made`, people's own things stay out (they are what the Inbox
 * already shows), unless someone else turned up on them.
 */
export function latelyCards(
  entries: LatelyEntry[],
  people: Map<string, Person>,
  options: { made?: boolean } = {}
): LatelyCard[] {
  const byItem = new Map<string, LatelyEntry[]>();
  for (const entry of entries) {
    if (options.made === false && entry.kind === 'made') continue;
    byItem.set(entry.contentId, [...(byItem.get(entry.contentId) ?? []), entry]);
  }
  const cards: LatelyCard[] = [];
  for (const group of byItem.values()) {
    group.sort(
      (a, b) =>
        KIND_ORDER[a.kind] - KIND_ORDER[b.kind] ||
        Number(!!people.get(b.person)?.following) - Number(!!people.get(a.person)?.following) ||
        b.more - a.more ||
        (people.get(a.person)?.name ?? '').localeCompare(people.get(b.person)?.name ?? '')
    );
    const at = group.reduce((max, entry) => (entry.at > max ? entry.at : max), group[0].at);
    cards.push({ lead: { ...group[0], at }, others: group.slice(1) });
  }
  return cards.sort(
    (a, b) => b.lead.at.localeCompare(a.lead.at) || a.lead.contentId.localeCompare(b.lead.contentId)
  );
}

/** A Home pick: one entry, or someone several shows talked about. */
export interface LatelyPick {
  entry: LatelyEntry;
  /** `talked`: the shows that brought them up, newest first (`entry` is the newest). */
  kind: 'appeared' | 'made' | 'talked';
  shows: string[];
}

/** Saves from or naming someone before they are known enough for Home without a follow. */
export const HOME_SAVES = 3;

/**
 * Whether someone may have a Home pick (Erik, 19 Dec 2026: strangers without a face got big
 * cards): a real picture, and someone you follow or have saved several times. The full Lately
 * timeline stays broad.
 */
export function homeWorthy(person: Person) {
  return (
    !!person.image &&
    (person.following || person.total >= HOME_SAVES || person.mentioned >= HOME_SAVES)
  );
}

/**
 * At most `limit` Home picks from the last week, one per person: guest spots first (more so on
 * shows the owner does not follow and things not yet saved), then people three or more shows
 * talked about, then their own new things. People they follow go ahead on a tie.
 */
export function latelyPicks(
  entries: LatelyEntry[],
  people: Map<string, Person>,
  creators: Map<string, CreatorFacts>,
  saved: Set<string>,
  options: { at?: number; limit?: number } = {}
): LatelyPick[] {
  const since = (options.at ?? Date.now()) - 7 * DAY;
  const week = entries.filter((entry) => Date.parse(entry.at) >= since);
  const candidates: { pick: LatelyPick; score: number }[] = [];
  const talked = new Map<string, LatelyEntry[]>();
  for (const entry of week) {
    const person = people.get(entry.person);
    if (!person || !homeWorthy(person)) continue;
    const bonus = person.following ? 0.5 : 0;
    if (entry.kind === 'mentioned') {
      talked.set(entry.person, [...(talked.get(entry.person) ?? []), entry]);
      continue;
    }
    if (saved.has(entry.contentId)) continue;
    const followed = entry.item.creator ? creators.get(entry.item.creator)?.following : false;
    const score = entry.kind === 'appeared' ? (followed ? 3 : 4) : 1;
    candidates.push({
      pick: { entry, kind: entry.kind === 'appeared' ? 'appeared' : 'made', shows: [] },
      score: score + bonus,
    });
  }
  for (const [key, list] of talked) {
    const shows = [
      ...new Set(list.map((entry) => entry.item.creator).filter((s): s is string => !!s)),
    ];
    if (shows.length < 3) continue;
    candidates.push({
      pick: { entry: list[0], kind: 'talked', shows },
      score: 2 + Math.min(shows.length, 6) / 10 + (people.get(key)?.following ? 0.5 : 0),
    });
  }
  candidates.sort((a, b) => b.score - a.score || b.pick.entry.at.localeCompare(a.pick.entry.at));
  const picks: LatelyPick[] = [];
  const used = new Set<string>();
  for (const { pick } of candidates) {
    if (used.has(pick.entry.person)) continue;
    used.add(pick.entry.person);
    picks.push(pick);
    if (picks.length >= (options.limit ?? 3)) break;
  }
  return picks;
}
