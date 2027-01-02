# API session handoff

Last reviewed: 2026-11-09 UTC. This file records observed state, not a substitute
for current checks. Read `../AGENTS.md`, inspect git status, then run `bun run doctor`.

## Reading time in the Articles list (2027-01-01, in review)

- Why: the app's Articles page on Home shows "7 min read" only when the list sends it, and
  `GET /v1/items` never did; only Home's own cards had it.
- `include=readMinutes` on `GET /v1/items` (also with `post`, comma-separated) adds
  `content.readMinutes` to articles kept in full. It reads each listed article's stored text, so
  it stays opt-in. No migration. `src/reading-time.ts`.
- Test: `test/reading-time.test.ts`.
- **Next action:** merge deploys it. It must be live before an app build that asks for it: an
  older server answers 422.

## Sorting and counting the Library (2026-12-31, in review)

- Why: the app's Library becomes one list of everything saved, with many orders and a count.
- `sort` and `total` on `GET /v1/items`, `order` also takes `asc` and `desc`; `saved=true` on
  `GET /v1/creators` leaves the inbox and archived saves out. No migration. `saved` keeps its index;
  the other sorts work their value out for every match, as `GET /v1/creators` does.
- Tests: `test/foundation.test.ts`, `test/creators-library.test.ts`.
- **Next action:** merge deploys it. It must be live before an app build with the new Library: an
  older server ignores `sort`, `total` and `saved`.

## Source checks that walk entries already seen (2026-12-28, in review)

- Why: on 2026-12-27 and 2026-12-28 the owner's 10,000 daily sync attempts (`syncPerDay`) were
  used up at about 21:15 UTC, and every waiting source check was held with
  `usage_limit_exceeded` until 00:00 UTC. `subscriptions_stale` has opened 20 times, so this
  looks daily since about 2026-12-09. Read from job records and this code; the usage counters
  were not readable from the session.
- Cause: after its first sync a subscription still worked through every entry of a fetched
  page, 20 to a job. A Spotify show returns its 50 newest episodes on every check, so each of
  25 Spotify subscriptions took three jobs a check to find nothing new, about half of all
  attempts.
- `src/subscriptions.ts` (`unseenEntries`): after the first sync only entries the subscription
  has not handled are worked through. `ingestEntry` already skipped the rest, so arrivals are
  unchanged; an unchanged page now ends in one job.
- Test: `test/ingestion.test.ts`, written without a local run and verified by the pull
  request's checks.
- **Next action:** after release, confirm source checks keep running past 21:15 UTC.

## Search as you type (2026-12-28, in review)

- Why: the app's Search tab still called the retired `/api/v1`. The page that replaces it answers while
  Erik types, which `keyword` cannot: it needs whole words, matches any of them, and ranks a mention
  above a title.
- `match: "instant"` on `POST /v1/items/search`: every word must match, the last may be unfinished,
  titles and creators rank above text, newest first among equals. `matches` holds prose only.
- `q` on `GET /v1/creators` and `GET /v1/people`: names with words that start with the search.
- Tests: `test/foundation.test.ts`, `test/creators-library.test.ts`, `test/people.test.ts`.
- **Next action:** merge deploys it. An app build that has the page works without it, with whole
  words only.

## Source checks that fail for good (2026-12-28, live)

- Why: the owner status had read unhealthy since 2026-11-09, with 39,265 failed jobs on
  2026-12-28. One podcast feed went over the 4 MB download limit on 2026-11-11
  (`source_too_large`), and a source that failed for good was checked again on the next cron run,
  so it left one failed job every five minutes. An X follow that X refused did the same until
  it was unfollowed. Read from the status tool, job records and this code; the production
  database was not queried.
- `src/jobs.ts` (`failedPollDelaySeconds`): after a check fails for good, the source or import
  waits a quarter of the time since it last worked, 15 minutes at least and a day at most.
- `src/subscriptions.ts` (`FEED_MAX_BYTES`): feeds may be 12 MiB; every other public fetch keeps
  4 MiB. This is the change and the test from #488, which measured that feed at 4.36 MB and
  about 18 MB of heap to parse, and which no longer merges into main.
- `src/operations.ts`: `jobs.failed` and the `jobs_failed` alert count jobs that failed in the
  last 24 hours; `jobs.failedTotal` on `GET /v1/ops/status` counts every stored failed job.
- Tests: `test/feed-size.test.ts`, `test/ingestion.test.ts`, `test/operations.test.ts`. They
  were written without a local run and are verified by the pull request's checks.
- Not done: nothing deletes the old failed jobs. That cleanup waits for Erik's decision.
- **Next action:** after release, confirm the feed delivers again and that `jobs.failed` falls
  to 0 within about a day.

## Book tools for agents (2026-12-26, in review)

- `zine_find_book` and `zine_set_book` MCP tools: add a book by title or author without a link, and
  move one between want, reading and read. New `GET /v1/books?q=` (the owner's own books) and
  `itemId` on `POST /v1/books`, for books no catalogue knows. See `docs/books.md`.
- Tests: `test/books.test.ts`, with fixture catalogues.
- **Next action:** once released, find a book through the real connector.

## Books as their own type (2026-12-23, live)

- Why: Erik wants books in Zine, starting with links like `https://a.co/025bPYw1` being recognised and
  sorted. The previous API did this (`docs/book-support.md`); this one saved them as articles.
- `src/amazon.ts`: one Amazon product is one save (`/dp/{ASIN}`), however it is linked. Short links
  stop at the product, before Kindle's sign-in page, and reconcile onto it like any redirect.
- `src/providers/books.ts`: Amazon, and any page whose JSON-LD or `og:type` says it is one book, become
  type `book` with title, author, cover and edition facts (`structuredData`), and no article text.
  Reviews, articles and lists of books stay articles.
- `src/books.ts`, `src/providers/book-catalogue.ts`, migration `0054_books.sql` (`docs/books.md`):
  want to read / reading / read (`progress.started_at`), a book search over Apple Books and Open
  Library, and the books a save names (`GET /v1/items/{id}/books`, Workers AI, on demand).
- The share sheet preview shows the book, falling back to Kindle's own share text.
- `extractWebDocument` keeps the first value per field; before, a page's generic title replaced
  Castro's exact one when it was stored.
- iOS and web: a Books page in Library, a three-stop control on a book's page, books in a save.
- Tests: `test/books.test.ts`. Amazon and the catalogues were not reachable from the session, so
  their answers are fixtures, and the model that finds titles has not run on real text.
- Released 2026-12-23 (PR 594) and tried on the live API. A real post naming seven books found none:
  the model needed the JSON shape in the prompt. Apple's search refuses Workers (429). Both are
  handled in the follow-up. A probe with `wrangler dev --remote` found them; fixtures could not.
- Checked live: `https://a.co/025bPYw1` becomes a book with title, authors, cover and description
  about 35 seconds after the save (Amazon's product page answers the Worker).
- **Next action:** check the seven-book post again after the follow-up; retry the one Amazon book
  saved before this (its imported title and "Follow the author" creator may need a correction).

## Lighter status check and People refresh (2026-12-24, in review)

- Observed after PR 611: cron runs of 44 to 85 s; the 16:15 UTC run died with `D1 DB is overloaded`
  and could not record its failure. People refresh was 6 to 15 s of a run: any new lookup marked all
  accounts' builds out of date, so all 5 were made again every run.
- The job count in `operationalStatus` was 58% of D1 time over a day (738 of 1,281 s; one call read
  419,120 rows). Migration `0056_open_jobs_index.sql` lets it skip finished jobs. `/v1/ops/status`
  no longer returns `jobs.total`, which nothing used.
- Lookups alone now make an account's People again at most hourly. Library changes still do at once.
- Not shown: what caused the overload. **Next action:** after release, compare run length and D1
  insights, and check no run ends without `succeeded_at` or `failed_at`.

## Cron stalls from D1 overload, again (2026-12-23, in review)

- Observed: cron runs start, do most of their work and fail after about 50 seconds with
  `D1_ERROR: D1 DB is overloaded`; the write that records the failure fails too, so
  `cron_stale` opens with no `failed_at`. Same signature as 2026-11-28, different queries.
- D1 insights, 24h to 04:00 UTC: 1.41 billion rows read. The event retention statement in
  `scheduledWebhooks` read 37% (2.5M rows, 4.4 s a run: SQLite walked every event through the owner
  index), `scheduleIndexes` 20% and `scheduleUnderstanding` 17% (full scans after every queue
  batch), and the owner list in `scheduledOperations` 4% (438k rows a run).
- Fix: an index hint on the retention statement, a stepped owner lookup, and migration
  `0053_dirty_request_indexes.sql` (partial indexes on requests with work left).
- Not addressed: `jobs` history is never pruned, so per-owner job counts in `operationalStatus`
  keep growing (57k rows, 0.4 s a call); about 85% of job claims are put back because the provider
  budget is busy (76% of rows written).
- **Next action:** after release, confirm `succeeded_at` advances every five minutes and
  `cron_stale` and `queue_stalled` resolve.

## Starter edition for new readers (2026-12-19, in review)

- Why: the first friend followed six sources and Home stayed empty. Rules in
  [starter-edition.md](starter-edition.md).
- Following takes 5 recent back-catalog items per source as starter items (outside Inbox) for
  readers under 8 saves; the cron builds them a starter edition and sends one push at 8 AM local
  the next day (one more on day 5 if nothing was opened). Migration `0045_starter_edition.sql`.
- Editions may now hold waiting (received) items; opening a starter item saves it.
- Tests: `test/starter.test.ts`. Not yet run against production. After release check
  `starter_editions`, `starter_editions` logs and the friend's admin timeline; APNs secrets must be
  set for the push to send.

## `zine_recently_opened` MCP tool (2026-12-15, in review)

- For a "Jump back in" Home Screen widget in the Claude app, which reads Zine over MCP. One
  read-only call returns `{at, items, more}`: each item has every key (null when unknown):
  whole title, creator, type, source (platform name or host), `url` =
  `https://myzine.app/item/<itm id>` (the app's universal link), `sourceUrl`, `imageUrl` on the
  image proxy (`https://api-next.myzine.app/v1/img/items/<id>/thumbnail?v=`), `lastOpenedAt`,
  `savedAt`, `progress` 0..1, `durationSeconds`, `readingMinutes`, `finished`.
- `GET /v1/items/opened` gained `include=finished` (also archived and finished items) and
  `include=readMinutes` (reads retained article text for `content.readMinutes`).
- iOS: `myzine.app/item/itm_…` links now open the new bookmark page; before, they went to the
  legacy bookmark lookup and failed. Needs a TestFlight build to take effect.
- Known gaps: the image proxy serves the source's original bytes (no resizing to ~240 px; most
  are under 512 KB but not guaranteed). `/item/*` on the web without the app has no item page.

## Admin usage view (2026-12-14, in review)

- Usage analytics moved out of readers' reach. `ADMIN_OWNERS` (Erik) gates `/v1/stats`,
  `/v1/status` and the new `/v1/admin/*` routes; everyone else gets 404. `/v1/me` says `admin`.
- `/admin` is a web view of usage across every account: totals, active accounts per day, one
  row per account (with Clerk name and email when `CLERK_SECRET_KEY` is set) and each account's
  stats and status. `zine_admin_usage` MCP tool. See docs/admin.md.
- The app shows Settings > Insights to admins only (separate iOS change).

## Following sources and received zines (2026-12-14, in review)

- Why: friends alpha stage 2. A friend brings their podcasts (Overcast OPML) and YouTube channels
  in one go, sees zines sent to them on Home, and can follow a zine's sources.
- `src/follow.ts`: `POST /v1/sources/follow`, `POST /v1/sources/opml`, `GET /v1/youtube/subscriptions`,
  `GET /v1/following`. `src/zines.ts`: receipts (migration `0044_zine_receipts.sql`),
  `GET /v1/zines-received`, `POST /v1/zine-links/{code}/follow`. Overcast episode links get their
  own identity. Rules: [following.md](following.md), [zines.md](zines.md).
- Tests: `test/follow.test.ts`, `test/zines.test.ts`. YouTube subscriptions not yet tried against
  Google with a real account.

## Daily Home edition for every reader (2026-12-14, released)

- Why: friends alpha. Until now only Erik had an edition, built by his scheduled agent over MCP.
- `src/home-daily.ts` from the cron builds one a day per reader with 8+ open saves, the first as
  soon as they reach 8, with the app's Claude key. Migration `0043_home_daily.sql`. Erik is in
  `HOME_DAILY_EXCLUDE` so his agent keeps building his. Rules: [home-editions.md](home-editions.md).
- Tests: `test/home-daily.test.ts`. Not yet run against production; after release check
  `home_daily_editions` logs and `home_daily_runs`.

## Usage history (2026-12-13, released)

- Why: Erik asked for an observability and analytics plan before feed preferences; step one
  is recording what he does. Migration `0041_activity.sql`, `src/activity.ts`, rules in
  [activity.md](activity.md).
- `POST /v1/activity` takes app batches (session, card shown, progress milestone, search);
  saves, opens (with an optional where-from body), Inbox triage, archives, first finishes and
  edition publishes are recorded by the API. Item delete and account erasure remove rows;
  `GET /v1/export/activity` exports them.
- Also in this release: Analytics Engine metrics per request, job and cron (`src/metrics.ts`,
  `METRICS` binding, [observability.md](observability.md)); push notifications for alerts
  (`devices` table, `src/push.ts`, APNs secrets still to set); `home_edition_stale` and
  `cloudflare_monitor` alerts with the `/hooks/cloudflare-alerts` webhook; the legacy app's
  consumption events copied into `activity`; `GET /v1/stats`, `GET /v1/status` and the
  `zine_stats` / `zine_ops` MCP tools.
- Tests: `test/activity.test.ts`, `test/metrics.test.ts`, `test/push-alerts.test.ts`,
  `test/legacy-sync.test.ts`. Next: iOS client (activity, push, Status and Stats screens,
  MetricKit), Cloudflare monitors, feed preferences.

## Production releases no longer archive first, even before migrations (2026-12-12)

- Why: releases with a migration still ran the full pre-deploy archive, about 10 minutes of a 20 to
  25 minute release, and Cloudflare rate limited it on 2026-12-11. Erik asked for it to be skipped.
- `scripts/release.ts`: every production release records the current D1 Time Travel bookmark as
  `preDeployRestorePoint`, including when migrations are pending (listed in `pendingMigrations`).
  A Time Travel restore to that bookmark also undoes a migration's data changes. The archive runs
  only with `ZINE_RELEASE_FORCE_BACKUP=1` (workflow input `backup`); the nightly archive is unchanged.
- Not verified: a production release with a migration taking the new path.

## Reader mode (2026-12-11, not yet released)

- Why: a native full-screen reader in the iOS app. Web extraction kept only Readability's
  `textContent`, which runs paragraphs together and loses headings.
- `src/reader.ts` turns Readability's content into typed blocks (paragraph, heading, quote, list,
  image, code, rule; spans with em, strong, code and http(s) links; https images only). No HTML
  leaves the API. `extractWeb` now keeps them as `article.blocks` and writes `article.text` with
  paragraph breaks. No migration.
- `GET /v1/items/{itemId}/reader` (`src/reader-document.ts`) returns the blocks. Saves extracted
  before this have none: the source is read again on open, under the host's provider budget,
  and the result is returned without being stored (the app keeps it for the session).
- iOS: `Features/NextReader` (reader, read aloud with the system voice, position as a `fraction`),
  opened from the bookmark page's Open button for web articles; falls back to Safari Reader.
- Tests: `test/reader.test.ts`; `apps/ios/CoreTests/NextReaderTests.swift`.
- Next: decide whether to backfill blocks for older saves in a job instead of on open.

## People X pictures from the X API (2026-12-12, released)

- First run on production: 94 of 107 lookups refused by X (`provider_access_denied`, 403: no
  credits) and 12 rate limited. Erik added credits; migration `0040_people_x_avatars_retry.sql`
  re-queues every handle without a picture so the next cron run checks them.

- unavatar.io's keyless tier stalled (most people stayed as initials; Chamath was the one that got
  through). Erik chose the X API (about $3 to fill ~340 people, then about $7 a month). With the
  app's X credentials, each cron run checks every due handle in one `users/by` call (100 max) under
  the `provider:x:people-avatars` budget; opening a never-checked person or Look again checks theirs
  right away. Without credentials it falls back to unavatar.io as before.
- `GET /v1/ops/people-pictures` (ops:read) reports source, counts and error codes (no handles); the
  scheduled API monitor logs it, so lookups can be checked without production access.
- Tests: `test/people.test.ts` (X API batch, Look again, rate limit), `test/operations.test.ts`.

## People X pictures: read unavatar's answer (2026-12-12, in review)

- Erik still saw no picture for Chamath after build 2026121202. unavatar.io answers
  `{status, data:{url}}`, but the first release read a top-level `url`, so every lookup counted as
  "no avatar". `unavatarUrl` now reads both shapes, treats `fail` as no avatar and anything else as
  an error (shown in `status.pictures`). Migration `0039_people_x_avatars_recheck.sql` re-queues
  every handle checked without a picture. Tests: `test/unavatar.test.ts`, `test/people.test.ts`.

## People pictures right away (2026-12-12, released Dec 12)

- Erik opened Chamath and pressed Look again but saw no X picture: background lookups ran one an
  hour and Look again didn't touch pictures. Now opening a person fetches their never-checked X
  picture right away, Look again always re-checks it, both capped at 22 lookups a day; the
  background pace is one every 90 minutes. `GET /v1/people` `status.pictures`
  (`total`, `checked`, `found`, `failing`, `lastError`) and the iOS footer ("X pictures for N of M")
  show whether unavatar.io is answering from Cloudflare. Tests: `test/people.test.ts`.

## People pictures from X (2026-12-11, released Dec 12)

- Migration `0038_people_x_avatars.sql` (`people_x_avatars`, shared). A person with an X link
  now shows their X avatar first (Erik, Dec 11: X takes priority), then their own channel picture,
  then the web-found photo. Avatars come free from unavatar.io (Erik wanted no X API), one lookup
  an hour to stay within its 25-a-day anonymous tier, refreshed every two weeks; served by
  `GET /v1/img/x/{handle}`. The free tier requires a credit link on a public web page: to go in the
  web app, not the iOS app (Erik, Dec 12); not done yet, an open follow-up. Watch for `people_x_avatar_failed` with `rate_limited` in Worker logs: shared
  Cloudflare egress IPs may exhaust the free allowance. Rules: [people.md](people.md).
- Tests: `test/people.test.ts` (handles recorded, hourly pacing, rate limit, avatar wins).

## People progress and redoing (2026-12-11, released 2026-12-11)

- Migration `0037_people_refresh.sql` adds `prompt_version` and `requested_at` to `people_sources`
  and `people_profiles`. Raise `SOURCE_PROMPT_VERSION` / `PROFILE_PROMPT_VERSION` after a prompt
  change to redo older answers gradually. `POST /v1/people/{id}/refresh` ("Look again" on the
  person page) puts that person and their shows first in line. The overview's `status` feeds a
  "Behind the scenes" line at the bottom of People. Rules: [people.md](people.md).
- iOS: `NextPeopleView` footer, `NextPersonView` "Look again" menu item, `CoreTests/NextPeopleTests`
  `testProgressLine` (not compiled in the cloud session; first compiled by the TestFlight build).
- Tests: `test/people.test.ts` (status, look again, prompt version redo).

## People's socials from web search (2026-12-11, released 2026-12-11)

- Migration `0036_people_profiles.sql` (`people_profiles`, shared, no owner). `src/people-profiles.ts`
  records every full-name person resolved sources name; the end of each cron run looks up to 6 of
  them with Claude Sonnet 5.5 and server-side web search/fetch, capped at `PEOPLE_LOOKUPS_PER_DAY`
  (default 60) a day. A profile is kept only if a page retrieved in that lookup backs it. Shown with
  `source: "web"`; the iOS person page labels them "Found on the web". The same lookup finds a
  photo (checked against the retrieved page and loaded once), served at `GET /v1/img/people/{key}`
  and used as the person's picture. Rules: [people.md](people.md).
- Uses the existing `ANTHROPIC_API_KEY` secret. Not yet run against the live API: the first real
  lookups happen after release; check `people_profiles_looked_up` logs and a few people's socials.
- Tests: `test/people-profiles.test.ts` (request shape, pause/resume, verification, refusals),
  `test/people.test.ts` (people recorded, cap, retries, socials on the person).

## People from resolved sources (2026-12-10, released 2026-12-11)

- Migration `0035_people_sources.sql` (`people_sources`, shared, no owner). `src/people-sources.ts`
  records each source's public facts when People is rebuilt; the cron resolves up to 24 a run with
  Claude (`@anthropic-ai/sdk`, `claude-sonnet-5-5`). People then lists only the real people Claude
  named, by full name; shows and brands are no longer people, and first names never join.
- **Needs** the `ANTHROPIC_API_KEY` secret on `zine-api-next` (Erik adds it); until then People
  works as before, minus first-name hosts and first-name joins. Rules: [people.md](people.md).
- Tests: `test/people-sources.test.ts` (request shape, validation, refusals),
  `test/people.test.ts` (sources recorded, resolved, retried, applied), `test/people-derive.test.ts`.

## People tab (2026-12-10, not yet released)

- Migration `0034_people.sql` (`people_builds`, `person_edits`). Routes in `src/people.ts`:
  `GET /v1/people`, `GET/PATCH /v1/people/{id}`, `POST .../merge`, `.../split`, `.../creators`,
  `.../links`. Derivation in `src/people-derive.ts`. Rules: [people.md](people.md).
- iOS: People tab (new Home only), person page and edit sheet, "Hosted by" on the creator page.
- Tests: `test/people-derive.test.ts`, `test/people.test.ts`, OpenAPI coverage.

## Zines: publish and share an edition (2026-12-10)

- Migration `0033_zines.sql` (`zines`). Routes in `src/zines.ts`: `GET/POST /v1/zines`,
  `GET/PATCH/DELETE /v1/zines/{id}`, `POST /v1/zines/{id}/publish` and `/unpublish`, and the
  public `GET /v1/shared/zines/{code}`. Links are personal (one-time, `POST .../invites`, opening
  one with `POST /v1/zine-links/{code}/open` joins the two circles, `GET /v1/circle`) or public
  (reusable). Migration also adds `zine_invites` and `circle_members`. Rules: [zines.md](zines.md).
- `itemCards` in `src/home.ts` builds Home cards for any of an owner's live items.
- Tests: `test/zines.test.ts` (draft, owner checks, frozen copy, deleted items, unpublish), OpenAPI
  coverage.

## Library imports from Spotify, YouTube and X (2026-12-06, not yet released)

- Branch `claude/project-thread-qrveo9`. Nothing was deployed. Migration `0032_library_imports.sql`
  (rebuilds `connections` to allow `spotify` and `x`, adds `library_imports`,
  `library_import_seen`, occurrence `platform_saved_at`/`import_id`).
- Saves made on Spotify (saved episodes), YouTube (the person's "Zine" playlist; Watch Later is
  unreadable) and X (bookmarks) land in the library dated when they were saved there. Per-owner
  connections via `POST /v1/connections/{provider}/authorization-code`; imports via
  `/v1/imports`. Rules, costs and remaining setup: [imports.md](imports.md).
- Checks: `typecheck`, `lint`, prettier, full `bun run test`; new `test/imports.test.ts`.
- **Next action:** configure the provider clients and secrets, build the native connect flow
  (with the `youtube` scope), then verify one real save per platform on a branch preview.

## Opens and recently opened (2026-12-07)

- Why: the iOS home screen widget showed the previous app's Jump Back In, which never saw opens of
  items saved through the new screens (the previous app still has them as inbox arrivals).
- Migration `0031_item_opens.sql`: `item_opens(item_id,owner_id,opened_at)`, latest open per item.
  `POST /v1/items/{itemId}/opened` records one (`src/opens.ts`); `GET /v1/items/opened?limit=`
  lists open items (saved or received, not archived, not finished) newest open first, each with
  `openedAt`. Item deletion and account erasure remove the rows.
- `src/legacy-sync.ts` copies the previous app's 50 latest `last_opened_at` per run through the
  import receipts (`copyLegacyOpens`), keeping a newer open made here.
- iOS records opens from every open on the new screens and, with new Home on, publishes the widget
  from `GET /v1/items/opened`; widget taps on `itm_` ids open the new bookmark page.
- Tests: `test/opens.test.ts`, a case in `test/legacy-sync.test.ts`, OpenAPI coverage.

## Creators and library counts (2026-12-07, not yet released)

- Why: the native Library and creator pages (`docs/design/creator-library/SPEC.md`, "API
  additions") need a creator record and shelf counts. Branch `api-creators`; nothing deployed,
  no migration.
- `GET /v1/creators` and `GET /v1/library` (`src/library.ts`, scope `library:read`). Creators are
  grouped by `SHOWN_CREATOR_NAME` (now shared with the `creator` filter in `src/query.ts`), so
  `GET /v1/items?creator=<name>` returns the same items. One per-item statement for grouping and
  counts; then, for the page's creators only, one contributions statement, one subscription
  statement and one creator-record read. Sorting and cursors (`recent`, `count`, `name`) run over
  the grouped rows; cursors carry the sort key and name and are bound to the query.
- Decisions: dismissed items are not part of any creator or count. `byType` counts saved items and
  ignores `type`. With `type`, `collections` counts collections holding a matching item.
  `imageUrl` is the newest item's creator image through that item's image proxy.
- Added to `openapi.ts`, `docs/usage.md`, the thin client (`creators`, `library`) and CLI
  (`creators`, `library`). Tests in `test/creators-library.test.ts`.
- Not verified: a deployed Worker; timing on a full library copy (`local:dev`).

## Zine editorials from any agent (2026-12-10)

- New MCP tools `zine_list_zines` (returns the guidance in `src/zine-guidance.ts`),
  `zine_create_zine`, `zine_update_zine`, `zine_get_zine` and `zine_publish_zine`, and the
  `zine_editorial` prompt. Reads come back compact with editorial warnings (`src/zine-mcp.ts`).
  Publishing an already published zine needs `republish: true`. No dedicated link tools: sharing
  stays in the app (see `docs/zines.md`).
- `POST /v1/zines/{id}/publish` without `authorName` now keeps the name on the earlier published
  copy instead of clearing it. No migration.
- Covered by `test/mcp.test.ts`. Not verified: a real agent run against production.

## Daily Home editions from any agent (2026-12-07)

- New `GET /v1/home/candidates` (`library:read`): compact open saves from a window (default 120
  days, 250 rows, no R2 reads), each row's place on Home, and the current edition's full
  membership. New MCP tools `zine_home_candidates` and `zine_home_edition` (preview by default,
  publish needs `expectedEditionId`) and the `daily_home_edition` prompt. Guidance for any library
  size: `src/home-guidance.ts`, explained in `docs/home-editions.md`.
- Preview and publish now reject titles over 90 characters, with emoji, or with em/en dashes;
  stored editions still read. No migration.
- Covered by `test/home.test.ts` (candidates, title rule) and `test/mcp.test.ts` (prompt, tools,
  warnings, 409 on a stale publish). Not verified: a real agent run against production.

## Home cards carry the bookmark hero fields (2026-12-04, not yet released)

- Each `GET /v1/home` card adds `status`, `archived`, `content.description`,
  `content.publishedAt` and `enrichment.fields` (only `thread`, when the item keeps one), named as
  on the item so the iOS item model can decode a card. Values come from rows Home already reads;
  no statement was added (the statement-count assertion in `test/home.test.ts` is unchanged).
- Cost: description is sent whole, as on the item. On the local copy Home grew 24.8 → 54.1 KB
  without an edition and 50.5 → 109.6 KB with a 45-card edition (gzip 16.0 → 34.4 KB).
- Not verified: the iOS client using these fields; production payload sizes.

## Item lists load in bulk (2026-12-04, not yet released)

- Why: the native Home and bookmark page must feel instant. Lists hydrated each item with
  `getItem` (about 10-12 statements per item): a 30-item page made about 320 D1 calls.
- `loadItems` in `src/items.ts` loads any set of items with one owner-scoped statement per table
  (ids as one `json_each` JSON parameter, so no bound-parameter growth), all run together, then one
  creator-record read (`creatorRecords` in `src/creators.ts`, at most two statements). `getItems`
  keeps order and falls back to `getItem` for an alias or an item that changed meanwhile, so alias
  resolution and errors are unchanged. `getItem` itself uses `loadItems` with one id. Used by
  `GET /v1/items`, keyword and ranked search, collection items, and Home cards (creator records).
  Large fields a response does not include are no longer read from D1.
- Local copy (backup 2026-12-03), D1 round trips per request: open saves 30 items 319 → 15,
  inbox 327 → 14, creator sibling lists 94-141 → 13-15, item detail 14-15 → 13-14, Home 20 → 11.
  Local p50 of a 30-item page about 70 → 12 ms.
- Proof of identical output: `test/item-bulk.test.ts` compares with the previous one-at-a-time
  reader (kept in the test) on merged items, competing and per-owner contributions, R2 fields,
  creator records, notes, tags, collections, progress and threads, and checks owner isolation.
  On the local copy, 282 responses (every page of saved, inbox, dismissed, archived and finished
  lists, 100 item reads with and without `include`, Home) were byte-identical before and after.
- Not verified: production latency (D1 there is a network hop per serial stage).

## Share sheet preview and tag list (2026-12-03, not yet released)

- Branch `share-v1-api`. Nothing was deployed from this session. No migration.
- Why: the iOS share sheet and Add bookmark sheet move fully to `/v1` (contract in the session
  notes `share-sheet-v1-contract.md`); they need a link preview before Save and a tag picker.
- `POST /v1/saves/preview` (`src/save-preview.ts`, scope `library:write`): resolves the URL with
  `personalContentIdentity` like a save (same 422 codes, aliases followed) and returns `preview`
  (`url`, `platform`, `type`, then nullable `title`, `creator`, `creatorImageUrl`,
  `thumbnailUrl`, `siteName`, `description`, `durationSeconds`, `readingTimeMinutes`) and
  `existing` (`itemId`, `status`, `archived`) or `null`. An existing enriched item answers from
  stored metadata, with proxied images. Otherwise it fetches with the enrichment adapters under
  the same provider budget lease (cooldown or held lease → nulls), capped at 4 s; X posts use one
  post lookup and YouTube videos the Data API or oEmbed instead of the full extraction. Failures
  return 200 with nulls. `sharedText` only fills a missing title/description; never stored.
  Writes no item, content, occurrence, job, contribution or idempotency row (tested).
- `GET /v1/tags` (`listTags` in `src/query.ts`, scope `library:read`): distinct tags on
  non-deleted items with counts, count descending then name.
- Added to `openapi.ts`, `docs/usage.md`, the thin client (`previewSave`, `tags`) and CLI
  (`preview`, `tags`). Tests in `test/save-preview.test.ts`.
- Not verified: a deployed Worker, real provider responses for the preview path.

## Production releases archive only before migrations (2026-12-03, not yet released)

- Why: the pre-deploy archive (`scripts/backup.ts production`) made every production release take
  about 15 minutes, though only a migration changes data in a way a Worker rollback cannot undo.
- `scripts/release.ts`: production archives first only when a migration is pending, or with
  `ZINE_RELEASE_FORCE_BACKUP=1` (workflow input `backup`). Otherwise it records the current D1 Time
  Travel bookmark as `preDeployRestorePoint` in the release receipt. The receipt also lists
  `pendingMigrations`. The workflow uploads the backup receipt artifact only when one was written.
- Observed 2026-12-03: Time Travel is active on `zine-api-next` and resolves a bookmark 20 days
  back; the nightly archive runs at 07:30 UTC.
- Checks: `typecheck`, `lint`. Not verified: a production release taking the new path (the next
  code-only merge will).

## Native iOS app sessions (2026-12-02, not yet released)

- Branch `claude/api-native-sessions`. Nothing was deployed from this session.
- Why: the native iOS app (`apps/ios`) is moving to `/v1`, starting with Home. Its Clerk iOS SDK
  session tokens carry `sid` and no `aud`, but no `azp` (observed claim keys: `exp, fva, iat, iss,
nbf, sid, sts, sub, v`), so every request got 401 `invalid_token`.
- `sessionContributor` in `src/auth.ts`: when `AUTH_AUDIENCE` is empty, a token that names an
  `azp` must still name an allowed party, exactly as before (the web app is unchanged, and preview
  origins stay refused in production). A token with no `azp` is accepted only when
  `AUTH_ALLOW_NATIVE_SESSIONS` is exactly `"true"`, and only with a session and no audience; it is
  recorded as contributor `native-app`. Signature, issuer, expiry and `iat` checks are unchanged.
  Audience mode (`AUTH_AUDIENCE` set) is untouched.
- Set to `"true"` in `wrangler.jsonc` and `wrangler.staging.jsonc`. Branch previews leave it unset.
- Checks: `typecheck`, `lint`, full `bun run test` (223 pass, 7 new in
  `test/session-auth.test.ts`), dry-run `build`. Not verified: a deployed Worker with a real
  native token.

## Creator filter for the web bookmark page (2026-11-29, not yet released)

- Branch `claude/clever-meitner-8gie8a`. Nothing was deployed from this session.
- `GET /v1/items?creator=<name>` (`src/query.ts`): items whose shown creator name matches exactly
  (the owner's correction first, then the usual contribution precedence; string or `{name}`
  values). One name, not a list; pair it with `platform`. Documented in `openapi.ts` and
  `docs/usage.md`; covered in `test/foundation.test.ts`. No migration.
- Why a name: `subscriptionId` and `sourceId` only find items a subscription delivered or whose
  `source` URL equals an owned source. On the 2026-11-28 backup, Next Token had ten saves and
  either filter found one (older saves came from the legacy import; the item's source URL is
  `youtube.com/@handle`, the source row's is `/channel/UC…`).
- Used by `apps/next-web`'s bookmark page ("More from [creator]"): three calls per page open
  (unfinished saves, inbox, finished). Each took 25 to 250 ms against the local copy.
- Checks: `typecheck`, `lint`, full `bun run test` (205 pass). Not verified: a deployed Worker.
  An API without this change ignores the unknown `creator` key and returns every item, so the web
  page also drops rows whose creator does not match; against an old API its list is just short.

## Cron stalls from D1 overload (2026-11-28)

- Observed: from about 15:25 UTC production cron runs started but mostly did not finish
  (no `succeeded_at`, no `failed_at`), so subscription polling, job dispatch and the legacy
  sync ran only intermittently. `wrangler tail` showed the scheduled event failing with
  `D1_ERROR: D1 DB is overloaded`; the failure write in the catch block fails the same way,
  which is why no failure was recorded.
- Cause (D1 query analytics, 15:00–18:00 UTC): the `NOT EXISTS` lookup in
  `scheduleSubscriptions` read about 150,000 `jobs` rows per due subscription (210M rows in
  1,411 executions). It predates the legacy sync and grows with job history.
- Fix: migration `0030_active_sync_job_lookup.sql`, a partial index on pending/running sync
  jobs by owner and subscription. The query plan was checked locally against the same
  statement. Not addressed: `jobs` history is never pruned, and the `understanding_requests`
  and `index_requests` scheduler scans read about 5,000 rows per run.
- **Next action:** after release, confirm `service_checks.succeeded_at` advances every five
  minutes and the open `queue_stalled`, `cron_stale` and `subscriptions_stale` alerts resolve.

## Incremental sync from the previous app (2026-11-28)

- Branch `claude/nice-newton-tw3aqr`. Release state: check the PR and `GET /v1/ops/legacy-sync`.
- Owner decisions: the new Worker reads the previous app's production D1 through a second
  binding (`LEGACY_DB`, SELECT only); the sync is one-way; inbox arrivals are copied only for
  sources this API cannot poll (default `GMAIL,X`), while bookmarks, archives, finished state
  and progress always sync, including onto items this API's own inbox received. Erik asked
  for it to be driven to completion, so `wrangler.jsonc` ships `LEGACY_SYNC_MODE: "apply"`.
- `src/legacy-sync.ts`, migration `0029_legacy_sync.sql`, `GET`/`POST /v1/ops/legacy-sync`,
  cron hook in `src/jobs.ts`. Rules, operation and what is not synced yet (tags, collections,
  article bodies, hard deletes): [legacy-sync.md](legacy-sync.md).
- `scripts/legacy-item-capture.ts` and `scripts/legacy-lifecycle-plan.ts` moved to
  `src/legacy-capture.ts` and `src/legacy-lifecycle.ts`; the script paths re-export them.
  `scripts/verify-deployment.ts` accepts the one extra binding.
- Real-data dry run before release (2026-11-28 16:00 UTC): 5,448 source rows; 5,391
  unchanged, 40 items to update (27 inbox→saved, 3 dismissals, 18 with progress), 2 saves to
  create, 12 receipts to attach, 1 inbox arrival left to this API, nothing skipped. It was a
  one-off that read both production databases directly with SELECT only, because
  `local:pull` drops `legacy_import_records` and the decisions depend on them. That is
  outside the `AGENTS.md` rule and the script was not kept; use the dry-run endpoint, which
  runs inside production.
- Checks: `bun run typecheck`, `lint`, `build`, full `bun run test`, new
  `test/legacy-sync.test.ts` against two local D1 databases.

## Shared creators, creator avatars and shared feed polling (2026-11-27, not yet released)

- Branch `claude/brave-clarke-jaf99l`. Nothing was deployed from this session.
- **Bug:** most new subscription items showed no creator avatar. `absolute('', feedUrl)` in
  `src/providers/feed.ts` returned the feed URL, so YouTube feeds (no icon/logo) and RSS
  feeds without an image stored the feed's own URL as `creatorImageUrl` (137 items in
  production on 2026-11-27, e.g. `…/feeds/videos.xml?channel_id=…`, `seangoedecke.com/rss.xml`).
  It outranked later real avatars (same priority, older). Blank values are now absent; the
  same fix stops an RSS item without a `<link>` from taking the feed URL as its own URL.
- **Why YouTube avatars were rare anyway:** production has no `YOUTUBE_API_KEY` secret and no
  Google connection, so YouTube metadata came only from public-page scraping (avatar found for
  27 of 275 items) or oEmbed (none). YouTube subscriptions are the public Atom feeds created
  by `scripts/migrate-legacy-subscriptions.ts`; they need no credentials.
- **Owner decision (multi-user direction):** public provider facts are stored once and shared
  across users; anything a user saved, wrote or derived stays owner-scoped. The app's own key
  does public lookups; a user's Google connection is for user-specific data only.
- Migration `0028_shared_creators_and_feeds.sql`: deletes the feed-URL avatars (exact match
  against their provenance `sourceUrl`); adds `creators`, `youtube_videos`, `feed_fetches` and
  an index on `source_routes(url)`; seeds creators from YouTube sources and `source`
  contributions, video→channel from subscription deliveries, and images from existing
  provider avatars, then previous-app avatars matched on the owner's subscribed channel name.
  On a copy of the 2026-11-27 backup: 144→3 feed-ingestion avatars (the 3 remaining are real),
  65 creators (50 with an image), 2,439 videos mapped. Data steps only run where data exists:
  `local:pull`/previews built from a backup taken before release will not have run them.
- `src/creators.ts`: items show the shared creator record's image (owner corrections still
  win; `enrichment.fields.creatorImageUrl.provenance.method` is `creator-record`, with a null
  `contributionId`), resolved by the item's `source` channel or `youtube_videos`. The image proxy
  uses the same selection. Trust order: Data API > public page > previous app; lower never
  replaces higher. Maintenance (every cron, only with `YOUTUBE_API_KEY`, budget scope
  `provider:youtube:shared`): `refreshCreators` (one `channels.list` per 50 due channels, weekly)
  and `backfillVideoChannels` (one `videos.list` per 50 videos with no known channel). A 403
  (quota) holds shared lookups for an hour. Data API images and video resources are cleared
  after 30 days (YouTube developer policy; confirm the policy reading before relying on it).
- `src/feed-cache.ts` (phase 2): `feed`/`youtube_feed` subscriptions share one upstream fetch
  per exact URL for 10 minutes (R2 `feed-cache/<sha256(url)>.json`, leased to avoid
  stampedes); per-subscription cursor/seen/filters/intake are unchanged. Subscriptions get
  `"zine-<content sha256>"` as their etag and `notModified` when nothing changed. New content
  brings every other subscription on the URL forward. YouTube feeds record video→channel and
  look up new videos in one batched `videos.list`; per-item enrichment then reuses that
  resource and the creator avatar instead of two requests per item. Copies unused by any
  active subscription for a day are deleted. `feed_fetches` is skipped by restore/local/preview.
- Checks: `bun run typecheck`, `lint`, prettier, full `bun run test`; new
  `test/shared-creators.test.ts` (shared fetch/notModified/conditional revalidation/wake-up,
  record precedence across owners and corrections, batched refresh and quota back-off,
  backfill, and an end-to-end run where two owners subscribe to one channel: one sync fetch,
  one `videos.list`, one `channels.list`, both see the avatar). Locally on the restored backup
  with the migration applied: all 1,479 received YouTube items show an avatar (1,477 from
  creator records), none show a feed URL. Not verified: a deployed Worker, a real Data API key,
  real channels' responses, or the web UI.
- **YouTube retrofit (fill gaps only):** `scheduleYouTubeRetrofit` (`src/creators.ts`, every
  cron, needs `YOUTUBE_API_KEY`) finds items, for any owner, whose YouTube video never got
  Data API metadata (no `provider_metadata` component and no API `structuredData`), looks up
  50 videos per `videos.list` call into `youtube_videos`, and queues `enrich` jobs with stage
  `provider-metadata` (≤100 per run). The job (`providerMetadataJob` in `src/jobs.ts`) adds only
  fields the item has no visible value for (typically `durationSeconds`, `chapters`, `language`,
  `links`, `source`, `structuredData`), makes no provider request, does not count toward the
  per-owner enrichment allowance, and marks `provider_metadata` available, or unavailable with
  `youtube_item_unavailable` for videos YouTube no longer returns. Existing titles, descriptions,
  thumbnails and summaries are kept, so no understanding re-runs. Transcripts are not available
  through an API key. Expected for the current library: ~2,500 items, ~50 API units, a few
  hours at one lookup per 5-minute cron. Scheduler queries checked on the restored backup:
  2–11 ms per run (an item-driven first draft took 3.5 s). Covered by
  `test/shared-creators.test.ts`.
- Production investigation read the production D1 directly (read-only) before switching to
  `local:pull`; future sessions should use `local:pull` as `AGENTS.md` requires.
- `YOUTUBE_API_KEY` was added to `zine-api-next` by Erik on 2026-11-27 (21:40 UTC redeploy of
  the then-current code); a video saved afterwards got `youtube-data-api` metadata in production.
- **Next actions:** review/merge; release (applies 0028; maintenance then refreshes creators
  and runs the retrofit); confirm Inbox avatars and filled durations/chapters on a signed-in
  session; watch `shared_youtube_lookup_failed` logs and `provider_metadata` component counts.
  X inbox items (27) have no creator image — separate issue.

## Spotlight Home and library counts (2026-11-27, not yet released)

- Branch `claude/modest-pascal-6um70x`. Nothing was deployed from this session.
- `GET /v1/home` (and `/v1/home/preview`) now also return `counts`: `saved`, `inbox` and
  `savedByType` (open, unarchived items by content type). One grouped query in `getHome`
  (`src/home.ts`); covered in `test/home.test.ts` and the OpenAPI `Home` schema.
- `apps/next-web` Home is now "Spotlight" (see `apps/next-web/AGENTS.md`). The web app reads
  `counts` when present, so either side can ship first.
- `scripts/local-restore.py` opens SQLite with `uri=True`; `local:pull` failed on Linux without it.
- Checked in a local browser against `local:pull` data from a backup taken 2026-11-27 01:53 UTC.
  Not checked: a signed-in production or preview session, Safari, or the installed PWA.
- **Next action:** Erik reviews the branch; label a PR `preview` to try it with a real sign-in.

## Image proxy, card image fallbacks and web article images (2026-11-26, not yet released)

- Branch `zine-next-image-fixes` (PR #483). Nothing was deployed from this session.
- Owner decision: the image proxy needs no secret. The first draft's `IMAGE_PROXY_SECRET` and
  HMAC-signed `/v1/img?u=&s=` were removed before release; there is nothing to configure.
- `GET /v1/img/items/:itemId/(thumbnail|creator)` (`src/image-proxy.ts`) proxies by record: it
  fetches only the image URL currently stored and visible for that item, never a caller-supplied
  URL. Unauthenticated because `<img>` cannot send a token; it returns image bytes only, and 404
  for unknown/deleted/malformed ids or no image. Public hosts only with DNS re-checked on each
  of at most three redirects, `image/*` only, 5 MB cap, Cache API for a day keyed on the
  upstream URL.
- `thumbnail`/`creatorImageUrl` of items and Home cards are always rewritten to those routes
  (with `?v=<8 hex of SHA-256(url)>`) at the HTTP boundary (`clientImages`) on Home, Home
  preview, item list/search/detail and collection items, for `https` requests only (local
  `http://localhost` keeps originals; see `docs/environments.md`). Stored contributions, the
  saves idempotency record, exports and MCP output keep original URLs.
- **Next action:** after the PR is merged and deployed, check a claude.dev save on Home.
- `src/providers/web.ts` now contributes `creatorImageUrl` for HTML pages (author image →
  publisher logo → apple-touch-icon → icon → `/favicon.ico`) and falls back for `thumbnail` to
  JSON-LD `image`, `<link rel="image_src">`, then the first reasonably large article image.
  Already-saved items only change when re-enriched; there is no backfill. Some avatars will be
  site icons.
- `packages/next-ui` cards fall back to their no-picture layouts when an image fails to load.
- Coverage is fixtures and mocked fetch only (`test/image-proxy.test.ts`,
  `test/image-rewrite-routes.test.ts`, `test/web-images.test.ts`,
  `packages/next-ui/test/image-fallback.test.tsx`). Not verified: the proxy against real
  publishers or in a deployed Worker (including `caches.default` on the custom domain).

## YouTube Shorts excluded from subscriptions (2026-11-25, not yet released)

- Before this change every YouTube subscription entry was typed `video`, so Shorts were
  delivered and `filters.types` could not exclude them. Now `youtube_feed` entries are typed
  from the feed link (`/shorts/<id>`), and channel uploads playlists (`UU…`) are checked
  against the channel's Shorts playlist (`UUSH` + the same suffix) in
  `markYouTubeShorts` (`src/providers/youtube-api.ts`). `short_video` is skipped unless
  `filters.types` names it; skipped entries are still marked seen.
- Live-checked from a checkout against public YouTube on four channels: feed `/shorts/`
  links matched `UUSH` feed membership exactly and every other entry was in the long-form
  playlist; `/shorts/<id>` answered 200 for Shorts and 303 to `/watch` otherwise.
  Not live-verified: the Data API `playlistItems` call on a `UUSH` playlist (fixture tests
  only) and the behavior in a deployed Worker.
- If the Shorts lookup fails with a retryable error the sync page fails and retries rather
  than delivering Shorts. A 404 means the channel has none.
  The lookup reads at most ten Shorts pages per uploads page;
  an older upload it could not reach is withheld as `short_video`, not delivered as a video.
- Cleanup of already-delivered Shorts: `scripts/remove-subscribed-shorts.ts` (dry run by
  default, `--apply` deletes through `/v1`). It keeps anything saved from the inbox,
  archived, tagged, collected, noted, annotated or started. It has not been run; it needs the `zine.test`
  login. Next action: release, run the dry run, review the list, then `--apply`.

## Local data and branch previews (2026-11-15, branch `next-home-redesign`)

- `bun run local:pull|local:dev|local:reset|local:token`: local API on a cleaned copy of the
  newest nightly production backup (`scripts/local-data.ts`, `scripts/local-restore.py`).
- `bun run preview deploy|destroy|list|sweep|token`: per-branch API + web Workers at
  `https://next-<slug>.myzine.app/next/` with their own D1/R2/queue and a slim cleaned copy
  (`scripts/preview.ts`, `scripts/preview-sql.py`). Workflow `.github/workflows/next-preview.yml`
  (PR label `preview`, manual, daily 7-day sweep; max 3). Agent tokens are minted on demand
  with the Cloudflare credential; no extra secret.
- Live-verified from a checkout: deploy (rows load once; object uploads resume after rate limits),
  `/health`, agent token reads the library and keyword search, production rejects the preview
  token, Clerk sign-in renders on the preview origin, and destroy removes every resource while
  production D1/Worker remain. The workflow also deployed from GitHub Actions on PR #477 (label `preview`).
  Not yet verified: a completed human sign-in on a preview. Guide: `docs/environments.md`.

## Direction and scope

Zine is an API-first saving service. Platforms host original media; Zine owns
references, metadata, private context, accessible retained text and derived
understanding with provenance. Erik owns the product; Codex is the ongoing agent
across fresh sessions. Keep contracts, reproducible verification and operational
context in the repository. A public developer marketplace is outside this milestone.

Erik authorized completing [productionization.md](productionization.md), excluding
new OAuth/consent/registration and Google-authorized live acceptance. Preserve
existing Clerk sessions. The original native `/api/v1` service remains separate;
no mobile integration or legacy migration was performed.

The older goal-control objective still includes Google acceptance. Erik said its
replacement is unnecessary and may be a TODO. Do not falsely complete that older
objective; track this authorized non-OAuth work here.

## Release checkpoint

- Main includes the rewrite/production controls through PR [#466](https://github.com/ejohane/zine/pull/466)
  and the Linux backup compatibility fix through PR [#467](https://github.com/ejohane/zine/pull/467).
- Reviewed source: `627b63d439f1bcb781026901b754ebf363b4e373`.
- Linux private backup [42572985940](https://github.com/ejohane/zine/actions/runs/42572985940)
  passed. The earlier production attempt stopped before migrations/deployment:
  GitHub SQLite 3.45 lacked `unistr()`, which D1 native exports use. Workflows now
  install checksum-verified official SQLite 3.54.1 and check the capability first.
  No Cloudflare credential changes were needed.
- Full production release [42573335811](https://github.com/ejohane/zine/actions/runs/42573335811)
  succeeded. Production serves Worker `23b9f152-39a0-4450-b0fd-1da9e746e130`,
  source `627b63d439f1bcb781026901b754ebf363b4e373`, migrations 1–23.
  The duplicate automatic staging-only run was intentionally cancelled before
  staging; the full workflow verified, staged, backed up and promoted the source.
- Actual production REST/MCP concurrency acceptance passed with cleanup. The
  scoped GitHub monitor token is configured; GitHub monitoring passed after the
  first natural cron heartbeat. The 30-minute exact-release observer completed with 30
  healthy authenticated observations, zero failures and successful scheduled
  Spotify/Substack/YouTube/RSS poll advances (`production-soak.json`).
- Staging-origin Clerk configuration was corrected in merged PR #468: staging
  originally accepted only production-origin sessions. At the origin-boundary probe, staging deployment
  `d1759e4a-a1d0-4bd4-9278-e660f44c5bfa` served source
  `b40fd5af5e4a76357dd62769390b3697558aa380`. Real Clerk staging-origin
  acceptance and production rejection both passed (`staging-origin-live.json`).
  Production's trusted origins remain restricted. Later main pushes automatically
  stage documentation/helper updates; inspect staging `/health` for its latest
  stamp. Browser rendering is distinct.

## Resources and behavior

Production is <https://api-next.myzine.app>; staging is
<https://api-next-staging.myzine.app>. REST `/v1`; MCP `/mcp`; authenticated
Inspector `/`; reference `/docs`; OpenAPI `/openapi.json`; explanatory guide
`/architecture`. The architecture guide is illustrative, with no live mutations.

Each environment owns its Worker, D1, R2, queue/DLQ and Vectorize index. See the
production/staging Wrangler configs and [operations.md](operations.md). Recovery
uses `verification/wrangler.recovery.jsonc`, D1
`29df9a64-93a0-4ada-929e-43c057b2ead8`, and independent resources. It contains a
private restored copy, no live grants/tokens/webhooks, paused subscriptions and a
completed vector rebuild. No recovery verifier remains running.

Cron runs every five minutes; subscription polls become due fifteen minutes after
success. Queue/provider delays can extend the interval. Saves and explicit context
are durable before asynchronous extraction/understanding/indexing finish.

Implemented controls: eight scoped revocable PAT capabilities; atomic caller/owner
request and resource ceilings; shared cron heartbeat and durable owner alerts;
transactional events with 30-day replay; signed at-least-once webhooks with leases,
backoff and erasure fencing; thin TypeScript client and CLI; staging/release,
checksum-ledger migration, private backup, restore, index rebuild and rollback.

## Proof and reproducible entry points

Read [verification.md](verification.md) for the full ledger and scopes. Receipts
under `../evidence/` contain hashes/counts/assertions, not raw library content.

- `production-controls-live.json`: real Clerk/staging scopes, revocation,
  idempotent save, production isolation, 25-call burst (20 accepted/five limited)
  with retry headers and another caller unaffected.
- `operations-live.json`: actual staging injected backlog opens/deduplicates/
  resolves an alert without changing production or provider state.
- `webhooks-live.json`: independent Cloudflare receiver verifies HMAC, returns 503,
  then receives the same delivery/body on the scheduled retry five minutes later.
- `production-live.json`: exact released-source REST/MCP; 15 concurrent save
  requests yield six durable references with no lost/duplicate retry captures,
  pagination, keyword retrieval, independent archive/completion, six created events
  replayed, read/write scope boundaries; all controlled references/tokens cleaned.
- `production-search-live.json`: all 12 real-library search cases rank the expected
  result first on the actual new production version.
- `production-ops-live.json` and `monitor-live.json`: natural successful cron, no
  critical queue/cron condition, no dirty index revisions; actual GitHub runner
  monitoring with its scoped PAT. Historical failed jobs and source errors remain
  visible as noncritical conditions.
- `rollback-policy-live.json`: actual production read-only preflight rejects the
  pre-scope version 02ec before deployment and accepts the current tagged release's
  matching private manifest. Six policy tests cover invalid tags/receipt identities
  and missing scope migration. Production rollback must retain migrations 18–23
  and their policy floor; use forward repair until a compatible older release exists.
- `rollback-live.json`: actual staging rollback/forward promotion, exact-version
  readback and retained context; all 23 migrations remain current.
- `backup-latest.json`: private R2 archive with full round-trip hash readback;
  30-day backup retention, public bucket access disabled.
- `recovery-restore.json`: 491 items, 5,473 contributions, 21 authoritative table
  hashes after documented isolated subscription/lease overlays, valid foreign keys,
  all 299 retained objects copied/read back with matching hashes.
- `recovery-search-live.json`: all 491 owner items rebuilt, zero pending revisions,
  455 saved items read, 12 keyword/semantic/hybrid checks rank the expected result
  first, three retained-material API readbacks. Primary real Clerk; another-owner
  denial uses a controlled isolated PAT, not a second real Clerk login.
- `production-checks.json`: 130 Node 22 API tests across 28 files; scoped auth/export,
  atomic quotas, lifecycle/erasure races, signed retry/leases/retention, recovery
  and client retry cases. Controlled upstream tests do not prove provider access.

Read scripts before running mutating probes. These require the approved login
profile (see shared agent-secrets skill), and close real Clerk sessions:

```sh
secretsctl run zine.test -- bun run scripts/verify-production-live.ts EXACT_RELEASE_SHA
secretsctl run zine.test -- bun run scripts/configure-monitor.ts
gh workflow run api-next-monitor.yml --repo ejohane/zine
secretsctl run zine.test -- bun run scripts/soak.ts 30 EXACT_RELEASE_SHA
```

The first writes/removes unique controlled verification references and revokes its
scoped PATs. Monitor configuration sends an ops-read-only token to GitHub through
stdin and revokes older named monitor tokens. The soak is read-only. Check current
processes/private progress before starting another observer.

## Limits and deferred work

- New OAuth and Google-authorized metadata/pagination acceptance are deferred.
  The original app supports Google integration; its encrypted grant could not be
  reused with approved available keys. Do not claim that integration is absent.
- X currently reports upstream `provider_http_402`; no provider-plan/billing
  changes were made. The earlier public YouTube feed 404 recovered: YouTube, Spotify,
  Substack and both RSS subscriptions advanced during the new production observation.
  Saves remain durable and inaccessible source failures are explicit.
- Captions/paywalls/inaccessible pages can prevent rich extraction. Imported
  metadata or accepted jobs do not prove extracted content or a full transcript.
- Browser visual verification of the Inspector/architecture guide was unavailable
  earlier. DOM interaction and delivery receipts are separate from visual review.
  No native/UI verification is claimed for this API-only task.
- Private inputs/snapshots/logs live in ignored `.local-data/`; another checkout
  may not have them. Do not fabricate original-library artifacts. Backups and
  credential values must never enter this PUBLIC repository.

## Final audit and next action

All P1–P12 productionization requirements were inspected against their receipts;
see [productionization.md](productionization.md). The proof package is in PR #469.
The original source/controls PR #466, Linux backup fix #467 and staging-origin fix
#468 are merged. Inspect its actual merge/check state when starting a fresh session; production
release identity above is independent of later documentation-only main commits.
There are no local observers or development servers left running. Cloudflare's
staging/recovery/proof resources remain for reproducible operation; retained data
and credentials remain private. `doctor-production.json` records a clean Node 22
startup check; its public-health scope is separate from authenticated evidence.

For a new experience, start with `client/README.md`, `docs/usage.md`, OpenAPI and the
existing CLI. Use the actual production `releaseSha`, preserve save idempotency
keys across retries, and handle asynchronous processing and explicit source errors.
Configure any new web origin deliberately; use scoped PATs for trusted agents.

Remaining decisions: OAuth/Google-authorized live acceptance and X account/provider
access are deferred. Goal-control cleanup is an administrative TODO. GitHub monitor
and daily backup workflows are active; their executable paths were observed via
manual dispatch. Natural GitHub scheduled-trigger execution is not claimed by
those receipts. Continue observing normal scheduled runs through routine operations.

## Creator artwork rollout pending

Item responses now have an optional `content.creatorImageUrl` independent of
`content.thumbnail`. Provider ingestion can supply publisher, show, or channel
artwork. The Next web cards prefer the new field and retain their initials
fallback.

The owner-scoped legacy artwork dry run matched 425 of 455 production saves
without ambiguous matches or writes. The live contract still lacks the field.
After the reviewed API release, rerun the dry run, apply the owner-scoped
backfill, and verify the returned artwork and rendered Next cards. The backfill
command defaults to read-only. Use `--apply 5` for the first batch and check the
returned artwork before proceeding with a larger batch. It accepts a private JSON export of
`{url, imageUrl}` records. Keep the export out of source control.

## Legacy library migration

The legacy bookmark endpoint hides finished items by default. The original
verification import captured 444 unfinished bookmarks. An owner-scoped
snapshot beginning at 18:00:28 UTC on November 11, 2026 contained 5,216 item
records. Production Next has an exact receipt for every record across 5,203
canonical items. The 13 additional records represent separate source routes
for the same work. The projected library has 1,386 saved, 2,823 received and
994 dismissed items. One newer Next save decision took precedence over the
legacy date. The original date remains in its portable source record.

- The original import was corrected in place for 443 save dates and 27
  progress rows. D1 and authenticated REST independently matched the values.
  The newer Next decision and the 504 pre-existing Next decisions observed
  before bulk capture were preserved.
- The first full dry run converged on 5,215 receipts. Catch-up created one
  new item and reconciled five changed records. A second pass over the final
  snapshot proposed zero writes.
- Production readback matched all 115 tag assignments and both collection
  orders, with 287 and 10 members. Next collections preserve effective
  membership. The original smart rules and overrides are portable records.
- Portable history includes 3,684 consumption events, 1,872 content
  enrichment records, 1,865 owner enrichment records, and the original
  provider, RSS and newsletter records. Next retained 887 legacy summaries
  as a fallback where no visible summary was present.
- All 92 eligible public subscription routes were created with the original
  creation dates. Eight are inactive, preserving the two unsubscribed feeds
  and avoiding polling six source feeds that were already in error. Eight
  active Gmail newsletter definitions require a connector and fresh mailbox
  consent. The original Gmail and X settings remain portable. Provider
  credentials, token hashes and mailbox identifiers stayed on the source.
- The source snapshot verified 803 retained R2 references. Material migration
  uses owner-authenticated Next contribution writes and readback by digest
  and value. Older versions retain distinct provenance.

The [original recovery backup](https://github.com/ejohane/zine/actions/runs/43063631293)
passed archive hash readback. The
[post-capture release](https://github.com/ejohane/zine/actions/runs/43074529429)
archived 5,263 Next item rows and 724 referenced objects. Its first ordering
query overloaded production D1. The previous Worker version restored
authenticated Saved and Inbox reads. Imported D1 and R2 data stayed in place.
Migration 25 computes the legacy tie key at write time and uses indexed
pagination. Production acceptance receipts remain private.

### Run catch-up

From `apps/api`, create a fresh owner snapshot and keep the historical mapping
and all manifests in ignored, private storage:

```sh
bun run scripts/snapshot-legacy-migration.ts NEW_RUN
bun run scripts/plan-legacy-capture.ts PRIVATE_SNAPSHOT PRIVATE_HISTORICAL_MAPPING PRIVATE_PLAN
bun run scripts/capture-legacy-items.ts PRIVATE_SNAPSHOT PRIVATE_PLAN
bun run scripts/capture-legacy-items.ts PRIVATE_SNAPSHOT PRIVATE_PLAN --apply MAX_GROUPS
bun run scripts/verify-legacy-capture.ts PRIVATE_SNAPSHOT PRIVATE_PLAN
```

Review the dry-run counts before applying. The source remains live. Each
verified snapshot has a capture boundary, and later arrivals are available
to a future run. Existing Next decisions and deleted or erased state are
protected by owner and source-receipt guards. Review identity conflicts in the
private plan. Use the organization, archive, subscription, and retained
material commands for those projections. Export original records through
`/v1/export/legacyImport` with interactive Clerk sign-in.

Private manifests, hashes and live readback receipts are under
`apps/api/.local-data/legacy-migration/` in the isolated worktree. The
107 Worker CI suites passed in isolated Node 22 processes after the default
parallel runner hit macOS loopback exhaustion. No source data or proof
payloads belong in the repository.

## Home editorial backend

Migration 0027 adds one published Home edition per owner. The authenticated
Home read combines the current edition with eligible saved items and progress.
The preview command produces a draft for review. Publication uses the current
edition ID as a compare-and-swap condition. See [Personal Home](usage.md#personal-home).

The standalone Next clients are in `apps/next-ios` and `apps/next-web`. The web
Home still uses its local composition. The card-role prototype is a design
reference for a future Home contract. Edition generation currently runs on
demand with the preview CLI.

Update 2026-12-04: Home ends with a "Ones you missed" rail (`kind: "missed"`)
of up to ten unstarted saves older than 120 days, rotated per UTC day and kept
outside the 30-card feed cap; see [Personal Home](usage.md#personal-home). The
candidate query reads ids only and is bounded by the existing
`personal_owner_saved_browse` index (owner, status, save time below the cutoff)
with `LIMIT 2000`; `EXPLAIN QUERY PLAN` showed an index range search with
primary-key progress lookups, so no migration was added. The shipped iOS app
decodes `kind` as a string and the web types it as a union without runtime
checks, so the new kind does not break either. Not verified: a deployed Worker
or a client rendering the rail. Renamed afterwards: the `missed` section's title
is now "The ones that got away" and the `resume` section's "Jump back in" is now
"Recently opened"; section ids and kinds are unchanged.

Update 2026-12-04: collections carry a backlog, so finishing cards no longer
empties Home. Owner request: a finished item must leave Home and something else
take its place. A collection holds 2–20 ordered ids (an edition at most 120
unique ids, still 12 collections; stored 2–8-id editions parse unchanged) and
shows its first four eligible ids not shown above; collection sections gain an
optional `backlog` count. The 30-card cap is gone: Recently opened shows up to
6 (was 3), Just saved 5, collections 12 × 4, the rail 10, and the rail never
takes an edition id, backlog included. See [Personal Home](usage.md#personal-home).
Cost: a Home read now runs four or five independent statements, one
eligibility statement over every candidate id (live, edition and rail; at most
6 + 5 + 120 + 10 ids), one batched contributions statement for the shown cards,
and per shown card at most two creator-image lookups plus R2 reads for an
article or thread artifact. Worst case 69 cards: about 145 D1 statements and
138 R2 reads, where the previous path ran `getItem` (about 10–12 statements)
per hydrated id. Backlog ids are checked, never loaded. The eligibility
statement and the publish check drive from the id list with `CROSS JOIN`;
`EXPLAIN QUERY PLAN` (local SQLite, all migrations) shows a
`personal_items_owner_id_id` point lookup per id instead of the previous
owner/status range scan. Behaviour change: an id that became an identity alias
after publication now drops out of its collection instead of showing its
canonical item. Deleting a save still removes every collection that lists it
(privacy rule in `deleteItem`), so with large backlogs one deletion can remove a
whole collection. `scripts/home-preview.ts` now asks for 4–12 ids per collection
and a wider pool (100 recent saves, 8 hybrid queries); untested against the
model. Checks: see the commit. Not verified: a deployed Worker or a client
showing `backlog`.

Next: daily editions. Generation still runs on demand from the preview CLI.
Automating it would need a scheduled trigger in `wrangler.jsonc` (or an
external scheduled job), a model credential available to the Worker or that
job, server-side candidate gathering equivalent to `scripts/home-preview.ts`
(recent eligible saves, hybrid-search neighbours, bounded text), output
validated by `homeDraftSchema` and the shortlist check, and publication through
the same compare-and-swap `PUT /v1/home/edition` path. Any failure (model,
validation or a 409) must leave the previous edition in place and be recorded
for diagnosis, not retried in a loop.
