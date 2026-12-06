import { z } from 'zod4';
import { ApiError, all, id, now, operationGeneration, stmt } from './lib';
import { shownFieldsFor, type ContributionRow, type Item } from './items';
import { filterSchema, filterSql } from './query';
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

export const homePublishSchema = z
  .object({
    expectedEditionId: z.string().nullable(),
    draft: homeDraftSchema,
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
};

/**
 * Which ids each feed section shows, decided from ids alone so only shown cards are loaded.
 * Live ids come from queries that already apply the Home rules; `eligible` holds the edition ids
 * that currently meet them. Sections fill in order and an id
 * is shown once: Recently opened, then Just saved, then each collection. A collection shows its
 * first `HOME_COLLECTION_CARDS` eligible ids not shown above; the rest of its eligible ids are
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
  edition?.draft.collections.forEach(({ title, itemIds }) => {
    const waiting = open(itemIds).filter((itemId) => eligible.has(itemId));
    append(
      {
        id: `${edition.id}-${itemIds[0]}`,
        kind: 'collection',
        title,
        itemIds: waiting.slice(0, HOME_COLLECTION_CARDS),
        backlog: Math.max(0, waiting.length - HOME_COLLECTION_CARDS),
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
  const { where, params } = filterSql(owner, homeFilters);
  const rows = await all<HomeRow>(
    env.DB,
    `
    SELECT p.id,p.status,p.archived,p.saved_at,p.content_id,p.content_type,c.canonical_url,c.platform,c.kind,
      pr.position,pr.unit,pr.completed_at,pr.updated_at AS progress_updated_at
    FROM json_each(?) j CROSS JOIN personal_items p JOIN content_items c ON c.id=p.content_id
    LEFT JOIN progress pr ON pr.item_id=p.id
    WHERE p.id=j.value AND ${where.join(' AND ')}`,
    JSON.stringify([...new Set(ids)]),
    ...params
  );
  return new Map(rows.map((row) => [row.id, row]));
}

const CARD_FIELDS = ['article', 'thread'];
/** Large fields a card never reads; their inline values are not fetched. */
const UNUSED_LARGE_FIELDS = ['transcript', 'raw', 'members', 'structuredData'];

/**
 * Cards for eligible rows, built as `getItem` builds the item: the same visible contributions in
 * the same precedence, loaded for all rows in one statement, and creator records for all cards in
 * one read. Per card, only article/thread artifacts stored in R2 are read separately.
 */
async function homeCards(env: Env, owner: string, rows: readonly HomeRow[]) {
  if (!rows.length) return new Map<string, HomeCard>();
  const contributions = await all<ContributionRow>(
    env.DB,
    `SELECT id,content_id,field,artifact_key,owner_id,provenance_json,category,contributor,priority,
      created_at,updated_at,
      CASE WHEN field IN (SELECT value FROM json_each(?)) THEN NULL ELSE value_json END AS value_json
    FROM contributions
    WHERE content_id IN (SELECT value FROM json_each(?)) AND (owner_id IS NULL OR owner_id=?)
    ORDER BY content_id,CASE WHEN category='correction' AND owner_id=? THEN 1 ELSE 0 END DESC,
      priority DESC,created_at ASC,id ASC`,
    JSON.stringify(UNUSED_LARGE_FIELDS),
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
    CARD_FIELDS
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
     WHERE owner_id=? AND status IN ('saved','received') AND archived=0 GROUP BY status,type`,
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

/**
 * One Home read: five independent statements, one eligibility statement over every candidate id
 * (live, edition and archive rail), then cards for the shown ids only (one contributions
 * statement and one creator-record read). Backlog ids are checked but never loaded.
 */
export async function getHome(env: Env, owner: string, preview?: HomeDraft, at: Date = new Date()) {
  const cutoff = new Date(at.getTime() - MISSED_AFTER_DAYS * 86_400_000).toISOString();
  const [row, resumeIds, recentIds, counts, poolIds] = await Promise.all([
    preview
      ? null
      : stmt(
          env.DB,
          'SELECT id,generated_at,sections_json FROM home_editions WHERE owner_id=?',
          owner
        ).first<{ id: string; generated_at: string; sections_json: string }>(),
    liveIds(env, owner, true),
    liveIds(env, owner, false),
    libraryCounts(env, owner),
    missedPool(env, owner, cutoff),
  ]);
  const edition = preview
    ? { id: 'preview', generatedAt: at.toISOString(), draft: preview }
    : row
      ? {
          id: row.id,
          generatedAt: row.generated_at,
          draft: homeDraftSchema.parse(JSON.parse(row.sections_json)),
        }
      : null;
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
  { draft, expectedEditionId }: z.infer<typeof homePublishSchema>
) {
  const epoch = await operationGeneration(env, owner);
  const editionId = id('hed');
  const timestamp = now();
  const { where, params } = filterSql(owner, homeFilters);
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
  return { editionId, generatedAt: timestamp };
}
