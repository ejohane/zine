import { xAvatarHealth } from './people-avatars';
import { finderHealth } from './people-appearances';
import { pushToOwner } from './push';
import { Hono } from 'hono';
import { z } from 'zod4';
import { all, ApiError, atomicOwnerWrite, now, operationGeneration, stmt } from './lib';
import { usageSummary } from './usage';
import { scheduleIndexes, dispatchOutbox } from './jobs';
import { legacySyncConfig, legacySyncStatus, syncLegacy } from './legacy-sync';
import type { AppEnv, Env } from './types';

export const alertCodes = [
  'queue_stalled',
  'jobs_failed',
  'subscriptions_stale',
  'cron_stale',
  'cron_failed',
  'home_edition_stale',
  'cloudflare_monitor',
] as const;
export type AlertCode = (typeof alertCodes)[number];

/** What a push says when an alert opens. */
const alertMessages: Record<AlertCode, { title: string; body: string }> = {
  queue_stalled: {
    title: 'Background work is stuck',
    body: 'Jobs have waited more than 15 minutes.',
  },
  jobs_failed: {
    title: 'Background jobs failed',
    body: 'Some lookups or syncs failed for good in the last day.',
  },
  subscriptions_stale: {
    title: 'Subscriptions are behind',
    body: 'A subscription has not been checked for over an hour.',
  },
  cron_stale: { title: 'Scheduled work stopped', body: 'No successful run in 15 minutes.' },
  cron_failed: { title: 'Scheduled run failed', body: 'The last scheduled run ended in an error.' },
  home_edition_stale: {
    title: 'No new Home edition',
    body: 'The daily edition has not published in 26 hours.',
  },
  cloudflare_monitor: { title: 'Cloudflare alert', body: 'A Cloudflare monitor fired.' },
};
/** A Cloudflare monitor alert stays open this long after its last webhook. */
const EXTERNAL_ALERT_MS = 60 * 60 * 1000;
const EDITION_STALE_MS = 26 * 60 * 60 * 1000;
/** A failed job keeps `jobs_failed` open this long. Older failures are history, not an alert. */
const FAILED_RECENT_MS = 24 * 60 * 60 * 1000;
export const alertSchema = z.object({
  code: z.enum(alertCodes),
  status: z.enum(['open', 'resolved']),
  firstSeenAt: z.string(),
  lastSeenAt: z.string(),
  resolvedAt: z.string().nullable(),
  occurrences: z.number().int(),
});

/** Owner projections contain aggregate counts, never another owner's jobs or source URLs. */
export async function operationalStatus(env: Env, owner: string) {
  const timestamp = now();
  const [jobs, subscriptions, heartbeat, usage, indexing, edition, external] = await Promise.all([
    stmt(
      env.DB,
      // The status list is written as in the jobs_unfinished index, so finished jobs are never read.
      // A failed job's available_at is when it failed plus its last retry delay, an hour at most,
      // and is in that index too, so recent failures are told from old ones without reading rows.
      `SELECT COALESCE(SUM(status='failed' AND available_at>=?),0) AS failed,
      COALESCE(SUM(status='failed'),0) AS failedTotal,
      COALESCE(SUM(status='pending' AND available_at<=?),0) AS ready,
      COALESCE(SUM(status='running' AND lease_until<?),0) AS expiredLeases,
      MIN(CASE WHEN status='pending' AND available_at<=? THEN available_at END) AS oldestReadyAt
      FROM jobs INDEXED BY jobs_unfinished WHERE owner_id=? AND status IN ('pending','running','failed')`,
      new Date(Date.now() - FAILED_RECENT_MS).toISOString(),
      timestamp,
      timestamp,
      timestamp,
      owner
    ).first<{
      failed: number;
      failedTotal: number;
      ready: number;
      expiredLeases: number;
      oldestReadyAt: string | null;
    }>(),
    stmt(
      env.DB,
      `SELECT COUNT(*) AS active,
      COALESCE(SUM(next_poll_at<?),0) AS stale,
      COALESCE(SUM(last_error_code IS NOT NULL),0) AS errors,
      MIN(last_success_at) AS oldestSuccessAt FROM subscriptions WHERE owner_id=? AND status='active'`,
      new Date(Date.now() - 3600000).toISOString(),
      owner
    ).first<{
      active: number;
      stale: number;
      errors: number;
      oldestSuccessAt: string | null;
    }>(),
    stmt(
      env.DB,
      'SELECT started_at,succeeded_at,failed_at,error_category FROM service_checks WHERE name=?',
      'cron'
    ).first<{
      started_at: string;
      succeeded_at: string | null;
      failed_at: string | null;
      error_category: string | null;
    }>(),
    usageSummary(env, owner),
    stmt(
      env.DB,
      `SELECT COUNT(*) AS total,COALESCE(SUM(r.requested_revision>r.indexed_revision),0) AS dirty FROM index_requests r JOIN personal_items p ON p.id=r.item_id WHERE p.owner_id=?`,
      owner
    ).first<{ total: number; dirty: number }>(),
    stmt(env.DB, 'SELECT generated_at FROM home_editions WHERE owner_id=?', owner).first<string>(
      'generated_at'
    ),
    stmt(
      env.DB,
      "SELECT last_seen_at FROM operational_alerts WHERE owner_id=? AND code='cloudflare_monitor' AND status='open'",
      owner
    ).first<string>('last_seen_at'),
  ]);
  const oldestReadyAgeSeconds = jobs?.oldestReadyAt
    ? Math.max(0, Math.floor((Date.now() - Date.parse(jobs.oldestReadyAt)) / 1000))
    : 0;
  const cronAgeSeconds = heartbeat?.succeeded_at
    ? Math.max(0, Math.floor((Date.now() - Date.parse(heartbeat.succeeded_at)) / 1000))
    : null;
  const conditions = {
    queue_stalled: oldestReadyAgeSeconds > 900 || (jobs?.expiredLeases ?? 0) > 0,
    jobs_failed: (jobs?.failed ?? 0) > 0,
    subscriptions_stale: (subscriptions?.stale ?? 0) > 0,
    cron_stale: cronAgeSeconds === null || cronAgeSeconds > 900,
    cron_failed:
      !!heartbeat?.failed_at &&
      (!heartbeat.succeeded_at || heartbeat.failed_at > heartbeat.succeeded_at),
    // Only for an owner whose Home has had an edition: a daily run that stopped publishing.
    home_edition_stale: !!edition && Date.now() - Date.parse(edition) > EDITION_STALE_MS,
    // Opened by Cloudflare's webhook (receiveCloudflareAlert); closes an hour after the last one.
    cloudflare_monitor: !!external && Date.now() - Date.parse(external) < EXTERNAL_ALERT_MS,
  };
  return {
    observedAt: timestamp,
    deploymentId: env.DEPLOYMENT?.id ?? 'local',
    environment: env.ENVIRONMENT,
    jobs: { ...jobs!, oldestReadyAgeSeconds },
    subscriptions: subscriptions!,
    cron: {
      lastStartedAt: heartbeat?.started_at ?? null,
      lastSucceededAt: heartbeat?.succeeded_at ?? null,
      lastFailedAt: heartbeat?.failed_at ?? null,
      errorCategory: heartbeat?.error_category ?? null,
      ageSeconds: cronAgeSeconds,
    },
    conditions,
    indexing: indexing!,
    usage,
    scope:
      'Owner aggregates and shared scheduler heartbeat; ready work excludes quota/provider-deferred jobs until their due time',
  };
}

export async function checkOperations(env: Env, owner: string) {
  const epoch = await operationGeneration(env, owner);
  const status = await operationalStatus(env, owner);
  const wasOpen = new Set(
    (await listAlerts(env, owner)).filter((a) => a.status === 'open').map((a) => a.code)
  );
  await atomicOwnerWrite(
    env,
    owner,
    // A Cloudflare alert is opened (and its time kept) only by its webhook; checks only close it.
    alertCodes
      .filter((code) => !(code === 'cloudflare_monitor' && status.conditions[code]))
      .map((code) =>
        status.conditions[code]
          ? stmt(
              env.DB,
              `INSERT INTO operational_alerts(owner_id,code,status,first_seen_at,last_seen_at) VALUES(?,?,'open',?,?)
      ON CONFLICT(owner_id,code) DO UPDATE SET status='open',
      first_seen_at=CASE WHEN operational_alerts.status='resolved' THEN excluded.first_seen_at ELSE operational_alerts.first_seen_at END,
      last_seen_at=excluded.last_seen_at,resolved_at=NULL,
      occurrences=operational_alerts.occurrences+CASE WHEN operational_alerts.status='resolved' THEN 1 ELSE 0 END`,
              owner,
              code,
              status.observedAt,
              status.observedAt
            )
          : stmt(
              env.DB,
              `UPDATE operational_alerts SET status='resolved',resolved_at=?,last_seen_at=? WHERE owner_id=? AND code=? AND status='open'`,
              status.observedAt,
              status.observedAt,
              owner,
              code
            )
      ),
    epoch
  );
  const alerts = await listAlerts(env, owner);
  // A push for each alert that just opened; one that stays open is not repeated.
  for (const alert of alerts)
    if (alert.status === 'open' && !wasOpen.has(alert.code) && alert.code !== 'cloudflare_monitor')
      await pushToOwner(env, owner, {
        ...alertMessages[alert.code],
        link: 'zine://status',
        collapseId: alert.code,
      });
  return { status, alerts };
}

/** Cloudflare Notifications webhook body (monitors and other alert types). */
const cloudflareAlertSchema = z
  .object({
    name: z.string().max(200).optional(),
    text: z.string().max(4000).optional(),
    alert_type: z.string().max(200).optional(),
  })
  .passthrough();

/**
 * A Cloudflare monitor fired: open (or refresh) `cloudflare_monitor` for the alert owner and push
 * its text. Cloudflare's text is the monitor's own name and description, set up by the owner.
 */
export async function receiveCloudflareAlert(env: Env, body: unknown) {
  const owner = env.OPS_ALERT_OWNER;
  if (!owner) throw new ApiError(503, 'not_configured', 'No alert owner is configured');
  const alert = cloudflareAlertSchema.parse(body);
  const timestamp = now();
  await stmt(
    env.DB,
    `INSERT INTO operational_alerts(owner_id,code,status,first_seen_at,last_seen_at) VALUES(?,'cloudflare_monitor','open',?,?)
    ON CONFLICT(owner_id,code) DO UPDATE SET status='open',
    first_seen_at=CASE WHEN operational_alerts.status='resolved' THEN excluded.first_seen_at ELSE operational_alerts.first_seen_at END,
    last_seen_at=excluded.last_seen_at,resolved_at=NULL,
    occurrences=operational_alerts.occurrences+1`,
    owner,
    timestamp,
    timestamp
  ).run();
  const push = await pushToOwner(env, owner, {
    title: alert.name?.trim() || alertMessages.cloudflare_monitor.title,
    body: alert.text?.trim() || alertMessages.cloudflare_monitor.body,
    link: 'zine://status',
    collapseId: 'cloudflare:' + (alert.name ?? alert.alert_type ?? 'monitor'),
  });
  console.warn(
    JSON.stringify({
      event: 'cloudflare_alert',
      alertType: alert.alert_type ?? null,
      sent: push.sent,
    })
  );
  return { received: true, pushed: push.sent };
}

/** Constant-time comparison of the webhook secret. */
export async function sameSecret(given: string | undefined, expected: string | undefined) {
  if (!given || !expected) return false;
  const hash = async (value: string) =>
    new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value)));
  const [a, b] = await Promise.all([hash(given), hash(expected)]);
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a[i] ^ b[i];
  return diff === 0;
}
export function listAlerts(env: Env, owner: string) {
  return all<z.infer<typeof alertSchema>>(
    env.DB,
    `SELECT code,status,first_seen_at AS firstSeenAt,last_seen_at AS lastSeenAt,resolved_at AS resolvedAt,occurrences FROM operational_alerts WHERE owner_id=? ORDER BY code`,
    owner
  );
}
export const operationsRoutes = new Hono<AppEnv>();
operationsRoutes.get('/ops/status', async (c) =>
  c.json(await operationalStatus(c.env, c.get('principal').userId))
);
operationsRoutes.get('/ops/usage', async (c) =>
  c.json(await usageSummary(c.env, c.get('principal').userId))
);
operationsRoutes.get('/ops/alerts', async (c) =>
  c.json({ alerts: await listAlerts(c.env, c.get('principal').userId) })
);
operationsRoutes.post('/ops/check', async (c) =>
  c.json(await checkOperations(c.env, c.get('principal').userId))
);
// Shared X-picture lookups (docs/people.md, "Pictures"): counts and error codes only, no handles.
operationsRoutes.get('/ops/people-pictures', async (c) => c.json(await xAvatarHealth(c.env)));
// The appearance finder (docs/people.md, "Follow a person"): counts only, no names.
operationsRoutes.get('/ops/people-finder', async (c) => c.json(await finderHealth(c.env)));
operationsRoutes.get('/ops/legacy-sync', async (c) =>
  c.json(await legacySyncStatus(c.env, c.get('principal').userId))
);
const legacySyncSchema = z
  .object({
    dryRun: z.boolean().default(true),
    after: z
      .object({ updatedAt: z.string().max(40), id: z.string().max(100) })
      .strict()
      .optional(),
  })
  .strict();
operationsRoutes.post('/ops/legacy-sync', async (c) => {
  if (legacySyncConfig(c.env)?.owner !== c.get('principal').userId)
    throw new ApiError(404, 'not_configured', 'Legacy sync is not configured for this account');
  const input = legacySyncSchema.parse(await c.req.json().catch(() => ({})));
  if (!input.dryRun && input.after)
    throw new ApiError(422, 'invalid_request', 'Only a dry run can start from a chosen cursor');
  return c.json(await syncLegacy(c.env, input));
});

/** A bounded rotating owner scan prevents a large account set from exhausting a cron invocation. */
export async function scheduledOperations(env: Env) {
  const cursor =
    (await stmt(env.DB, "SELECT value FROM service_state WHERE name='ops_cursor'").first<string>(
      'value'
    )) ?? '';
  const owners = await all<{ owner_id: string; generation: number }>(
    env.DB,
    // Steps from one owner to the next through the owner index. UNION over jobs would read every
    // job ever run (about 440,000 rows on 2026-12-22) to find a handful of owners.
    `WITH RECURSIVE job_owners(owner_id) AS (
      SELECT MIN(owner_id) FROM jobs WHERE owner_id>?1
      UNION ALL
      SELECT (SELECT MIN(j.owner_id) FROM jobs j WHERE j.owner_id>o.owner_id) FROM job_owners o WHERE o.owner_id IS NOT NULL
    )
    SELECT o.owner_id,COALESCE(g.generation,0) AS generation FROM (
      SELECT owner_id FROM job_owners WHERE owner_id IS NOT NULL
      UNION SELECT owner_id FROM subscriptions WHERE owner_id>?1
    ) o LEFT JOIN owner_generations g ON g.owner_id=o.owner_id ORDER BY o.owner_id LIMIT 50`,
    cursor
  );
  for (const { owner_id: owner, generation } of owners) {
    try {
      await checkOperations({ ...env, OPERATION_EPOCH: { owner, generation } }, owner);
    } catch (error) {
      if (!(error instanceof ApiError && error.code === 'account_data_erased')) throw error;
    }
  }
  await stmt(
    env.DB,
    "INSERT INTO service_state(name,value) VALUES('ops_cursor',CASE WHEN EXISTS(SELECT 1 FROM jobs WHERE owner_id=?) OR EXISTS(SELECT 1 FROM subscriptions WHERE owner_id=?) THEN ? ELSE '' END) ON CONFLICT(name) DO UPDATE SET value=excluded.value",
    owners.length === 50 ? owners.at(-1)!.owner_id : '',
    owners.length === 50 ? owners.at(-1)!.owner_id : '',
    owners.length === 50 ? owners.at(-1)!.owner_id : ''
  ).run();
}

operationsRoutes.post('/ops/index/rebuild', async (c) => {
  if (!c.env.VECTORS)
    throw new ApiError(503, 'semantic_index_not_configured', 'Search index is not configured');
  const owner = c.get('principal').userId;
  const result = await atomicOwnerWrite(c.env, owner, [
    stmt(
      c.env.DB,
      `INSERT INTO index_requests(item_id) SELECT id FROM personal_items WHERE owner_id=?
    ON CONFLICT(item_id) DO UPDATE SET requested_revision=index_requests.requested_revision+1`,
      owner
    ),
  ]);
  c.executionCtx.waitUntil(scheduleIndexes(c.env, owner).then(() => dispatchOutbox(c.env, owner)));
  return c.json({ queued: true, items: result[0].meta.changes }, 202);
});
