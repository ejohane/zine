/**
 * Opens: when the owner last handed an item to where it lives (the bookmark page's Open button,
 * "Open original", a chapter, a row's Play). One timestamp per item, newest wins. "Recently
 * opened" lists open items (saved or waiting in the inbox, not archived, not finished) by it,
 * which is what the iOS home screen widget shows.
 */
import { all, canonicalItemOperation, now, ownedItem, stmt } from './lib';
import { getItems, patchItem } from './items';
import { withReadingFacts } from './home';
import { openActivityStatement, type ActivitySource, type OpenContext } from './activity';
import type { Env } from './types';

export async function recordOpen(
  env: Env,
  owner: string,
  itemId: string,
  at = now(),
  usage?: { source: ActivitySource; context: OpenContext }
) {
  return canonicalItemOperation(env, owner, itemId, async (canonical) => {
    await ownedItem(env, owner, canonical);
    const open = stmt(
      env.DB,
      `INSERT INTO item_opens(item_id,owner_id,opened_at)
        SELECT id,owner_id,? FROM personal_items WHERE id=? AND owner_id=? AND status!='deleted'
      ON CONFLICT(item_id) DO UPDATE SET opened_at=MAX(item_opens.opened_at,excluded.opened_at)
      RETURNING item_id AS itemId,opened_at AS openedAt`,
      at,
      canonical,
      owner
    );
    // Every open is kept in the usage history too, with where it came from; `item_opens` keeps
    // only the latest.
    const [result] = await env.DB.batch<{ itemId: string; openedAt: string }>([
      open,
      ...(usage
        ? [await openActivityStatement(env, owner, canonical, usage.source, usage.context, at)]
        : []),
    ]);
    const row = result.results[0];
    if (!row) await ownedItem(env, owner, canonical);
    return row!;
  });
}

/**
 * Saves a starter item the reader just opened (docs/starter-edition.md): it was waiting outside
 * Inbox, and opening it is the reader choosing it. Anything else is left as it is.
 */
export async function saveOpenedStarter(
  env: Env,
  owner: string,
  itemId: string,
  source: ActivitySource
) {
  const row = await stmt(
    env.DB,
    "SELECT 1 AS starter FROM personal_items WHERE id=? AND owner_id=? AND status='received' AND starter=1",
    itemId,
    owner
  ).first();
  if (row) await patchItem(env, owner, itemId, { status: 'saved' }, source);
}

export type RecentlyOpenedOptions = {
  /** Also list archived and finished items, which are left out by default. */
  includeFinished?: boolean;
  /** Read each article's retained text for `content.readMinutes`; the text is not returned. */
  readingFacts?: boolean;
};

/** The ids of the owner's most recently opened open items, newest first. */
export async function recentlyOpenedIds(
  env: Env,
  owner: string,
  limit: number,
  { includeFinished = false }: RecentlyOpenedOptions = {}
) {
  const open = includeFinished
    ? ''
    : `AND p.archived=0
      AND NOT EXISTS(SELECT 1 FROM progress pr WHERE pr.item_id=p.id AND pr.completed_at IS NOT NULL)`;
  return all<{ id: string; openedAt: string }>(
    env.DB,
    `SELECT o.item_id AS id,o.opened_at AS openedAt FROM item_opens o
      JOIN personal_items p ON p.id=o.item_id AND p.owner_id=o.owner_id
    WHERE o.owner_id=? AND p.status IN ('saved','received') ${open}
      AND NOT EXISTS(SELECT 1 FROM item_aliases a WHERE a.owner_id=o.owner_id AND a.alias_item_id=o.item_id)
    ORDER BY o.opened_at DESC,o.item_id LIMIT ?`,
    owner,
    limit
  );
}

export async function recentlyOpened(
  env: Env,
  owner: string,
  limit: number,
  options: RecentlyOpenedOptions = {}
) {
  const rows = await recentlyOpenedIds(env, owner, limit, options);
  const ids = rows.map((row) => row.id);
  const items = options.readingFacts
    ? (await getItems(env, owner, ids, ['article'])).map((item) => withReadingFacts(item, false))
    : await getItems(env, owner, ids);
  return { items: items.map((item, index) => ({ ...item, openedAt: rows[index].openedAt })) };
}
