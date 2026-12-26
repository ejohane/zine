import { activityStatement, type ActivitySource } from './activity';
import { z } from 'zod4';
import { ApiError, all, id, now, operationGeneration, stmt } from './lib';
import { shownFieldsFor, type ContributionRow, type Item } from './items';
import { filterSchema, filterSql } from './query';
import { isPost, postFacts } from './post-facts';
import type { Env } from './types';

export const homeFilters = filterSchema.parse({
  status: 'saved',
  archived: false,
  completed: false,
  types: ['article', 'podcast_episode', 'video', 'post'],
});

/** Ids one collection may hold: the cards it shows first, then its backlog, in order. */
export const HOME_COLLECTION_IDS = 20;
/** Unique ids one edition may hold across all its collections. */
export const HOME_EDITION_IDS = 120;
/** Cards one collection shows; later eligible ids wait as its backlog. */
export const HOME_COLLECTION_CARDS = 4;
/**
 * Cards a `grid` collection shows: pages of `HOME_GRID_PAGE` compact cells (two columns, three
 * rows) that the reader swipes between (Erik, 17 Dec 2026).
 */
export const HOME_GRID_CARDS = 12;
export const HOME_GRID_PAGE = 6;
/**
 * How a collection is drawn. `spotlight` (the default, left out when stored): a big card beside
 * a list of three. `grid`: a tight two-column, three-row grid of small cards in swipeable pages.
 */
export const homeLayoutSchema = z.enum(['spotlight', 'grid']);
export type HomeLayout = z.infer<typeof homeLayoutSchema>;
const shownCards = (layout: HomeLayout | undefined) =>
  layout === 'grid' ? HOME_GRID_CARDS : HOME_COLLECTION_CARDS;
export const HOME_RESUME_CARDS = 6;
export const HOME_RECENT_CARDS = 5;

export const homeDraftSchema = z
  .object({
    leadBeforeRecent: z.boolean(),
    collections: z
      .array(
        z
          .object({
            title: z.string().trim().min(1).max(100),
            itemIds: z
              .array(z.string().regex(/^itm_[a-f0-9]+$/))
              .min(2)
              .max(HOME_COLLECTION_IDS),
            layout: homeLayoutSchema.optional(),
          })
          .strict()
      )
      .max(12),
  })
  .strict()
  .refine((draft) => {
    const ids = draft.collections.flatMap((collection) => collection.itemIds);
    return ids.length <= HOME_EDITION_IDS && new Set(ids).size === ids.length;
  }, `An edition can contain at most ${HOME_EDITION_IDS} unique item ids`);

/** The longest collection title a new edition may carry. */
export const HOME_TITLE_LENGTH = 90;
/** Why a collection title is not plain enough for a new edition, or undefined when it is. */
export function homeTitleProblem(title: string) {
  if (title.trim().length > HOME_TITLE_LENGTH)
    return `Keep titles to ${HOME_TITLE_LENGTH} characters or fewer`;
  if (/\p{Extended_Pictographic}/u.test(title)) return 'Titles carry no emoji';
  if (/[\u2013\u2014]|\s--\s/.test(title)) return 'Titles carry no em or en dashes';
  return undefined;
}

/**
 * A draft as an agent or client sends it: the stored shape plus plain titles. Stored editions
 * are read with `homeDraftSchema` alone, so an edition published before a title rule still reads.
 */
export const homeDraftInputSchema = homeDraftSchema.superRefine((draft, context) => {
  draft.collections.forEach(({ title }, index) => {
    const problem = homeTitleProblem(title);
    if (problem)
      context.addIssue({ code: 'custom', path: ['collections', index, 'title'], message: problem });
  });
});

export const homePublishSchema = z
  .object({
    expectedEditionId: z.string().nullable(),
    draft: homeDraftInputSchema,
  })
  .strict();

export type HomeDraft = z.infer<typeof homeDraftSchema>;
export type HomeCard = ReturnType<typeof homeCard>;
type CardSource = Pick<Item, 'id' | 'status' | 'archived' | 'savedAt' | 'progress' | 'content'> & {
  enrichment: Pick<Item['enrichment'], 'fields'>;
};
type Edition = { id: string; generatedAt: string; draft: HomeDraft };

type Post = { id?: string; text?: string; author_id?: string };
type Thread = { selectedId?: string; posts?: Post[] };
const words = (text: string) => text.split(/\s+/).filter(Boolean).length;
/** Minutes to read a fully retained article; undefined for other types or partial text. */
export function readingMinutes(
  type: unknown,
  article: { text?: string; coverage?: string } | undefined
) {
  return type === 'article' && article?.text && article.coverage !== 'partial'
    ? Math.max(1, Math.ceil(words(article.text) / 230))
    : undefined;
}

// Opening text for a card: whole paragraphs while they fit, then whole sentences, never mid-word.
export function openingText(text: string, limit = 700) {
  const paragraphs = text
    .split(/\n\s*\n|\r?\n(?=\s*\S)/)
    .map((paragraph) => paragraph.replace(/\s+/g, ' ').trim())
    .filter(Boolean);
  const kept: string[] = [];
  let length = 0;
  for (const paragraph of paragraphs) {
    const room = limit - length - (kept.length ? 2 : 0);
    if (paragraph.length <= room) {
      kept.push(paragraph);
      length += paragraph.length + (kept.length > 1 ? 2 : 0);
      continue;
    }
    if (room < 80 && kept.length) break;
    const sentences = paragraph.match(/[^.!?]+[.!?]+["'”’)\]]*\s*|[^.!?]+$/g) ?? [paragraph];
    let cut = '';
    for (const sentence of sentences) {
      if ((cut + sentence).trim().length > room) break;
      cut += sentence;
    }
    if (!cut.trim()) {
      const slice = paragraph.slice(0, room - 1);
      cut = slice.slice(0, Math.max(slice.lastIndexOf(' '), 1)) + '…';
    }
    kept.push(cut.trim());
    break;
  }
  return kept.join('\n\n') || undefined;
}

/** How much opening text the bookmark page shows beside an article's hero. */
export const PAGE_PREVIEW_LIMIT = 1200;

/**
 * The single-item read's reading facts, as the Home card names them: `content.readMinutes` for
 * a fully retained article, and `content.preview`, its opening paragraphs, for any retained
 * article text. The article itself stays out unless it was asked for (`keepArticle`).
 */
export function withReadingFacts<T extends { content: Record<string, unknown> }>(
  item: T,
  keepArticle: boolean
): T {
  const { article, ...rest } = item.content;
  const retained = article as { text?: string; coverage?: string } | undefined;
  const readMinutes = readingMinutes(item.content.type, retained);
  const preview =
    item.content.type === 'article' && retained?.text
      ? openingText(retained.text, PAGE_PREVIEW_LIMIT)
      : undefined;
  return {
    ...item,
    content: {
      ...(keepArticle && article !== undefined ? item.content : rest),
      ...(preview ? { preview } : {}),
      ...(readMinutes ? { readMinutes } : {}),
    },
  };
}

function threadParts(thread: Thread | undefined) {
  const posts = thread?.posts ?? [];
  const selected = posts.find((post) => post.id === thread?.selectedId) ?? posts[0];
  if (!selected?.text) return {};
  const authored = posts.filter(
    (post) => post.author_id && post.author_id === selected.author_id && post.text
  );
  // The author's own posts in the conversation, starting at the saved post.
  const from = Math.max(0, authored.indexOf(selected));
  const run = authored.length ? authored.slice(from) : [selected];
  return { text: run.map((post) => post.text).join('\n\n'), count: run.length };
}

/**
 * A Home card: what a feed card shows, plus what the bookmark page's hero opens with, named as on
 * the item (`status`, `archived`, `content.description`, `content.publishedAt`). Its
 * `enrichment.fields` holds only `thread`, when the item keeps a conversation, as on the item.
 */
export function homeCard(item: CardSource) {
  const { id, status, archived, savedAt, progress, content } = item;
  const {
    url,
    platform,
    type,
    title,
    thumbnail,
    creator,
    creatorImageUrl,
    durationSeconds,
    summary,
    publishedAt,
  } = content;
  const article = content.article as { text?: string; coverage?: string } | undefined;
  const thread = threadParts(content.thread as Thread | undefined);
  const description = typeof content.description === 'string' ? content.description : undefined;
  const source = article?.text || thread.text || summary || description;
  const preview = typeof source === 'string' ? openingText(source) : undefined;
  const readMinutes = readingMinutes(type, article);
  const threadField = item.enrichment.fields.thread;
  return {
    id,
    status,
    archived,
    savedAt,
    progress,
    content: {
      url,
      platform,
      type,
      title,
      thumbnail,
      creator,
      creatorImageUrl,
      durationSeconds,
      summary,
      description: content.description,
      publishedAt,
      ...(preview ? { preview } : {}),
      ...(readMinutes ? { readMinutes } : {}),
      ...(thread.count && thread.count > 1 ? { threadPosts: thread.count } : {}),
      ...(isPost(type) ? { post: postFacts(content) } : {}),
    },
    enrichment: { fields: threadField ? { thread: threadField } : {} },
  };
}

/** Saves older than this many days, never started, can resurface in "The ones that got away". */
export const MISSED_AFTER_DAYS = 120;
export const MISSED_CARDS = 10;
const MISSED_MINIMUM = 3;
const MISSED_POOL = 2000;

/** cyrb53: a small, fast, deterministic 53-bit string hash. Not for security. */
function cyrb53(text: string) {
  let h1 = 0xdeadbeef;
  let h2 = 0x41c6ce57;
  for (let index = 0; index < text.length; index++) {
    const code = text.charCodeAt(index);
    h1 = Math.imul(h1 ^ code, 2654435761);
    h2 = Math.imul(h2 ^ code, 1597334677);
  }
  h1 = Math.imul(h1 ^ (h1 >>> 16), 2246822507) ^ Math.imul(h2 ^ (h2 >>> 13), 3266489909);
  h2 = Math.imul(h2 ^ (h2 >>> 16), 2246822507) ^ Math.imul(h1 ^ (h1 >>> 13), 3266489909);
  return 4294967296 * (2097151 & h2) + (h1 >>> 0);
}

/**
 * The order "The ones that got away" offers candidates in on one UTC day. Each id is scored on its own
 * (owner, day, id), so removing one candidate does not reshuffle the others, every read on the
 * same day agrees, and the next day draws a different selection.
 */
export function missedOrder(owner: string, day: string, ids: readonly string[]) {
  return ids
    .map((itemId) => ({ itemId, score: cyrb53(`${owner}\u0000${day}\u0000${itemId}`) }))
    .sort((a, b) => a.score - b.score || (a.itemId < b.itemId ? -1 : 1))
    .map(({ itemId }) => itemId);
}

type SectionKind = 'resume' | 'recent' | 'collection' | 'missed';
/** A section's ids before any card is loaded; `backlog` only on collections. */
export type PlannedSection = {
  id: string;
  kind: SectionKind;
  title: string;
  itemIds: string[];
  backlog?: number;
  /** Only on collections drawn as something other than the default spotlight. */
  layout?: HomeLayout;
};

/**
 * Which ids each feed section shows, decided from ids alone so only shown cards are loaded.
 * Live ids come from queries that already apply the Home rules; `eligible` holds the edition ids
 * that currently meet them. Sections fill in order and an id
 * is shown once: Recently opened, then Just saved, then each collection. A collection shows its
 * first `HOME_COLLECTION_CARDS` (`HOME_GRID_CARDS` for a grid) eligible ids not shown above; the rest of its eligible ids are
 * its backlog and move up as shown ones are finished, archived or removed. A collection with
 * fewer than two such ids is omitted.
 */
export function planHome(
  edition: Edition | null,
  resumeIds: readonly string[],
  recentIds: readonly string[],
  eligible: ReadonlySet<string> = new Set()
) {
  const sections: PlannedSection[] = [];
  const used = new Set<string>();
  const open = (ids: readonly string[]) => [...new Set(ids)].filter((itemId) => !used.has(itemId));
  function append(section: PlannedSection, minimum: number) {
    if (section.itemIds.length < minimum) return;
    for (const itemId of section.itemIds) used.add(itemId);
    sections.push(section);
  }
  append(
    {
      id: 'resume',
      kind: 'resume',
      title: 'Recently opened',
      itemIds: open(resumeIds).slice(0, HOME_RESUME_CARDS),
    },
    1
  );
  append(
    {
      id: 'recent',
      kind: 'recent',
      title: 'Just saved',
      itemIds: open(recentIds).slice(0, HOME_RECENT_CARDS),
    },
    1
  );
  edition?.draft.collections.forEach(({ title, itemIds, layout }) => {
    const waiting = open(itemIds).filter((itemId) => eligible.has(itemId));
    const shown = shownCards(layout);
    append(
      {
        id: `${edition.id}-${itemIds[0]}`,
        kind: 'collection',
        title,
        itemIds: waiting.slice(0, shown),
        backlog: Math.max(0, waiting.length - shown),
        ...(layout && layout !== 'spotlight' ? { layout } : {}),
      },
      2
    );
  });
  // Keep the two live sections in predictable positions while giving the lead collection
  // the first editorial slot. Resolve duplicates in live-section order before moving it.
  const firstEditorialItem = edition?.draft.collections[0]?.itemIds[0];
  const lead = sections.findIndex(
    (section) => section.id === `${edition?.id}-${firstEditorialItem}`
  );
  const recentIndex = sections.findIndex((section) => section.kind === 'recent');
  if (edition?.draft.leadBeforeRecent && recentIndex >= 0 && lead > recentIndex)
    sections.splice(recentIndex, 0, ...sections.splice(lead, 1));
  return sections;
}

export function assembleHome(
  edition: Edition | null,
  plan: readonly PlannedSection[],
  cards: ReadonlyMap<string, HomeCard>,
  missed: HomeCard[] = []
) {
  const sections: {
    id: string;
    kind: SectionKind;
    title: string;
    cards: HomeCard[];
    backlog?: number;
    layout?: HomeLayout;
  }[] = [];
  const used = new Set<string>();
  for (const { itemIds, backlog, ...section } of plan) {
    // A card can only be missing here if it changed between this read's queries.
    const shown = itemIds.flatMap((itemId) => {
      const card = cards.get(itemId);
      return card && !used.has(itemId) ? [card] : [];
    });
    const live = section.kind === 'resume' ? shown.filter(started) : shown;
    if (live.length < (section.kind === 'collection' ? 2 : 1)) continue;
    for (const card of live) used.add(card.id);
    sections.push({
      ...section,
      cards: live,
      ...(section.kind === 'collection' ? { backlog: backlog ?? 0 } : {}),
    });
  }
  // A rail of older saves, always last, without repeating a card shown above.
  const rail = [...new Map(missed.map((card) => [card.id, card])).values()]
    .filter((card) => !used.has(card.id) && !started(card))
    .slice(0, MISSED_CARDS);
  if (rail.length >= MISSED_MINIMUM)
    sections.push({ id: 'missed', kind: 'missed', title: 'The ones that got away', cards: rail });
  return { editionId: edition?.id ?? null, generatedAt: edition?.generatedAt ?? null, sections };
}

const started = (card: HomeCard) => (card.progress.position ?? 0) > 0;

export function eligibleForHome(item: Item) {
  return (
    item.status === 'saved' &&
    !item.archived &&
    !item.progress.completedAt &&
    homeFilters.types!.includes(item.content.type)
  );
}

/**
 * What an edition may hold: the Home rules (`homeFilters`) on open saves, and also items waiting
 * from a followed source (received: starter items and Inbox arrivals), which is what a new
 * reader's starter edition is built from (docs/starter-edition.md). Live sections and the archive
 * rail stay saves only. A received card shows the reader a save button; opening it saves it.
 */
export function editionFilterSql(owner: string) {
  const sql = filterSql(owner, homeFilters);
  const at = sql.where.indexOf('p.status=?');
  sql.where[at] = "(p.status=? OR p.status='received')";
  return sql;
}

type HomeRow = {
  id: string;
  status: Item['status'];
  archived: number;
  saved_at: string | null;
  content_id: string;
  content_type: string | null;
  canonical_url: string;
  platform: string;
  kind: string;
  position: number | null;
  unit: string | null;
  completed_at: string | null;
  started_at: string | null;
  progress_updated_at: string | null;
};

/**
 * The given ids that currently meet the Home rules (the `homeFilters` predicate, the same one
 * `eligibleForHome` applies to a loaded item), with what a card needs besides contributions.
 * One owner-scoped statement. `CROSS JOIN` keeps the id list as the outer loop, so each id is a
 * point lookup on the (owner_id, id) index instead of a scan of the owner's saves.
 */
async function homeRows(env: Env, owner: string, ids: readonly string[]) {
  if (!ids.length) return new Map<string, HomeRow>();
  const { where, params } = editionFilterSql(owner);
  const rows = await all<HomeRow>(
    env.DB,
    `
    SELECT p.id,p.status,p.archived,p.saved_at,p.content_id,p.content_type,c.canonical_url,c.platform,c.kind,
      pr.position,pr.unit,pr.completed_at,pr.started_at,pr.updated_at AS progress_updated_at
    FROM json_each(?) j CROSS JOIN personal_items p JOIN content_items c ON c.id=p.content_id
    LEFT JOIN progress pr ON pr.item_id=p.id
    WHERE p.id=j.value AND ${where.join(' AND ')}`,
    JSON.stringify([...new Set(ids)]),
    ...params
  );
  return new Map(rows.map((row) => [row.id, row]));
}

/**
 * Cards for any of the owner's items that still exist, in any state, keyed by id. Zines use it:
 * unlike Home, a zine may hold archived, finished or inbox items.
 */
export async function itemCards(env: Env, owner: string, ids: readonly string[]) {
  if (!ids.length) return new Map<string, HomeCard>();
  const rows = await all<HomeRow>(
    env.DB,
    `
    SELECT p.id,p.status,p.archived,p.saved_at,p.content_id,p.content_type,c.canonical_url,c.platform,c.kind,
      pr.position,pr.unit,pr.completed_at,pr.started_at,pr.updated_at AS progress_updated_at
    FROM json_each(?) j CROSS JOIN personal_items p JOIN content_items c ON c.id=p.content_id
    LEFT JOIN progress pr ON pr.item_id=p.id
    WHERE p.id=j.value AND p.owner_id=? AND p.status!='deleted'`,
    JSON.stringify([...new Set(ids)]),
    owner
  );
  return homeCards(env, owner, rows);
}

/** What Pick for me may show when no `type` is asked for: everything a client can draw as a card. */
export const PICK_TYPES = [
  'article',
  'book',
  'podcast_episode',
  'post',
  'thread',
  'unknown',
  'video',
];
/** Most ids a pick may be told it has already shown. */
export const HOME_PICK_SEEN = 100;

const csv = (value: string | undefined) => value?.split(',').filter(Boolean);
export const homePickQuerySchema = z
  .object({
    type: z
      .string()
      .optional()
      .transform(csv)
      .pipe(z.array(z.string().max(100)).max(30).optional()),
    seen: z
      .string()
      .optional()
      .transform(csv)
      .pipe(
        z
          .array(z.string().regex(/^itm_[a-f0-9]+$/))
          .max(HOME_PICK_SEEN)
          .optional()
      ),
  })
  .strict();

/**
 * "Pick for me": one open save at random, of the given types, never a finished or archived one.
 * `seen` holds the ids already shown, oldest first. Anything not seen comes first, at random; once
 * all have been seen they come round again, the one shown longest ago first. `total` counts every
 * save it could have picked from. One owner-scoped statement, then one card.
 */
export async function pickForMe(
  env: Env,
  owner: string,
  { type, seen = [] }: z.infer<typeof homePickQuerySchema>
) {
  const { where, params } = filterSql(
    owner,
    filterSchema.parse({
      status: 'saved',
      archived: false,
      completed: false,
      types: type?.length ? type : PICK_TYPES,
    })
  );
  const [row] = await all<{ id: string; total: number }>(
    env.DB,
    `
    SELECT p.id,COUNT(*) OVER () AS total
    FROM personal_items p JOIN content_items c ON c.id=p.content_id
    LEFT JOIN (SELECT value AS id,MAX(key) AS place FROM json_each(?) GROUP BY value) s ON s.id=p.id
    WHERE ${where.join(' AND ')}
    ORDER BY COALESCE(s.place,-1),RANDOM() LIMIT 1`,
    JSON.stringify(seen),
    ...params
  );
  const card = row && (await itemCards(env, owner, [row.id])).get(row.id);
  return { card: card ?? null, total: row?.total ?? 0 };
}

const CARD_FIELDS = ['article', 'thread'];
/** Large fields a card never reads; their inline values are not fetched. */
const UNUSED_LARGE_FIELDS = ['transcript', 'raw', 'members', 'structuredData'];

/**
 * Cards for eligible rows, built as `getItem` builds the item: the same visible contributions in
 * the same precedence, loaded for all rows in one statement, and creator records for all cards in
 * one read. Per card, only article/thread artifacts stored in R2 are read separately.
 */
async function homeCards(
  env: Env,
  owner: string,
  rows: readonly HomeRow[],
  include: readonly string[] = CARD_FIELDS
) {
  if (!rows.length) return new Map<string, HomeCard>();
  // Large fields this read will not show are never fetched inline.
  const skipped = [
    ...UNUSED_LARGE_FIELDS,
    ...CARD_FIELDS.filter((field) => !include.includes(field)),
  ];
  const contributions = await all<ContributionRow>(
    env.DB,
    `SELECT id,content_id,field,artifact_key,owner_id,provenance_json,category,contributor,priority,
      created_at,updated_at,
      CASE WHEN field IN (SELECT value FROM json_each(?)) THEN NULL ELSE value_json END AS value_json
    FROM contributions
    WHERE content_id IN (SELECT value FROM json_each(?)) AND (owner_id IS NULL OR owner_id=?)
    ORDER BY content_id,CASE WHEN category='correction' AND owner_id=? THEN 1 ELSE 0 END DESC,
      priority DESC,created_at ASC,id ASC`,
    JSON.stringify(skipped),
    JSON.stringify([...new Set(rows.map((row) => row.content_id))]),
    owner,
    owner
  );
  const byContent = new Map<string, ContributionRow[]>();
  for (const contribution of contributions) {
    const list = byContent.get(contribution.content_id) ?? [];
    list.push(contribution);
    byContent.set(contribution.content_id, list);
  }
  const shown = await shownFieldsFor(
    env,
    rows.map((row) => ({ content: row, contributions: byContent.get(row.content_id) ?? [] })),
    include
  );
  return new Map(
    rows.map((row, index) => {
      const { fields, selected } = shown[index];
      const card = homeCard({
        id: row.id,
        status: row.status,
        archived: !!row.archived,
        savedAt: row.saved_at,
        progress: {
          position: row.position,
          unit: row.unit,
          completedAt: row.completed_at,
          startedAt: row.started_at,
          updatedAt: row.progress_updated_at,
        },
        content: {
          id: row.content_id,
          url: row.canonical_url,
          platform: row.platform,
          type: row.content_type ?? row.kind,
          ...fields,
        },
        enrichment: { fields: selected },
      });
      return [row.id, card] as const;
    })
  );
}

async function liveIds(env: Env, owner: string, resume: boolean) {
  const { where, params } = filterSql(owner, homeFilters);
  const order = resume
    ? 'pr.updated_at DESC,p.id DESC'
    : 'COALESCE(p.saved_at,p.created_at) DESC,p.id DESC';
  if (resume) where.push('pr.position>0');
  const rows = await all<{ id: string }>(
    env.DB,
    `
    SELECT p.id FROM personal_items p JOIN content_items c ON c.id=p.content_id
    ${resume ? 'JOIN progress pr ON pr.item_id=p.id' : ''}
    WHERE ${where.join(' AND ')} ORDER BY ${order} LIMIT ?`,
    ...params,
    // Just saved skips cards Recently opened shows, so it reads enough to fill after them.
    resume ? HOME_RESUME_CARDS : HOME_RESUME_CARDS + HOME_RECENT_CARDS
  );
  return rows.map((row) => row.id);
}

/**
 * Ids of open Home-eligible saves older than the cutoff that were never started. The owner's
 * saved-browse index bounds the scan to this owner's saves before the cutoff; the newest
 * `MISSED_POOL` of them form the pool (the recent past is likelier to still matter than the
 * oldest corner of a large import), and the daily ranking happens in the Worker.
 */
async function missedPool(env: Env, owner: string, cutoff: string) {
  const { where, params } = filterSql(owner, homeFilters);
  where.push(
    'COALESCE(p.saved_at,p.created_at)<?',
    'NOT EXISTS(SELECT 1 FROM progress pr WHERE pr.item_id=p.id AND pr.position>0)'
  );
  const rows = await all<{ id: string }>(
    env.DB,
    `
    SELECT p.id FROM personal_items p JOIN content_items c ON c.id=p.content_id
    WHERE ${where.join(' AND ')}
    ORDER BY COALESCE(p.saved_at,p.created_at) DESC,p.id DESC LIMIT ?`,
    ...params,
    cutoff,
    MISSED_POOL
  );
  return rows.map((row) => row.id);
}

/**
 * How much the library holds, for clients that label their filters with numbers: open saves by
 * content type, and what is waiting in the inbox.
 */
async function libraryCounts(env: Env, owner: string) {
  const { results } = await stmt(
    env.DB,
    `SELECT status,COALESCE(content_type,'unknown') AS type,COUNT(*) AS count FROM personal_items
     WHERE owner_id=? AND (status='saved' OR (status='received' AND starter=0)) AND archived=0
     GROUP BY status,type`,
    owner
  ).all<{ status: string; type: string; count: number }>();
  const counts = { saved: 0, inbox: 0, savedByType: {} as Record<string, number> };
  for (const { status, type, count } of results) {
    if (status === 'received') counts.inbox += count;
    else {
      counts.saved += count;
      counts.savedByType[type] = count;
    }
  }
  return counts;
}

async function currentEdition(env: Env, owner: string): Promise<Edition | null> {
  const row = await stmt(
    env.DB,
    'SELECT id,generated_at,sections_json FROM home_editions WHERE owner_id=?',
    owner
  ).first<{ id: string; generated_at: string; sections_json: string }>();
  return row
    ? {
        id: row.id,
        generatedAt: row.generated_at,
        draft: homeDraftSchema.parse(JSON.parse(row.sections_json)),
      }
    : null;
}

/**
 * One Home read: five independent statements, one eligibility statement over every candidate id
 * (live, edition and archive rail), then cards for the shown ids only (one contributions
 * statement and one creator-record read). Backlog ids are checked but never loaded.
 */
export async function getHome(env: Env, owner: string, preview?: HomeDraft, at: Date = new Date()) {
  const cutoff = new Date(at.getTime() - MISSED_AFTER_DAYS * 86_400_000).toISOString();
  const [stored, resumeIds, recentIds, counts, poolIds] = await Promise.all([
    preview ? null : currentEdition(env, owner),
    liveIds(env, owner, true),
    liveIds(env, owner, false),
    libraryCounts(env, owner),
    missedPool(env, owner, cutoff),
  ]);
  const edition = preview
    ? { id: 'preview', generatedAt: at.toISOString(), draft: preview }
    : stored;
  const editionIds = edition?.draft.collections.flatMap((collection) => collection.itemIds) ?? [];
  // Live sections come first and do not depend on the edition, so the rail's candidates are known
  // before eligibility is read. The rail never takes an edition id, shown or waiting in a
  // backlog, nor a live card; an id a live query read but does not show stays available.
  const liveShown = planHome(null, resumeIds, recentIds).flatMap((section) => section.itemIds);
  const excluded = new Set([...editionIds, ...liveShown]);
  const missedIds = missedOrder(owner, at.toISOString().slice(0, 10), poolIds)
    .filter((itemId) => !excluded.has(itemId))
    .slice(0, MISSED_CARDS);
  const rows = await homeRows(env, owner, [...liveShown, ...editionIds, ...missedIds]);
  const plan = planHome(edition, resumeIds, recentIds, new Set(rows.keys()));
  const shownIds = new Set([...plan.flatMap((section) => section.itemIds), ...missedIds]);
  const cards = await homeCards(
    env,
    owner,
    [...shownIds].flatMap((itemId) => rows.get(itemId) ?? [])
  );
  return {
    ...assembleHome(
      edition,
      plan,
      cards,
      missedIds.flatMap((itemId) => cards.get(itemId) ?? [])
    ),
    counts,
  };
}

export async function publishHome(
  env: Env,
  owner: string,
  { draft, expectedEditionId }: z.infer<typeof homePublishSchema>,
  source?: ActivitySource
) {
  const epoch = await operationGeneration(env, owner);
  const editionId = id('hed');
  const timestamp = now();
  const { where, params } = editionFilterSql(owner);
  const ids = draft.collections.flatMap((collection) => collection.itemIds);
  // Check current ownership, lifecycle, and compare-and-swap in the same write. Each draft id is
  // a point lookup (see homeRows); the schema guarantees the ids are unique.
  const result = await stmt(
    env.DB,
    `
    INSERT INTO home_editions(owner_id,id,generated_at,sections_json)
    SELECT ?,?,?,?
    WHERE (SELECT id FROM home_editions WHERE owner_id=?) IS ?
      AND COALESCE((SELECT generation FROM owner_generations WHERE owner_id=?),0)=?
      AND (SELECT count(*) FROM json_each(?) j CROSS JOIN personal_items p
        JOIN content_items c ON c.id=p.content_id WHERE p.id=j.value AND ${where.join(' AND ')})=?
    ON CONFLICT(owner_id) DO UPDATE SET
      id=excluded.id,generated_at=excluded.generated_at,sections_json=excluded.sections_json`,
    owner,
    editionId,
    timestamp,
    JSON.stringify(draft),
    owner,
    expectedEditionId,
    owner,
    epoch,
    JSON.stringify(ids),
    ...params,
    ids.length
  ).run();
  if (!result.meta.changes)
    throw new ApiError(
      409,
      'home_edition_changed',
      'Home or its candidate saves changed; rebuild the edition'
    );
  // Usage history, after the edition is live: a publish that already succeeded is not undone
  // by a failure to note it.
  if (source)
    await activityStatement(env, {
      owner,
      type: 'edition_published',
      source,
      props: { editionId, collections: draft.collections.length, items: ids.length },
      at: timestamp,
    })
      .run()
      .catch(() => undefined);
  return { editionId, generatedAt: timestamp };
}

export const homeCandidatesQuerySchema = z
  .object({
    days: z.coerce.number().int().min(7).max(730).default(MISSED_AFTER_DAYS),
    limit: z.coerce.number().int().min(1).max(400).default(250),
    /** `about` adds each row's short summary; off by default to keep the read small. */
    include: z.enum(['about']).optional(),
  })
  .strict();
const ABOUT_LIMIT = 240;

/**
 * What an editor (person or agent) needs to build the next edition, in one bounded read: the
 * Home-eligible saves from the last `days` (newest first, at most `limit`), plus every id the
 * current edition still holds, as compact rows; where each one sits on Home today; and the
 * current edition's full membership, which `GET /v1/home` does not show past each top four.
 * Rows carry no article or thread text, so no retained artifact is read.
 */
export async function homeCandidates(
  env: Env,
  owner: string,
  { days, limit, include }: z.infer<typeof homeCandidatesQuerySchema>,
  at: Date = new Date(),
  /** `starter`: the pool also holds items waiting from followed sources (src/starter.ts). */
  pool: 'saves' | 'starter' = 'saves'
) {
  const since = new Date(at.getTime() - days * 86_400_000).toISOString();
  const { where, params } = filterSql(owner, homeFilters);
  const windowSql = pool === 'starter' ? editionFilterSql(owner) : { where, params };
  const [edition, resumeIds, recentIds, windowIds, eligibleCount] = await Promise.all([
    currentEdition(env, owner),
    liveIds(env, owner, true),
    liveIds(env, owner, false),
    all<{ id: string }>(
      env.DB,
      `SELECT p.id FROM personal_items p JOIN content_items c ON c.id=p.content_id
      WHERE ${windowSql.where.join(' AND ')} AND COALESCE(p.saved_at,p.created_at)>=?
      ORDER BY COALESCE(p.saved_at,p.created_at) DESC,p.id DESC LIMIT ?`,
      ...windowSql.params,
      since,
      limit + 1
    ).then((rows) => rows.map((row) => row.id)),
    stmt(
      env.DB,
      `SELECT COUNT(*) AS count FROM personal_items p JOIN content_items c ON c.id=p.content_id
      WHERE ${where.join(' AND ')}`,
      ...params
    ).first<{ count: number }>(),
  ]);
  const editionIds = edition?.draft.collections.flatMap((collection) => collection.itemIds) ?? [];
  const live = planHome(null, resumeIds, recentIds);
  const rows = await homeRows(env, owner, [
    ...windowIds.slice(0, limit),
    ...editionIds,
    ...live.flatMap((section) => section.itemIds),
  ]);
  const eligible = new Set(rows.keys());
  const plan = planHome(edition, resumeIds, recentIds, eligible);
  const [cards, tagRows] = await Promise.all([
    homeCards(env, owner, [...rows.values()], []),
    all<{ item_id: string; tag: string }>(
      env.DB,
      `SELECT t.item_id,t.tag FROM json_each(?) j CROSS JOIN item_tags t
      WHERE t.item_id=j.value ORDER BY t.item_id,t.tag`,
      JSON.stringify([...eligible])
    ),
  ]);
  const tags = new Map<string, string[]>();
  for (const { item_id, tag } of tagRows) tags.set(item_id, [...(tags.get(item_id) ?? []), tag]);
  const liveSection = new Map<string, 'recentlyOpened' | 'justSaved'>();
  const shown = new Set<string>();
  for (const section of plan) {
    for (const itemId of section.itemIds) {
      if (section.kind === 'resume') liveSection.set(itemId, 'recentlyOpened');
      else if (section.kind === 'recent') liveSection.set(itemId, 'justSaved');
      else shown.add(itemId);
    }
  }
  const placement = new Map<string, { collection: number; shown: boolean }>();
  edition?.draft.collections.forEach(({ itemIds }, collection) => {
    for (const itemId of itemIds)
      if (eligible.has(itemId)) placement.set(itemId, { collection, shown: shown.has(itemId) });
  });
  // A waiting (unsaved) item sorts by when it was published.
  const when = (card: HomeCard) => String(card.savedAt ?? card.content.publishedAt ?? '');
  const items = [...cards.values()]
    .sort((a, b) => when(b).localeCompare(when(a)) || (a.id < b.id ? 1 : -1))
    .map((card) => {
      const { content } = card;
      const about =
        include === 'about'
          ? [content.summary, content.description].find(
              (text): text is string => typeof text === 'string' && !!text.trim()
            )
          : undefined;
      const opening = about ? openingText(about, ABOUT_LIMIT) : undefined;
      return {
        id: card.id,
        title: content.title ?? null,
        type: content.type,
        platform: content.platform,
        creator: content.creator ?? null,
        savedAt: card.savedAt,
        publishedAt: content.publishedAt ?? null,
        ...(card.status === 'received' ? { waiting: true } : {}),
        hasImage: !!content.thumbnail,
        started: started(card),
        ...(content.durationSeconds ? { durationSeconds: content.durationSeconds } : {}),
        tags: tags.get(card.id) ?? [],
        ...(opening ? { about: opening } : {}),
        ...(liveSection.has(card.id) ? { live: liveSection.get(card.id) } : {}),
        ...(placement.has(card.id) ? { edition: placement.get(card.id) } : {}),
      };
    });
  return {
    at: at.toISOString(),
    window: { days, since, limit, truncated: windowIds.length > limit },
    eligible: eligibleCount?.count ?? 0,
    edition: edition
      ? {
          id: edition.id,
          generatedAt: edition.generatedAt,
          leadBeforeRecent: edition.draft.leadBeforeRecent,
          collections: edition.draft.collections.map(({ title, itemIds, layout }) => ({
            title,
            ...(layout ? { layout } : {}),
            itemIds: itemIds.filter((itemId) => eligible.has(itemId)),
            dropped: itemIds.filter((itemId) => !eligible.has(itemId)).length,
          })),
        }
      : null,
    items,
  };
}

type PreviewHome = Awaited<ReturnType<typeof getHome>>;
/** The share of an edition's ids one collection may hold before it reads as the whole edition. */
const THEME_SHARE = 0.25;

/**
 * Advice on a previewed draft: what the server allows but the daily guidance avoids. Never
 * blocks a publish; an agent weighs it. Each warning names its collection by title.
 */
export function homeDraftWarnings(draft: HomeDraft, home: PreviewHome) {
  const warnings: string[] = [];
  const sections = home.sections.filter((section) => section.kind === 'collection');
  const byTitle = new Map(sections.map((section) => [section.title, section]));
  const total = draft.collections.reduce((sum, { itemIds }) => sum + itemIds.length, 0);
  for (const { title, itemIds } of draft.collections) {
    const section = byTitle.get(title);
    if (!section) {
      warnings.push(
        `"${title}" is not shown: fewer than two of its saves are open and not already in Recently opened or Just saved.`
      );
      continue;
    }
    if (!section.cards[0]?.content.thumbnail)
      warnings.push(`"${title}" leads with a card that has no image.`);
    const types = new Set(section.cards.map((card) => card.content.type));
    if (section.cards.length >= HOME_COLLECTION_CARDS && types.size === 1)
      warnings.push(`"${title}" shows only one format (${[...types][0]}).`);
    if (draft.collections.length > 2 && total && itemIds.length / total > THEME_SHARE)
      warnings.push(
        `"${title}" holds ${Math.round((100 * itemIds.length) / total)}% of the edition's saves.`
      );
  }
  const titles = draft.collections.map(({ title }) => title.trim().toLowerCase());
  if (new Set(titles).size !== titles.length) warnings.push('Two collections share a title.');
  return warnings;
}
