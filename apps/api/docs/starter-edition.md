# Starter edition

A new reader's first Home (Erik, 19 Dec 2026: "day one is never empty"). The first friend on the
public TestFlight followed six sources and saw "Nothing to pick up yet" on every visit: following
kept only new posts plus each source's latest one (all in Inbox), and the daily edition needs 8
open saves, which Inbox items are not. Code: `src/starter.ts`, the starter part of
`src/subscriptions.ts`, migration `0045_starter_edition.sql`. Tests: `test/starter.test.ts`.

## Starter items

- When a reader with fewer than 8 open saves (`STARTER_MAX_SAVES`) follows a source, its first
  sync also takes up to 5 entries (`STARTER_PER_SOURCE`) from before the follow: published in
  the last 60 days, newest first, no shorts and nothing under 3 minutes, never the entry that went
  to Inbox as the first arrival.
- They are `personal_items` with `status='received'` and `starter=1`. Inbox (`GET /v1/items?status=received`),
  Library, Home's and Stats' Inbox counts, Your sources' waiting counts and the admin view leave
  them out. Search, creator pages and Recently opened do not.
- Saving one (`PATCH` status saved) makes it an ordinary save. Opening one
  (`POST /v1/items/{id}/opened`) saves it too. Dismissing works as for an Inbox item.
- Subscriptions record `starter_checked_at`, so each is looked at once. The cron backfills
  follows from the last 30 days that were never checked (`backfillStarterItems`, four a run),
  which is how readers who followed before this shipped get theirs.

## The edition

- An edition may now hold open saves and items waiting from followed sources (`editionFilterSql`
  in `src/home.ts`, used by Home's eligibility and the publish check). Live sections and "The
  ones that got away" stay saves only. A waiting card has `status: "received"`; the app draws a
  save button on it.
- Each cron run (every 5 minutes), readers under 8 open saves with at least 4 items from the last
  14 days (saves, starter items and Inbox arrivals) get a starter edition: at once when they have
  none, then again when something newer arrives, at most 4 builds a UTC day, 10 minutes apart,
  3 readers a run. `HOME_DAILY_EXCLUDE` owners are skipped and `HOME_DAILY_MODE=off` stops it.
- Claude (`HOME_EDITION_MODEL`) builds it from `homeCandidates(..., 'starter')` with
  `STARTER_GUIDANCE`: "Start here" first (one item per creator, an image first), then 2 to 4
  themes across sources. If the call fails or there is no key, `fallbackStarterDraft`: "Start
  here" plus "More from {creator}" collections.
- At 8 open saves the daily run (`src/home-daily.ts`) takes over and nothing here runs again.
- `starter_editions` keeps each reader's builds and pushes; erased with the account.
- Activity: `starter_edition_built` (collections, items, waiting, model) and `push_sent`
  (kind, sent), both with source `server`; the app sends `push_opened` (kind).

## The morning push

- Devices send their IANA `timeZone` with `POST /v1/devices` (`devices.time_zone`).
- At 8 AM in the most recently registered device's time zone, on the first local day after the
  first starter edition: rebuild if anything new arrived, then push "Your {weekday} edition: New
  from A and B, plus N picks from the M sources you follow." Skipped on a morning they already
  opened something.
- Day 5 (4 days later) at 8 AM, only if nothing has been opened since the first edition: "Still
  waiting for you: {lead title}, from {creator}." Then never again (`pushes` stops at 2).
- The link is `zine://home`. Without APNs secrets nothing is sent; the push is still recorded.

## The app

- Home, with fewer than 8 saves and followed sources but no edition yet: "Your first edition"
  with each source ticking from Fetching to Ready; Home reloads every 20 seconds for 5 minutes.
- Waiting cards carry a + that saves them.
- After the first follow, Home offers "Send me tomorrow's edition" once; only that button brings
  up iOS's notification prompt. Push registration now runs for every signed-in reader who allowed
  notifications, not only admins.
