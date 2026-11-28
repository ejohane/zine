# Sync from the previous app

One-way and incremental: the previous app (`apps/worker`, `/api/v1`) stays the place where
those clients write; this API picks the changes up. Nothing is ever written back.

Source: `src/legacy-sync.ts`. Tests: `test/legacy-sync.test.ts`. Schema: migration `0029`.

## How it runs

- `zine-api-next` has a second D1 binding, `LEGACY_DB`, to the previous app's production
  database. Only `src/legacy-sync.ts` uses it and it only runs `SELECT`. D1 has no read-only
  binding, so this is a convention; keep it that way.
- Every cron run (5 minutes) reads the owner's `user_items` rows whose `(updated_at,id)` is
  past the stored cursor, oldest first, up to 300 rows or 40 writes, and stays 15 seconds
  behind the clock. Every previous-app write to `user_items` bumps `updated_at`.
- The first run starts from an empty cursor and walks the whole library (about 5,200 rows;
  expect a couple of hours at cron pace). That pass is also what applies decisions made in the
  previous app since the last manual catch-up.
- Each source row keeps its receipt in `legacy_import_records` (same payload columns as
  `scripts/snapshot-legacy-migration.ts`). `applied_json` on one receipt per item is the
  state this sync last wrote.
- Staging, previews and local development have no `LEGACY_DB`, so the sync is off there.

## What is synced

| In the previous app                       | Here                                                  |
| ----------------------------------------- | ----------------------------------------------------- |
| Bookmark                                  | `saved`, with the original bookmark time as `savedAt` |
| Archive of a bookmark                     | `saved` + `archived`                                  |
| Archive of an inbox item, or un-bookmark  | `dismissed`                                           |
| Finished / progress                       | `progress` (seconds, `completedAt`)                   |
| Inbox arrival from Gmail newsletters or X | `received` (this API cannot poll these)               |
| Any other inbox arrival                   | nothing; this API's own subscriptions own the inbox   |

New items also get an `enrich` job, so this API fetches its own metadata.

Not synced yet: tags, collections, article bodies, consumption events, subscriptions, and
rows hard-deleted in the previous app (unsubscribing there deletes its inbox rows). The
manual scripts in `STATUS.md` ("Legacy library migration") still cover those. Add a section
here when a new surface is added.

## When both sides have an opinion

An item is the same item on both sides when its URL resolves to the same identity, so an
arrival both inboxes received is one item here.

1. If the item here is still exactly what this sync last wrote, the previous app's current
   state is applied, whatever it is.
2. If both sides already have the same status (both in the inbox, both saved), nothing is
   changed; dates here are left alone.
3. Otherwise only an explicit decision (bookmark, archive) is applied, and only over an
   automatic state here (an arrival or an auto-save) or an older decision made here. The
   later decision wins.
4. A dismissal never replaces a save the owner made here.
5. An inbox arrival never changes an item that already exists here.
6. Progress: the newer record wins.
7. An item deleted here stays deleted. If the account data here is erased, the sync stops.

## Operating it

`LEGACY_SYNC_MODE` in `wrangler.jsonc` is `apply`: cron writes. Any other value stops writes
on the next release and leaves dry runs working.

```sh
# Cursor, last run, last error and rows that could not be projected.
bun run cli request GET /v1/ops/legacy-sync
# What would the next run do? Returns counts, changed items and the cursor it reached.
bun run cli request POST /v1/ops/legacy-sync '{"dryRun":true}'
# Run now instead of waiting for cron.
bun run cli request POST /v1/ops/legacy-sync '{"dryRun":false}'
# Walk the whole previous-app library through the decision logic without writing. Reads
# both production databases with the Cloudflare credential; details go to .local-data/.
bun run scripts/legacy-sync-preview.ts
```

`LEGACY_SYNC_INBOX_PROVIDERS` (default `GMAIL,X`) lists the previous-app providers whose
inbox arrivals are copied. Remove a provider once this API ingests it itself.

## Failure behavior

- A row that can never be projected (unsupported URL, inconsistent timestamps) is recorded in
  `legacy_sync_skips` and passed over; it is retried when the row changes again.
- Any other error stops the run with the cursor before the failing row; the next cron run
  retries. The error is in `GET /v1/ops/legacy-sync` and logged as `legacy_sync_failed`. It
  does not fail the cron heartbeat.
- Writes are guarded by the item's revision; a concurrent change here makes the batch fail
  and the row is re-evaluated on the next run.
