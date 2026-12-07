# Creator page and Library page (native iOS, `/v1`)

Approved by Erik on 7 Dec 2026 from the mockups in this folder (`*.jpg`, source
`mockups.html`). Both pages follow the design language already built on Home
(`Features/NextHome`) and the bookmark page (`Features/NextBookmark`). Reuse their
pieces (cover bleed and blurred foot, page tint from artwork, glass circles, the one
loud pill, row styles, `NextHomeLayout` fold handling, haptics, caches) instead of
inventing parallel ones.

## Shared rules

- Hero left, list right on the open iPhone Duo (fold between columns, as on the
  bookmark page). One stacked column on iPhone or the closed Duo. Sections that are
  not the main list run full width below the split.
- One loud pill (white, medium weight, icon + label); everything else is quiet glass
  circles. Titles semibold and smaller; list rows regular weight; pills medium.
- Generous rows; faint dividers that start where the row's text starts.
- Minimal badges: an orange dot marks something new in the feed; a thin progress bar
  on a thumbnail marks something started. No other badges.
- Data only from `/v1` (`apps/api`). No legacy `/api/v1` calls from these screens.

## Creator page

Opened from: the creator line on the bookmark page (name + avatar), creator rows and
rails in Library, and long-press/context menus that already name a creator.

Hero

- Cover: the creator's avatar (`imageUrl`), enlarged, blurred, bleeding to the edges
  and tinting the page (`NextPageTint` from the avatar, as the bookmark page tints from
  its artwork). The sharp avatar sits on top: round for channels and accounts
  (YouTube, X), rounded square for show art and publications (podcasts, articles).
- No image (common for article sites): a letter monogram on a colour derived
  deterministically from the creator's name; the page tints from that colour.
- Name (semibold), then a kind line with a small platform glyph ("YouTube channel",
  "Podcast · Spotify", "Writer at Margins · Substack", "@handle on X"), then counts
  ("38 saved · 12 finished · 3 new").
- Controls: quiet circle Follow (plus / check), loud pill opens the latest item
  ("Latest video", "Latest episode", "Read latest"), quiet circle opens the profile
  (`url`) in the provider app or browser. X has no subscriptions in the API: the left
  circle becomes Search (searches this creator's saves) and the right one More.
- A short muted line under the controls: "Following since March. New videos arrive in
  your Inbox." / "Not following. Follow to get new posts in your Inbox." / X: "Saved
  from your X bookmarks."

List (right column on the open Duo; below the hero otherwise). Heading by type:
Videos, Episodes, Articles, Posts (mixed creators: "Saved items"). Groups in this
order, empty ones hidden, the same ordering rules as "More from this creator" on the
bookmark page (`NextBookmarkSiblings`):

1. New: in the Inbox from this creator (`status=received`, not archived), orange dot.
2. Saved: open saves, newest first, started ones show progress.
3. Finished.
   Show about 6-8 rows, then a "Show all N" pill that pages through the rest.

Row per type

- YouTube / video: 16:9 thumbnail (progress bar when started), title regular, meta
  "18 min · Today" / "9 min left · Saved 28 Nov", trailing more (···) menu.
- Podcast episode: date line, title (medium), two-line description, play pill with
  duration or time left, trailing more menu (same as the bookmark page's episode rows).
- Article: title, two-line preview/description, "8 min read · Saved 3 Dec", square
  thumbnail on the right only when the item has one.
- X post: the post text (3 lines), "Thread · 12 posts · 4 Dec" or "Post · 1 Dec".
  Tapping a row opens the bookmark page. The more menu reuses the bookmark actions
  (save/unsave, finish, archive, share).

Below the split, full width: Topics (chips aggregated from the items' `topics`), an
Information grid (Platform, Following since, In your library, Time saved), and
"More on <top topic> in your library" (other creators sharing that topic).

Data

- Creator record: `GET /v1/creators?name=<exact display name>` (see API below).
- Items: `GET /v1/items?creator=<name>&status=received&archived=false`,
  `...&status=saved&completed=false`, `...&status=saved&completed=true`.
- Follow: `POST /v1/sources/resolve {url}` → `POST /v1/subscriptions {sourceId,
routeId, autoSave:false, ...}`. Unfollow: `DELETE /v1/subscriptions/{id}`. Only
  offer Follow when `followable` is true. Optimistic, with a haptic, rolled back on error.

## Library page

Replaces the Library tab's content under the same Next preference that switches Home
to Next Home (`NextHomePreference`). The legacy `LibraryView` stays for the old mode.

- Neutral page (Home's canvas, no artwork tint). Home's floating filter pills at the
  top (All, Articles, Videos, Podcasts, Posts) plus a glass search circle; the filter
  applies to every section on the page.
- "Library" title. Shelves list with tinted (accent) glyphs, counts and chevrons:
  In progress, Saved, Finished, Archived, Creators, Tags. Each opens a full list
  (Creators opens a grid/list of creators; Tags a list of tags with counts; each tag
  opens its items).
- Collections: 2x2 grid of mosaic tiles (four thumbnails), name, item count.
- Recently saved: date-grouped rows (Today, Yesterday, This week, Earlier), sort
  control (Newest / Oldest), thumbnail shaped by type (16:9 video and article, square
  podcast, a glass tile with the avatar for X posts), title, creator, meta, progress.
- Full width below the split: Creators rail (round or square avatars, name, "N saved",
  "See all"), Tags chips ("All 31" outline chip).
- Open Duo: shelves + collections on the left, Recently saved on the right.
  iPhone/closed Duo: one column: title, pills, shelves, Recently saved, Creators,
  Collections, Tags; tab bar floats over the bottom with the usual fade.
- Search uses `POST /v1/items/search` (hybrid).

Data

- Counts: `GET /v1/library` (see API below).
- Lists: `GET /v1/items` with `status`, `archived`, `completed`, `type`, `tag`.
- Collections: `GET /v1/collections`, `GET /v1/collections/{id}/items`.
- Tags: `GET /v1/tags`. Creators: `GET /v1/creators`.

## API additions (apps/api)

`GET /v1/creators` (scope `library:read`)

- Query: `limit` (1-100, default 50), `cursor`, `sort` (`recent` default, `count`,
  `name`), `name` (exact display name, returns 0 or 1 creator), `type` (content types,
  comma separated, like `/v1/items`).
- Creators are grouped by the display name the owner sees (the same precedence as
  the `creator` filter in `src/query.ts`), over the owner's non-deleted items.
- Response `{ creators: Creator[], nextCursor: string | null }`:
  ```
  Creator {
    name: string
    platform: string | null       // the platform most of their items come from
    kind: "channel" | "show" | "publication" | "account" | null
    url: string | null            // profile address (creator.url, else source.url)
    imageUrl: string | null       // proxied like item images
    types: { [contentType]: number }
    counts: { total, saved, inProgress, finished, inbox, archived }
    latestAt: string | null       // newest saved/arrived time among their items
    followable: boolean           // a subscription route can exist (youtube, spotify, rss/substack)
    subscription: { id, sourceId, createdAt } | null   // active subscription that delivered their items
  }
  ```

`GET /v1/library` (scope `library:read`)

- Query: `type` (optional, comma separated) narrows every count.
- Response: `{ counts: { saved, inProgress, finished, archived, inbox, creators,
tags, collections }, byType: { [contentType]: number } }`.
