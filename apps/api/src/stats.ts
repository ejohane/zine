/**
 * Stats: the owner's usage over a period, read from `activity` (docs/activity.md) with the
 * library's own tables for context. `GET /v1/stats?days=7` and the `zine_stats` MCP tool return
 * the same object. Days are UTC calendar days ending today.
 */
import { Hono } from 'hono';
import { z } from 'zod4';
import { all, stmt } from './lib';
import { SHOWN_CREATOR_NAME } from './query';
import { operationalStatus } from './operations';
import type { AppEnv, Env } from './types';

export const statsQuerySchema = z.object({
  days: z.coerce.number().int().min(1).max(365).default(7),
});

const TYPE = 'COALESCE(p.content_type,c.kind)';

type Count = { n: number };

export async function usageStats(env: Env, owner: string, days: number) {
  const to = new Date();
  const fromDate = new Date(Date.UTC(to.getUTCFullYear(), to.getUTCMonth(), to.getUTCDate()));
  fromDate.setUTCDate(fromDate.getUTCDate() - (days - 1));
  const from = fromDate.toISOString();
  const between = `a.owner_id=? AND a.occurred_at>=?`;

  const [totals, daily, byType, creators, sections, triage, backlog, arrivals, editions] =
    await Promise.all([
      stmt(
        env.DB,
        `SELECT COUNT(DISTINCT substr(a.occurred_at,1,10)) AS daysActive,
          COALESCE(SUM(a.type='session_started'),0) AS sessions,
          COALESCE(SUM(a.type='item_shown'),0) AS shown,
          COALESCE(SUM(a.type='item_opened'),0) AS opened,
          COUNT(DISTINCT CASE WHEN a.type='item_opened' THEN a.item_id END) AS openedItems,
          COALESCE(SUM(a.type='item_finished'),0) AS finished,
          COALESCE(SUM(a.type='item_saved'),0) AS saved,
          COALESCE(SUM(a.type='item_archived'),0) AS archived,
          COALESCE(SUM(a.type='search_run'),0) AS searches
        FROM activity a WHERE ${between}`,
        owner,
        from
      ).first<{
        daysActive: number;
        sessions: number;
        shown: number;
        opened: number;
        openedItems: number;
        finished: number;
        saved: number;
        archived: number;
        searches: number;
      }>(),
      all<{ date: string; opened: number; finished: number; saved: number }>(
        env.DB,
        `SELECT substr(a.occurred_at,1,10) AS date,
          COALESCE(SUM(a.type='item_opened'),0) AS opened,
          COALESCE(SUM(a.type='item_finished'),0) AS finished,
          COALESCE(SUM(a.type='item_saved'),0) AS saved
        FROM activity a WHERE ${between} GROUP BY date ORDER BY date`,
        owner,
        from
      ),
      all<{ type: string; opened: number; finished: number }>(
        env.DB,
        `SELECT ${TYPE} AS type,
          COALESCE(SUM(a.type='item_opened'),0) AS opened,
          COALESCE(SUM(a.type='item_finished'),0) AS finished
        FROM activity a JOIN personal_items p ON p.id=a.item_id JOIN content_items c ON c.id=p.content_id
        WHERE ${between} AND a.type IN ('item_opened','item_finished')
        GROUP BY type ORDER BY opened DESC,finished DESC,type`,
        owner,
        from
      ),
      all<{ name: string; opened: number; finished: number; dismissed: number; shown: number }>(
        env.DB,
        `SELECT name,SUM(opened) AS opened,SUM(finished) AS finished,SUM(dismissed) AS dismissed,SUM(shown) AS shown
        FROM (SELECT ${SHOWN_CREATOR_NAME} AS name,
            a.type='item_opened' AS opened,a.type='item_finished' AS finished,
            a.type='inbox_triaged' AND json_extract(a.props_json,'$.action')='dismissed' AS dismissed,
            a.type='item_shown' AS shown
          FROM activity a JOIN personal_items p ON p.id=a.item_id
          WHERE ${between} AND a.type IN ('item_opened','item_finished','inbox_triaged','item_shown'))
        WHERE name IS NOT NULL AND name!=''
        GROUP BY name HAVING SUM(opened)+SUM(finished)+SUM(dismissed)>0
        ORDER BY SUM(opened)+2*SUM(finished)-SUM(dismissed) DESC,name LIMIT 10`,
        owner,
        from
      ),
      all<{ surface: string | null; section: string | null; opened: number }>(
        env.DB,
        `SELECT a.surface,json_extract(a.props_json,'$.section') AS section,COUNT(*) AS opened
        FROM activity a WHERE ${between} AND a.type='item_opened' AND a.source!='legacy'
        GROUP BY a.surface,section ORDER BY opened DESC LIMIT 15`,
        owner,
        from
      ),
      all<{ action: string; hours: number | null }>(
        env.DB,
        `SELECT json_extract(a.props_json,'$.action') AS action,json_extract(a.props_json,'$.hoursInInbox') AS hours
        FROM activity a WHERE ${between} AND a.type='inbox_triaged'`,
        owner,
        from
      ),
      stmt(
        env.DB,
        `SELECT COUNT(*) AS n FROM personal_items p
        WHERE p.owner_id=? AND p.status='saved' AND p.archived=0
          AND NOT EXISTS(SELECT 1 FROM progress pr WHERE pr.item_id=p.id AND pr.completed_at IS NOT NULL)`,
        owner
      ).first<Count>(),
      stmt(
        env.DB,
        `SELECT
          (SELECT COUNT(*) FROM save_occurrences o WHERE o.owner_id=? AND o.route='subscription' AND o.created_at>=?) AS arrived,
          (SELECT COUNT(*) FROM personal_items p WHERE p.owner_id=? AND p.status='received' AND p.starter=0) AS waiting`,
        owner,
        from,
        owner
      ).first<{ arrived: number; waiting: number }>(),
      stmt(
        env.DB,
        `SELECT COUNT(*) AS n FROM activity a WHERE ${between} AND a.type='edition_published'`,
        owner,
        from
      ).first<Count>(),
    ]);

  const hours = triage
    .map((row) => row.hours)
    .filter((value): value is number => typeof value === 'number')
    .sort((a, b) => a - b);
  const t = totals!;
  return {
    period: { from, to: to.toISOString(), days },
    activity: {
      daysActive: t.daysActive,
      sessions: t.sessions,
      shown: t.shown,
      opened: t.opened,
      openedItems: t.openedItems,
      finished: t.finished,
      saved: t.saved,
      searches: t.searches,
    },
    backlog: {
      open: backlog?.n ?? 0,
      saved: t.saved,
      finished: t.finished,
      archived: t.archived,
      change: t.saved - t.finished - t.archived,
    },
    inbox: {
      arrived: arrivals?.arrived ?? 0,
      saved: triage.filter((row) => row.action === 'saved').length,
      dismissed: triage.filter((row) => row.action === 'dismissed').length,
      waiting: arrivals?.waiting ?? 0,
      medianHoursToTriage: hours.length ? hours[Math.floor((hours.length - 1) / 2)] : null,
    },
    home: { editionsPublished: editions?.n ?? 0, opensBySection: sections },
    byType,
    creators,
    daily,
  };
}

export const statsRoutes = new Hono<AppEnv>();
statsRoutes.get('/stats', async (c) => {
  const { days } = statsQuerySchema.parse(c.req.query());
  return c.json(await usageStats(c.env, c.get('principal').userId, days));
});

/**
 * The owner's service status for the app's Status screen and the `zine_ops` MCP tool: open and
 * recent alerts, scheduler, jobs, subscriptions, the Home edition and push devices. Owner
 * aggregates only, readable with `library:read` (the fuller `/v1/ops/*` routes need `ops:read`).
 */
export async function ownerStatus(env: Env, owner: string) {
  const [status, alerts, edition, devices] = await Promise.all([
    operationalStatus(env, owner),
    all<{
      code: string;
      status: string;
      firstSeenAt: string;
      lastSeenAt: string;
      resolvedAt: string | null;
      occurrences: number;
    }>(
      env.DB,
      `SELECT code,status,first_seen_at AS firstSeenAt,last_seen_at AS lastSeenAt,resolved_at AS resolvedAt,occurrences
      FROM operational_alerts WHERE owner_id=? AND (status='open' OR resolved_at>=?)
      ORDER BY status='open' DESC,last_seen_at DESC`,
      owner,
      new Date(Date.now() - 7 * 864e5).toISOString()
    ),
    stmt(env.DB, 'SELECT generated_at FROM home_editions WHERE owner_id=?', owner).first<string>(
      'generated_at'
    ),
    stmt(env.DB, 'SELECT COUNT(*) AS n FROM devices WHERE owner_id=?', owner).first<number>('n'),
  ]);
  return {
    observedAt: status.observedAt,
    healthy: !alerts.some((alert) => alert.status === 'open'),
    alerts,
    cron: status.cron,
    jobs: {
      failed: status.jobs.failed,
      ready: status.jobs.ready,
      oldestReadyAgeSeconds: status.jobs.oldestReadyAgeSeconds,
    },
    subscriptions: status.subscriptions,
    homeEdition: { generatedAt: edition ?? null },
    push: {
      devices: devices ?? 0,
      configured: Boolean(env.APNS_KEY && env.APNS_KEY_ID && env.APNS_TEAM_ID && env.APNS_TOPIC),
    },
    releaseSha: env.RELEASE_SHA ?? 'unreleased',
  };
}

statsRoutes.get('/status', async (c) =>
  c.json(await ownerStatus(c.env, c.get('principal').userId))
);
