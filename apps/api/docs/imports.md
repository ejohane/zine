# Library imports: Spotify, YouTube, X

What a person saves on another platform lands in their Zine library as a save, dated when
they saved it there. Design and research (sources, X costs): the "Zine auto-import design"
doc, 2026-12-06. Code: `src/imports.ts`, `src/connections.ts`, migration
`0032_library_imports.sql`, tests `test/imports.test.ts`.

## Decisions (Erik, 2026-12-06)

- One source per platform: Spotify saved episodes, one YouTube playlist, X bookmarks.
- Personal: each person connects their own accounts; an import belongs to one owner.
  Public facts (creator records, video metadata) are still shared as before.
- YouTube Watch Later cannot be read through the API (`playlistItems.list` returns an
  empty list for it). Zine imports from a private playlist named "Zine", creating it when
  the Google grant includes the `youtube` scope. With only `youtube.readonly` the person
  creates the playlist, or passes `playlistId`.
- X is approved at about $1 per user per month, new bookmarks only (X has no
  bookmarked-at time).
- Spotify Development Mode allows 5 allowlisted users; that cap stands until Spotify
  grants extended access.
- Taken from the design's recommendations: un-saving on the platform does nothing in Zine
  (one-way); an import never changes an existing decision (a dismissed or deleted item
  stays so, an inbox item stays in the inbox).

## Flow

1. The native app runs the provider's PKCE authorization (redirects
   `zine://oauth/callback` for Spotify and X, the reversed iOS client id for Google) and
   sends `POST /v1/connections/{provider}/authorization-code` with `code`, `codeVerifier`,
   `redirectUri` (optional `clientId`). The API exchanges it with Zine's client (secret
   from configuration when it has one), requires a refresh token, stores the grant
   encrypted per owner and provider, and for X records the user id (`/2/users/me`).
2. `PUT /v1/imports/{provider}` with `{}` (or `{ "backfill": false }`, YouTube
   `{ "playlistId": "…" }`) starts the import and queues a first poll.
3. Cron (every 5 minutes) queues due imports as `sync` jobs with payload `{ importId }`.
   Each import polls hourly at a stable minute derived from its id; after 14 days with
   nothing new, every 3 hours. `POST /v1/imports/{provider}/sync` polls now.
4. A poll reads newest first and stops at the first page holding a save it has seen
   (Spotify, X). YouTube playlists keep their own order, so the whole playlist is read
   (1 quota unit per 50 videos). New saves are written as `status='saved'` with
   `saved_at` = the platform's time (Spotify `added_at`, YouTube `snippet.publishedAt`,
   X the poll that first saw it), and a `save_occurrences` row with `route='import'`,
   `contributor='zine:import:<provider>'`, `platform_saved_at` and `import_id`.
5. Home's Just saved and the saved list order by `COALESCE(saved_at, created_at)`, so a
   six-month-old save lands six months back.

Backfill: Spotify and YouTube import everything already saved (20 pages per run, resumed
a minute later). X never backfills: its first poll records the newest 5 bookmarks as
seen and imports nothing.

## Cost and rate controls

- X: the first page is 5 posts with no expansions. New bookmarks are looked up once with
  the author and media expansions (`/2/tweets?ids=…`); the posts were already returned that
  UTC day, so only authors and media are billed. The post is kept as its item's `thread`, with
  its article title, links and media; parents and quoted posts are not read. Enrichment for X imports is `metadataOnly`, so no second
  paid post lookup. Budget lane `provider:x:user:<owner>`.
- Spotify: one app-wide lane `provider:spotify:library`.
- YouTube: lane `provider:youtube:imports`; spends the project's 10,000 daily units.
  About 400 hourly users fit before a quota increase is needed.
- A refresh that fails with 400/401 marks the connection and its import
  `reauthorization_required`; reconnecting reactivates the import. Disconnecting pauses
  it. Deleting an import keeps everything it imported.

## Configuration still needed (live acceptance)

- `CREDENTIAL_KEY` (exists). `GOOGLE_CLIENT_ID` is the public iOS client (in
  `wrangler.jsonc`). `SPOTIFY_CLIENT_ID`/`SPOTIFY_CLIENT_SECRET` and
  `X_CLIENT_ID`/`X_CLIENT_SECRET` must be the same clients the native app uses
  (`apps/ios/Configuration/Config.xcconfig`), or the exchange is sent as a public client.
- Google OAuth app must be published (Testing tokens expire in 7 days) and, past the
  unverified cap, verified for the `youtube` scope.
- Spotify: allowlist each user in the developer dashboard (max 5).
- X: pay-per-use credits with a spend limit.
- Native app: request the `youtube` scope (today it asks for `youtube.readonly`) and call
  the endpoints above. Not built yet.

## Verified / not verified

- Verified with fixtures (`test/imports.test.ts`): saved-at dates, backfill and resume,
  record-only first X poll, dedupe, decisions kept, owner isolation, scheduling, the code
  exchange (secret stays server-side, redirect allowlist), playlist fallback, disconnect.
- Not verified: any real provider response, the X non-owner bookmark price, the X
  800-bookmark reach, a deployed Worker.
