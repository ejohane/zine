# Usage history (activity)

`activity` (migration `0041_activity.sql`) is the owner's usage history: what they saw, opened,
finished, triaged and searched in Zine. It feeds stats and, later, feed preferences. The plan it
belongs to is the observability and analytics plan (Dec 13, 2026).

## Who writes what

| Event                              | Written by                                                    | Properties                                                          |
| ---------------------------------- | ------------------------------------------------------------- | ------------------------------------------------------------------- |
| `session_started`                  | App, `POST /v1/activity`                                      | `appVersion`, `build`, `os`, `device` (model id), from Dec 18, 2026 |
| `screen_viewed`                    | App                                                           | `screen`                                                            |
| `item_shown`                       | App, once per item per surface per day                        | `section`, `position`, `editionId`                                  |
| `item_progressed`                  | App, crossing 25, 50 or 90 percent                            | `percent`, `seconds`                                                |
| `search_run`                       | App                                                           | `mode`, `results`, `openedPosition` (never the query)               |
| `app_backgrounded`                 | App, on going to the background                               | `foregroundSeconds`                                                 |
| `onboarding_step`                  | App, first run (surface `welcome`)                            | `step`, `action` (`viewed`, `completed`, `skipped`, `*_opened`)     |
| `app_error`                        | App, a failed request (same one once per 10 minutes)          | `kind`, `route` (ids replaced by `:id`), `status`, `code`           |
| `app_diagnostic`                   | App, once per MetricKit crash, hang or exception report       | `kind`, `build`, `detail`                                           |
| `item_opened`                      | API, `POST /v1/items/{id}/opened` with an optional body       | `section`, `position`, `editionId`, `destination`; `surface` column |
| `item_saved`                       | API, `POST /v1/saves`                                         | `outcome`, `fromInbox`                                              |
| `inbox_triaged`                    | API, `PATCH /v1/items/{id}` from received                     | `action` (`saved`, `dismissed`), `hoursInInbox`                     |
| `item_archived`, `item_unarchived` | API, `PATCH /v1/items/{id}`                                   |                                                                     |
| `item_finished`                    | API, first completion through `PATCH /v1/items/{id}/progress` | `daysFromSave`                                                      |
| `edition_published`                | API, `PUT /v1/home/edition`                                   | `editionId`, `collections`, `items`                                 |

An open an app reports late (a Home Screen widget tap, sent when the app next runs) carries
`openedAt`, used for the row and for "Recently opened", and `openId`, so a retry counts once.

History from the previous app (`user_item_consumption_events` in the legacy database) is copied
by the legacy sync, 400 events per cron run, as `source` `legacy`: `OPENED` becomes
`item_opened`, `SAVED` `item_saved`, `FINISHED` `item_finished`, `DISMISSED` `inbox_triaged`
(`action: dismissed`), and `MORE_LIKE_THIS`, `LESS_LIKE_THIS`, `ALREADY_KNEW` become
`item_feedback` with `signal` `more`, `less` or `already_knew`. Progress deltas and un-finishes
are left out, as are events for items this API never imported.

`source` says which credential wrote the row: `app` (native session), `web`, `mcp` (OAuth) or
`token` (personal API token). API rows are written in the same D1 batch as the change, so a
rolled-back change leaves no row; `edition_published` is written right after the publish.
Subscription deliveries, imports and the one-way legacy sync are not usage and write nothing.

## App batches

`POST /v1/activity` (`library:write`) takes `{ "events": [...] }`, 1 to 100 events. Each has an
`id` made on the device (8 to 64 of `A-Z a-z 0-9 _ -`), so resending a batch after a lost answer
counts nothing twice; ids are scoped to the owner. `at` is the device time; more than 5 minutes
in the future is replaced by the server time. Item events need an `itemId`; one the owner does
not have (deleted elsewhere a moment before) is ignored. Properties: at most 12, names up to 40
characters, values a string up to 80 characters, a number, a boolean or null. The answer is
`{ "accepted": n, "ignored": m }`.

## Privacy and lifecycle

Rows hold ids, labels and numbers only. Deleting an item deletes its rows. Account erasure
deletes them all. `GET /v1/export/activity` exports them (`library:read`). Rows are kept until
then; at a few thousand a month for one reader, size is not a concern.

## Reading it

These readouts are for admins only (`ADMIN_OWNERS`); every other account gets 404. Across
every account, use `/admin` or `GET /v1/admin/usage` (see [admin.md](admin.md)).

`GET /v1/stats?days=7` (`library:read`, 1 to 365 days, UTC days ending today) and the
`zine_stats` MCP tool return: activity totals (days active, sessions, cards shown, opens,
finishes, saves, searches), backlog change, Inbox triage (arrivals, saves, dismissals, items
waiting, median hours to triage), Home editions published and opens by Home section, opens and
finishes by content type, the top 10 creators by opens and finishes, and a per-day series.

`GET /v1/status` (`library:read`) and the `zine_ops` MCP tool return the owner's service status:
open alerts and those resolved in the last 7 days, the scheduler, jobs, subscriptions, the Home
edition's age and push devices.
