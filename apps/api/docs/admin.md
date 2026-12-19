# Admin

Usage analytics are for Zine's admins, not for readers. Admins are the owner ids in the
`ADMIN_OWNERS` var (comma-separated, set in `wrangler.jsonc` and `wrangler.staging.jsonc`; today
only Erik). Every other account gets `404 not_found` from these routes, so a friend's app or MCP
client can't tell they exist.

## The web view

`https://api-next.myzine.app/admin` signs in with Clerk, like the inspector at `/`. The page is a
public shell with no data in it; it reads the routes below with the signed-in session. A
non-admin who signs in sees "This page is only for Zine admins" and nothing else.

It shows totals for the chosen period (7, 30, 90 or 365 days), active accounts per day, and a
table of every account: last active, days active, sessions, opens, finishes, saves, Inbox
triage, searches, where the activity came from (app, web, MCP), library and Inbox size, sources
followed and the last Home edition. Choosing an account shows its full stats and service status.

## Routes

All `GET`, admin only, `library:read` for tokens and OAuth (the admin check is the gate):

- `/v1/admin/usage?days=30`: totals, a per-day series and one row per account. An account is
  any owner with saves, activity or subscriptions. Legacy-imported activity is left out.
- `/v1/admin/users/{owner}/stats?days=30`: one account's `/v1/stats`.
- `/v1/admin/users/{owner}/status`: one account's `/v1/status`.
- `/v1/admin/users/{owner}/timeline?days=7`: one account's sessions, newest first (src/timeline.ts).
- `/v1/admin/users/{owner}/content?days=7`: what one account follows, holds and is shown (src/admin-content.ts).

## Timeline

What one account actually did. Choosing an account on `/admin` shows it under its stats; the
`zine_admin_user` MCP tool returns the same object.

- **Sessions.** A `session_started` or a 30 minute gap starts a new one (as the app counts), and so
  does a change of source (app, web, MCP). Each has its start, length (first to last event, so the
  last `app_backgrounded` closes it), app version, the screens in order, counts, and every event.
  Items show their content type and creator, and their title while `ADMIN_ITEM_TITLES` is on. Capped at the newest 3,000 events.
- **App.** Version, build, iOS version and device model from the newest `session_started` that has
  them (apps from Dec 18, 2026 on).
- **First run.** The `onboarding_step` steps reached and whether it was finished or skipped, and where.
  Sign-in screens are before the account exists, so they are not recorded.
- **Following.** Every subscription with its source's name, platform and feed address.
- **Problems.** MetricKit crash, hang and exception reports (`app_diagnostic`, listed apart: Apple
  delivers them a day later) and failed requests (`app_error`). The accounts table shows the
  period's crashes, hangs and errors and each account's app version.

`/v1/stats` and `/v1/status` (the app's Your stats and Status screens, and the `zine_stats` and
`zine_ops` MCP tools) are admin-only too. `GET /v1/me` returns `admin: true|false` so the app can
show Settings > Insights to admins only. The `zine_admin_usage` MCP tool reads `/v1/admin/usage`; `zine_admin_user` reads one account's timeline and `zine_admin_user_content` its content view.

## Content

What one account has and what is reaching it, where the timeline says what it did. Choosing an
account on `/admin` shows it as "What they have", above the sessions; the `zine_admin_user_content`
MCP tool returns the same object.

- **Totals.** Inbox, starter items waiting outside it, saved, archived, dismissed and sources followed,
  plus the period's arrivals (and how many came from follows), saves, dismissals and opens.
- **Subscriptions.** Every followed source with what it delivered in the period and overall, when the
  last item arrived, where those items sit now (Inbox, starter, saved, dismissed), how many were
  opened, and its last successful check or error code.
- **Coming in, Inbox, Saves.** The newest 100 of each: content type, creator, how it arrived (which
  followed source, or saved by the reader and from where), its state now, and whether it was opened
  or how far it got.
- **Home now.** Home as the reader sees it now (the same selection as `/v1/home`: live sections,
  the edition's collections without finished, archived or dismissed items, and the older-saves
  rail), with each section's items and how many more wait in its backlog. Also the stored edition's
  id, time and size, who built it (the starter edition, the server's daily edition or an agent, from
  its `edition_published` record), and the starter and daily runs' last outcome.

Item titles follow the Worker var `ADMIN_ITEM_TITLES` in `wrangler.jsonc`. Erik first chose to
hide them (Dec 18, 2026), then turned them on (Dec 19, 2026), so it is `on`: each item, here and in
the timeline's events, carries its `title`, and the page shows it. Any other value hides them, and
`titles` in this answer says `shown` or `hidden`. Section titles of a Home edition are always shown.

## Names and emails

With the `CLERK_SECRET_KEY` secret set, `/v1/admin/usage` adds each account's name, primary
email, sign-up and last sign-in time from Clerk's backend API (100 accounts a call, 5 second
timeout). Without it, or if Clerk fails, `profiles` is `unavailable` and accounts show by id.
These fields reach admins only and are never logged.
