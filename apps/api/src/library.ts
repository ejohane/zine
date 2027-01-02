import { z } from 'zod4';
import { separatePeople } from './authors';
import { all, ApiError, canonicalJson, digest, nameStartsWith } from './lib';
import { SHOWN_CREATOR_NAME } from './query';
import { creatorRecords, shownCreatorImageFrom, shownCreatorImageLookup } from './creators';
import type { CreatorLookup } from './creators';
import { followsOf, OPEN_WEB } from './follow';
import { socialProfile } from './people-derive';
import type { Env, SqlValue } from './types';

/**
 * Creators and library counts for the native Library and creator pages (`GET /v1/creators`,
 * `GET /v1/library`). Read-only, owner-scoped, a few statements per request however large the
 * library is: one per-item row read for grouping and counts, then, for the creators on the
 * page only, one contributions read, one subscription read and one creator-record read.
 */

const typeList = z
  .string()
  .optional()
  .transform((value) => value?.split(',').filter(Boolean))
  .pipe(z.array(z.string().max(100)).max(30).optional());

export const creatorQuerySchema = z.object({
  limit: z.coerce.number().int().min(1).max(100).default(50),
  cursor: z.string().max(3000).optional(),
  sort: z.enum(['recent', 'count', 'name']).default('recent'),
  name: z.string().min(1).max(300).optional(),
  q: z.string().trim().min(1).max(300).optional(),
  types: typeList,
  /** Only saves: `true` those that are not archived, which the Library lists, or `archived` ones. */
  saved: z
    .enum(['true', 'false', 'archived'])
    .transform((value) => (value === 'false' ? undefined : value))
    .optional(),
});
export const libraryQuerySchema = z.object({ types: typeList });
export type CreatorQuery = z.infer<typeof creatorQuerySchema>;

export interface CreatorCounts {
  total: number;
  saved: number;
  inProgress: number;
  finished: number;
  inbox: number;
  archived: number;
}
export interface Creator {
  name: string;
  platform: string | null;
  kind: 'channel' | 'show' | 'publication' | 'account' | null;
  url: string | null;
  imageUrl: string | null;
  types: Record<string, number>;
  counts: CreatorCounts;
  latestAt: string | null;
  followable: boolean;
  /** The address a follow resolves: `url`, or a post of theirs when that names no site. */
  followUrl: string | null;
  subscription: { id: string; sourceId: string; createdAt: string } | null;
}

type ItemRow = {
  id: string;
  name: string | null;
  status: 'saved' | 'received';
  archived: number;
  type: string;
  platform: string;
  canonical_url: string;
  at: string;
  position: number | null;
  completed_at: string | null;
  started_at: string | null;
};

/**
 * Library items: saves (open, finished or archived) and the inbox. Dismissed items are not, nor
 * starter items, which wait outside Inbox (docs/starter-edition.md).
 */
const LIBRARY = `p.owner_id=? AND (p.status='saved' OR (p.status='received' AND p.starter=0))`;
const TYPE = 'COALESCE(p.content_type,c.kind)';
const typeWhere = (types?: string[]) =>
  types?.length
    ? { sql: ` AND ${TYPE} IN (SELECT value FROM json_each(?))`, params: [JSON.stringify(types)] }
    : { sql: '', params: [] as SqlValue[] };

function emptyCounts(): CreatorCounts {
  return { total: 0, saved: 0, inProgress: 0, finished: 0, inbox: 0, archived: 0 };
}
/** Adds one item to counts, by the same rules as the `/v1/items` lifecycle filters. */
function count(counts: CreatorCounts, row: ItemRow) {
  counts.total++;
  if (row.status === 'received') {
    if (!row.archived) counts.inbox++;
    return;
  }
  if (row.archived) counts.archived++;
  if (row.completed_at) counts.finished++;
  else if (!row.archived) {
    counts.saved++;
    if ((row.position ?? 0) > 0 || row.started_at) counts.inProgress++;
  }
}

async function libraryItems(
  env: Env,
  owner: string,
  types?: string[],
  saved?: CreatorQuery['saved']
) {
  const filter = typeWhere(types);
  return all<ItemRow>(
    env.DB,
    `SELECT p.id,${SHOWN_CREATOR_NAME} AS name,p.status,p.archived,${TYPE} AS type,c.platform,c.canonical_url,
      CASE WHEN p.status='received' THEN COALESCE(p.ingested_at,p.created_at) ELSE COALESCE(p.saved_at,p.created_at) END AS at,
      pr.position,pr.completed_at,pr.started_at
    FROM personal_items p JOIN content_items c ON c.id=p.content_id LEFT JOIN progress pr ON pr.item_id=p.id
    WHERE ${LIBRARY}${saved ? ` AND p.status='saved' AND p.archived=${saved === 'archived' ? 1 : 0}` : ''}${filter.sql}`,
    owner,
    ...filter.params
  );
}

type Group = {
  name: string;
  items: ItemRow[];
  counts: CreatorCounts;
  types: Record<string, number>;
  latestAt: string | null;
};
function groupByName(rows: ItemRow[]) {
  const groups = new Map<string, Group>();
  for (const row of rows) {
    if (typeof row.name !== 'string' || !row.name) continue;
    let group = groups.get(row.name);
    if (!group) {
      group = { name: row.name, items: [], counts: emptyCounts(), types: {}, latestAt: null };
      groups.set(row.name, group);
    }
    group.items.push(row);
    count(group.counts, row);
    group.types[row.type] = (group.types[row.type] ?? 0) + 1;
    if (!group.latestAt || row.at > group.latestAt) group.latestAt = row.at;
  }
  return [...groups.values()];
}

/** Code-unit order, so the page order never depends on the runtime's locale. */
const byName = (a: string, b: string) => (a < b ? -1 : a > b ? 1 : 0);
type SortKey = { key: string | number; name: string };
function sortKey(sort: CreatorQuery['sort'], group: Group): SortKey {
  if (sort === 'count') return { key: group.counts.total, name: group.name };
  if (sort === 'name') return { key: group.name.toLowerCase(), name: group.name };
  return { key: group.latestAt ?? '', name: group.name };
}
/** Negative when `a` comes first. Recent and count are descending; ties and name ascend. */
function compare(sort: CreatorQuery['sort'], a: SortKey, b: SortKey) {
  if (a.key !== b.key) {
    const order = a.key < b.key ? -1 : 1;
    return sort === 'name' ? order : -order;
  }
  return byName(a.name, b.name);
}

function encodeCursor(signature: string, key: SortKey) {
  return btoa(encodeURIComponent(JSON.stringify({ signature, ...key })));
}
function decodeCursor(cursor: string, signature: string): SortKey {
  try {
    const value = JSON.parse(decodeURIComponent(atob(cursor)));
    if (
      value.signature !== signature ||
      typeof value.name !== 'string' ||
      !['string', 'number'].includes(typeof value.key)
    )
      throw new Error();
    return { key: value.key, name: value.name };
  } catch {
    throw new ApiError(422, 'invalid_cursor', 'Cursor is invalid or belongs to a different query');
  }
}

type Shown = {
  item_id: string;
  id: string;
  field: string;
  value_json: string | null;
  category: string;
  provenance_json: string;
};
type Delivery = {
  item_id: string;
  id: string;
  source_id: string;
  created_at: string;
  status: string;
  route_kind: string | null;
};
type Follow = Omit<Delivery, 'item_id'> & {
  url: string;
  platform: string;
  feedUrl: string | null;
};

function parse(value: string | null): unknown {
  if (!value) return undefined;
  try {
    return JSON.parse(value);
  } catch {
    return undefined;
  }
}
function urlOf(value: unknown): string | null {
  if (!value || typeof value !== 'object') return null;
  const url = (value as { url?: unknown }).url;
  return typeof url === 'string' && url ? url : null;
}
/** A creator page there is a code profile, not where they write. */
const PROFILE_ONLY = /^https?:\/\/(www\.)?github\.com\//i;
/** Sites whose pages are no blog's: following a community is not supported (docs/following.md). */
const NO_SITE_FEED = /(^|\.)(reddit\.com|redd\.it)$/;
/**
 * What to follow for a creator on the open web: their page, unless it is missing (most older
 * saves) or a social profile, which names no feed; then their newest post, whose page leads to
 * the blog's feed the way the article menu's Follow does (Erik, 29 Dec 2026).
 */
export function siteToFollow(url: string | null, posts: readonly string[]) {
  const address = url && !socialProfile(url) && !PROFILE_ONLY.test(url) ? url : posts[0];
  if (!address) return null;
  try {
    return NO_SITE_FEED.test(new URL(address).hostname.toLowerCase()) ? null : address;
  } catch {
    return null;
  }
}
function mostCommon(values: string[]) {
  // Ties go to the value seen first; callers pass values newest item first.
  const tally = new Map<string, number>();
  for (const value of values) tally.set(value, (tally.get(value) ?? 0) + 1);
  let best: string | null = null;
  for (const [value, n] of tally) if (best === null || n > tally.get(best)!) best = value;
  return best;
}
function kindOf(platform: string | null, type: string | null): Creator['kind'] {
  if (platform === 'youtube') return 'channel';
  if (platform === 'spotify' || type === 'podcast_episode' || type === 'podcast') return 'show';
  if (platform === 'x') return 'account';
  if (platform === 'web' || platform === 'substack' || type === 'article') return 'publication';
  return null;
}

/**
 * The owner's creators, grouped by the creator name each item shows them (`SHOWN_CREATOR_NAME`,
 * owner corrections first), so `GET /v1/items?creator=<name>` lists exactly a creator's items.
 * `image` turns a stored creator image into what the response shows (the item image proxy).
 */
export async function listCreators(
  env: Env,
  owner: string,
  query: CreatorQuery,
  image: (itemId: string, stored: string) => Promise<string> = async (_id, stored) => stored
) {
  const signature = await digest(
    canonicalJson({
      owner,
      sort: query.sort,
      name: query.name ?? null,
      types: query.types ?? [],
      ...(query.q ? { q: query.q } : {}),
      ...(query.saved ? { saved: query.saved } : {}),
    })
  );
  const after = query.cursor ? decodeCursor(query.cursor, signature) : null;
  let groups = groupByName(await libraryItems(env, owner, query.types, query.saved));
  if (query.name !== undefined) groups = groups.filter((group) => group.name === query.name);
  if (query.q) groups = groups.filter((group) => nameStartsWith(group.name, query.q!));
  const keyed = groups
    .map((group) => ({ group, key: sortKey(query.sort, group) }))
    .sort((a, b) => compare(query.sort, a.key, b.key))
    .filter(({ key }) => !after || compare(query.sort, key, after) > 0);
  const page = keyed.slice(0, query.limit);
  const creators = await describe(
    env,
    owner,
    page.map(({ group }) => group),
    image
  );
  const last = page.at(-1);
  return {
    creators,
    nextCursor: keyed.length > query.limit && last ? encodeCursor(signature, last.key) : null,
  };
}

/**
 * The creators behind some of the owner's items, as the creator page shows them (name, platform,
 * page address, whether followable). Used to follow the sources of a zine's cards.
 */
export async function creatorsOfItems(env: Env, owner: string, itemIds: readonly string[]) {
  if (!itemIds.length) return [];
  const wanted = new Set(itemIds);
  const rows = (await libraryItems(env, owner)).filter((row) => wanted.has(row.id));
  return describe(env, owner, groupByName(rows), async (_id, stored) => stored);
}

async function describe(
  env: Env,
  owner: string,
  groups: Group[],
  image: (itemId: string, stored: string) => Promise<string>
): Promise<Creator[]> {
  if (!groups.length) return [];
  for (const group of groups)
    group.items.sort((a, b) => (a.at === b.at ? byName(b.id, a.id) : a.at < b.at ? 1 : -1));
  const ids = JSON.stringify(groups.flatMap((group) => group.items.map((item) => item.id)));
  const [shown, deliveries, follows] = await Promise.all([
    // The first visible contribution per field, in item JSON order (`visibleContributions`).
    all<Shown & { n: number }>(
      env.DB,
      `SELECT * FROM (
        SELECT p.id AS item_id,d.id,d.field,d.value_json,d.category,d.provenance_json,
          ROW_NUMBER() OVER(PARTITION BY p.id,d.field ORDER BY CASE WHEN d.category='correction' AND d.owner_id=p.owner_id THEN 1 ELSE 0 END DESC,
            d.priority DESC,d.created_at ASC,d.id ASC) AS n
        FROM json_each(?) j CROSS JOIN personal_items p
        JOIN contributions d ON d.content_id=p.content_id AND (d.owner_id IS NULL OR d.owner_id=p.owner_id)
        WHERE p.id=j.value AND p.owner_id=? AND d.field IN ('creator','creatorImageUrl','source')
      ) WHERE n=1`,
      ids,
      owner
    ),
    all<Delivery>(
      env.DB,
      `SELECT o.item_id,s.id,s.source_id,s.created_at,s.status,r.kind AS route_kind
      FROM json_each(?) j CROSS JOIN save_occurrences o
      JOIN subscriptions s ON s.id=o.subscription_id AND s.owner_id=o.owner_id
      LEFT JOIN source_routes r ON r.id=s.route_id
      WHERE o.item_id=j.value AND o.owner_id=?`,
      ids,
      owner
    ),
    all<Follow>(
      env.DB,
      `SELECT s.id,s.source_id,s.created_at,s.status,r.kind AS route_kind,so.url,so.platform,r.url AS feedUrl
      FROM subscriptions s JOIN sources so ON so.id=s.source_id
      LEFT JOIN source_routes r ON r.id=s.route_id WHERE s.owner_id=?`,
      owner
    ),
  ]);
  const fields = new Map<string, Shown[]>();
  for (const row of shown) fields.set(row.item_id, [...(fields.get(row.item_id) ?? []), row]);
  const delivered = new Map<string, Delivery[]>();
  for (const row of deliveries)
    delivered.set(row.item_id, [...(delivered.get(row.item_id) ?? []), row]);
  const lookups = new Map<string, CreatorLookup | undefined>();
  for (const group of groups)
    for (const item of group.items)
      lookups.set(item.id, shownCreatorImageLookup(item, fields.get(item.id) ?? []));
  const needed = [...lookups.values()].filter((lookup) => lookup !== undefined);
  const records = needed.length ? await creatorRecords(env, needed) : () => undefined;
  return Promise.all(
    groups.map(async (group) => {
      const platform = mostCommon(group.items.map((item) => item.platform));
      const type = mostCommon(group.items.map((item) => item.type));
      let url: string | null = null;
      let imageUrl: string | null = null;
      for (const item of group.items) {
        const contributions = fields.get(item.id) ?? [];
        const record = records(lookups.get(item.id));
        if (!url) {
          const value = (field: string) =>
            parse(contributions.find((row) => row.field === field)?.value_json ?? null);
          url = urlOf(value('creator')) ?? urlOf(value('source')) ?? record?.url ?? null;
        }
        if (!imageUrl) {
          const shownImage = shownCreatorImageFrom(contributions, record);
          if (shownImage?.value) imageUrl = await image(item.id, shownImage.value);
        }
        if (url && imageUrl) break;
      }
      const posts = group.items
        .filter((item) => item.platform === platform)
        .map((item) => item.canonical_url);
      const followUrl = OPEN_WEB.has(platform ?? '') ? siteToFollow(url, posts) : url;
      // By what a follow delivered, and by the creator's address: a new follow may have brought
      // nothing yet, and a feed may credit its posts to another name.
      const subscriptions = [
        ...group.items.flatMap((item) => delivered.get(item.id) ?? []),
        ...followsOf(follows, {
          url: followUrl ?? url,
          platform,
          posts,
        }),
      ];
      const active = subscriptions
        .filter((row) => row.status === 'active')
        .sort((a, b) => byName(a.created_at, b.created_at) || byName(a.id, b.id))[0];
      const followable =
        platform !== 'x' &&
        (['youtube', 'spotify', 'substack'].includes(platform ?? '') ||
          // A blog: whether its site has a feed is only known by asking it, on follow.
          (OPEN_WEB.has(platform ?? '') && type === 'article' && followUrl !== null) ||
          subscriptions.some((row) => row.route_kind === 'feed'));
      return {
        name: group.name,
        platform,
        kind: kindOf(platform, type),
        url,
        imageUrl,
        types: group.types,
        counts: group.counts,
        latestAt: group.latestAt,
        followable,
        followUrl,
        subscription: active
          ? { id: active.id, sourceId: active.source_id, createdAt: active.created_at }
          : null,
      };
    })
  );
}

/** Counts for the Library page; `types` narrows every count (see `docs/usage.md`). */
export async function libraryOverview(env: Env, owner: string, types?: string[]) {
  const filter = typeWhere(types);
  const [items, byTypeRows, tags, collections] = await Promise.all([
    libraryItems(env, owner, types),
    all<{ type: string; count: number }>(
      env.DB,
      `SELECT ${TYPE} AS type,COUNT(*) AS count FROM personal_items p JOIN content_items c ON c.id=p.content_id
      WHERE p.owner_id=? AND p.status='saved' GROUP BY type ORDER BY type`,
      owner
    ),
    all<{ count: number }>(
      env.DB,
      `SELECT COUNT(DISTINCT t.tag) AS count FROM item_tags t JOIN personal_items p ON p.id=t.item_id
      JOIN content_items c ON c.id=p.content_id WHERE p.owner_id=? AND p.status!='deleted'${filter.sql}`,
      owner,
      ...filter.params
    ),
    types?.length
      ? all<{ count: number }>(
          env.DB,
          `SELECT COUNT(DISTINCT m.collection_id) AS count FROM collections k JOIN collection_members m ON m.collection_id=k.id
          JOIN personal_items p ON p.id=m.item_id JOIN content_items c ON c.id=p.content_id
          WHERE k.owner_id=? AND p.owner_id=k.owner_id AND p.status!='deleted'${filter.sql}`,
          owner,
          ...filter.params
        )
      : all<{ count: number }>(
          env.DB,
          'SELECT COUNT(*) AS count FROM collections WHERE owner_id=?',
          owner
        ),
  ]);
  const totals = emptyCounts();
  for (const row of items) count(totals, row);
  return {
    counts: {
      saved: totals.saved,
      inProgress: totals.inProgress,
      finished: totals.finished,
      archived: totals.archived,
      inbox: totals.inbox,
      creators: groupByName(items).length,
      tags: tags[0]?.count ?? 0,
      collections: collections[0]?.count ?? 0,
    },
    byType: Object.fromEntries(byTypeRows.map((row) => [row.type, row.count])),
  };
}

/** Recent items read per creator to work out who is behind it (`src/people.ts`). */
const PEOPLE_SAMPLES = 6;
/**
 * Every creator in the owner's library, with a few recent items' descriptions, links and
 * entities, for working out people. `image` is `<itemId>\n<stored image>` so the caller can send
 * it through that item's image proxy when it is shown.
 */
export async function peopleCreators(env: Env, owner: string) {
  const groups = groupByName(await libraryItems(env, owner));
  const creators = await describe(
    env,
    owner,
    groups,
    async (itemId, stored) => `${itemId}\n${stored}`
  );
  const sampleIds = groups.flatMap((group) =>
    group.items.slice(0, PEOPLE_SAMPLES).map((item) => item.id)
  );
  const rows: { item_id: string; field: string; value_json: string | null }[] = [];
  for (let start = 0; start < sampleIds.length; start += 400)
    rows.push(
      ...(await all<{ item_id: string; field: string; value_json: string | null }>(
        env.DB,
        `SELECT item_id,field,value_json FROM (
          SELECT p.id AS item_id,d.field,d.value_json,
            ROW_NUMBER() OVER(PARTITION BY p.id,d.field ORDER BY CASE WHEN d.category='correction' AND d.owner_id=p.owner_id THEN 1 ELSE 0 END DESC,
              d.priority DESC,d.created_at ASC,d.id ASC) AS n
          FROM json_each(?) j CROSS JOIN personal_items p
          JOIN contributions d ON d.content_id=p.content_id AND (d.owner_id IS NULL OR d.owner_id=p.owner_id)
          WHERE p.id=j.value AND p.owner_id=? AND d.field IN ('title','description','links','entities')
        ) WHERE n=1`,
        JSON.stringify(sampleIds.slice(start, start + 400)),
        owner
      ))
    );
  const fields = new Map<string, Record<string, unknown>>();
  for (const row of rows)
    fields.set(row.item_id, {
      ...(fields.get(row.item_id) ?? {}),
      [row.field]: parse(row.value_json),
    });
  return groups.map((group, index) => {
    const creator = creators[index];
    return {
      name: creator.name,
      platform: creator.platform,
      kind: creator.kind,
      url: creator.url,
      image: creator.imageUrl,
      total: creator.counts.total,
      inbox: creator.counts.inbox,
      latestAt: creator.latestAt,
      following: creator.subscription !== null,
      samples: group.items.slice(0, PEOPLE_SAMPLES).map((item) => {
        const value = fields.get(item.id) ?? {};
        const links = Array.isArray(value.links)
          ? value.links.flatMap((link) =>
              typeof link === 'string' ? [link] : typeof link?.url === 'string' ? [link.url] : []
            )
          : [];
        const entities = Array.isArray(value.entities)
          ? separatePeople(
              value.entities.filter(
                (entity): entity is { name: string; kind: string } =>
                  typeof entity?.name === 'string' && typeof entity?.kind === 'string'
              )
            )
          : [];
        return {
          title: typeof value.title === 'string' ? value.title : null,
          description: typeof value.description === 'string' ? value.description : null,
          links,
          entities,
        };
      }),
    };
  });
}

/**
 * Every item in the owner's library with the entities it names (the best contribution, the owner's
 * correction first), newest first, for the people named across saves (`src/people.ts`).
 */
export async function peopleEntities(env: Env, owner: string) {
  const rows = await all<{ item_id: string; at: string | null; value_json: string | null }>(
    env.DB,
    `SELECT item_id,at,value_json FROM (
      SELECT p.id AS item_id,
        CASE WHEN p.status='received' THEN COALESCE(p.ingested_at,p.created_at) ELSE COALESCE(p.saved_at,p.created_at) END AS at,
        d.value_json,
        ROW_NUMBER() OVER(PARTITION BY p.id ORDER BY CASE WHEN d.category='correction' AND d.owner_id=p.owner_id THEN 1 ELSE 0 END DESC,
          d.priority DESC,d.created_at ASC,d.id ASC) AS n
      FROM personal_items p
      JOIN contributions d ON d.content_id=p.content_id AND (d.owner_id IS NULL OR d.owner_id=p.owner_id)
      WHERE ${LIBRARY} AND d.field='entities'
    ) WHERE n=1 ORDER BY at DESC,item_id ASC`,
    owner
  );
  return rows.map((row) => {
    const value = parse(row.value_json);
    return {
      itemId: row.item_id,
      at: row.at,
      entities: Array.isArray(value)
        ? separatePeople(
            value.filter(
              (entity): entity is { name: string; kind: string } =>
                typeof entity?.name === 'string' && typeof entity?.kind === 'string'
            )
          )
        : [],
    };
  });
}

/** A cheap fingerprint of the owner's library: people are rebuilt when it changes. */
export async function libraryDigest(env: Env, owner: string) {
  const row = await env.DB.prepare(
    `SELECT COUNT(*) AS n,MAX(p.updated_at) AS at,
      (SELECT COUNT(*) FROM subscriptions s WHERE s.owner_id=? AND s.status='active') AS subs
    FROM personal_items p WHERE ${LIBRARY}`
  )
    .bind(owner, owner)
    .first<{ n: number; at: string | null; subs: number }>();
  return `${row?.n ?? 0}|${row?.at ?? ''}|${row?.subs ?? 0}`;
}
