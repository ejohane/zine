import { all } from './lib';
import {
  fullName,
  joinKey,
  normName,
  notAPerson,
  type CreatorFacts,
  type Person,
} from './people-derive';
import type { Env } from './types';

/**
 * People "Lately" (docs/people.md, "Lately"): where the people in your People tab turned up in
 * the last two weeks, from what Zine already ingests. No X, no new fetching.
 *
 * - **The pool** is every item any account received or saved in the window: the shows, channels
 *   and newsletters someone subscribes to, plus what people saved. Only public content metadata
 *   goes into it (title, creator, link, picture, length, the people it names), never who has it.
 *   It is worked out at most once an hour and kept in R2 for everyone.
 * - **Matching** is per owner, against their own People: a person's full name (as People joins
 *   names), the names they were joined from, and their social handles run together.
 * - **What it was:** `made` when it comes from something they make; `appeared` when the title
 *   names them (a guest); `mentioned` when only the item's summary names them.
 * - **Folding:** a guest's clips from the same show fold into the full episode, and a person's
 *   other mentions on one show, or their own things past the newest two, fold into `more`.
 */

export const LATELY_DAYS = 14;
const DAY = 86_400_000;
/** How long the shared pool is reused before it is worked out again. */
export const POOL_FRESH_MS = 60 * 60_000;
const POOL_KEY = 'people-lately/pool-v1.json';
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
  /** When any account first got it. */
  seenAt: string;
  durationSeconds: number | null;
  thumbnail: string | null;
  /** The people its summary names, as written. */
  people: string[];
}
interface Pool {
  builtAt: string;
  items: PoolItem[];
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

/**
 * Every item any account got in the window, with the people its summary names. Public fields
 * only: owner corrections and private context are never read.
 */
export async function buildPool(env: Env, at = Date.now()): Promise<PoolItem[]> {
  const since = new Date(at - (LATELY_DAYS + 1) * DAY).toISOString();
  const field = (name: string) =>
    `(SELECT d.value_json FROM contributions d WHERE d.content_id=r.content_id AND d.field='${name}' AND d.category!='correction' ORDER BY CASE WHEN d.owner_id IS NULL THEN 0 ELSE 1 END,d.priority DESC,d.created_at,d.id LIMIT 1)`;
  const rows = await all<{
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
  }>(
    env.DB,
    `WITH recent AS (
      SELECT content_id,MIN(COALESCE(ingested_at,created_at)) AS seen FROM personal_items
      WHERE status!='deleted' AND COALESCE(ingested_at,created_at)>=? GROUP BY content_id
    )
    SELECT r.content_id,r.seen,c.canonical_url,c.platform,c.kind,
      ${field('entities')} AS entities,${field('title')} AS title,${field('creator')} AS creator,
      ${field('publishedAt')} AS published,${field('durationSeconds')} AS duration,
      ${field('thumbnail')} AS thumbnail
    FROM recent r JOIN content_items c ON c.id=r.content_id`,
    since
  );
  const items: PoolItem[] = [];
  for (const row of rows) {
    const entities = parse(row.entities);
    const people = Array.isArray(entities)
      ? entities
          .filter(
            (entity): entity is { name: string; kind: string } =>
              typeof entity?.name === 'string' &&
              typeof entity?.kind === 'string' &&
              entity.kind.trim().toLowerCase() === 'person'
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
    if (!people.length && !creator) continue;
    const duration = parse(row.duration);
    const thumbnail = text(parse(row.thumbnail));
    items.push({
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
    });
  }
  return items;
}

/** The shared pool, worked out again when it is over an hour old. */
export async function lately(env: Env, at = Date.now()): Promise<PoolItem[]> {
  const object = await env.ARTIFACTS.get(POOL_KEY);
  if (object) {
    const pool = await object.json<Pool>().catch(() => null);
    if (pool && at - Date.parse(pool.builtAt) < POOL_FRESH_MS && Array.isArray(pool.items))
      return pool.items;
  }
  const items = await buildPool(env, at);
  await env.ARTIFACTS.put(
    POOL_KEY,
    JSON.stringify({ builtAt: new Date(at).toISOString(), items } satisfies Pool),
    { httpMetadata: { contentType: 'application/json' } }
  );
  return items;
}

export type LatelyKind = 'appeared' | 'made' | 'mentioned';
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
  const makers = new Map<string, Person[]>();
  for (const person of people) {
    const names = [
      person.name,
      ...person.parts.filter((part) => /^[hm]:/.test(part)).map((part) => part.slice(2)),
    ];
    for (const name of names) {
      if (!fullName(name) || notAPerson(name)) continue;
      const key = joinKey(name);
      if (key && !byName.has(key)) byName.set(key, person);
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

/** A Home pick: one entry, or someone several shows talked about. */
export interface LatelyPick {
  entry: LatelyEntry;
  /** `talked`: the shows that brought them up, newest first (`entry` is the newest). */
  kind: 'appeared' | 'made' | 'talked';
  shows: string[];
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
    if (!person) continue;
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
