# Observability

How Zine's API reports on itself. Usage history (what the owner does) is separate: see
[activity.md](activity.md). Alerts and their delivery: [operations.md](operations.md) and
[production-controls.md](production-controls.md).

## Metrics (Workers Analytics Engine)

`src/metrics.ts` writes one data point per request, job attempt and cron run to the
`zine_api_metrics` dataset (`zine_api_metrics_staging` on staging) through the `METRICS`
binding. Workers Paid includes 10 million data points a month; Zine writes a few hundred
thousand.

| Column    | Meaning                                                                                                                           |
| --------- | --------------------------------------------------------------------------------------------------------------------------------- |
| `index1`  | `request`, `job` or `cron`                                                                                                        |
| `blob1`   | Route template (`GET /v1/items/:itemId`), job kind (`enrich:understanding`, `sync`, `index`) or `cron`                            |
| `blob2`   | `2xx` to `5xx` for requests; `succeeded`, `pending`, `deferred`, `failed`, `cancelled` for jobs; `succeeded` or `failed` for cron |
| `blob3`   | Credential source for requests (`app`, `web`, `mcp`, `token`, `anonymous`); error code for jobs and cron                          |
| `blob4`   | `releaseSha`                                                                                                                      |
| `double1` | Duration in milliseconds                                                                                                          |
| `double2` | HTTP status (requests), attempt number (jobs), 0 (cron)                                                                           |

Routes are templates, never paths, so no item ids or handles reach the dataset.

Example queries (Analytics Engine SQL API, or a Cloudflare monitor):

```sql
-- 5xx share per route, last hour
SELECT blob1 AS route, SUM(_sample_interval) AS requests,
  SUM(IF(blob2 = '5xx', _sample_interval, 0)) AS errors
FROM zine_api_metrics
WHERE index1 = 'request' AND timestamp > NOW() - INTERVAL '1' HOUR
GROUP BY route ORDER BY errors DESC;

-- p95 latency per route, last day
SELECT blob1 AS route, quantileWeighted(0.95, double1, _sample_interval) AS p95_ms
FROM zine_api_metrics
WHERE index1 = 'request' AND timestamp > NOW() - INTERVAL '1' DAY
GROUP BY route ORDER BY p95_ms DESC;

-- Job outcomes by kind, last day
SELECT blob1 AS kind, blob2 AS outcome, SUM(_sample_interval) AS n
FROM zine_api_metrics
WHERE index1 = 'job' AND timestamp > NOW() - INTERVAL '1' DAY
GROUP BY kind, outcome;

-- Successful cron runs in the last 15 minutes (0 means the cron stopped)
SELECT SUM(_sample_interval) AS runs FROM zine_api_metrics
WHERE index1 = 'cron' AND blob2 = 'succeeded' AND timestamp > NOW() - INTERVAL '15' MINUTE;
```

## Alerts and push notifications

Alerts live in `operational_alerts` (see [production-controls.md](production-controls.md)).
Delivery is a push notification from Zine itself:

- The app registers its APNs device token with `POST /v1/devices` (`{token, environment, appVersion}`);
  `DELETE /v1/devices/{id}` stops it. A token Apple reports as gone is deleted.
- When `POST /v1/ops/check` or the cron finds an alert newly open, every device of the owner
  gets one push (`apns-collapse-id` is the alert code; tapping opens `zine://status`).
- `POST /v1/devices/test` sends a test push; 503 `push_not_configured` without an APNs key.
- Configuration: vars `APNS_TEAM_ID`, `APNS_TOPIC` (`app.zine.native`), `OPS_ALERT_OWNER`;
  secrets `APNS_KEY` (the .p8 file's text) and `APNS_KEY_ID`. Set secrets with
  `bunx wrangler@4.158.0 secret put APNS_KEY` (and `APNS_KEY_ID`) from `apps/api`.

### Cloudflare monitors

`POST /hooks/cloudflare-alerts` receives Cloudflare Notifications webhooks. It is not under
`/v1` and takes no bearer token: Cloudflare sends the destination's secret as `cf-webhook-auth`,
compared with the `CLOUDFLARE_ALERT_SECRET` secret. Each webhook opens or refreshes the
`cloudflare_monitor` alert for `OPS_ALERT_OWNER` and pushes the monitor's name and text; the
alert closes an hour after the last webhook.

Set up in the Cloudflare dashboard (Observability, Alerts): a webhook destination with URL
`https://api-next.myzine.app/hooks/cloudflare-alerts` and the secret, then monitors on the
`zine_api_metrics` dataset, for example the 5xx share above 2 percent over 15 minutes, and
fewer than 1 successful cron run in 15 minutes (queries above).

## Logs (Workers Logs)

Every invocation is already in Workers Logs (7 days). On top of that the API writes:

- `request_error` (status 500 or more) and `request_slow` (2 seconds or more): route, status,
  ms, `requestId`, `releaseSha`.
- `job_finished`: kind, status, error code, ms, attempt, for every job attempt.
- The existing structured lines (`request_failed`, `job_attempt_failed`, `people_*`, `legacy_sync_failed`).

Log lines carry ids, codes and numbers only, never URLs, handles or saved text.
