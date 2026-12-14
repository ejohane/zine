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

`/v1/stats` and `/v1/status` (the app's Your stats and Status screens, and the `zine_stats` and
`zine_ops` MCP tools) are admin-only too. `GET /v1/me` returns `admin: true|false` so the app can
show Settings > Insights to admins only. The `zine_admin_usage` MCP tool reads `/v1/admin/usage`.

## Names and emails

With the `CLERK_SECRET_KEY` secret set, `/v1/admin/usage` adds each account's name, primary
email, sign-up and last sign-in time from Clerk's backend API (100 accounts a call, 5 second
timeout). Without it, or if Clerk fails, `profiles` is `unavailable` and accounts show by id.
These fields reach admins only and are never logged.
