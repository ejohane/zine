/**
 * Operational metrics: one Workers Analytics Engine data point per request, job attempt and
 * cron run, so error rate, latency and job outcomes can be queried with SQL and alerted on by
 * Cloudflare monitors. The binding is optional: tests and local runs have none, and a write never
 * fails the work it describes.
 *
 * Data point layout (`zine_api_metrics` dataset), the same for every kind:
 *   index1  kind: `request` | `job` | `cron`
 *   blob1   name: request route template (`GET /v1/items/:itemId`), job kind (`enrich:understanding`), `cron`
 *   blob2   outcome: HTTP status class (`2xx`..`5xx`), or `succeeded` | `pending` | `failed` | `cancelled`
 *   blob3   detail: credential source for requests, error code for jobs and cron
 *   blob4   release: `releaseSha`
 *   double1 duration in milliseconds
 *   double2 HTTP status (requests), attempt (jobs), 0 (cron)
 *
 * Failed and slow requests also get a log line, since Workers Logs keep each invocation anyway.
 * See docs/observability.md.
 */
import type { Env } from './types';

export type MetricKind = 'request' | 'job' | 'cron';

const SLOW_REQUEST_MS = 2000;

function write(
  env: Env,
  kind: MetricKind,
  name: string,
  outcome: string,
  detail: string,
  ms: number,
  value: number
) {
  try {
    env.METRICS?.writeDataPoint({
      indexes: [kind],
      blobs: [name, outcome, detail, env.RELEASE_SHA ?? 'unreleased'],
      doubles: [ms, value],
    });
  } catch {
    // Metrics never fail the work they describe.
  }
}

export function recordRequest(
  env: Env,
  request: { route: string; status: number; ms: number; source: string; requestId: string }
) {
  write(
    env,
    'request',
    request.route,
    `${Math.floor(request.status / 100)}xx`,
    request.source,
    request.ms,
    request.status
  );
  if (request.status >= 500 || request.ms >= SLOW_REQUEST_MS)
    console.warn(
      JSON.stringify({
        event: request.status >= 500 ? 'request_error' : 'request_slow',
        route: request.route,
        status: request.status,
        ms: Math.round(request.ms),
        requestId: request.requestId,
        releaseSha: env.RELEASE_SHA ?? 'unreleased',
      })
    );
}

export function recordJob(
  env: Env,
  job: { kind: string; status: string; code?: string | null; ms: number; attempt: number }
) {
  write(env, 'job', job.kind, job.status, job.code ?? '', job.ms, job.attempt);
  console.log(
    JSON.stringify({
      event: 'job_finished',
      kind: job.kind,
      status: job.status,
      code: job.code ?? null,
      ms: Math.round(job.ms),
      attempt: job.attempt,
    })
  );
}

export function recordCron(
  env: Env,
  cron: { status: 'succeeded' | 'failed'; ms: number; code?: string }
) {
  write(env, 'cron', 'cron', cron.status, cron.code ?? '', cron.ms, 0);
}
