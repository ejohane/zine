import { z } from 'zod4';
import { all, ApiError, canonicalJson, digest } from './lib';
import { identify } from './identity';
import { getItem, getItems, loadItems } from './items';
import { POST_FIELDS, withPostFacts } from './post-facts';
import { withReadMinutes } from './reading-time';
import type { Env, SqlValue } from './types';
import {
  semanticCandidates,
  semanticEvidence,
  saveSearchSession,
  loadSearchSession,
} from './semantic';
import type { SemanticHit } from './semantic';

export const filterSchema = z
  .object({
    status: z.enum(['saved', 'received', 'dismissed']).default('saved'),
    archived: z.boolean().optional(),
    types: z.array(z.string().max(100)).max(30).optional(),
    platforms: z.array(z.string().max(100)).max(30).optional(),
    tags: z.array(z.string().max(100)).max(30).optional(),
    tagMatch: z.enum(['any', 'all']).default('any'),
    collectionIds: z.array(z.string()).max(30).optional(),
    subscriptionIds: z.array(z.string()).max(30).optional(),
    sourceIds: z.array(z.string()).max(30).optional(),
    creator: z.string().trim().min(1).max(300).optional(),
    completed: z.boolean().optional(),
    started: z.boolean().optional(),
    savedAfter: z.iso.datetime({ offset: true }).optional(),
    savedBefore: z.iso.datetime({ offset: true }).optional(),
    url: z.string().max(8192).optional(),
  })
  .strict();
export const searchSchema = z
  .object({
    query: z.string().trim().min(1).max(2000),
    match: z.enum(['keyword', 'instant', 'semantic', 'hybrid']).default('hybrid'),
    filters: filterSchema.default({ status: 'saved', tagMatch: 'any' }),
    limit: z.number().int().min(1).max(50).default(20),
    cursor: z.string().max(3000).optional(),
  })
  .strict();
type Filters = z.infer<typeof filterSchema>;
/**
 * The creator name the owner is shown for personal item `p`: their correction first, then the
 * usual precedence. Shared by the `creator` filter and `GET /v1/creators`, so a creator listed
 * there lists exactly its items with `?creator=<name>`.
 */
export const SHOWN_CREATOR_NAME = shownField(
  'creator',
  `CASE json_type(d.value_json) WHEN 'object' THEN json_extract(d.value_json,'$.name') ELSE json_extract(d.value_json,'$') END`
);
/** `value` of the contribution shown for a field of personal item `p`: a correction first. */
function shownField(field: string, value = `json_extract(d.value_json,'$')`) {
  return `(SELECT ${value} FROM contributions d WHERE d.content_id=p.content_id AND d.field='${field}' AND (d.owner_id IS NULL OR d.owner_id=p.owner_id) ORDER BY CASE WHEN d.category='correction' THEN 1 ELSE 0 END DESC,d.priority DESC,d.created_at,d.id LIMIT 1)`;
}
export function filterSql(owner: string, filters: Filters) {
  const where = ['p.owner_id=?', 'p.status=?'];
  const params: SqlValue[] = [owner, filters.status];
  // Inbox: starter items wait outside it until saved or opened (docs/starter-edition.md).
  if (filters.status === 'received') where.push('p.starter=0');
  if (filters.archived !== undefined) {
    where.push('p.archived=?');
    params.push(filters.archived ? 1 : 0);
  }
  const any = (column: string, values?: string[]) => {
    if (values?.length) {
      where.push(`${column} IN (SELECT value FROM json_each(?))`);
      params.push(JSON.stringify(values));
    }
  };
  any('COALESCE(p.content_type,c.kind)', filters.types);
  any('c.platform', filters.platforms);
  if (filters.tags?.length) {
    where.push(
      `(SELECT COUNT(DISTINCT tag) FROM item_tags t WHERE t.item_id=p.id AND t.tag IN (SELECT value FROM json_each(?))) ${filters.tagMatch === 'all' ? '=' : '>='} ?`
    );
    params.push(
      JSON.stringify(filters.tags),
      filters.tagMatch === 'all' ? new Set(filters.tags).size : 1
    );
  }
  if (filters.collectionIds?.length) {
    where.push(
      `EXISTS(SELECT 1 FROM collection_members m WHERE m.item_id=p.id AND m.collection_id IN (SELECT value FROM json_each(?)))`
    );
    params.push(JSON.stringify(filters.collectionIds));
  }
  if (filters.subscriptionIds?.length) {
    where.push(
      `EXISTS(SELECT 1 FROM save_occurrences o WHERE o.item_id=p.id AND o.subscription_id IN (SELECT value FROM json_each(?)))`
    );
    params.push(JSON.stringify(filters.subscriptionIds));
  }
  if (filters.sourceIds?.length) {
    where.push(
      `(EXISTS(SELECT 1 FROM save_occurrences o JOIN subscriptions s ON s.id=o.subscription_id WHERE o.item_id=p.id AND s.owner_id=p.owner_id AND s.source_id IN (SELECT value FROM json_each(?)))
      OR EXISTS(SELECT 1 FROM sources s JOIN contributions d ON d.content_id=p.content_id WHERE s.owner_id=p.owner_id AND s.id IN(SELECT value FROM json_each(?)) AND d.field='source' AND (d.owner_id IS NULL OR d.owner_id=p.owner_id)
      AND d.id=(SELECT preferred.id FROM contributions preferred WHERE preferred.content_id=p.content_id AND preferred.field='source' AND (preferred.owner_id IS NULL OR preferred.owner_id=p.owner_id) ORDER BY CASE WHEN preferred.category='correction' THEN 1 ELSE 0 END DESC,preferred.priority DESC,preferred.created_at,preferred.id LIMIT 1)
      AND (s.url=json_extract(d.value_json,'$.url') OR (s.platform='x' AND s.identity_key='x:'||json_extract(d.value_json,'$.kind')||':'||json_extract(d.value_json,'$.id')))))`
    );
    params.push(JSON.stringify(filters.sourceIds), JSON.stringify(filters.sourceIds));
  }
  if (filters.creator) {
    // The creator name the owner is shown: their correction first, then the usual precedence.
    where.push(`${SHOWN_CREATOR_NAME}=?`);
    params.push(filters.creator);
  }
  if (filters.completed !== undefined)
    where.push(
      `${filters.completed ? '' : 'NOT '}EXISTS(SELECT 1 FROM progress pr WHERE pr.item_id=p.id AND pr.completed_at IS NOT NULL)`
    );
  // Under way: a position to go back to, or marked as started.
  if (filters.started !== undefined)
    where.push(
      `${filters.started ? '' : 'NOT '}EXISTS(SELECT 1 FROM progress pr WHERE pr.item_id=p.id AND (pr.started_at IS NOT NULL OR pr.position>0))`
    );
  if (filters.savedAfter) {
    where.push('p.saved_at>=?');
    params.push(filters.savedAfter);
  }
  if (filters.savedBefore) {
    where.push('p.saved_at<=?');
    params.push(filters.savedBefore);
  }
  if (filters.url) {
    where.push(
      '(c.identity_key=? OR p.id IN (SELECT a.canonical_item_id FROM item_aliases a JOIN personal_items old ON old.id=a.alias_item_id JOIN content_items old_content ON old_content.id=old.content_id WHERE a.owner_id=? AND old_content.identity_key=?))'
    );
    params.push(identify(filters.url).key, owner, identify(filters.url).key);
  }
  return { where, params };
}

function encode(value: unknown) {
  return btoa(JSON.stringify(value));
}
function decode(
  cursor: string,
  signature: string
): { id: string; sort: string | number; tie?: string } {
  try {
    const value = JSON.parse(atob(cursor));
    if (
      value.signature !== signature ||
      typeof value.id !== 'string' ||
      (value.tie !== undefined && typeof value.tie !== 'string') ||
      !['string', 'number'].includes(typeof value.sort)
    )
      throw new Error();
    return value;
  } catch {
    throw new ApiError(422, 'invalid_cursor', 'Cursor is invalid or belongs to a different query');
  }
}

/** The owner's distinct tags on non-deleted items, most used first, then by name. */
export async function listTags(env: Env, owner: string) {
  const tags = await all<{ name: string; count: number }>(
    env.DB,
    `SELECT t.tag AS name,COUNT(*) AS count FROM item_tags t JOIN personal_items p ON p.id=t.item_id
    WHERE p.owner_id=? AND p.status!='deleted' GROUP BY t.tag ORDER BY count DESC,name ASC`,
    owner
  );
  return { tags: tags.map(({ name, count }) => ({ name, count })) };
}

/** What `GET /v1/items?sort=` orders by; `saved` is when it was saved (received, for the inbox). */
export const ITEM_SORTS = [
  'saved',
  'published',
  'opened',
  'finished',
  'title',
  'creator',
  'length',
] as const;
export type ItemSort = (typeof ITEM_SORTS)[number];
/** `newest` and `oldest` are `desc` and `asc`, from when saves only sorted by date. */
export const ITEM_ORDERS = ['newest', 'oldest', 'asc', 'desc'] as const;

/** A name as it is alphabetized: any case, without the quotes and marks it may start with. */
const alphabetical = (value: string) => `NULLIF(LTRIM(LOWER(${value}),' "''“”‘’([#@*'),'')`;
/** Each sort's value for personal item `p`; NULL when it has none, which lists last either way. */
const SORT_VALUES: Record<Exclude<ItemSort, 'saved'>, string> = {
  published: `strftime('%Y-%m-%dT%H:%M:%fZ',${shownField('publishedAt')})`,
  opened: '(SELECT o.opened_at FROM item_opens o WHERE o.item_id=p.id)',
  finished: '(SELECT pr.completed_at FROM progress pr WHERE pr.item_id=p.id)',
  title: alphabetical(shownField('title')),
  creator: alphabetical(SHOWN_CREATOR_NAME),
  length: `NULLIF(CAST(${shownField('durationSeconds')} AS REAL),0)`,
};
const sortCursor = z.object({
  signature: z.string(),
  id: z.string(),
  sort: z.union([z.string(), z.number(), z.null()]),
  tie: z.string(),
});

/** One page of items by a value worked out for every match; equals list newest save first. */
async function sortedPage(
  env: Env,
  sort: Exclude<ItemSort, 'saved'>,
  ascending: boolean,
  { where, params }: ReturnType<typeof filterSql>,
  saved: string,
  signature: string,
  limit: number,
  cursor?: string
) {
  let after = '';
  const afterParams: SqlValue[] = [];
  if (cursor) {
    let at: z.infer<typeof sortCursor>;
    try {
      at = sortCursor.parse(JSON.parse(decodeURIComponent(atob(cursor))));
      if (at.signature !== signature) throw new Error();
    } catch {
      throw new ApiError(
        422,
        'invalid_cursor',
        'Cursor is invalid or belongs to a different query'
      );
    }
    if (at.sort === null) {
      after = 'WHERE sort IS NULL AND (tie,id)<(?,?)';
      afterParams.push(at.tie, at.id);
    } else {
      after = `WHERE sort IS NULL OR sort${ascending ? '>' : '<'}? OR (sort=? AND (tie,id)<(?,?))`;
      afterParams.push(at.sort, at.sort, at.tie, at.id);
    }
  }
  return all<{ id: string; sort: string | number | null; tie: string }>(
    env.DB,
    `WITH listed AS MATERIALIZED (SELECT p.id AS id,${SORT_VALUES[sort]} AS sort,${saved} AS tie
      FROM personal_items p JOIN content_items c ON c.id=p.content_id WHERE ${where.join(' AND ')})
    SELECT id,sort,tie FROM listed ${after} ORDER BY sort IS NULL,sort ${ascending ? 'ASC' : 'DESC'},tie DESC,id DESC LIMIT ?`,
    ...params,
    ...afterParams,
    limit + 1
  );
}

export async function listItems(
  env: Env,
  owner: string,
  filters: Filters,
  limit = 50,
  cursor?: string,
  /** Default: newest first for dates; A to Z and shortest first for the rest. */
  order?: (typeof ITEM_ORDERS)[number],
  options: {
    sort?: ItemSort;
    /** Adds `content.post` to posts (`post-facts.ts`): up to two stored objects read per item. */
    postFacts?: boolean;
    /** Adds `content.readMinutes` to fully retained articles; the text is read, not returned. */
    readMinutes?: boolean;
    /** Adds `total`: every item the filters match, whatever the page. */
    total?: boolean;
  } = {}
) {
  const sort = options.sort ?? 'saved';
  const ascending = order
    ? order === 'oldest' || order === 'asc'
    : ['title', 'creator', 'length'].includes(sort);
  const { where, params } = filterSql(owner, filters);
  const counting = options.total
    ? all<{ total: number }>(
        env.DB,
        `SELECT COUNT(*) AS total FROM personal_items p JOIN content_items c ON c.id=p.content_id WHERE ${where.join(' AND ')}`,
        ...params
      )
    : undefined;
  // The default order stays out of the signature, so cursors handed out before `order` existed
  // still work.
  const signature = await digest(
    canonicalJson({
      owner,
      filters,
      ...(sort !== 'saved' ? { sort, ascending } : ascending ? { order: 'oldest' } : {}),
    })
  );
  const direction = ascending ? 'ASC' : 'DESC';
  // A title or a name can hold any letter, which `btoa` alone refuses.
  const encodePlace = (value: unknown) =>
    sort === 'saved' ? encode(value) : btoa(encodeURIComponent(JSON.stringify(value)));
  const ordering =
    filters.status === 'received'
      ? 'COALESCE(p.ingested_at,p.created_at)'
      : 'COALESCE(p.saved_at,p.created_at)';
  const tie =
    filters.status === 'dismissed'
      ? 'p.id'
      : `CASE WHEN p.legacy_sort_anchor=p.status || ':' || ${ordering}
          THEN COALESCE(p.legacy_sort_id,p.id) ELSE p.id END`;
  let rows: { id: string; sort: string | number | null; tie: string }[];
  if (sort !== 'saved') {
    rows = await sortedPage(
      env,
      sort,
      ascending,
      { where, params },
      ordering,
      signature,
      limit,
      cursor
    );
  } else {
    // Copies: the count above already has its own reading of the filters.
    const paged = [...where];
    const pagedParams = [...params];
    if (cursor) {
      const after = decode(cursor, signature);
      paged.push(`(${ordering},${tie},p.id)${ascending ? '>' : '<'}(?,?,?)`);
      pagedParams.push(after.sort, after.tie ?? after.id, after.id);
    }
    rows = await all<{ id: string; sort: string; tie: string }>(
      env.DB,
      `SELECT p.id,${ordering} AS sort,${tie} AS tie FROM personal_items p JOIN content_items c ON c.id=p.content_id WHERE ${paged.join(' AND ')} ORDER BY sort ${direction},tie ${direction},p.id ${direction} LIMIT ?`,
      ...pagedParams,
      limit + 1
    );
  }
  const page = rows.slice(0, limit);
  let items = await getItems(
    env,
    owner,
    page.map((row) => row.id),
    [...(options.postFacts ? POST_FIELDS : []), ...(options.readMinutes ? ['article'] : [])]
  );
  if (options.postFacts) items = items.map(withPostFacts);
  if (options.readMinutes) items = items.map(withReadMinutes);
  const last = page.at(-1);
  return {
    items,
    nextCursor:
      rows.length > limit && last
        ? encodePlace({ signature, id: last.id, sort: last.sort, tie: last.tie })
        : null,
    ...(counting ? { total: (await counting)[0]?.total ?? 0 } : {}),
  };
}

export async function searchItems(env: Env, owner: string, input: z.infer<typeof searchSchema>) {
  if (input.match === 'instant') return instantSearch(env, owner, input);
  if (input.match !== 'keyword') return rankedSearch(env, owner, input);
  const words = input.query.match(/[\p{L}\p{N}_]+/gu)?.slice(0, 50) ?? [];
  if (!words.length) throw new ApiError(422, 'empty_search', 'Search requires words');
  const ftsQuery = words.map((word) => `"${word.replaceAll('"', '""')}"`).join(' OR ');
  const { where, params } = filterSql(owner, input.filters);
  const signature = await digest(
    canonicalJson({ owner, query: input.query, match: input.match, filters: input.filters })
  );
  const after = input.cursor ? decode(input.cursor, signature) : null;
  const cursorWhere = after ? 'WHERE (rank>? OR (rank=? AND id>?))' : '';
  const rows = await all<{ id: string; rank: number }>(
    env.DB,
    `WITH hits AS MATERIALIZED (
      SELECT d.content_id,d.item_id,bm25(search_fts) AS score FROM search_fts JOIN search_documents d ON d.id=search_fts.rowid
      WHERE search_fts MATCH ? AND (d.owner_id IS NULL OR d.owner_id=?)
    ), ranked AS (
      SELECT p.id,MIN(h.score) AS rank FROM personal_items p JOIN content_items c ON c.id=p.content_id
      JOIN hits h ON h.content_id=p.content_id AND (h.item_id IS NULL OR h.item_id=p.id)
      WHERE ${where.join(' AND ')} GROUP BY p.id
    ) SELECT * FROM ranked ${cursorWhere} ORDER BY rank,id LIMIT ?`,
    ftsQuery,
    owner,
    ...params,
    ...(after ? [after.sort, after.sort, after.id] : []),
    input.limit + 1
  );
  const page = rows.slice(0, input.limit);
  const loaded = await getItems(
    env,
    owner,
    page.map((row) => row.id)
  );
  const items = await Promise.all(
    loaded.map(async (item) => {
      const matches = await all<{
        field: string;
        excerpt: string;
        anchor_json: string | null;
        contribution_id: string | null;
      }>(
        env.DB,
        `SELECT d.field,snippet(search_fts,0,'','',' … ',40) AS excerpt,d.anchor_json,d.contribution_id
      FROM search_fts JOIN search_documents d ON d.id=search_fts.rowid
      WHERE search_fts MATCH ? AND d.content_id=? AND (d.owner_id IS NULL OR d.owner_id=?) AND (d.item_id IS NULL OR d.item_id=?) ORDER BY bm25(search_fts),d.id LIMIT 5`,
        ftsQuery,
        item.content.id,
        owner,
        item.id
      );
      return {
        ...item,
        matches: matches.map((m) => ({
          field: m.field,
          excerpt: m.excerpt,
          contributionId: m.contribution_id,
          ...(m.anchor_json ? JSON.parse(m.anchor_json) : {}),
        })),
      };
    })
  );
  const last = page.at(-1);
  return {
    items,
    nextCursor:
      rows.length > input.limit && last
        ? encode({ signature, id: last.id, sort: last.rank })
        : null,
  };
}

/** Words that say nothing on their own; an instant search leaves them out when it has others. */
const FILLER = new Set(
  'a an and are as at be by for from in is it of on or that the this to with'.split(' ')
);
/** The fields an instant search reads, best first: the item's name, your words, then its text. */
const INSTANT_WEIGHT = `CASE d.field WHEN 'title' THEN 0 WHEN 'creator' THEN 0 WHEN 'source' THEN 0 WHEN 'context' THEN 1 WHEN 'annotation' THEN 1
  WHEN 'topics' THEN 2 WHEN 'summary' THEN 2 WHEN 'description' THEN 3 ELSE 4 END`;
const INSTANT_FIELDS =
  "'title','creator','source','context','annotation','topics','summary','description','article','transcript','thread','chapters'";
/** The ones written as prose, which can be quoted back as evidence. */
const INSTANT_PROSE =
  "'title','creator','context','annotation','summary','description','article','transcript'";

/**
 * The words of a search as someone types it, as FTS5 expressions: whole words, then the last one
 * as the start of a word ("desi" finds "design"). A single letter finds only itself.
 */
export function instantWords(query: string) {
  const all = query.match(/[\p{L}\p{N}_]+/gu) ?? [];
  const ended = /[^\p{L}\p{N}_]$/u.test(query);
  const typed = all.map((word, index) => ({ word, last: index === all.length - 1 && !ended }));
  const telling = typed.filter(
    ({ word, last }) => !(FILLER.has(word.toLowerCase()) || (last && word.length === 1))
  );
  return (telling.length ? telling : typed).slice(0, 8).map(({ word, last }) => ({
    word,
    match: `"${word}"${last && word.length > 1 ? '*' : ''}`,
  }));
}

/**
 * Search as you type: every word must be somewhere in the item, names count before text, and the
 * newest save comes first among equals. No model is asked, so it answers at once.
 */
async function instantSearch(env: Env, owner: string, input: z.infer<typeof searchSchema>) {
  const words = instantWords(input.query);
  if (!words.length) throw new ApiError(422, 'empty_search', 'Search requires words');
  const { where, params } = filterSql(owner, input.filters);
  const signature = await digest(
    canonicalJson({ owner, query: input.query, match: input.match, filters: input.filters })
  );
  const after = input.cursor ? decode(input.cursor, signature) : null;
  // A source is stored as JSON: only its name counts, not its address or keys.
  const rows = await all<{ id: string; rank: number }>(
    env.DB,
    `WITH hits AS MATERIALIZED (
      SELECT w.key AS word,d.content_id,d.item_id,MIN(${INSTANT_WEIGHT}) AS weight
      FROM json_each(?) w CROSS JOIN search_fts JOIN search_documents d ON d.id=search_fts.rowid
      WHERE search_fts MATCH json_extract(w.value,'$.match') AND (d.owner_id IS NULL OR d.owner_id=?) AND d.field IN (${INSTANT_FIELDS})
        AND (d.field!='source' OR (json_valid(d.text) AND json_extract(d.text,'$.name') LIKE '%'||json_extract(w.value,'$.word')||'%'))
      GROUP BY w.key,d.content_id,d.item_id
    ), found AS (
      SELECT p.id,h.word,MIN(h.weight) AS weight,COALESCE(p.saved_at,p.created_at) AS at
      FROM personal_items p JOIN content_items c ON c.id=p.content_id
      JOIN hits h ON h.content_id=p.content_id AND (h.item_id IS NULL OR h.item_id=p.id)
      WHERE ${where.join(' AND ')} GROUP BY p.id,h.word
    ), ranked AS (
      SELECT id,SUM(weight)-COALESCE(julianday(MAX(at)),0)/10000000.0 AS rank FROM found GROUP BY id HAVING COUNT(*)=?
    ) SELECT * FROM ranked ${after ? 'WHERE (rank>? OR (rank=? AND id>?))' : ''} ORDER BY rank,id LIMIT ?`,
    JSON.stringify(words),
    owner,
    ...params,
    words.length,
    ...(after ? [after.sort, after.sort, after.id] : []),
    input.limit + 1
  );
  const page = rows.slice(0, input.limit);
  const loaded = await getItems(
    env,
    owner,
    page.map((row) => row.id)
  );
  const anyWord = words.map(({ match }) => match).join(' OR ');
  const items = await Promise.all(
    loaded.map(async (item) => ({
      ...item,
      matches: (
        await all<{ field: string; excerpt: string; contribution_id: string | null }>(
          env.DB,
          `SELECT d.field,snippet(search_fts,0,'','','…',16) AS excerpt,d.contribution_id
          FROM search_fts JOIN search_documents d ON d.id=search_fts.rowid
          WHERE search_fts MATCH ? AND d.content_id=? AND (d.owner_id IS NULL OR d.owner_id=?) AND (d.item_id IS NULL OR d.item_id=?) AND d.field IN (${INSTANT_PROSE})
          ORDER BY ${INSTANT_WEIGHT},bm25(search_fts),d.id LIMIT 3`,
          anyWord,
          item.content.id,
          owner,
          item.id
        )
      ).map((m) => ({ field: m.field, excerpt: m.excerpt, contributionId: m.contribution_id })),
    }))
  );
  const last = page.at(-1);
  return {
    items,
    nextCursor:
      rows.length > input.limit && last
        ? encode({ signature, id: last.id, sort: last.rank })
        : null,
  };
}

async function rankedSearch(env: Env, owner: string, input: z.infer<typeof searchSchema>) {
  const signature = await digest(
    canonicalJson({ owner, query: input.query, match: input.match, filters: input.filters })
  );
  const { where, params } = filterSql(owner, input.filters);
  let sessionId: string;
  let offset = 0;
  let results: SemanticHit[];
  if (input.cursor) {
    let cursor: { sessionId: string; offset: number };
    try {
      cursor = z
        .object({ sessionId: z.string(), offset: z.number().int().nonnegative() })
        .parse(JSON.parse(atob(input.cursor)));
    } catch {
      throw new ApiError(422, 'invalid_cursor', 'Invalid search cursor');
    }
    sessionId = cursor.sessionId;
    offset = cursor.offset;
    results = await loadSearchSession(env, owner, signature, sessionId);
  } else {
    const eligible = await all<{ id: string }>(
      env.DB,
      `SELECT p.id FROM personal_items p JOIN content_items c ON c.id=p.content_id WHERE ${where.join(' AND ')} ORDER BY p.id`,
      ...params
    );
    const semantic = await semanticCandidates(
      env,
      owner,
      input.query,
      eligible.map((row) => row.id)
    );
    results = semantic.map((hit) => ({ ...hit, matchedBy: ['semantic'] }));
    if (input.match === 'hybrid') {
      const words = input.query.match(/[\p{L}\p{N}_]+/gu)?.slice(0, 50) ?? [];
      if (words.length) {
        const ftsQuery = words.map((word) => `"${word.replaceAll('"', '""')}"`).join(' OR ');
        const keyword = await all<{ id: string; documentId: number; score: number }>(
          env.DB,
          `WITH hits AS MATERIALIZED (
          SELECT d.id AS document_id,d.content_id,d.item_id,bm25(search_fts) AS score FROM search_fts JOIN search_documents d ON d.id=search_fts.rowid WHERE search_fts MATCH ? AND (d.owner_id IS NULL OR d.owner_id=?)
        ), ranked AS (
          SELECT p.id,h.document_id AS documentId,h.score,ROW_NUMBER() OVER(PARTITION BY p.id ORDER BY h.score,h.document_id) AS n
          FROM personal_items p JOIN content_items c ON c.id=p.content_id JOIN hits h ON h.content_id=p.content_id AND (h.item_id IS NULL OR h.item_id=p.id)
          WHERE ${where.join(' AND ')}
        ) SELECT id,documentId,score FROM ranked WHERE n=1 ORDER BY score,id LIMIT 1000`,
          ftsQuery,
          owner,
          ...params
        );
        const fused = new Map<string, SemanticHit>();
        results.forEach((hit, index) => fused.set(hit.id, { ...hit, score: 1 / (60 + index + 1) }));
        keyword.forEach((hit, index) => {
          const existing = fused.get(hit.id);
          fused.set(hit.id, {
            id: hit.id,
            documentId: hit.documentId,
            score: (existing?.score ?? 0) + 1 / (60 + index + 1),
            matchedBy: existing ? ['keyword', 'semantic'] : ['keyword'],
          });
        });
        results = [...fused.values()].sort((a, b) => b.score - a.score || a.id.localeCompare(b.id));
      }
    }
    results = results.slice(0, 1000);
    sessionId = await saveSearchSession(env, owner, signature, results);
  }
  const page = results.slice(offset, offset + input.limit);
  const stillAllowed = page.length
    ? await all<{ id: string }>(
        env.DB,
        `SELECT p.id FROM personal_items p JOIN content_items c ON c.id=p.content_id WHERE ${where.join(' AND ')} AND p.id IN (SELECT value FROM json_each(?))`,
        ...params,
        JSON.stringify(page.map((hit) => hit.id))
      )
    : [];
  const loaded = await loadItems(
    env,
    owner,
    stillAllowed.map((row) => row.id)
  );
  const items = [];
  for (const hit of page) {
    if (!stillAllowed.some((row) => row.id === hit.id)) continue;
    const evidence = await semanticEvidence(env, owner, hit);
    if (!evidence) continue;
    try {
      const item = loaded.get(hit.id) ?? (await getItem(env, owner, hit.id));
      items.push({ ...item, score: hit.score, matches: [evidence] });
    } catch (error) {
      if (!(error instanceof ApiError && error.status === 404)) throw error;
    }
  }
  const pending = await all<{ count: number }>(
    env.DB,
    `SELECT COUNT(*) AS count FROM index_requests r JOIN personal_items p ON p.id=r.item_id WHERE p.owner_id=? AND p.status!='deleted' AND r.requested_revision>r.indexed_revision`,
    owner
  );
  return {
    items,
    nextCursor:
      offset + input.limit < results.length
        ? encode({ sessionId, offset: offset + input.limit })
        : null,
    resultWindow: 1000,
    index: { pendingItems: pending[0]?.count ?? 0, eventuallyConsistent: true },
  };
}

export async function material(env: Env, owner: string, itemId: string, field: string) {
  const item = await getItem(env, owner, itemId, [field]);
  const content = item.content as Record<string, unknown>;
  if (Object.hasOwn(content, field))
    return { field, value: content[field], provenance: item.enrichment.fields[field] };
  const component = item.enrichment.components.find((c) => c.component === field);
  throw new ApiError(
    component?.status === 'pending' || component?.status === 'processing' ? 409 : 404,
    'material_unavailable',
    `No accessible ${field} is available`,
    { status: component?.status ?? 'unavailable', reasonCode: component?.reasonCode ?? null }
  );
}
