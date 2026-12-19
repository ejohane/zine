/**
 * Admin content view: what one account holds and what is reaching it, for ADMIN_OWNERS
 * (src/admin.ts). The answer to "what is coming in for my friend, what do they follow, what is in
 * their Inbox and what did Home put in front of them?". Where src/timeline.ts says what an account
 * did, this says what it has: each followed source with what it has delivered and what became of
 * it, the newest arrivals, the Inbox as it stands, the newest saves, and the current Home (daily,
 * starter or agent-built) with its items. See docs/admin.md.
 *
 * Items show their content type, creator, source and state. An item's title is left out unless the
 * Worker's `ADMIN_ITEM_TITLES` var is "on" (`titles` in the answer says which): reading what a
 * friend has in their Inbox by name is a privacy line Erik chose to keep off by default.
 */
import { getHome } from './home';
import { all } from './lib';
import { SHOWN_CREATOR_NAME } from './query';
import type { Env } from './types';

/** The most items any one list returns; `totals` always counts all of them. */
export const CONTENT_LIST_LIMIT = 100;

export function adminTitlesShown(env: Env) {
  return env.ADMIN_ITEM_TITLES?.trim().toLowerCase() === 'on';
}

export const SHOWN_TITLE = `(SELECT json_extract(d.value_json,'$') FROM contributions d WHERE d.content_id=p.content_id AND d.field='title' AND (d.owner_id IS NULL OR d.owner_id=p.owner_id) ORDER BY CASE WHEN d.category='correction' THEN 1 ELSE 0 END DESC,d.priority DESC,d.created_at,d.id LIMIT 1)`;

type ItemRow = {
  id: string;
  status: string;
  archived: number;
  starter: number;
  createdAt: string;
  savedAt: string | null;
  decisionAt: string | null;
  type: string | null;
  platform: string | null;
  creator: string | null;
  route: string | null;
  contributor: string | null;
  sourceName: string | null;
  openedAt: string | null;
  position: number | null;
  unit: string | null;
  completedAt: string | null;
  title: string | null;
};

export type AdminItem = {
  id: string;
  /** Where the item sits now: Inbox, a starter item waiting outside it, a save (open or archived), dismissed or deleted. */
  state: 'inbox' | 'starter' | 'saved' | 'archived' | 'dismissed' | 'deleted';
  type: string | null;
  platform: string | null;
  creator: string | null;
  /** How it first arrived: `subscription` (a followed source) or `explicit` (saved by the reader), with who saved it. */
  via: { route: string | null; contributor: string | null; source: string | null };
  arrivedAt: string;
  savedAt: string | null;
  /** When it was saved, dismissed or deleted from the Inbox, if it was. */
  decidedAt: string | null;
  openedAt: string | null;
  progress: { position: number | null; unit: string | null; completedAt: string | null } | null;
  /** Null unless titles are switched on (ADMIN_ITEM_TITLES). */
  title: string | null;
};

function itemState(row: ItemRow): AdminItem['state'] {
  if (row.status === 'saved') return row.archived ? 'archived' : 'saved';
  if (row.status === 'received') return row.starter ? 'starter' : 'inbox';
  return row.status === 'dismissed' ? 'dismissed' : 'deleted';
}

function toItem(row: ItemRow, titles: boolean): AdminItem {
  return {
    id: row.id,
    state: itemState(row),
    type: row.type,
    platform: row.platform,
    creator: row.creator,
    via: { route: row.route, contributor: row.contributor, source: row.sourceName },
    arrivedAt: row.createdAt,
    savedAt: row.savedAt,
    decidedAt: row.decisionAt,
    openedAt: row.openedAt,
    progress:
      row.position != null || row.completedAt
        ? { position: row.position, unit: row.unit, completedAt: row.completedAt }
        : null,
    title: titles ? row.title : null,
  };
}

/** One account's items matching `where` (over `p`), with how each arrived and how far it got. */
async function items(
  env: Env,
  owner: string,
  titles: boolean,
  where: string,
  order: string,
  params: (string | number)[] = [],
  limit = CONTENT_LIST_LIMIT
) {
  const rows = await all<ItemRow>(
    env.DB,
    `SELECT p.id,p.status,p.archived,p.starter,p.created_at AS createdAt,p.saved_at AS savedAt,
      p.decision_at AS decisionAt,COALESCE(p.content_type,c.kind) AS type,c.platform,
      ${SHOWN_CREATOR_NAME} AS creator,o.route,o.contributor,s.name AS sourceName,
      io.opened_at AS openedAt,pr.position,pr.unit,pr.completed_at AS completedAt,
      ${titles ? SHOWN_TITLE : 'NULL'} AS title
    FROM personal_items p JOIN content_items c ON c.id=p.content_id
    LEFT JOIN save_occurrences o ON o.id=(SELECT id FROM save_occurrences WHERE item_id=p.id ORDER BY created_at,id LIMIT 1)
    LEFT JOIN subscriptions sub ON sub.id=o.subscription_id
    LEFT JOIN sources s ON s.id=sub.source_id
    LEFT JOIN item_opens io ON io.item_id=p.id
    LEFT JOIN progress pr ON pr.item_id=p.id
    WHERE p.owner_id=? AND ${where} ORDER BY ${order} LIMIT ?`,
    owner,
    ...params,
    limit
  );
  return rows.map((row) => toItem(row, titles));
}

function periodStart(days: number) {
  const now = new Date();
  const from = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  from.setUTCDate(from.getUTCDate() - (days - 1));
  return from.toISOString();
}

type Collection = { title: string; itemIds: string[]; layout?: string };

function parseCollections(text: string): Collection[] {
  try {
    const draft = JSON.parse(text) as { collections?: Collection[] };
    return Array.isArray(draft.collections)
      ? draft.collections.filter(
          (collection) => typeof collection.title === 'string' && Array.isArray(collection.itemIds)
        )
      : [];
  } catch {
    return [];
  }
}

export async function adminContent(env: Env, owner: string, days: number) {
  const titles = adminTitlesShown(env);
  const from = periodStart(days);
  const [
    totals,
    following,
    delivered,
    incoming,
    inbox,
    saves,
    editionRows,
    dailyRows,
    starterRows,
  ] = await Promise.all([
    all<{
      inbox: number;
      starter: number;
      saved: number;
      archived: number;
      dismissed: number;
      arrived: number;
      fromSubscriptions: number;
      savedInPeriod: number;
      dismissedInPeriod: number;
      openedInPeriod: number;
    }>(
      env.DB,
      `SELECT COALESCE(SUM(p.status='received' AND p.starter=0),0) AS inbox,
          COALESCE(SUM(p.status='received' AND p.starter=1),0) AS starter,
          COALESCE(SUM(p.status='saved' AND p.archived=0),0) AS saved,
          COALESCE(SUM(p.status='saved' AND p.archived=1),0) AS archived,
          COALESCE(SUM(p.status='dismissed'),0) AS dismissed,
          COALESCE(SUM(p.created_at>=?),0) AS arrived,
          COALESCE(SUM(p.created_at>=? AND EXISTS(SELECT 1 FROM save_occurrences o WHERE o.item_id=p.id AND o.route='subscription')),0) AS fromSubscriptions,
          COALESCE(SUM(p.status='saved' AND p.saved_at>=?),0) AS savedInPeriod,
          COALESCE(SUM(p.status='dismissed' AND p.decision_at>=?),0) AS dismissedInPeriod,
          COALESCE(SUM(EXISTS(SELECT 1 FROM item_opens io WHERE io.item_id=p.id AND io.opened_at>=?)),0) AS openedInPeriod
        FROM personal_items p WHERE p.owner_id=? AND p.status!='deleted'`,
      from,
      from,
      from,
      from,
      from,
      owner
    ),
    all<{
      id: string;
      name: string | null;
      platform: string;
      url: string;
      status: string;
      autoSave: number;
      followedAt: string;
      lastCheckedAt: string | null;
      lastError: string | null;
    }>(
      env.DB,
      `SELECT sub.id,s.name,s.platform,s.url,sub.status,sub.auto_save AS autoSave,
          sub.created_at AS followedAt,sub.last_success_at AS lastCheckedAt,sub.last_error_code AS lastError
        FROM subscriptions sub JOIN sources s ON s.id=sub.source_id
        WHERE sub.owner_id=? ORDER BY sub.status,sub.created_at,s.name`,
      owner
    ),
    // What each subscription delivered, read from the owner's items (indexed) to their
    // occurrences, and what became of it.
    all<{
      subscriptionId: string;
      total: number;
      inPeriod: number;
      lastArrivalAt: string | null;
      inbox: number;
      starter: number;
      saved: number;
      dismissed: number;
      opened: number;
    }>(
      env.DB,
      `SELECT o.subscription_id AS subscriptionId,COUNT(DISTINCT p.id) AS total,
          COUNT(DISTINCT CASE WHEN o.created_at>=? THEN p.id END) AS inPeriod,
          MAX(o.created_at) AS lastArrivalAt,
          COUNT(DISTINCT CASE WHEN p.status='received' AND p.starter=0 THEN p.id END) AS inbox,
          COUNT(DISTINCT CASE WHEN p.status='received' AND p.starter=1 THEN p.id END) AS starter,
          COUNT(DISTINCT CASE WHEN p.status='saved' THEN p.id END) AS saved,
          COUNT(DISTINCT CASE WHEN p.status='dismissed' THEN p.id END) AS dismissed,
          COUNT(DISTINCT io.item_id) AS opened
        FROM personal_items p JOIN save_occurrences o ON o.item_id=p.id AND o.route='subscription'
        LEFT JOIN item_opens io ON io.item_id=p.id
        WHERE p.owner_id=? AND o.subscription_id IS NOT NULL GROUP BY o.subscription_id`,
      from,
      owner
    ),
    items(env, owner, titles, "p.status!='deleted' AND p.created_at>=?", 'p.created_at DESC,p.id', [
      from,
    ]),
    items(env, owner, titles, "p.status='received' AND p.starter=0", 'p.created_at DESC,p.id'),
    items(env, owner, titles, "p.status='saved'", 'p.saved_at DESC,p.id'),
    all<{ id: string; generatedAt: string; sections: string }>(
      env.DB,
      'SELECT id,generated_at AS generatedAt,sections_json AS sections FROM home_editions WHERE owner_id=?',
      owner
    ),
    all<{
      day: string;
      status: string;
      editionId: string | null;
      model: string | null;
      error: string | null;
      ranAt: string;
    }>(
      env.DB,
      'SELECT day,status,edition_id AS editionId,model,error,ran_at AS ranAt FROM home_daily_runs WHERE owner_id=?',
      owner
    ),
    all<{
      firstBuiltAt: string;
      lastBuiltAt: string;
      editionId: string | null;
      pushes: number;
      lastPushAt: string | null;
      lastError: string | null;
    }>(
      env.DB,
      `SELECT first_built_at AS firstBuiltAt,last_built_at AS lastBuiltAt,edition_id AS editionId,
          pushes,last_push_at AS lastPushAt,last_error AS lastError FROM starter_editions WHERE owner_id=?`,
      owner
    ),
  ]);

  const count = totals[0];
  const bySubscription = new Map(delivered.map((row) => [row.subscriptionId, row]));
  const edition = editionRows[0] ?? null;
  const daily = dailyRows[0] ?? null;
  const starter = starterRows[0] ?? null;

  // Home as the reader sees it now: the live selection (src/home.ts) over the stored edition,
  // so finished, archived, dismissed and backlogged items are left out as they are in the app.
  const live = await getHome(env, owner);
  const shownIds = live.sections.flatMap((section) => section.cards.map((card) => card.id));
  const shown = shownIds.length
    ? await items(
        env,
        owner,
        titles,
        'p.id IN (SELECT value FROM json_each(?))',
        'p.id',
        [JSON.stringify(shownIds)],
        shownIds.length
      )
    : [];
  const byId = new Map(shown.map((item) => [item.id, item]));
  // Who built the stored edition, from its durable record: the starter run keeps its edition id,
  // and every publish logs `edition_published` with its source (the server for daily and starter
  // builds). The latest daily run's edition id is only a fallback for editions from before that.
  let builtBy: 'starter' | 'daily' | 'agent' | 'unknown' | null = null;
  if (edition) {
    const published = await all<{ source: string }>(
      env.DB,
      `SELECT source FROM activity WHERE owner_id=? AND type='edition_published'
        AND json_extract(props_json,'$.editionId')=? LIMIT 1`,
      owner,
      edition.id
    );
    builtBy =
      starter?.editionId === edition.id
        ? 'starter'
        : published[0]
          ? published[0].source === 'server'
            ? 'daily'
            : 'agent'
          : daily?.editionId === edition.id
            ? 'daily'
            : 'unknown';
  }
  const home = {
    editionId: edition?.id ?? null,
    generatedAt: edition?.generatedAt ?? null,
    builtBy,
    storedItems: edition
      ? parseCollections(edition.sections).reduce((sum, { itemIds }) => sum + itemIds.length, 0)
      : 0,
    sections: live.sections.map((section) => ({
      kind: section.kind,
      title: section.title,
      backlog: section.backlog ?? 0,
      items: section.cards.flatMap((card) => byId.get(card.id) ?? []),
    })),
  };

  return {
    owner,
    period: { days, from, to: new Date().toISOString() },
    titles: titles ? 'shown' : 'hidden',
    totals: {
      inbox: count?.inbox ?? 0,
      starterWaiting: count?.starter ?? 0,
      saved: count?.saved ?? 0,
      archived: count?.archived ?? 0,
      dismissed: count?.dismissed ?? 0,
      following: following.filter((source) => source.status === 'active').length,
      period: {
        arrived: count?.arrived ?? 0,
        fromSubscriptions: count?.fromSubscriptions ?? 0,
        saved: count?.savedInPeriod ?? 0,
        dismissed: count?.dismissedInPeriod ?? 0,
        opened: count?.openedInPeriod ?? 0,
      },
    },
    subscriptions: following.map((source) => {
      const d = bySubscription.get(source.id);
      return {
        name: source.name,
        platform: source.platform,
        url: source.url,
        active: source.status === 'active',
        autoSave: source.autoSave === 1,
        followedAt: source.followedAt,
        lastCheckedAt: source.lastCheckedAt,
        lastError: source.lastError,
        delivered: {
          total: d?.total ?? 0,
          inPeriod: d?.inPeriod ?? 0,
          lastArrivalAt: d?.lastArrivalAt ?? null,
        },
        now: {
          inbox: d?.inbox ?? 0,
          starter: d?.starter ?? 0,
          saved: d?.saved ?? 0,
          dismissed: d?.dismissed ?? 0,
        },
        opened: d?.opened ?? 0,
      };
    }),
    incoming,
    inbox,
    saves,
    home,
    homeRuns: {
      daily: daily
        ? {
            day: daily.day,
            status: daily.status,
            ranAt: daily.ranAt,
            model: daily.model,
            error: daily.error,
          }
        : null,
      starter: starter
        ? {
            firstBuiltAt: starter.firstBuiltAt,
            lastBuiltAt: starter.lastBuiltAt,
            pushes: starter.pushes,
            lastPushAt: starter.lastPushAt,
            lastError: starter.lastError,
          }
        : null,
    },
  };
}
