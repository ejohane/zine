import { activitySource, activityStatement, type ActivitySource } from './activity';
import { z } from 'zod4';
import {
  all,
  ApiError,
  assertPresent,
  atomicItemWrite,
  canonicalJson,
  canonicalItemOperation,
  digest,
  id,
  now,
  ownedItem,
  ownerGeneration,
  requireCollections,
  shortText,
  stmt,
  tagsSchema,
} from './lib';
import { personalContentIdentity } from './identity';
import { jointAuthors, separatePeople } from './authors';
import {
  creatorRecords,
  shownCreatorImage,
  shownCreatorImageFrom,
  shownCreatorImageLookup,
} from './creators';
import type { Env, PersonalRow, Principal } from './types';

export const saveSchema = z
  .object({
    url: z.string().trim().url().max(8192),
    context: z
      .object({
        text: shortText,
        origin: z.enum(['explicit', 'experience', 'inferred']).default('explicit'),
      })
      .strict()
      .optional(),
    tags: tagsSchema.default([]),
    collectionIds: z.array(z.string().min(1).max(100)).max(100).default([]),
  })
  .strict();
export type SaveInput = z.infer<typeof saveSchema>;

export async function save(env: Env, principal: Principal, input: SaveInput, key?: string) {
  for (let attempt = 0; attempt < 8; attempt++) {
    try {
      return await saveOnce(env, principal, input, key);
    } catch (error) {
      if (error instanceof ApiError && error.code === 'identity_changed') continue;
      throw error;
    }
  }
  throw new ApiError(
    409,
    'identity_changed',
    'Identity changed concurrently; retry capture with the same idempotency key'
  );
}
async function saveOnce(env: Env, principal: Principal, input: SaveInput, key?: string) {
  const { userId: owner, contributor } = principal;
  if (key && (key.length > 200 || !/^[\x21-\x7e]+$/.test(key)))
    throw new ApiError(
      422,
      'invalid_idempotency_key',
      'Use a printable key of at most 200 characters'
    );
  const requestHash = await digest(canonicalJson(input));
  const replay = async () => {
    if (!key) return null;
    const previous = await stmt(
      env.DB,
      'SELECT * FROM idempotency WHERE owner_id=? AND operation=? AND key=?',
      owner,
      'save',
      key
    ).first<{ request_hash: string; response_json: string; status_code: number }>();
    if (!previous) return null;
    if (previous.request_hash !== requestHash)
      throw new ApiError(409, 'idempotency_conflict', 'This key was used for a different save');
    return {
      body: JSON.parse(previous.response_json),
      status: previous.status_code,
      replayed: true,
    };
  };
  const previous = await replay();
  if (previous) return previous;
  const { content, itemId } = await personalContentIdentity(env, owner, input.url);
  await requireCollections(env, owner, input.collectionIds);
  const occurrenceId = id('sav');
  const timestamp = now();
  try {
    return await atomicItemWrite(env, owner, itemId, async (existing) => {
      const initialGeneration = await ownerGeneration(env, owner);
      const previousJob =
        existing && existing.status !== 'deleted'
          ? await stmt(
              env.DB,
              "SELECT status FROM jobs WHERE item_id=? AND kind='enrich' AND json_extract(payload_json,'$.stage') IS NULL AND json_extract(payload_json,'$.generation')=? ORDER BY created_at DESC,id DESC LIMIT 1",
              itemId,
              existing.generation
            ).first<string>('status')
          : null;
      const outcome =
        !existing || existing.status === 'deleted'
          ? 'created'
          : existing.status !== 'saved' || existing.archived
            ? 'reactivated'
            : 'already_saved';
      const body = {
        item: {
          id: itemId,
          contentId: content.id,
          status: 'saved',
          archived: false,
          url: content.url,
        },
        save: { id: occurrenceId, outcome },
        enrichment: {
          status:
            previousJob === 'succeeded'
              ? 'available'
              : previousJob === 'running'
                ? 'processing'
                : 'pending',
        },
      };
      const status = outcome === 'created' ? 201 : 200;
      const statements = [
        stmt(
          env.DB,
          'INSERT OR IGNORE INTO content_items(id,identity_key,canonical_url,platform,kind,created_at) VALUES(?,?,?,?,?,?)',
          content.id,
          content.key,
          content.url,
          content.platform,
          content.kind,
          timestamp
        ),
        stmt(
          env.DB,
          `INSERT INTO personal_items(id,owner_id,content_id,status,archived,created_at,saved_at,updated_at,revision,content_type,generation,decision_at,decision_origin) VALUES(?,?,?,'saved',0,?,?,?,0,?,?,?,'explicit')
          ON CONFLICT(id) DO UPDATE SET decision_at=excluded.decision_at,decision_origin='explicit',content_type=CASE WHEN personal_items.status='deleted' THEN excluded.content_type ELSE personal_items.content_type END,status='saved',archived=0,saved_at=excluded.saved_at,created_at=CASE WHEN personal_items.status='deleted' THEN excluded.created_at ELSE personal_items.created_at END,updated_at=excluded.updated_at,revision=personal_items.revision+1,generation=personal_items.generation+CASE WHEN personal_items.status='deleted' THEN 1 ELSE 0 END`,
          itemId,
          owner,
          content.id,
          timestamp,
          timestamp,
          timestamp,
          content.kind,
          initialGeneration,
          timestamp
        ),
        stmt(
          env.DB,
          'INSERT INTO save_occurrences(id,owner_id,item_id,contributor,route,created_at,input_url) VALUES(?,?,?,?,?,?,?)',
          occurrenceId,
          owner,
          itemId,
          contributor,
          'explicit',
          timestamp,
          input.url
        ),
        activityStatement(env, {
          owner,
          type: 'item_saved',
          itemId,
          source: activitySource(contributor),
          props: { outcome, fromInbox: existing?.status === 'received' },
          at: timestamp,
        }),
        stmt(
          env.DB,
          `INSERT INTO jobs(id,owner_id,item_id,kind,payload_json,status,available_at,created_at,updated_at)
            SELECT ?,?,?,'enrich',?,'pending',?,?,? WHERE NOT EXISTS(SELECT 1 FROM jobs WHERE item_id=? AND kind='enrich' AND json_extract(payload_json,'$.stage') IS NULL AND status IN ('pending','running','succeeded') AND json_extract(payload_json,'$.generation')=?)`,
          id('job'),
          owner,
          itemId,
          JSON.stringify({
            contentId: content.id,
            url: content.url,
            generation:
              (existing?.generation ?? initialGeneration) +
              (existing?.status === 'deleted' ? 1 : 0),
          }),
          timestamp,
          timestamp,
          timestamp,
          itemId,
          (existing?.generation ?? initialGeneration) + (existing?.status === 'deleted' ? 1 : 0)
        ),
      ];
      if (input.context) {
        const contextId = id('ctx');
        statements.push(
          stmt(
            env.DB,
            'INSERT INTO context_entries(id,item_id,text,origin,contributor,occurrence_id,created_at,updated_at) VALUES(?,?,?,?,?,?,?,?)',
            contextId,
            itemId,
            input.context.text,
            input.context.origin,
            contributor,
            occurrenceId,
            timestamp,
            timestamp
          )
        );
        statements.push(
          stmt(
            env.DB,
            'INSERT INTO search_documents(content_id,owner_id,item_id,field,text,anchor_json) VALUES(?,?,?,?,?,?)',
            content.id,
            owner,
            itemId,
            'context',
            input.context.text,
            JSON.stringify({ contextId })
          )
        );
      }
      for (const tag of input.tags)
        statements.push(
          stmt(env.DB, 'INSERT OR IGNORE INTO item_tags(item_id,tag) VALUES(?,?)', itemId, tag)
        );
      for (const collectionId of new Set(input.collectionIds))
        statements.push(
          stmt(
            env.DB,
            `INSERT OR IGNORE INTO collection_members(collection_id,item_id,position) SELECT ?,?,COALESCE(MAX(position),-1)+1 FROM collection_members WHERE collection_id=?`,
            collectionId,
            itemId,
            collectionId
          )
        );
      if (key)
        statements.push(
          stmt(
            env.DB,
            'INSERT INTO idempotency(owner_id,operation,key,request_hash,response_json,status_code,created_at) VALUES(?,?,?,?,?,?,?)',
            owner,
            'save',
            key,
            requestHash,
            JSON.stringify(body),
            status,
            timestamp
          )
        );
      return { statements, result: { body, status, replayed: false } };
    });
  } catch (e) {
    if (key && String(e).includes('UNIQUE constraint failed: idempotency')) {
      const response = await replay();
      if (response) return response;
    }
    throw e;
  }
}

export interface ContributionRow {
  id: string;
  content_id: string;
  field: string;
  value_json: string | null;
  artifact_key: string | null;
  owner_id: string | null;
  provenance_json: string;
  category: string;
  contributor: string;
  priority: number;
  created_at: string;
  updated_at: string;
}

export async function visibleContributions(env: Env, owner: string, contentId: string) {
  return all<ContributionRow>(
    env.DB,
    `SELECT * FROM contributions WHERE content_id=? AND (owner_id IS NULL OR owner_id=?)
    ORDER BY CASE WHEN category='correction' AND owner_id=? THEN 1 ELSE 0 END DESC,priority DESC,created_at ASC,id ASC`,
    contentId,
    owner,
    owner
  );
}

/** Large fields: shown only when included, and never part of a list or card. */
export const LARGE_FIELDS = ['transcript', 'article', 'thread', 'raw', 'members', 'structuredData'];

/**
 * The content fields an owner is shown, from visible contributions in `visibleContributions`
 * order: the first contribution per field wins. Large fields load only when included. Pass
 * `creator` when the shown creator image was already resolved (see `shownFieldsFor`);
 * otherwise it is looked up here.
 */
export async function shownFields(
  env: Env,
  content: { platform: string; canonical_url: string },
  contributions: ContributionRow[],
  include: readonly string[],
  creator?: { image: Awaited<ReturnType<typeof shownCreatorImage>> }
) {
  const creatorImage = creator
    ? creator.image
    : await shownCreatorImage(env, content, contributions);
  const fields: Record<string, unknown> = {};
  const large = new Set(LARGE_FIELDS);
  const selected: Record<
    string,
    { contributionId: string | null; category: string; provenance: unknown }
  > = {};
  for (const contribution of contributions) {
    if (Object.hasOwn(selected, contribution.field)) continue;
    selected[contribution.field] = {
      contributionId: contribution.id,
      category: contribution.category,
      provenance: JSON.parse(contribution.provenance_json),
    };
    if (large.has(contribution.field) && !include.includes(contribution.field)) continue;
    if (contribution.value_json) fields[contribution.field] = JSON.parse(contribution.value_json);
    else if (contribution.artifact_key) {
      const object = await env.ARTIFACTS.get(contribution.artifact_key);
      if (object) fields[contribution.field] = await object.json();
    }
  }
  // Several people in one creator line, and in one entity, are given apart (`authors.ts`).
  const authors = jointAuthors(fields.creator, content.platform);
  if (authors.length) fields.authors = authors;
  if (Array.isArray(fields.entities)) fields.entities = separatePeople(fields.entities);
  if (creatorImage) {
    fields.creatorImageUrl = creatorImage.value;
    selected.creatorImageUrl = creatorImage.selection;
  }
  return { fields, selected };
}

/**
 * `shownFields` for many items, with one creator-record read (see `creatorRecords`) for all of
 * them instead of up to two reads per item. Each result equals `shownFields` for that item.
 */
export async function shownFieldsFor(
  env: Env,
  entries: readonly {
    content: { platform: string; canonical_url: string };
    contributions: ContributionRow[];
  }[],
  include: readonly string[]
) {
  const lookups = entries.map(({ content, contributions }) =>
    shownCreatorImageLookup(content, contributions)
  );
  const needed = lookups.filter((lookup) => lookup !== undefined);
  const records = needed.length ? creatorRecords(env, needed) : undefined;
  // Items that need no creator record (articles, threads) read their R2 fields meanwhile.
  return Promise.all(
    entries.map(async ({ content, contributions }, index) => {
      const lookup = lookups[index];
      const record = lookup && records ? (await records)(lookup) : undefined;
      return shownFields(env, content, contributions, include, {
        image: shownCreatorImageFrom(contributions, record),
      });
    })
  );
}

export async function getItem(env: Env, owner: string, itemId: string, include: string[] = []) {
  return canonicalItemOperation(env, owner, itemId, (canonical) =>
    getCanonicalItem(env, owner, canonical, include)
  );
}
async function getCanonicalItem(env: Env, owner: string, itemId: string, include: string[]) {
  const item = (await loadItems(env, owner, [itemId], include, { resolved: true })).get(itemId);
  if (item) return item;
  // Not loaded: report why, as the single read always has (404, else missing content).
  await ownedItem(env, owner, itemId);
  throw new ApiError(500, 'integrity_error', 'Item content is unavailable');
}

type ItemRow = PersonalRow & {
  content_row_id: string | null;
  canonical_url: string;
  platform: string;
  kind: string;
};
type ContextRow = {
  id: string;
  text: string;
  origin: string;
  contributor: string;
  created_at: string;
  updated_at: string;
};
type ProgressRow = {
  position: number | null;
  unit: string | null;
  completed_at: string | null;
  started_at: string | null;
  updated_at: string;
};
type ComponentRow = { component: string; status: string; reason_code: string | null };
type OccurrenceRow = {
  id: string;
  route: string;
  contributor: string;
  subscription_id: string | null;
  input_url: string | null;
  created_at: string;
  reason_json?: string | null;
};
type Keyed = { item_id: string };
function grouped<T extends Keyed>(rows: T[]) {
  const groups = new Map<string, T[]>();
  for (const row of rows) {
    const list = groups.get(row.item_id) ?? [];
    list.push(row);
    groups.set(row.item_id, list);
  }
  return groups;
}

export type Item = ReturnType<typeof itemJson>;

/**
 * Items as `GET /v1/items/{id}` shows them, for many ids at once: one statement per table, all
 * run together, then one creator-record read (at most two statements) for the YouTube items
 * that need it. Every statement is scoped to `owner` through `personal_items.owner_id`. Ids
 * travel as one JSON array (`json_each`), so the bound-parameter count stays fixed however long
 * the page is.
 *
 * Returns only ids that are the owner's, not deleted, with content and, unless `resolved` says
 * they are already canonical, not an alias. Callers use `getItem` for any other id, which
 * resolves the alias or reports exactly the error a single read reports.
 */
export async function loadItems(
  env: Env,
  owner: string,
  ids: readonly string[],
  include: readonly string[] = [],
  options: { resolved?: boolean } = {}
) {
  const items = new Map<string, Item>();
  if (!ids.length) return items;
  const unique = JSON.stringify([...new Set(ids)]);
  const owned = 'json_each(?) j CROSS JOIN personal_items p';
  const scope = 'p.id=j.value AND p.owner_id=?';
  // Large values the response does not include are never read from D1.
  const skipped = JSON.stringify(LARGE_FIELDS.filter((field) => !include.includes(field)));
  const [
    rows,
    aliases,
    contributions,
    context,
    tags,
    collections,
    progress,
    components,
    occurrences,
  ] = await Promise.all([
    all<ItemRow>(
      env.DB,
      `SELECT p.*,c.id AS content_row_id,c.canonical_url,c.platform,c.kind
      FROM ${owned} LEFT JOIN content_items c ON c.id=p.content_id WHERE ${scope}`,
      unique,
      owner
    ),
    options.resolved
      ? []
      : all<{ alias_item_id: string }>(
          env.DB,
          `SELECT a.alias_item_id FROM json_each(?) j CROSS JOIN item_aliases a
          WHERE a.alias_item_id=j.value AND a.owner_id=?`,
          unique,
          owner
        ),
    all<ContributionRow & Keyed>(
      env.DB,
      `SELECT p.id AS item_id,d.id,d.content_id,d.field,d.artifact_key,d.owner_id,d.provenance_json,
        d.category,d.contributor,d.priority,d.created_at,d.updated_at,
        CASE WHEN d.field IN (SELECT value FROM json_each(?)) THEN NULL ELSE d.value_json END AS value_json
      FROM ${owned}
      JOIN contributions d ON d.content_id=p.content_id AND (d.owner_id IS NULL OR d.owner_id=p.owner_id)
      WHERE ${scope}
      ORDER BY p.id,CASE WHEN d.category='correction' AND d.owner_id=p.owner_id THEN 1 ELSE 0 END DESC,
        d.priority DESC,d.created_at ASC,d.id ASC`,
      skipped,
      unique,
      owner
    ),
    all<ContextRow & Keyed>(
      env.DB,
      `SELECT x.item_id,x.id,x.text,x.origin,x.contributor,x.created_at,x.updated_at
      FROM ${owned} JOIN context_entries x ON x.item_id=p.id WHERE ${scope}
      ORDER BY x.item_id,x.created_at,x.id`,
      unique,
      owner
    ),
    all<{ tag: string } & Keyed>(
      env.DB,
      `SELECT t.item_id,t.tag FROM ${owned} JOIN item_tags t ON t.item_id=p.id WHERE ${scope}
      ORDER BY t.item_id,t.tag`,
      unique,
      owner
    ),
    all<{ collection_id: string } & Keyed>(
      env.DB,
      `SELECT m.item_id,m.collection_id FROM ${owned} JOIN collection_members m ON m.item_id=p.id
      WHERE ${scope} ORDER BY m.item_id,m.collection_id`,
      unique,
      owner
    ),
    all<ProgressRow & Keyed>(
      env.DB,
      `SELECT pr.item_id,pr.position,pr.unit,pr.completed_at,pr.started_at,pr.updated_at
      FROM ${owned} JOIN progress pr ON pr.item_id=p.id WHERE ${scope}`,
      unique,
      owner
    ),
    all<ComponentRow & Keyed>(
      env.DB,
      `SELECT p.id AS item_id,e.component,e.status,e.reason_code FROM ${owned}
      JOIN enrichment_components e ON e.content_id=p.content_id AND e.owner_id=p.owner_id
      WHERE ${scope} ORDER BY p.id,e.component`,
      unique,
      owner
    ),
    all<OccurrenceRow & Keyed>(
      env.DB,
      `SELECT o.item_id,o.id,o.route,o.contributor,o.subscription_id,o.created_at,o.input_url,o.reason_json
      FROM ${owned} JOIN save_occurrences o ON o.item_id=p.id WHERE ${scope}
      ORDER BY o.item_id,o.created_at,o.id`,
      unique,
      owner
    ),
  ]);
  const aliased = new Set(aliases.map((alias) => alias.alias_item_id));
  const loaded = rows.filter(
    (row) => row.status !== 'deleted' && row.content_row_id !== null && !aliased.has(row.id)
  );
  const byItem = {
    contributions: grouped(contributions),
    context: grouped(context),
    tags: grouped(tags),
    collections: grouped(collections),
    progress: new Map(progress.map((row) => [row.item_id, row])),
    components: grouped(components),
    occurrences: grouped(occurrences),
  };
  const shown = await shownFieldsFor(
    env,
    loaded.map((row) => ({ content: row, contributions: byItem.contributions.get(row.id) ?? [] })),
    include
  );
  loaded.forEach((row, index) =>
    items.set(
      row.id,
      itemJson(row, shown[index], {
        context: byItem.context.get(row.id) ?? [],
        tags: byItem.tags.get(row.id) ?? [],
        collections: byItem.collections.get(row.id) ?? [],
        progress: byItem.progress.get(row.id) ?? null,
        components: byItem.components.get(row.id) ?? [],
        occurrences: byItem.occurrences.get(row.id) ?? [],
      })
    )
  );
  return items;
}

/**
 * Items for ids in the given order, each as `getItem` returns it: loaded together, with
 * `getItem` itself for any id the bulk read did not settle (an alias, or an item that changed
 * or vanished since its id was read), so alias resolution and errors stay as they were.
 */
export async function getItems(
  env: Env,
  owner: string,
  ids: readonly string[],
  include: string[] = []
) {
  const loaded = await loadItems(env, owner, ids, include);
  return Promise.all(
    ids.map((itemId) => loaded.get(itemId) ?? getItem(env, owner, itemId, include))
  );
}

/** Why an item arrived on its own, from its arrival's stored reason (src/people-follow.ts). */
function arrivalReason(reasonJson: string | null | undefined) {
  if (!reasonJson) return null;
  try {
    const reason = JSON.parse(reasonJson) as {
      kind?: unknown;
      personName?: unknown;
      foundVia?: unknown;
      show?: unknown;
    };
    if (reason.kind !== 'person' || typeof reason.personName !== 'string') return null;
    // Where the finder found it and on which show, when the arrival says (docs/people.md).
    const foundVia = ['youtube', 'itunes', 'podcastindex', 'pool'].find(
      (via) => via === reason.foundVia
    ) as 'youtube' | 'itunes' | 'podcastindex' | 'pool' | undefined;
    return {
      kind: 'person' as const,
      personName: reason.personName,
      ...(foundVia ? { foundVia } : {}),
      ...(typeof reason.show === 'string' && reason.show ? { show: reason.show } : {}),
    };
  } catch {
    return null;
  }
}

function itemJson(
  personal: ItemRow,
  { fields, selected }: Awaited<ReturnType<typeof shownFields>>,
  related: {
    context: ContextRow[];
    tags: { tag: string }[];
    collections: { collection_id: string }[];
    progress: ProgressRow | null;
    components: ComponentRow[];
    occurrences: OccurrenceRow[];
  }
) {
  const { context, tags, collections, progress, components, occurrences } = related;
  const reason = occurrences
    .map((occurrence) => arrivalReason(occurrence.reason_json))
    .find((found) => found !== null);
  return {
    id: personal.id,
    status: personal.status,
    archived: !!personal.archived,
    createdAt: personal.created_at,
    ingestedAt: personal.ingested_at,
    savedAt: personal.saved_at,
    updatedAt: personal.updated_at,
    revision: personal.revision,
    content: {
      id: personal.content_row_id!,
      url: personal.canonical_url,
      platform: personal.platform,
      type: personal.content_type ?? personal.kind,
      ...fields,
    } as Record<string, unknown> & { id: string; url: string; platform: string; type: string },
    context: context.map((entry) => ({
      id: entry.id,
      text: entry.text,
      origin: entry.origin,
      contributor: entry.contributor,
      createdAt: entry.created_at,
      updatedAt: entry.updated_at,
    })),
    tags: tags.map((tag) => tag.tag),
    collectionIds: collections.map((collection) => collection.collection_id),
    progress: {
      position: progress?.position ?? null,
      unit: progress?.unit ?? null,
      completedAt: progress?.completed_at ?? null,
      startedAt: progress?.started_at ?? null,
      updatedAt: progress?.updated_at ?? null,
    },
    enrichment: {
      fields: selected,
      components: components.map((component) => ({
        component: component.component,
        status: component.status,
        reasonCode: component.reason_code,
      })),
    },
    occurrences: occurrences.map((occurrence) => ({
      id: occurrence.id,
      route: occurrence.route,
      inputUrl: occurrence.input_url,
      contributor: occurrence.contributor,
      subscriptionId: occurrence.subscription_id,
      createdAt: occurrence.created_at,
    })),
    // Why it arrived on its own, only when it did: someone the owner follows everywhere.
    ...(reason ? { reason } : {}),
  };
}

export const patchItemSchema = z
  .object({
    status: z.enum(['saved', 'dismissed']).optional(),
    archived: z.boolean().optional(),
    tags: tagsSchema.optional(),
  })
  .strict()
  .refine((v) => Object.keys(v).length > 0, 'At least one change is required');

export async function patchItem(
  env: Env,
  owner: string,
  itemId: string,
  input: z.infer<typeof patchItemSchema>,
  source?: ActivitySource
) {
  return canonicalItemOperation(env, owner, itemId, (canonical) =>
    patchCanonicalItem(env, owner, canonical, input, source)
  );
}
async function patchCanonicalItem(
  env: Env,
  owner: string,
  itemId: string,
  input: z.infer<typeof patchItemSchema>,
  source?: ActivitySource
) {
  return atomicItemWrite(env, owner, itemId, async (row) => {
    assertPresent(row);
    if (input.status === 'dismissed' && row.status !== 'received')
      throw new ApiError(
        409,
        'invalid_transition',
        'Only received items can be dismissed; archive or delete saved items'
      );
    const status = input.status ?? row.status;
    const archived = input.archived ?? (status !== row.status ? false : !!row.archived);
    if (archived && status !== 'saved')
      throw new ApiError(409, 'invalid_transition', 'Only saved items can be archived');
    const timestamp = now();
    const statements = [
      stmt(
        env.DB,
        "UPDATE personal_items SET status=?,archived=?,saved_at=?,updated_at=?,decision_at=CASE WHEN ? THEN ? ELSE decision_at END,decision_origin=CASE WHEN ? THEN 'explicit' ELSE decision_origin END,revision=revision+1 WHERE id=?",
        status,
        archived ? 1 : 0,
        input.status === 'saved' ? timestamp : row.saved_at,
        timestamp,
        Number(input.status !== undefined || input.archived !== undefined),
        timestamp,
        Number(input.status !== undefined || input.archived !== undefined),
        itemId
      ),
    ];
    // Usage history: an Inbox decision, or a saved item archived or brought back.
    if (source && row.status === 'received' && status !== row.status)
      statements.push(
        activityStatement(env, {
          owner,
          type: 'inbox_triaged',
          itemId,
          source,
          props: {
            action: status,
            hoursInInbox:
              Math.round((Date.parse(timestamp) - Date.parse(row.created_at)) / 36e5) || 0,
          },
          at: timestamp,
        })
      );
    if (source && row.status === 'saved' && status === 'saved' && archived !== !!row.archived)
      statements.push(
        activityStatement(env, {
          owner,
          type: archived ? 'item_archived' : 'item_unarchived',
          itemId,
          source,
          at: timestamp,
        })
      );
    if (input.tags) {
      statements.push(stmt(env.DB, 'DELETE FROM item_tags WHERE item_id=?', itemId));
      statements.push(
        ...input.tags.map((tag) =>
          stmt(env.DB, 'INSERT INTO item_tags(item_id,tag) VALUES(?,?)', itemId, tag)
        )
      );
    }
    return { statements, result: { id: itemId, status, archived } };
  });
}

export async function deleteItem(env: Env, owner: string, itemId: string) {
  return canonicalItemOperation(env, owner, itemId, (canonical) =>
    deleteCanonicalItem(env, owner, canonical)
  );
}
async function deleteCanonicalItem(env: Env, owner: string, itemId: string) {
  return atomicItemWrite(env, owner, itemId, async (row) => {
    assertPresent(row);
    const timestamp = now();
    const statements = [
      stmt(
        env.DB,
        'UPDATE legacy_import_records SET payload_json=NULL,applied_json=NULL WHERE owner_id=? AND item_id=?',
        owner,
        itemId
      ),
      stmt(
        env.DB,
        'DELETE FROM item_relationships WHERE owner_id=? AND (source_item_id=? OR target_content_id=?)',
        owner,
        itemId,
        row.content_id
      ),
      stmt(
        env.DB,
        'DELETE FROM reconciliation_events WHERE owner_id=? AND (source_item_id=? OR target_item_id=?)',
        owner,
        itemId,
        itemId
      ),
      stmt(
        env.DB,
        'INSERT OR IGNORE INTO artifact_garbage(artifact_key,created_at) SELECT artifact_key,? FROM understanding_artifacts WHERE owner_id=? AND item_id=?',
        timestamp,
        owner,
        itemId
      ),
      stmt(
        env.DB,
        'DELETE FROM understanding_artifacts WHERE owner_id=? AND item_id=?',
        owner,
        itemId
      ),
      stmt(
        env.DB,
        'INSERT OR IGNORE INTO artifact_garbage(artifact_key,created_at) SELECT artifact_key,? FROM material_artifacts WHERE owner_id=? AND item_id=?',
        timestamp,
        owner,
        itemId
      ),
      stmt(env.DB, 'DELETE FROM material_artifacts WHERE owner_id=? AND item_id=?', owner, itemId),
      stmt(env.DB, 'DELETE FROM understanding_requests WHERE item_id=?', itemId),
      stmt(env.DB, 'DELETE FROM understanding_runs WHERE item_id=?', itemId),
      stmt(env.DB, 'DELETE FROM people_quotes WHERE owner_id=? AND item_id=?', owner, itemId),
      stmt(env.DB, 'DELETE FROM item_books WHERE owner_id=? AND item_id=?', owner, itemId),
      stmt(env.DB, 'DELETE FROM item_sites WHERE owner_id=? AND item_id=?', owner, itemId),
      stmt(
        env.DB,
        'DELETE FROM people_rounds WHERE owner_id=? AND EXISTS(SELECT 1 FROM json_each(people_rounds.item_ids) WHERE value=?)',
        owner,
        itemId
      ),
      ...[
        'context_entries',
        'item_tags',
        'collection_members',
        'collection_note_references',
        'progress',
        'annotations',
        'save_occurrences',
        'item_opens',
        'activity',
      ].map((table) => stmt(env.DB, `DELETE FROM ${table} WHERE item_id=?`, itemId)),
      stmt(
        env.DB,
        'DELETE FROM search_documents WHERE owner_id=? AND (item_id=? OR content_id=?)',
        owner,
        itemId,
        row.content_id
      ),
      stmt(
        env.DB,
        'INSERT OR IGNORE INTO artifact_garbage(artifact_key,created_at) SELECT artifact_key,? FROM contributions WHERE content_id=? AND owner_id=? AND artifact_key IS NOT NULL',
        timestamp,
        row.content_id,
        owner
      ),
      stmt(
        env.DB,
        'DELETE FROM contributions WHERE content_id=? AND owner_id=?',
        row.content_id,
        owner
      ),
      stmt(
        env.DB,
        'DELETE FROM enrichment_components WHERE content_id=? AND owner_id=?',
        row.content_id,
        owner
      ),
      stmt(
        env.DB,
        "UPDATE jobs SET status='cancelled',lease_token=NULL,lease_until=NULL,payload_json='{}',updated_at=? WHERE item_id=?",
        timestamp,
        itemId
      ),
      stmt(
        env.DB,
        "UPDATE personal_items SET status='deleted',archived=0,saved_at=NULL,ingested_at=NULL,content_type=NULL,updated_at=?,decision_at=?,decision_origin='explicit',revision=revision+1 WHERE id=?",
        timestamp,
        timestamp,
        itemId
      ),
      // A collection title can reflect the deleted item's material. Drop the whole group.
      stmt(
        env.DB,
        `WITH RECURSIVE removed(id) AS (
          SELECT ? UNION SELECT alias_item_id FROM item_aliases a
          JOIN removed r ON r.id=a.canonical_item_id WHERE a.owner_id=?
        )
        UPDATE home_editions SET sections_json=json_set(sections_json,'$.collections',
          (SELECT json_group_array(json(kept.value)) FROM (
            SELECT section.value FROM json_each(home_editions.sections_json,'$.collections') section
            WHERE NOT EXISTS (SELECT 1 FROM json_each(section.value,'$.itemIds') item
              JOIN removed ON removed.id=item.value)
            ORDER BY section.key
          ) kept))
        WHERE owner_id=? AND EXISTS (
          SELECT 1 FROM json_each(sections_json,'$.collections') section
          JOIN json_each(section.value,'$.itemIds') item JOIN removed ON removed.id=item.value
        )`,
        itemId,
        owner,
        owner
      ),
      // Keep a scrubbed idempotency tombstone so an old HTTP retry cannot
      // accidentally resurrect an item the user deliberately deleted.
      stmt(
        env.DB,
        `UPDATE idempotency SET response_json='{"error":{"code":"save_deleted","message":"This save was deleted; use a new idempotency key for an intentional new save"}}',status_code=410 WHERE owner_id=? AND json_extract(response_json,'$.item.id') IN (SELECT ? UNION SELECT alias_item_id FROM item_aliases WHERE owner_id=? AND canonical_item_id=?)`,
        owner,
        itemId,
        owner,
        itemId
      ),
    ];
    return { statements, result: { deleted: true } };
  });
}

export const progressSchema = z
  .object({
    position: z.number().finite().nonnegative().nullable().optional(),
    unit: z.enum(['seconds', 'fraction']).nullable().optional(),
    completed: z.boolean().optional(),
    /** Under way without a position to say so, as a book being read is. */
    started: z.boolean().optional(),
  })
  .strict()
  .refine((v) => Object.keys(v).length > 0, 'At least one change is required');

export async function updateProgress(
  env: Env,
  principal: Principal,
  itemId: string,
  input: z.infer<typeof progressSchema>
) {
  return canonicalItemOperation(env, principal.userId, itemId, (canonical) =>
    updateCanonicalProgress(env, principal, canonical, input)
  );
}
async function updateCanonicalProgress(
  env: Env,
  principal: Principal,
  itemId: string,
  input: z.infer<typeof progressSchema>
) {
  return atomicItemWrite(env, principal.userId, itemId, async (row) => {
    assertPresent(row);
    const current = await stmt(env.DB, 'SELECT * FROM progress WHERE item_id=?', itemId).first<{
      position: number | null;
      unit: string | null;
      completed_at: string | null;
      started_at: string | null;
    }>();
    const position = input.position === undefined ? (current?.position ?? null) : input.position;
    const unit = input.unit === undefined ? (current?.unit ?? null) : input.unit;
    if (
      (position !== null && !unit) ||
      (position === null && unit !== null) ||
      (unit === 'fraction' && position !== null && position > 1)
    )
      throw new ApiError(
        422,
        'invalid_progress',
        'Position requires an appropriate unit; fractions range from 0 to 1'
      );
    const timestamp = now();
    const completedAt =
      input.completed === undefined
        ? (current?.completed_at ?? null)
        : input.completed
          ? (current?.completed_at ?? timestamp)
          : null;
    const startedAt =
      input.started === undefined
        ? (current?.started_at ?? null)
        : input.started
          ? // Starting a finished one again is a new start, unless it was finished only today:
            // then it was marked by mistake, and it keeps its date.
            (current?.started_at &&
              (!current.completed_at ||
                Date.parse(timestamp) - Date.parse(current.completed_at) < 864e5) &&
              current.started_at) ||
            timestamp
          : null;
    return {
      statements: [
        stmt(
          env.DB,
          `INSERT INTO progress(item_id,position,unit,completed_at,started_at,contributor,updated_at) VALUES(?,?,?,?,?,?,?) ON CONFLICT(item_id) DO UPDATE SET position=excluded.position,unit=excluded.unit,completed_at=excluded.completed_at,started_at=excluded.started_at,contributor=excluded.contributor,updated_at=excluded.updated_at`,
          itemId,
          position,
          unit,
          completedAt,
          startedAt,
          principal.contributor,
          timestamp
        ),
        stmt(
          env.DB,
          'UPDATE personal_items SET revision=revision+1,updated_at=? WHERE id=?',
          timestamp,
          itemId
        ),
        // Usage history: finishing, the first time it is marked or reached.
        ...(completedAt && !current?.completed_at
          ? [
              activityStatement(env, {
                owner: principal.userId,
                type: 'item_finished',
                itemId,
                source: activitySource(principal.contributor),
                props: {
                  daysFromSave: row.saved_at
                    ? Math.max(
                        0,
                        Math.round((Date.parse(timestamp) - Date.parse(row.saved_at)) / 864e5)
                      )
                    : null,
                },
                at: timestamp,
              }),
            ]
          : []),
      ],
      result: { position, unit, completedAt, startedAt, updatedAt: timestamp },
    };
  });
}
