/**
 * Incremental one-way sync from the previous app's database into this one.
 *
 * Source rows are read in (updated_at,id) order through a binding that this
 * module only ever SELECTs from. Each source row keeps a receipt in
 * legacy_import_records; `applied_json` on the receipt remembers the state this
 * sync last wrote, which lets a later run tell "the owner changed it here" from
 * "this is still what the previous app said".
 */
import { diagnostic } from './diagnostics';
import { all, ApiError, id, now, ownerGeneration, stableId, stmt } from './lib';
import { contentIdentity } from './identity';
import {
  attachLegacyItemsSql,
  chooseLegacyLifecycle,
  createLegacyItemsSql,
} from './legacy-capture';
import type { LegacyItem } from './legacy-capture';
import { projectLegacyLifecycle, projectLegacyProgress } from './legacy-lifecycle';
import type { Env, PersonalRow } from './types';

export interface LegacySyncRow extends LegacyItem {
  provider: string;
}
type Lifecycle = ReturnType<typeof projectLegacyLifecycle>;
type Progress = ReturnType<typeof projectLegacyProgress>;
interface Applied {
  lifecycle: Lifecycle | null;
  progress: Progress;
}
interface Receipt {
  legacy_id: string;
  item_id: string;
  payload_json: string | null;
  applied_json: string | null;
}
interface ProgressRow {
  item_id: string;
  position: number | null;
  unit: string | null;
  completed_at: string | null;
  updated_at: string;
}
export interface LegacyCursor {
  updatedAt: string;
  id: string;
}

/** Same columns as scripts/snapshot-legacy-migration.ts, so receipts stay comparable. */
const SOURCE_QUERY = `SELECT u.id,u.item_id,u.state,u.ingested_at,u.bookmarked_at,u.archived_at,u.last_opened_at,
  u.handoff_url,u.progress_position,u.progress_duration,u.progress_updated_at,u.is_finished,
  u.finished_at,u.created_at,u.updated_at,i.provider,i.provider_id,i.canonical_url,i.content_type,
  i.title,i.summary,i.publisher,i.thumbnail_url,i.duration,i.published_at,i.podcast_destinations,
  i.word_count,i.reading_time_minutes,i.article_content_key,i.created_at AS content_created_at,
  i.updated_at AS content_updated_at,c.name AS creator_name,c.image_url AS creator_image_url,
  a.current_version_id AS current_article_version_id
  FROM user_items u JOIN items i ON i.id=u.item_id LEFT JOIN creators c ON c.id=i.creator_id
  LEFT JOIN article_body_states a ON a.item_id=i.id
  WHERE u.user_id=? AND (u.updated_at>? OR (u.updated_at=? AND u.id>?)) AND u.updated_at<=?
  ORDER BY u.updated_at,u.id LIMIT ?`;

const PAGE = 100;
/** Source writes stamp updated_at before they commit; stay behind them. */
const SETTLE_MS = 15000;
const CONTRIBUTOR = 'zine:legacy-import';

export function legacySyncConfig(env: Env) {
  const owner = env.LEGACY_SYNC_OWNER?.trim();
  if (!env.LEGACY_DB || !owner) return null;
  return {
    source: env.LEGACY_DB,
    owner,
    apply: env.LEGACY_SYNC_MODE === 'apply',
    // Arrivals are copied only for sources this API has no working intake for.
    inboxProviders: new Set(
      (env.LEGACY_SYNC_INBOX_PROVIDERS ?? 'GMAIL,X')
        .split(',')
        .map((value) => value.trim().toUpperCase())
        .filter(Boolean)
    ),
  };
}

const sameLifecycle = (state: Lifecycle | null | undefined, row: PersonalRow) =>
  !!state &&
  row.status === state.status &&
  row.archived === state.archived &&
  row.saved_at === state.savedAt &&
  row.decision_at === state.decisionAt;
const sameProgress = (state: Progress | undefined, row: ProgressRow | undefined) =>
  state
    ? !!row &&
      row.position === state.position &&
      row.unit === state.unit &&
      row.completed_at === state.completedAt
    : !row;

/**
 * Whether the previous app's state replaces the state here.
 * - Still what this sync last wrote: mirror the source, whatever it now says.
 * - Same status on both sides: nothing to decide; dates here are left alone.
 * - Otherwise only an explicit decision can win, and only over an automatic
 *   state or an older decision. A dismissal never replaces a save the owner made here.
 */
export function decideLifecycle(
  projected: Lifecycle,
  applied: Lifecycle | null | undefined,
  row: PersonalRow
): 'in-sync' | 'apply' | 'keep' {
  if (sameLifecycle(projected, row)) return 'in-sync';
  if (sameLifecycle(applied, row)) return 'apply';
  if (row.status === projected.status && row.archived === projected.archived) return 'in-sync';
  if (projected.decisionOrigin !== 'explicit') return 'keep';
  if (row.decision_origin === 'automatic') return 'apply';
  if (projected.status === 'dismissed' && row.status !== 'received') return 'keep';
  return projected.decisionAt > (row.decision_at ?? '') ? 'apply' : 'keep';
}

/**
 * Progress follows the same idea: mirror what was last written, else the newer record wins.
 * "Last written" includes the timestamp, so a write made here that happens to restore the
 * same values still counts as newer.
 */
export function decideProgress(
  projected: Progress,
  applied: Progress | undefined,
  row: ProgressRow | undefined
): 'in-sync' | 'apply' | 'clear' | 'keep' {
  if (sameProgress(projected, row)) return 'in-sync';
  const untouched =
    !!applied && sameProgress(applied, row) && row?.updated_at === applied.updatedAt;
  if (!projected) return untouched ? 'clear' : 'keep';
  if (!row || untouched) return 'apply';
  return projected.updatedAt > row.updated_at ? 'apply' : 'keep';
}

export type LegacySyncAction =
  | 'created'
  | 'updated'
  | 'attached'
  | 'recorded'
  | 'unchanged'
  | 'keptNext'
  | 'inboxLeftToNext'
  | 'deletedInNext'
  | 'skipped';

export interface LegacySyncResult {
  enabled: boolean;
  mode?: 'apply' | 'dry-run';
  reason?: string;
  rows?: number;
  counts?: Partial<Record<LegacySyncAction, number>>;
  cursor?: LegacyCursor;
  caughtUp?: boolean;
  changes?: { legacyId: string; itemId: string; action: LegacySyncAction; detail?: string }[];
}

class Skip extends Error {}

async function chunked<T>(values: string[], read: (json: string) => Promise<T[]>) {
  const rows: T[] = [];
  for (let offset = 0; offset < values.length; offset += PAGE)
    rows.push(...(await read(JSON.stringify(values.slice(offset, offset + PAGE)))));
  return rows;
}

export async function syncLegacy(
  env: Env,
  options: { dryRun?: boolean; after?: LegacyCursor; maxRows?: number; maxWrites?: number } = {}
): Promise<LegacySyncResult> {
  const config = legacySyncConfig(env);
  if (!config) return { enabled: false, reason: 'not_configured' };
  const { owner, source } = config;
  const dryRun = options.dryRun ?? !config.apply;
  if (!dryRun && !config.apply) return { enabled: false, reason: 'mode_off' };
  // Erasing the account here must not be undone by re-importing it.
  if ((await ownerGeneration(env, owner)) !== 0)
    return { enabled: false, reason: 'owner_data_erased' };

  const started = now();
  let cursor: LegacyCursor;
  if (dryRun) {
    cursor = options.after ??
      (await stmt(
        env.DB,
        'SELECT cursor_updated_at AS updatedAt,cursor_id AS id FROM legacy_sync_state WHERE owner_id=?',
        owner
      ).first<LegacyCursor>()) ?? { updatedAt: '', id: '' };
  } else {
    await stmt(env.DB, 'INSERT OR IGNORE INTO legacy_sync_state(owner_id) VALUES(?)', owner).run();
    const lease = new Date(Date.now() + 120000).toISOString();
    const claimed = await stmt(
      env.DB,
      `UPDATE legacy_sync_state SET lease_until=?,last_started_at=? WHERE owner_id=?
        AND (lease_until IS NULL OR lease_until<?) RETURNING cursor_updated_at AS updatedAt,cursor_id AS id`,
      lease,
      started,
      owner,
      started
    ).first<LegacyCursor>();
    if (!claimed) return { enabled: true, mode: 'apply', reason: 'already_running' };
    cursor = claimed;
  }

  const counts: Partial<Record<LegacySyncAction, number>> = {};
  const changes: NonNullable<LegacySyncResult['changes']> = [];
  const record = (legacyId: string, itemId: string, action: LegacySyncAction, detail?: string) => {
    counts[action] = (counts[action] ?? 0) + 1;
    if (!['unchanged', 'recorded', 'inboxLeftToNext'].includes(action) && changes.length < 200)
      changes.push({ legacyId, itemId, action, detail });
  };
  const maxRows = options.maxRows ?? 300;
  const maxWrites = options.maxWrites ?? 40;
  const horizon = new Date(Date.now() - SETTLE_MS).toISOString();
  let rows = 0;
  let writes = 0;
  let caughtUp = false;

  const saveCursor = (extra = '', ...args: (string | null)[]) =>
    stmt(
      env.DB,
      `UPDATE legacy_sync_state SET cursor_updated_at=?,cursor_id=?${extra} WHERE owner_id=?`,
      cursor.updatedAt,
      cursor.id,
      ...args,
      owner
    ).run();

  try {
    const aliases = new Map(
      (
        await all<{ alias_item_id: string; canonical_item_id: string }>(
          env.DB,
          'SELECT alias_item_id,canonical_item_id FROM item_aliases WHERE owner_id=?',
          owner
        )
      ).map((row) => [row.alias_item_id, row.canonical_item_id])
    );
    const canonical = (itemId: string) => {
      for (let depth = 0; aliases.has(itemId); depth++) {
        if (depth > 8) throw new Skip('alias_depth');
        itemId = aliases.get(itemId)!;
      }
      return itemId;
    };

    while (rows < maxRows && writes < maxWrites && !caughtUp) {
      const limit = Math.min(PAGE, maxRows - rows);
      const page = (
        await source
          .prepare(SOURCE_QUERY)
          .bind(owner, cursor.updatedAt, cursor.updatedAt, cursor.id, horizon, limit)
          .all<LegacySyncRow>()
      ).results;
      if (page.length < limit) caughtUp = true;
      if (!page.length) break;

      // One snapshot of this side for the whole page; any write ends the use of
      // the snapshot for that item.
      const receipts = new Map(
        (
          await chunked<Receipt>(
            page.map((row) => row.id),
            (json) =>
              all(
                env.DB,
                `SELECT legacy_id,item_id,payload_json,applied_json FROM legacy_import_records
                WHERE owner_id=? AND section='items' AND legacy_id IN (SELECT value FROM json_each(?))`,
                owner,
                json
              )
          )
        ).map((row) => [row.legacy_id, row])
      );
      const targets = new Map<string, string | null>();
      for (const row of page) {
        const receipt = receipts.get(row.id);
        try {
          targets.set(
            row.id,
            canonical(
              receipt
                ? receipt.item_id
                : await stableId('itm', owner, (await contentIdentity(row.canonical_url)).id)
            )
          );
        } catch {
          targets.set(row.id, null);
        }
      }
      const itemIds = [...new Set([...targets.values()].filter((value) => value !== null))];
      const [items, itemReceipts, progress] = await Promise.all([
        chunked<PersonalRow>(itemIds, (json) =>
          all(
            env.DB,
            'SELECT * FROM personal_items WHERE owner_id=? AND id IN (SELECT value FROM json_each(?))',
            owner,
            json
          )
        ),
        chunked<Receipt>(itemIds, (json) =>
          all(
            env.DB,
            `SELECT legacy_id,item_id,payload_json,applied_json FROM legacy_import_records
            WHERE owner_id=? AND section='items' AND item_id IN (SELECT value FROM json_each(?))`,
            owner,
            json
          )
        ),
        chunked<ProgressRow>(itemIds, (json) =>
          all(
            env.DB,
            'SELECT item_id,position,unit,completed_at,updated_at FROM progress WHERE item_id IN (SELECT value FROM json_each(?))',
            json
          )
        ),
      ]);
      const itemById = new Map(items.map((row) => [row.id, row]));
      const progressById = new Map(progress.map((row) => [row.item_id, row]));
      const touched = new Set<string>();
      const projectedIds: string[] = [];
      let stopped = false;

      for (const row of page) {
        if (writes >= maxWrites) {
          stopped = true;
          break;
        }
        const itemId = targets.get(row.id) ?? null;
        if (itemId && touched.has(itemId)) {
          stopped = true;
          break;
        }
        try {
          if (!itemId) throw new Skip('unsupported_url');
          let projected: Lifecycle;
          try {
            projected = projectLegacyLifecycle(row);
            projectLegacyProgress(row);
          } catch (error) {
            throw new Skip(error instanceof Error ? error.message : 'unprojectable');
          }
          const target = itemById.get(itemId);
          const receipt = receipts.get(row.id);
          if (target?.status === 'deleted' || (receipt && receipt.payload_json === null)) {
            record(row.id, itemId, 'deletedInNext');
          } else if (!target) {
            if (
              aliases.size &&
              itemId !==
                (await stableId('itm', owner, (await contentIdentity(row.canonical_url)).id))
            )
              throw new Skip('alias_target_missing');
            if (
              projected.decisionOrigin === 'automatic' &&
              !config.inboxProviders.has(row.provider)
            ) {
              record(row.id, itemId, 'inboxLeftToNext');
            } else {
              if (!dryRun) {
                const sql = await createLegacyItemsSql(owner, 0, [[row]], id('legacy_sync'));
                const content = await contentIdentity(row.canonical_url);
                const timestamp = now();
                const statements = sql.map((text) => env.DB.prepare(text));
                // Fetch this API's own metadata and understanding for items the owner can see.
                if (projected.status !== 'dismissed')
                  statements.splice(
                    -1,
                    0,
                    stmt(
                      env.DB,
                      `INSERT INTO jobs(id,owner_id,item_id,kind,payload_json,status,available_at,created_at,updated_at)
                      VALUES(?,?,?,'enrich',?,'pending',?,?,?)`,
                      id('job'),
                      owner,
                      itemId,
                      JSON.stringify({ contentId: content.id, url: content.url, generation: 0 }),
                      timestamp,
                      timestamp,
                      timestamp
                    )
                  );
                await env.DB.batch(statements);
                writes++;
                touched.add(itemId);
              }
              record(row.id, itemId, 'created', projected.status);
            }
          } else {
            const group = itemReceipts
              .filter((other) => other.item_id === itemId && other.legacy_id !== row.id)
              .filter((other) => other.payload_json !== null);
            const rowsForItem = [
              ...group.map((other) => JSON.parse(other.payload_json!) as LegacyItem),
              row,
            ];
            const representative = chooseLegacyLifecycle(rowsForItem);
            const lifecycle = projectLegacyLifecycle(representative);
            const itemProgress = projectLegacyProgress(representative);
            const appliedRecord = itemReceipts.find(
              (other) => other.item_id === itemId && other.applied_json !== null
            );
            const applied = appliedRecord
              ? (JSON.parse(appliedRecord.applied_json!) as Applied)
              : null;
            const current = progressById.get(itemId);
            const lifeDecision = decideLifecycle(lifecycle, applied?.lifecycle, target);
            const progressDecision = decideProgress(itemProgress, applied?.progress, current);
            const nextApplied: Applied = {
              lifecycle:
                lifeDecision === 'apply' || sameLifecycle(lifecycle, target)
                  ? lifecycle
                  : (applied?.lifecycle ?? null),
              progress: progressDecision === 'keep' ? (applied?.progress ?? null) : itemProgress,
            };
            const appliedJson =
              nextApplied.lifecycle || nextApplied.progress ? JSON.stringify(nextApplied) : null;
            const payload = JSON.stringify(row);
            const changesItem =
              lifeDecision === 'apply' || ['apply', 'clear'].includes(progressDecision);
            const receiptCurrent =
              receipt?.payload_json === payload &&
              (appliedRecord?.legacy_id ?? null) === (appliedJson ? representative.id : null) &&
              (appliedRecord?.applied_json ?? null) === appliedJson;
            const action: LegacySyncAction = changesItem
              ? 'updated'
              : !receipt
                ? 'attached'
                : lifeDecision === 'keep' || progressDecision === 'keep'
                  ? 'keptNext'
                  : receiptCurrent
                    ? 'unchanged'
                    : 'recorded';
            if (!dryRun && !(receiptCurrent && !changesItem)) {
              const guard = id('legacy_sync');
              const timestamp = now();
              const statements = [
                stmt(
                  env.DB,
                  `INSERT INTO write_guards(id,valid) SELECT ?,
                    COALESCE((SELECT revision FROM personal_items WHERE id=? AND owner_id=? AND status!='deleted'),-1)=?
                    AND COALESCE((SELECT generation FROM owner_generations WHERE owner_id=?),0)=0
                    AND NOT EXISTS(SELECT 1 FROM item_aliases WHERE owner_id=? AND alias_item_id=?)`,
                  guard,
                  itemId,
                  owner,
                  target.revision,
                  owner,
                  owner,
                  itemId
                ),
              ];
              if (lifeDecision === 'apply')
                statements.push(
                  stmt(
                    env.DB,
                    `UPDATE personal_items SET status=?,archived=?,saved_at=?,decision_at=?,decision_origin=?,
                      ingested_at=COALESCE(ingested_at,?),updated_at=?,revision=revision+1 WHERE id=? AND owner_id=?`,
                    lifecycle.status,
                    lifecycle.archived,
                    lifecycle.savedAt,
                    lifecycle.decisionAt,
                    lifecycle.decisionOrigin,
                    representative.ingested_at,
                    timestamp,
                    itemId,
                    owner
                  )
                );
              if (progressDecision === 'apply' && itemProgress)
                statements.push(
                  stmt(
                    env.DB,
                    `INSERT INTO progress(item_id,position,unit,completed_at,contributor,updated_at) VALUES(?,?,?,?,?,?)
                    ON CONFLICT(item_id) DO UPDATE SET position=excluded.position,unit=excluded.unit,
                      completed_at=excluded.completed_at,contributor=excluded.contributor,updated_at=excluded.updated_at`,
                    itemId,
                    itemProgress.position,
                    itemProgress.unit,
                    itemProgress.completedAt,
                    CONTRIBUTOR,
                    itemProgress.updatedAt
                  )
                );
              if (progressDecision === 'clear')
                statements.push(stmt(env.DB, 'DELETE FROM progress WHERE item_id=?', itemId));
              if (lifeDecision !== 'apply' && ['apply', 'clear'].includes(progressDecision))
                statements.push(
                  stmt(
                    env.DB,
                    'UPDATE personal_items SET revision=revision+1,updated_at=? WHERE id=? AND owner_id=?',
                    timestamp,
                    itemId,
                    owner
                  )
                );
              if (receipt)
                statements.push(
                  stmt(
                    env.DB,
                    `UPDATE legacy_import_records SET payload_json=? WHERE owner_id=? AND section='items' AND legacy_id=?`,
                    payload,
                    owner,
                    row.id
                  )
                );
              else {
                // The capture helper carries its own guard; keep only its receipt and occurrence.
                const attach = await attachLegacyItemsSql(
                  owner,
                  0,
                  itemId,
                  [row],
                  undefined,
                  guard
                );
                statements.push(...attach.slice(1, -1).map((text) => env.DB.prepare(text)));
              }
              // Exactly one source record per item carries the applied state.
              statements.push(
                stmt(
                  env.DB,
                  `UPDATE legacy_import_records SET applied_json=CASE WHEN legacy_id=? THEN ? END
                  WHERE owner_id=? AND section='items' AND item_id=?
                    AND applied_json IS NOT CASE WHEN legacy_id=? THEN ? END`,
                  representative.id,
                  appliedJson,
                  owner,
                  itemId,
                  representative.id,
                  appliedJson
                ),
                stmt(env.DB, 'DELETE FROM write_guards WHERE id=?', guard)
              );
              await env.DB.batch(statements);
              writes++;
              touched.add(itemId);
            }
            record(
              row.id,
              itemId,
              action,
              changesItem
                ? [
                    lifeDecision === 'apply'
                      ? `${target.status}${target.archived ? '+archived' : ''}->${lifecycle.status}${lifecycle.archived ? '+archived' : ''}`
                      : '',
                    progressDecision === 'apply' || progressDecision === 'clear' ? 'progress' : '',
                  ]
                    .filter(Boolean)
                    .join(',')
                : undefined
            );
          }
          projectedIds.push(row.id);
        } catch (error) {
          // Only rows that can never project are passed over; anything else
          // stops the run with the cursor before the row.
          const skip =
            error instanceof Skip
              ? error.message
              : error instanceof ApiError && error.status < 500
                ? error.code
                : null;
          if (!skip) throw error;
          if (!dryRun)
            await stmt(
              env.DB,
              `INSERT INTO legacy_sync_skips(owner_id,legacy_id,reason,source_updated_at) VALUES(?,?,?,?)
              ON CONFLICT(owner_id,legacy_id) DO UPDATE SET reason=excluded.reason,source_updated_at=excluded.source_updated_at`,
              owner,
              row.id,
              skip.slice(0, 200),
              row.updated_at
            ).run();
          record(row.id, itemId ?? '', 'skipped', skip);
        }
        rows++;
        cursor = { updatedAt: row.updated_at, id: row.id };
      }
      if (stopped) caughtUp = false;
      if (!dryRun) {
        // A row that projects again is no longer a skip.
        await stmt(
          env.DB,
          'DELETE FROM legacy_sync_skips WHERE owner_id=? AND legacy_id IN (SELECT value FROM json_each(?))',
          owner,
          JSON.stringify(projectedIds)
        ).run();
        await saveCursor();
      }
    }
    if (!dryRun) await copyLegacyOpens(env, owner, source, canonical);
    // Usage history the previous app recorded; a failure here leaves the lifecycle sync intact.
    if (!dryRun)
      await copyLegacyActivity(env, owner, source, canonical).catch((error) =>
        console.warn(JSON.stringify({ event: 'legacy_activity_failed', ...diagnostic(error) }))
      );
    if (!dryRun)
      await saveCursor(
        ',lease_until=NULL,last_succeeded_at=?,last_error=NULL,last_counts_json=?',
        now(),
        JSON.stringify(counts)
      );
  } catch (error) {
    if (!dryRun)
      await saveCursor(
        ',lease_until=NULL,last_failed_at=?,last_error=?',
        now(),
        String(error instanceof Error ? error.message : error).slice(0, 300)
      ).catch(() => {});
    throw error;
  }
  return {
    enabled: true,
    mode: dryRun ? 'dry-run' : 'apply',
    rows,
    counts,
    cursor,
    caughtUp,
    changes,
  };
}

const OPENS_QUERY = `SELECT id,last_opened_at FROM user_items
  WHERE user_id=? AND last_opened_at IS NOT NULL ORDER BY last_opened_at DESC LIMIT ?`;
/** The previous app's latest opens: enough to fill recently opened and its widget. */
const OPENS = 50;

/**
 * Copies the previous app's latest opens into `item_opens`, so recently opened (and the iOS
 * widget reading it) keeps the history from before, and opens still made in the older screens.
 * Read whole each run rather than through the cursor: an open is not a lifecycle change, and
 * the newest few are all that matter. An open here that is newer is kept.
 */
async function copyLegacyOpens(
  env: Env,
  owner: string,
  source: D1Database,
  canonical: (itemId: string) => string
) {
  const opens = (
    await source
      .prepare(OPENS_QUERY)
      .bind(owner, OPENS)
      .all<{ id: string; last_opened_at: string }>()
  ).results.filter((row) => Number.isFinite(Date.parse(row.last_opened_at)));
  if (!opens.length) return;
  const receipts = await all<{ legacy_id: string; item_id: string }>(
    env.DB,
    `SELECT legacy_id,item_id FROM legacy_import_records
    WHERE owner_id=? AND section='items' AND legacy_id IN (SELECT value FROM json_each(?))`,
    owner,
    JSON.stringify(opens.map((row) => row.id))
  );
  const itemFor = new Map(receipts.map((row) => [row.legacy_id, row.item_id]));
  const statements: D1PreparedStatement[] = [];
  for (const row of opens) {
    const itemId = itemFor.get(row.id);
    if (!itemId) continue;
    let target: string;
    try {
      target = canonical(itemId);
    } catch {
      continue;
    }
    statements.push(
      stmt(
        env.DB,
        `INSERT INTO item_opens(item_id,owner_id,opened_at)
          SELECT id,owner_id,? FROM personal_items WHERE id=? AND owner_id=? AND status!='deleted'
        ON CONFLICT(item_id) DO UPDATE SET opened_at=MAX(item_opens.opened_at,excluded.opened_at)`,
        new Date(row.last_opened_at).toISOString(),
        target,
        owner
      )
    );
  }
  if (statements.length) await env.DB.batch(statements);
}

/**
 * The previous app's consumption events (`user_item_consumption_events`), copied into `activity`
 * with source `legacy`, so stats and feed preferences start with history. Read in event order from
 * a cursor kept in `service_state`, at most `LEGACY_ACTIVITY_BATCH` per run; ids are derived from
 * the legacy event id, so a repeat writes nothing. Progress deltas and un-finishes are left out.
 * Events for items this API never imported (or later deleted) are skipped, and so are the new
 * app's own opens mirrored to the previous app (MIRROR_WINDOW_DAYS).
 */
const LEGACY_ACTIVITY_BATCH = 400;
/**
 * The new app also reports its opens to the previous app (for its Jump Back In), so the same open
 * arrives twice. A legacy event within 5 minutes of the same event recorded here is that mirror.
 */
const MIRROR_WINDOW_DAYS = 5 / (24 * 60);
const LEGACY_ACTIVITY_TYPES: Record<string, { type: string; props: Record<string, string> }> = {
  OPENED: { type: 'item_opened', props: {} },
  SAVED: { type: 'item_saved', props: {} },
  FINISHED: { type: 'item_finished', props: {} },
  DISMISSED: { type: 'inbox_triaged', props: { action: 'dismissed' } },
  MORE_LIKE_THIS: { type: 'item_feedback', props: { signal: 'more' } },
  LESS_LIKE_THIS: { type: 'item_feedback', props: { signal: 'less' } },
  ALREADY_KNEW: { type: 'item_feedback', props: { signal: 'already_knew' } },
};

export async function copyLegacyActivity(
  env: Env,
  owner: string,
  source: D1Database,
  canonical: (itemId: string) => string
) {
  const cursorName = 'legacy_activity_cursor:' + owner;
  const cursor = JSON.parse(
    (await stmt(env.DB, 'SELECT value FROM service_state WHERE name=?', cursorName).first<string>(
      'value'
    )) ?? '{"at":0,"id":""}'
  ) as { at: number; id: string };
  const events = (
    await source
      .prepare(
        `SELECT id,user_item_id,event_type,occurred_at FROM user_item_consumption_events
        WHERE user_id=? AND (occurred_at>? OR (occurred_at=? AND id>?))
        ORDER BY occurred_at,id LIMIT ?`
      )
      .bind(owner, cursor.at, cursor.at, cursor.id, LEGACY_ACTIVITY_BATCH)
      .all<{ id: string; user_item_id: string; event_type: string; occurred_at: number }>()
  ).results;
  if (!events.length) return { copied: 0 };
  const receipts = await all<{ legacy_id: string; item_id: string }>(
    env.DB,
    `SELECT legacy_id,item_id FROM legacy_import_records
    WHERE owner_id=? AND section='items' AND legacy_id IN (SELECT value FROM json_each(?))`,
    owner,
    JSON.stringify([...new Set(events.map((event) => event.user_item_id))])
  );
  const itemFor = new Map(receipts.map((row) => [row.legacy_id, row.item_id]));
  const recordedAt = new Date().toISOString();
  const statements: D1PreparedStatement[] = [];
  for (const event of events) {
    const mapping = LEGACY_ACTIVITY_TYPES[event.event_type];
    const itemId = itemFor.get(event.user_item_id);
    if (!mapping || !itemId || !Number.isFinite(event.occurred_at)) continue;
    let target: string;
    try {
      target = canonical(itemId);
    } catch {
      continue;
    }
    const occurredAt = new Date(event.occurred_at).toISOString();
    statements.push(
      stmt(
        env.DB,
        `INSERT OR IGNORE INTO activity(id,owner_id,type,item_id,surface,source,props_json,occurred_at,recorded_at)
          SELECT ?,?,?,id,NULL,'legacy',?,?,? FROM personal_items WHERE id=? AND owner_id=? AND status!='deleted'
          AND NOT EXISTS(SELECT 1 FROM activity x WHERE x.owner_id=? AND x.item_id=? AND x.type=? AND x.source!='legacy'
            AND abs(julianday(x.occurred_at)-julianday(?))<?)`,
        'act_legacy_' + event.id,
        owner,
        mapping.type,
        JSON.stringify(mapping.props),
        occurredAt,
        recordedAt,
        target,
        owner,
        owner,
        target,
        mapping.type,
        occurredAt,
        MIRROR_WINDOW_DAYS
      )
    );
  }
  const last = events.at(-1)!;
  statements.push(
    stmt(
      env.DB,
      'INSERT INTO service_state(name,value) VALUES(?,?) ON CONFLICT(name) DO UPDATE SET value=excluded.value',
      cursorName,
      JSON.stringify({ at: last.occurred_at, id: last.id })
    )
  );
  const results = await env.DB.batch(statements);
  return {
    copied: results.slice(0, -1).reduce((sum, result) => sum + (result.meta.changes ?? 0), 0),
  };
}

export async function legacySyncStatus(env: Env, owner: string) {
  const config = legacySyncConfig(env);
  if (!config || config.owner !== owner) return { configured: false };
  const [state, skips] = await Promise.all([
    stmt(env.DB, 'SELECT * FROM legacy_sync_state WHERE owner_id=?', owner).first<{
      cursor_updated_at: string;
      cursor_id: string;
      last_started_at: string | null;
      last_succeeded_at: string | null;
      last_failed_at: string | null;
      last_error: string | null;
      last_counts_json: string | null;
    }>(),
    all<{ legacyId: string; reason: string; sourceUpdatedAt: string }>(
      env.DB,
      `SELECT legacy_id AS legacyId,reason,source_updated_at AS sourceUpdatedAt FROM legacy_sync_skips
      WHERE owner_id=? ORDER BY source_updated_at DESC LIMIT 50`,
      owner
    ),
  ]);
  return {
    configured: true,
    mode: config.apply ? 'apply' : 'off',
    inboxProviders: [...config.inboxProviders],
    cursor: state ? { updatedAt: state.cursor_updated_at, id: state.cursor_id } : null,
    lastStartedAt: state?.last_started_at ?? null,
    lastSucceededAt: state?.last_succeeded_at ?? null,
    lastFailedAt: state?.last_failed_at ?? null,
    lastError: state?.last_error ?? null,
    lastCounts: state?.last_counts_json ? JSON.parse(state.last_counts_json) : null,
    skips,
  };
}
