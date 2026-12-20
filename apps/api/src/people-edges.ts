import { all, now, stmt } from './lib';
import {
  fullName,
  identityKeys,
  joinKey,
  normName,
  notAPerson,
  personNames,
  type CreatorFacts,
  type Person,
  type PersonEdits,
  type SourceResolution,
} from './people-derive';
import { buildPublicPool, LATELY_DAYS, publicPool, type PoolItem } from './people-lately';
import { profileKey, profileSocials } from './people-profiles';
import { Resolution, resolutions, sourceKey } from './people-sources';
import type { Env } from './types';

/**
 * Who they talk to (docs/people.md, "Who they talk to"): who a person keeps having conversations
 * with, the hosts who keep having them on, and people to follow explained through people the
 * owner already follows.
 *
 * - **Edges** come from what Zine already knows, never from summaries (too noisy) and never from
 *   a bare first name: a title that names a guest on a show whose hosts are resolved (`hosted`,
 *   guest → host), the co-hosts a resolved show names (`cohost`), and two or more people one title
 *   names (`together`). One row per conversation, so it counts once however often it is seen.
 * - **Shared** edges (`people_edges`) come only from public sources: the Lately public pool and
 *   resolved `people_sources`. Never whose library anything came from. Recorded hourly from the
 *   pool, and from older public items in bounded steps until the history is covered.
 * - **The owner's own items** (saves and Inbox) add edges worked out on the fly for their view
 *   only, never stored.
 */

export type EdgeKind = 'hosted' | 'cohost' | 'together';
export interface Edge {
  /** For `hosted`, the guest; otherwise the lesser key. */
  a: string;
  /** For `hosted`, the host. */
  b: string;
  aName: string;
  bName: string;
  kind: EdgeKind;
  /** The conversation: a content id, or `src:<source key>` for co-hosts. */
  ref: string;
  show: string | null;
  at: string;
}

const DAY = 86_400_000;
/** Shorter than this, a video is a clip of a conversation, which the full episode carries. */
export const CLIP_SECONDS = 20 * 60;
/** A co-host relation outweighs a single guest spot: they talk every episode. */
const COHOST_WEIGHT = 3;
const LIVE_EVERY_MS = 60 * 60_000;
/** How much older history one backfill step reads. */
const BACKFILL_STEP_MS = 14 * DAY;
const LIVE_STATE = 'people_edges_live';
const BACKFILL_STATE = 'people_edges_backfill';
/** When the current (or last) backfill pass began: sources resolved before it are covered. */
const PASS_STATE = 'people_edges_backfill_pass';
/** A finished history is read again for newly resolved sources at most this often. */
const REPASS_EVERY_MS = DAY;
/** At most this many of the owner's newest items add edges on the fly. */
const OWN_ITEMS = 400;
const EDGE_ROWS = 20_000;

/** Lowercase words without accents, one space apart (as Lately matches titles). */
const spaced = (value: string) =>
  value
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, ' ')
    .trim();

/** Full names by their words, to find them in titles. */
export interface NameIndex {
  byWords: Map<string, string>;
  longest: number;
}

/** Full names only (two words or more), never a generic word or a bare first name. */
export function nameIndex(names: Iterable<string>): NameIndex {
  const byWords = new Map<string, string>();
  let longest = 2;
  for (const raw of names) {
    const name = raw.trim().replace(/\s+/g, ' ');
    if (!name || !fullName(name) || notAPerson(name)) continue;
    const words = spaced(name);
    if (words.length < 6 || byWords.has(words)) continue;
    byWords.set(words, name);
    longest = Math.max(longest, words.split(' ').length);
  }
  return { byWords, longest: Math.min(longest, 6) };
}

/** The full names a title names, longest match first, one per person. */
export function namesInTitle(title: string | null, index: NameIndex): string[] {
  if (!title || !index.byWords.size) return [];
  const words = spaced(title).split(' ').filter(Boolean);
  const found = new Map<string, string>();
  for (let i = 0; i < words.length; ) {
    let matched = 0;
    for (let n = Math.min(index.longest, words.length - i); n >= 2; n--) {
      const name = index.byWords.get(words.slice(i, i + n).join(' '));
      if (!name) continue;
      const key = joinKey(name);
      if (key && !found.has(key)) found.set(key, name);
      matched = n;
      break;
    }
    i += matched || 1;
  }
  return [...found.values()];
}

/** The people who host a resolved source: a show's hosts, or a person's own channel. */
export function resolutionHosts(resolution: SourceResolution | Resolution | null | undefined) {
  if (!resolution || (resolution.kind !== 'show' && resolution.kind !== 'person')) return [];
  return resolution.people
    .filter((person) => person.role !== 'author' && fullName(person.name))
    .map((person) => person.name);
}

const ordered = (one: { key: string; name: string }, other: { key: string; name: string }) =>
  one.key < other.key ? [one, other] : [other, one];

/** When a conversation happened: when it was published, else when Zine first saw it. */
const whenOf = (item: Pick<PoolItem, 'publishedAt' | 'seenAt'>) => {
  const published = item.publishedAt ? Date.parse(item.publishedAt) : NaN;
  return Number.isFinite(published) ? new Date(published).toISOString() : item.seenAt;
};

/**
 * The edges one item makes: guests its title names to the show's hosts (`hosted`), and guests
 * named together (`together`). A clip adds nothing (the full episode does). Pure.
 */
export function itemEdges(
  item: Pick<
    PoolItem,
    'contentId' | 'title' | 'creator' | 'publishedAt' | 'seenAt' | 'durationSeconds'
  >,
  index: NameIndex,
  hosts: string[]
): Edge[] {
  if (item.durationSeconds != null && item.durationSeconds < CLIP_SECONDS) return [];
  const named = namesInTitle(item.title, index);
  if (!named.length) return [];
  const hostKeys = new Map<string, string>();
  for (const host of hosts) if (fullName(host)) hostKeys.set(joinKey(host), host);
  const guests = named
    .map((name) => ({ key: joinKey(name), name }))
    .filter((guest) => guest.key && !hostKeys.has(guest.key));
  const at = whenOf(item);
  const base = { ref: item.contentId, show: item.creator, at };
  const edges: Edge[] = [];
  for (const guest of guests)
    for (const [key, name] of hostKeys)
      edges.push({ a: guest.key, b: key, aName: guest.name, bName: name, kind: 'hosted', ...base });
  for (let i = 0; i < guests.length; i++)
    for (let j = i + 1; j < guests.length; j++) {
      const [one, other] = ordered(guests[i], guests[j]);
      edges.push({
        a: one.key,
        b: other.key,
        aName: one.name,
        bName: other.name,
        kind: 'together',
        ...base,
      });
    }
  return edges;
}

/** The co-hosts of one show: every pair of its hosts. Pure. */
export function cohostEdges(source: string, show: string, hosts: string[], at: string): Edge[] {
  const people = [
    ...new Map(
      hosts.filter((name) => fullName(name)).map((name) => [joinKey(name), name] as const)
    ),
  ].map(([key, name]) => ({ key, name }));
  const edges: Edge[] = [];
  for (let i = 0; i < people.length; i++)
    for (let j = i + 1; j < people.length; j++) {
      const [one, other] = ordered(people[i], people[j]);
      edges.push({
        a: one.key,
        b: other.key,
        aName: one.name,
        bName: other.name,
        kind: 'cohost',
        ref: `src:${source}`,
        show,
        at,
      });
    }
  return edges;
}

// MARK: Recording (shared, public only)

interface ResolvedSource {
  key: string;
  name: string;
  platform: string | null;
  hosts: string[];
  resolvedAt: string;
  createdAt: string;
}

/** Every resolved source's hosts: the public universe of names edges are found by. */
async function resolvedSources(env: Env): Promise<ResolvedSource[]> {
  const rows = await all<{
    key: string;
    name: string;
    platform: string | null;
    resolution_json: string;
    resolved_at: string;
    created_at: string;
  }>(
    env.DB,
    `SELECT key,name,platform,resolution_json,resolved_at,created_at FROM people_sources
      WHERE resolution_json IS NOT NULL`
  );
  return rows.flatMap((row) => {
    let parsed: ReturnType<typeof Resolution.safeParse>;
    try {
      parsed = Resolution.safeParse(JSON.parse(row.resolution_json));
    } catch {
      return [];
    }
    if (!parsed.success) return [];
    return [
      {
        key: row.key,
        name: row.name,
        platform: row.platform,
        hosts: resolutionHosts(parsed.data),
        resolvedAt: row.resolved_at,
        createdAt: row.created_at,
      },
    ];
  });
}

/** Writes edges, a conversation once: rows already there are left as they are. */
export async function storeEdges(env: Env, edges: Edge[]) {
  const at = now();
  for (let start = 0; start < edges.length; start += 50)
    await env.DB.batch(
      edges
        .slice(start, start + 50)
        .map((edge) =>
          stmt(
            env.DB,
            'INSERT OR IGNORE INTO people_edges(a,b,kind,ref,a_name,b_name,show,at,created_at) VALUES(?,?,?,?,?,?,?,?,?)',
            edge.a,
            edge.b,
            edge.kind,
            edge.ref,
            edge.aName,
            edge.bName,
            edge.show,
            edge.at,
            at
          )
        )
    );
}

/** The edges public items make, with hosts from resolved sources. */
export function poolEdges(pool: PoolItem[], sources: ResolvedSource[]): Edge[] {
  const index = nameIndex(sources.flatMap((source) => source.hosts));
  const hosts = new Map(sources.map((source) => [source.key, source.hosts]));
  return pool.flatMap((item) =>
    itemEdges(
      item,
      index,
      item.creator ? (hosts.get(sourceKey(item.platform, item.creator)) ?? []) : []
    )
  );
}

async function state(env: Env, name: string) {
  return (
    (await stmt(env.DB, 'SELECT value FROM service_state WHERE name=?', name).first<{
      value: string;
    }>()) ?? null
  )?.value;
}
async function setState(env: Env, name: string, value: string) {
  await stmt(
    env.DB,
    'INSERT INTO service_state(name,value) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET value=excluded.value',
    name,
    value
  ).run();
}

/**
 * From the cron: at most hourly, the edges the public pool and newly resolved shows make; then one
 * step of the backfill, which reads public items older than the pool's window, two weeks at a
 * time, newest first, until none are left.
 *
 * A guest spot only makes an edge once its show's hosts are resolved, so the history is read
 * again, from the top, when sources were resolved after the last pass began: one pass at a time,
 * and at most daily (`REPASS_EVERY_MS`). Edges already there stay as they are.
 */
export async function recordPeopleEdges(env: Env, at = Date.now()) {
  const last = await state(env, LIVE_STATE);
  const live = !last || at - Date.parse(last) >= LIVE_EVERY_MS;
  let cursor = await state(env, BACKFILL_STATE);
  const pass = await state(env, PASS_STATE);
  if (cursor === 'done' && (!pass || at - Date.parse(pass) >= REPASS_EVERY_MS)) {
    const newest = await stmt(
      env.DB,
      'SELECT MAX(resolved_at) AS at FROM people_sources WHERE resolution_json IS NOT NULL'
    ).first<{ at: string | null }>();
    if (newest?.at && (!pass || newest.at >= pass)) cursor = undefined;
  }
  if (!live && cursor === 'done') return { live: 0, backfill: 0 };
  // A pass begins: what is resolved by now is what it covers.
  if (!cursor) await setState(env, PASS_STATE, new Date(at).toISOString());
  const sources = await resolvedSources(env);
  let liveCount = 0;
  let backfillCount = 0;
  if (live) {
    const edges = poolEdges(await publicPool(env, at), sources);
    for (const source of sources)
      if (!last || source.resolvedAt >= last)
        edges.push(...cohostEdges(source.key, source.name, source.hosts, source.createdAt));
    await storeEdges(env, edges);
    await setState(env, LIVE_STATE, new Date(at).toISOString());
    liveCount = edges.length;
  }
  if (cursor !== 'done') {
    const to = cursor ?? new Date(at - (LATELY_DAYS + 1) * DAY).toISOString();
    const from = new Date(Date.parse(to) - BACKFILL_STEP_MS).toISOString();
    const edges = poolEdges(await buildPublicPool(env, at, { from, to }), sources);
    await storeEdges(env, edges);
    backfillCount = edges.length;
    const older = await stmt(
      env.DB,
      'SELECT 1 AS n FROM personal_items WHERE COALESCE(ingested_at,created_at)<? LIMIT 1',
      from
    ).first<{ n: number }>();
    await setState(env, BACKFILL_STATE, older ? from : 'done');
  }
  if (liveCount || backfillCount)
    console.log(
      JSON.stringify({ event: 'people_edges_recorded', live: liveCount, backfill: backfillCount })
    );
  return { live: liveCount, backfill: backfillCount };
}

// MARK: The owner's view

interface EdgeRow {
  a: string;
  b: string;
  a_name: string;
  b_name: string;
  kind: EdgeKind;
  ref: string;
  show: string | null;
  at: string;
}

/** Shared edges touching any of these keys. */
async function storedEdges(env: Env, keys: string[]): Promise<Edge[]> {
  if (!keys.length) return [];
  const list = JSON.stringify([...new Set(keys)]);
  const rows = await all<EdgeRow>(
    env.DB,
    `SELECT a,b,a_name,b_name,kind,ref,show,at FROM people_edges WHERE a IN (SELECT value FROM json_each(?1))
      UNION SELECT a,b,a_name,b_name,kind,ref,show,at FROM people_edges WHERE b IN (SELECT value FROM json_each(?1))
      LIMIT ${EDGE_ROWS}`,
    list
  );
  return rows.map((row) => ({
    a: row.a,
    b: row.b,
    aName: row.a_name,
    bName: row.b_name,
    kind: row.kind,
    ref: row.ref,
    show: row.show,
    at: row.at,
  }));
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

/** The owner's newest saves and Inbox items, with the fields as they see them. */
async function ownItems(env: Env, owner: string) {
  const field = (name: string) =>
    `(SELECT d.value_json FROM contributions d WHERE d.content_id=p.content_id AND d.field='${name}' AND (d.owner_id IS NULL OR d.owner_id=p.owner_id) ORDER BY CASE WHEN d.category='correction' THEN 1 ELSE 0 END DESC,d.priority DESC,d.created_at,d.id LIMIT 1)`;
  const rows = await all<{
    content_id: string;
    seen: string;
    title: string | null;
    creator: string | null;
    published: string | null;
    duration: string | null;
  }>(
    env.DB,
    `SELECT p.content_id,COALESCE(p.ingested_at,p.saved_at,p.created_at) AS seen,
      ${field('title')} AS title,${field('creator')} AS creator,${field('publishedAt')} AS published,
      ${field('durationSeconds')} AS duration
    FROM personal_items p WHERE p.owner_id=? AND p.status IN ('saved','received')
    ORDER BY seen DESC LIMIT ${OWN_ITEMS}`,
    owner
  );
  return rows.map((row) => {
    const creatorValue = parse(row.creator);
    const duration = parse(row.duration);
    return {
      contentId: row.content_id,
      title: text(parse(row.title)),
      creator:
        creatorValue && typeof creatorValue === 'object' && !Array.isArray(creatorValue)
          ? text((creatorValue as { name?: unknown }).name)
          : text(creatorValue),
      publishedAt: text(parse(row.published)),
      seenAt: row.seen,
      durationSeconds: typeof duration === 'number' && Number.isFinite(duration) ? duration : null,
    };
  });
}

/** Names a person goes by, for titles: their shown name and the names they were joined from. */
const namesOf = (person: Person) => personNames(person);

/** The hosts of an owner's creator: resolved, else the hosts its items keep naming. */
const creatorHosts = (creator: CreatorFacts) =>
  creator.resolution
    ? resolutionHosts(creator.resolution)
    : creator.hosts.map((host) => host.name).filter((name) => fullName(name));

/**
 * Edges for the owner's view only, never stored: their own items (saves and Inbox) and the
 * current public pool, matched against the names in their People as well as every resolved host
 * (a guest who hosts nothing anywhere is not in the shared table's names), and the co-hosts of
 * their own shows. `poolHosts` holds the resolved hosts of the pool's shows, by source key.
 */
export function ownEdges(
  items: Awaited<ReturnType<typeof ownItems>>,
  people: Person[],
  creators: CreatorFacts[],
  pool: PoolItem[] = [],
  poolHosts: Map<string, string[]> = new Map(),
  /** More names to look for: the people the shared edges already know around them. */
  known: string[] = []
): Edge[] {
  const byName = new Map(creators.map((creator) => [creator.name, creator]));
  const index = nameIndex([
    ...people.flatMap(namesOf),
    ...creators.flatMap((creator) => creatorHosts(creator)),
    ...[...poolHosts.values()].flat(),
    ...known,
  ]);
  const edges = items.flatMap((item) => {
    const creator = item.creator ? byName.get(item.creator) : undefined;
    return itemEdges(item, index, creator ? creatorHosts(creator) : []);
  });
  for (const item of pool)
    edges.push(
      ...itemEdges(
        item,
        index,
        item.creator ? (poolHosts.get(sourceKey(item.platform, item.creator)) ?? []) : []
      )
    );
  for (const creator of creators)
    edges.push(
      ...cohostEdges(
        sourceKey(creator.platform, creator.name),
        creator.name,
        creator.kind === 'show' || creator.resolution?.kind === 'show' ? creatorHosts(creator) : [],
        creator.latestAt ?? new Date(0).toISOString()
      )
    );
  return edges;
}

/** Who a key is to this owner: one of their People, or a name they don't have. */
export interface Lookup {
  /** The owner's People by every key they go by (`identityKeys`). */
  people: Map<string, Person>;
  hidden: Set<string>;
  /** Whether the owner follows them: a source of theirs, or the person themselves. */
  follows: (person: Person | null | undefined) => boolean;
}

export function lookupOf(
  people: Person[],
  edits?: PersonEdits,
  more: {
    /** The names of the people the owner hid (`derivePeopleAndHidden`). */
    hidden?: string[];
    /** People followed everywhere (`personFollows`). */
    followed?: (person: Person) => boolean;
  } = {}
): Lookup {
  const byKey = new Map<string, Person>();
  for (const person of people)
    for (const key of identityKeys(person)) if (!byKey.has(key)) byKey.set(key, person);
  const hidden = new Set<string>();
  for (const name of more.hidden ?? [])
    if (fullName(name)) hidden.add(joinKey(name)).add(normName(name));
  for (const [part, value] of edits?.people ?? [])
    if (value.hidden && /^[hmc]:/.test(part)) hidden.add(joinKey(part.slice(2)));
  hidden.delete('');
  const followed = new Set(
    people
      .filter((person) => person.following || more.followed?.(person))
      .map((person) => person.key)
  );
  return {
    people: byKey,
    hidden,
    follows: (person) => !!person && followed.has(person.key),
  };
}

/** One person on the other end of edges, as the owner knows them. */
export interface Tie {
  /** The owner's person key, or `n:<joinKey>` for someone they don't have. */
  id: string;
  person: Person | null;
  name: string;
  /** The key their edges are stored under, for their photo. */
  key: string;
  refs: Set<string>;
  /** Distinct guest spots, co-hosted shows and shared titles, weighted (`COHOST_WEIGHT`). */
  weight: number;
  kinds: Set<EdgeKind>;
  shows: Set<string>;
  since: string;
  last: string;
}

const tieId = (key: string, lookup: Lookup) => {
  const person = lookup.people.get(key);
  return person ? person.key : `n:${key}`;
};

/** Edges with the same two people and conversation counted once. */
function dedupe(edges: Edge[]) {
  const seen = new Map<string, Edge>();
  for (const edge of edges) {
    const id = `${edge.a}\u0000${edge.b}\u0000${edge.kind}\u0000${edge.ref}`;
    if (!seen.has(id)) seen.set(id, edge);
  }
  return [...seen.values()];
}

/**
 * Everyone this person has edges with, heaviest first. `self` holds the person's keys. Hidden
 * people are left out. Pure.
 */
export function connectionsOf(
  edges: Edge[],
  self: Set<string>,
  lookup: Lookup,
  only?: (edge: Edge, side: 'a' | 'b') => boolean
): Tie[] {
  const ties = new Map<string, Tie>();
  const counted = new Set<string>();
  for (const edge of dedupe(edges)) {
    const side = self.has(edge.a) ? 'a' : self.has(edge.b) ? 'b' : null;
    if (!side || (self.has(edge.a) && self.has(edge.b))) continue;
    if (only && !only(edge, side)) continue;
    const key = side === 'a' ? edge.b : edge.a;
    if (lookup.hidden.has(key)) continue;
    const name = side === 'a' ? edge.bName : edge.aName;
    const id = tieId(key, lookup);
    const person = lookup.people.get(key) ?? null;
    const tie = ties.get(id) ?? {
      id,
      person,
      name: person?.name ?? name,
      key,
      refs: new Set<string>(),
      weight: 0,
      kinds: new Set<EdgeKind>(),
      shows: new Set<string>(),
      since: edge.at,
      last: edge.at,
    };
    tie.kinds.add(edge.kind);
    if (edge.show) tie.shows.add(edge.show);
    if (edge.at < tie.since) tie.since = edge.at;
    if (edge.at > tie.last) tie.last = edge.at;
    const once = `${id}\u0000${edge.ref}`;
    if (!counted.has(once)) {
      counted.add(once);
      tie.refs.add(edge.ref);
      tie.weight += edge.kind === 'cohost' ? COHOST_WEIGHT : 1;
    }
    ties.set(id, tie);
  }
  return [...ties.values()].sort(
    (x, y) => y.weight - x.weight || y.last.localeCompare(x.last) || x.name.localeCompare(y.name)
  );
}

/** Someone to follow, through people the owner follows. */
export interface Suggestion {
  id: string;
  person: Person | null;
  name: string;
  key: string;
  weight: number;
  /** The people they follow it comes through, strongest first. */
  ties: string[];
  reason: string;
}

type Role = 'host' | 'guest' | 'cohost' | 'together';
interface Through {
  name: string;
  refs: Map<string, { role: Role; show: string | null }>;
  weight: number;
}

const times = (n: number) => (n === 1 ? 'once' : n === 2 ? 'twice' : `${n} times`);

/** "A", "A and B", "A, B and C", "A, B and 3 others you follow". */
function listed(names: string[]) {
  if (names.length <= 1) return names.join('');
  if (names.length === 2) return `${names[0]} and ${names[1]}`;
  if (names.length === 3) return `${names[0]}, ${names[1]} and ${names[2]}`;
  return `${names[0]}, ${names[1]} and ${names.length - 2} others you follow`;
}

/**
 * Why someone is suggested, in plain words, from their edges to people the owner follows:
 * "On 3 shows with Andrej Karpathy and Dwarkesh Patel, both of whom you follow", "Hosted Andrej
 * Karpathy twice on No Priors". Pure.
 */
export function reasonText(through: Through[]) {
  const ordered = [...through].sort((x, y) => y.weight - x.weight || x.name.localeCompare(y.name));
  const names = ordered.map((one) => one.name);
  const list = listed(names);
  const tail =
    names.length === 2
      ? ', both of whom you follow'
      : names.length === 3
        ? ', all of whom you follow'
        : '';
  const refs = new Map<string, { role: Role; show: string | null }>();
  for (const one of ordered) for (const [ref, value] of one.refs) refs.set(ref, value);
  const roles = new Set([...refs.values()].map((value) => value.role));
  const shows = [...new Set([...refs.values()].flatMap((value) => value.show ?? []))];
  const on = shows.length === 1 ? `on ${shows[0]}` : `on ${shows.length} shows`;
  const only = (role: Role) => roles.size === 1 && roles.has(role);
  if (only('host')) {
    if (names.length === 1) return `Hosted ${list} ${times(refs.size)} ${on}`;
    return `Hosted ${list} ${on}${tail}`;
  }
  if (only('cohost'))
    return `Co-hosts ${shows.length === 1 ? shows[0] : `${shows.length} shows`} with ${list}${tail}`;
  if (only('guest')) {
    if (names.length === 1) return `Was ${on} ${times(refs.size)} with ${list}`;
    return `Was ${on} with ${list}${tail}`;
  }
  if (!shows.length)
    return `In ${refs.size} ${refs.size === 1 ? 'conversation' : 'conversations'} with ${list}${tail}`;
  return `${shows.length === 1 ? `On ${shows[0]}` : `On ${shows.length} shows`} with ${list}${tail}`;
}

/**
 * People the owner doesn't follow with edges to two or more people they do, heaviest first.
 * `within` keeps to these tie ids (a person page's connections). Pure.
 */
export function suggestionsFrom(
  edges: Edge[],
  lookup: Lookup,
  options: { within?: Set<string>; exclude?: Set<string>; minimum?: number } = {}
): Suggestion[] {
  const candidates = new Map<
    string,
    { person: Person | null; name: string; key: string; through: Map<string, Through> }
  >();
  for (const edge of dedupe(edges)) {
    const left = lookup.people.get(edge.a);
    const right = lookup.people.get(edge.b);
    const leftFollowed = lookup.follows(left);
    const rightFollowed = lookup.follows(right);
    if (leftFollowed === rightFollowed) continue;
    const [followed, other, otherKey, otherName, otherSide] = leftFollowed
      ? [left!, right, edge.b, edge.bName, 'b' as const]
      : [right!, left, edge.a, edge.aName, 'a' as const];
    if (lookup.hidden.has(otherKey)) continue;
    const id = tieId(otherKey, lookup);
    if (options.within && !options.within.has(id)) continue;
    if (options.exclude?.has(id)) continue;
    const role: Role =
      edge.kind === 'hosted'
        ? otherSide === 'a'
          ? 'guest'
          : 'host'
        : edge.kind === 'cohost'
          ? 'cohost'
          : 'together';
    const candidate = candidates.get(id) ?? {
      person: other ?? null,
      name: other?.name ?? otherName,
      key: otherKey,
      through: new Map<string, Through>(),
    };
    const through = candidate.through.get(followed.key) ?? {
      name: followed.name,
      refs: new Map(),
      weight: 0,
    };
    if (!through.refs.has(edge.ref)) {
      through.refs.set(edge.ref, { role, show: edge.show });
      through.weight += edge.kind === 'cohost' ? COHOST_WEIGHT : 1;
    }
    candidate.through.set(followed.key, through);
    candidates.set(id, candidate);
  }
  const minimum = options.minimum ?? 2;
  return [...candidates.entries()]
    .filter(([, candidate]) => candidate.through.size >= minimum)
    .map(([id, candidate]) => {
      const through = [...candidate.through.values()].sort(
        (x, y) => y.weight - x.weight || x.name.localeCompare(y.name)
      );
      return {
        id,
        person: candidate.person,
        name: candidate.name,
        key: candidate.key,
        weight: through.reduce((sum, one) => sum + one.weight, 0),
        ties: through.map((one) => one.name),
        reason: reasonText(through),
      };
    })
    .sort((x, y) => y.weight - x.weight || x.name.localeCompare(y.name));
}

// MARK: API

/** What the routes in `people.ts` hand over: the owner's People as built, and how to show them. */
export interface PeopleContext {
  people: Person[];
  creators: CreatorFacts[];
  edits?: PersonEdits;
  /** The names of the people the owner hid. */
  hidden?: string[];
  /** People the owner follows everywhere (`PUT /v1/people/{personId}/follow`). */
  followed?: (person: Person) => boolean;
  image: (stored: string | null) => Promise<string | null>;
  personId: (key: string) => string;
}

/** The shared edges touching these keys, with the owner's own on top. */
async function edgesFor(env: Env, owner: string, context: PeopleContext, keys: Set<string>) {
  const [stored, items, pool] = await Promise.all([
    storedEdges(env, [...keys]),
    ownItems(env, owner),
    publicPool(env),
  ]);
  const sources = [
    ...new Set(
      pool.flatMap((item) => (item.creator ? [sourceKey(item.platform, item.creator)] : []))
    ),
  ];
  const poolHosts = new Map(
    [...(await resolutions(env, sources))].map(([key, value]) => [key, resolutionHosts(value)])
  );
  const known = [...new Set(stored.flatMap((edge) => [edge.aName, edge.bName]))];
  const own = ownEdges(items, context.people, context.creators, pool, poolHosts, known).filter(
    (edge) => keys.has(edge.a) || keys.has(edge.b)
  );
  return [...own, ...stored];
}

/** Pictures for the people shown: theirs in People, else a photo the web lookup found. */
async function pictures(
  env: Env,
  context: PeopleContext,
  entries: { person: Person | null; name: string }[]
) {
  const photos = await profileSocials(
    env,
    entries.filter((entry) => !entry.person?.image).map((entry) => profileKey(entry.name))
  );
  return (entry: { person: Person | null; name: string }) =>
    entry.person?.image ?? photos.get(profileKey(entry.name))?.photo ?? null;
}

const followedKeys = (lookup: Lookup) =>
  new Set([...lookup.people].filter(([, person]) => lookup.follows(person)).map(([key]) => key));
const lookupFor = (context: PeopleContext) =>
  lookupOf(context.people, context.edits, { hidden: context.hidden, followed: context.followed });

async function suggestionsJson(
  env: Env,
  context: PeopleContext,
  found: Suggestion[],
  limit: number
) {
  const picture = await pictures(env, context, found);
  const shown = found.filter((one) => !!picture(one)).slice(0, limit);
  return Promise.all(
    shown.map(async (one) => ({
      personId: one.person ? context.personId(one.person.key) : null,
      name: one.name,
      imageUrl: await context.image(picture(one)),
      reason: one.reason,
      ties: one.ties,
    }))
  );
}

/** `GET /v1/people/{personId}/connections`. */
export async function personConnections(
  env: Env,
  owner: string,
  context: PeopleContext,
  person: Person
) {
  const lookup = lookupFor(context);
  const self = identityKeys(person);
  const followed = followedKeys(lookup);
  const edges = await edgesFor(env, owner, context, new Set([...self, ...followed]));
  const mine = edges.filter((edge) => self.has(edge.a) || self.has(edge.b));
  // Someone else's spelling of this same person is not a connection.
  const others = (tie: Tie) => tie.id !== person.key;
  const ties = connectionsOf(mine, self, lookup).filter(others);
  const hosts = connectionsOf(
    mine,
    self,
    lookup,
    (edge, side) => edge.kind === 'hosted' && side === 'a'
  ).filter(others);
  const top = ties.slice(0, 7);
  const topHosts = hosts.slice(0, 5);
  const picture = await pictures(env, context, [...top, ...topHosts]);
  const tieJson = async (tie: Tie) => ({
    personId: tie.person ? context.personId(tie.person.key) : null,
    name: tie.name,
    imageUrl: await context.image(picture(tie)),
    count: tie.refs.size,
    kinds: [...tie.kinds].sort(),
    shows: [...tie.shows].slice(0, 5),
    following: lookup.follows(tie.person),
    since: tie.since,
  });
  const found = suggestionsFrom(edges, lookup, {
    within: new Set(ties.map((tie) => tie.id)),
    exclude: new Set([person.key]),
  });
  return {
    conversations: new Set(
      mine.filter((edge) => !edge.ref.startsWith('src:')).map((edge) => edge.ref)
    ).size,
    people: await Promise.all(top.map(tieJson)),
    hosts: await Promise.all(topHosts.map(tieJson)),
    suggestions: await suggestionsJson(env, context, found, 5),
  };
}

/** `GET /v1/people/suggestions`: across everyone the owner follows. */
export async function peopleSuggestions(env: Env, owner: string, context: PeopleContext) {
  const lookup = lookupFor(context);
  const followed = followedKeys(lookup);
  if (!followed.size) return { suggestions: [] };
  const edges = await edgesFor(env, owner, context, followed);
  return { suggestions: await suggestionsJson(env, context, suggestionsFrom(edges, lookup), 10) };
}
