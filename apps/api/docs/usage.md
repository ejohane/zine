# Building an experience on the API

Use <https://api-next.myzine.app/docs> for exact request/response schemas. Every
personal-data request needs `Authorization: Bearer …`. Store a personal API token
in your server or approved secret configuration. The examples below use placeholder
IDs; no credential values belong in source files or chat. MCP at `/mcp` uses the
same bearer authorization and REST behavior.

## Capture first, enrich asynchronously

`POST /v1/saves` accepts a URL, optional context, tags and collection IDs:

```json
{
  "url": "https://example.com/article",
  "context": { "text": "Useful for the project", "origin": "explicit" },
  "tags": ["research"]
}
```

Send an `Idempotency-Key` and reuse it for network retries. A successful response
means the reference and supplied context are durable. It does not promise that a
platform is accessible or that transcript extraction, AI or indexing has finished.
Use `GET /v1/items/{itemId}`, its enrichment components, and
`GET /v1/items/{itemId}/jobs` to observe those independent outcomes.

Before saving, `POST /v1/saves/preview` with `{ "url": "…", "sharedText": "…" }`
(`sharedText` optional) returns what a share sheet shows: `preview` with the `url`,
`platform` and `type` a save would use, plus `title`, `creator`, `creatorImageUrl`,
`thumbnailUrl`, `siteName`, `description`, `durationSeconds` and `readingTimeMinutes`,
each `null` when unknown; and `existing` (`itemId`, `status`, `archived`) or `null`. It
writes nothing. A URL a save would reject gets the same 422. When the item already exists
and has been enriched, its stored metadata is returned; otherwise the provider is asked
within about four seconds, under the same provider budget as enrichment, and anything it
cannot get is `null`. `sharedText` only fills a missing title or description and is never
stored. It needs the same `library:write` capability as a save.

A deliberate later save uses a new key and can add context. Replaying a key does
not append context. Reusing a key with a changed body returns 409. After deletion,
an old save receipt returns 410; an intentional new save starts fresh personal
state. Archive, completion and position are independent fields.

## Read and retrieve

`GET /v1/items` defaults to saved items, including archived items. Select
`status=received` for triage or `status=dismissed` explicitly. Browse filters use
singular query names such as `platform`, `tag`, `sourceId`, `subscriptionId` and
`collectionId`; comma-separated values select multiple values. Follow `nextCursor`
with the same filters. Do not decode or repurpose cursors. `creator` selects items whose
shown creator name matches exactly (one name, not a list); pair it with `platform`.

`sort` chooses what the list is ordered by: `saved` (default), `published`, `opened`, `finished`,
`title`, `creator` or `length` (running time of audio and video). `order` is `newest` or `desc`,
`oldest` or `asc`; without it dates list newest first and the others ascending. Items without the
value come last either way. A cursor belongs to its filters, sort and order. `total=true` adds
`total`, how many items the filters match, to the page.

`GET /v1/tags` lists the distinct tags on non-deleted items with their counts,
`{ "tags": [{ "name": "design", "count": 12 }] }`, most used first, then by name.

`GET /v1/creators` lists the creators of the owner's saves and inbox items (dismissed items are
left out), grouped by the creator name each item shows the owner, owner corrections first. That
is the name the `creator` filter matches, so `GET /v1/items?creator=<name>` (with
`status=received` for the inbox) lists exactly a creator's items. Query: `limit` (1-100,
default 50), `cursor`, `saved` (`true` lists and counts only saves that are not archived, `archived` only those that are), `sort` (`recent`, the newest save or arrival, default; `count`, most
items; `name`, case-insensitive), `name` (exact; returns that creator or none) and `type`
(comma-separated content types). Each creator:

```json
{
  "name": "Channel",
  "platform": "youtube",
  "kind": "channel",
  "url": "https://www.youtube.com/channel/UC...",
  "imageUrl": "https://api-next.myzine.app/v1/img/items/itm_.../creator?v=1a2b3c4d",
  "types": { "video": 3 },
  "counts": { "total": 3, "saved": 1, "inProgress": 1, "finished": 1, "inbox": 1, "archived": 1 },
  "latestAt": "2026-02-20T00:00:00.000Z",
  "followable": true,
  "followUrl": "https://www.youtube.com/channel/UC...",
  "subscription": {
    "id": "sub_...",
    "sourceId": "src_...",
    "createdAt": "2026-01-05T00:00:00.000Z"
  }
}
```

`platform` is the platform most of their items come from; `kind` follows it (`channel` for
YouTube, `show` for Spotify and podcast episodes, `account` for X, `publication` for articles).
`url` and `imageUrl` come from their newest item that has one: `url` from the creator, else the
source, else the shared creator record; `imageUrl` is the item's creator image through the image
proxy. Counts: `saved` open saves (not archived, not finished), `inProgress` open saves with a
position, `finished` saves with a completion (archived or not), `archived`, `inbox` and `total`
(all of them). `subscription` is an active subscription that delivered one of their items or whose source is at their
address (see [following.md](following.md)); `followable` is true for YouTube, Spotify and Substack, for
sites their articles come from (except Reddit) and for creators with a feed subscription, past or
present, never for X. Follow `followUrl`: `url`, or on the open web their newest post when `url` is
missing or a social profile. A site without a feed answers 422 `no_delivery_route` when followed.

`GET /v1/library` returns the Library page counts with the same rules, `{ "counts": { "saved",
"inProgress", "finished", "archived", "inbox", "creators", "tags", "collections" }, "byType": {
"video": 12 } }`. `type` (comma-separated) narrows every count: tags on items of that type,
collections holding one. `byType` counts saved items (open, finished or archived) per type and
ignores `type`, so filter pills can show every number.

Search uses `POST /v1/items/search`:

```json
{
  "query": "How organizations assign accountability when adopting AI",
  "match": "hybrid",
  "filters": { "types": ["podcast_episode"] },
  "limit": 20
}
```

Modes are `keyword`, `semantic` and `hybrid`. Match evidence can include a source
contribution ID, excerpt, timestamp or text anchor. Indexing is eventually
consistent; inspect pending counts rather than treating an empty semantic result
as proof that a durable save is missing. There is no silent semantic-to-keyword
fallback on service failure.

Large retained material is opt-in: `GET /v1/items/{itemId}/transcript`, `/article`
or `/thread`, or the corresponding `include` options on item retrieval. Inspect
provenance and coverage: a metadata-only summary does not establish what a video
or podcast actually discusses.

`GET /v1/items/{itemId}/reader` returns a web article as typed blocks for a reader
(paragraphs, headings, quotes, lists, https images, code; spans with emphasis and
links), never as HTML. `creatorImageUrl` is the author's picture, when one is known. Older saves without blocks are read from the source on
request; `status: "unavailable"` with a `reasonCode` means there is no reader version.

## Subscribe without importing history

1. `POST /v1/sources/resolve` with `{ "url": "https://publisher.example/feed" }`.
2. Choose one of the returned routes.
3. `POST /v1/subscriptions` with the returned `sourceId`, `routeId`, `autoSave`
   and optional `filters.types`.
4. Read subscription status and the returned job. Initialization is asynchronous.
5. Browse items by `subscriptionId` and lifecycle state.

YouTube Shorts are left out of channel subscriptions. Channel feeds label them by link
and channel uploads are checked against the channel's Shorts playlist, so a Short arrives
as `short_video` only when `filters.types` names it (for example
`["video", "short_video"]`). Explicit playlist routes are not classified.

`autoSave: false` delivers undecided items as received; `true` saves new arrivals.
Initial intake includes the latest matching item preceding subscription creation,
plus all matching arrivals since creation, even when the first poll was delayed.
It does not import a source's entire history. Repeated polling is deduplicated.
Existing received/saved/dismissed/deleted decisions survive automatic arrivals,
including a mode change. Unsubscribing preserves existing items.

Explicit sync and retry operations return jobs. Provider cooldowns still apply:
a pending job with a future `availableAt` is not evidence of lost work. Resumable
source snapshots and queue recovery continue in the background.

## Organize and contribute

Items can belong to multiple flat, ordered collections. Collection notes/synthesis
can reference owned items. Removing a collection preserves those items. Position
and completion use `PATCH /v1/items/{itemId}/progress`; for example,
`{ "position": 320, "unit": "seconds", "completed": false }`.

Agents can add enrichment through `POST /v1/items/{itemId}/enrichment`. Supply a
field, validated value, category and provenance. Source contributions, generated
understanding and personal corrections are distinct; a correction takes explicit
precedence for its owner. Input contribution references must be accessible to that
owner. Retained material and derived output remain private.

Saving a platform playlist, album or show saves that reference. It neither saves
all its members nor creates a subscription. `GET /v1/items/{itemId}/members` pages
available members; capture selected member URLs or subscribe explicitly.

## Credentials and portability

Interactive Clerk authentication can issue/revoke API tokens and manage Google
grants. API tokens and MCP cannot create more credentials, manage provider grants
or erase the account. Google grant import verifies the grant before retaining an
independently encrypted, owner-bound envelope. Public YouTube extraction and the
authorized Data API path have different access requirements; consult
[provider coverage](providers.md) and [live evidence](verification.md).

Account export provides a manifest and paginated sections, including retained
material and excluding credentials. Its consistency is explicitly live. Account
erasure immediately removes authoritative personal data and revokes credentials;
large artifact/vector cleanup is asynchronous. It requires interactive sign-in.

## Identity and relationships

Use `GET /v1/items/{itemId}/identity` to inspect the canonical personal ID and its
aliases. Old IDs continue resolving after verified reconciliation. Responses expose
`Content-Location` and `X-Zine-Canonical-Item` when a path is redirected internally.
`POST /v1/items/{itemId}/reconcile` verifies source redirects or authoritative
platform identifiers; a caller-supplied target is an assertion to check, not proof.
`GET /v1/items/{itemId}/reconciliations` returns private merge receipts, including
conflicting lifecycle, collection-position and progress observations.

Use `POST /v1/items/{itemId}/relationships` with `kind` and either `targetItemId`
or `targetUrl` to connect separate editions or related material. URL targets do
not save an item. List incoming/outgoing edges using `direction=incoming|outgoing|both`.
Relationships and their provenance remain private. Identity reconciliation needs
strong evidence; titles and arbitrary canonical tags never establish identity.

Large retained uploads register their keys before writing to R2. Deleting an item
removes access and queues physical cleanup; cleanup has a one-hour settling period
and rechecks live references to protect successful commits with lost responses.

## Account erasure and in-flight work

An authenticated operation carries the account generation observed at authentication.
Data-creating commits check that generation in the same database transaction as
its writes. Erasure advances the generation. A connection exchange, source discovery,
capture or cache write begun before erasure cannot repopulate the account afterward;
it returns `409 account_data_erased`. Start a fresh request for intentional new work.
Internal alias and MCP dispatch preserve the original operation generation.

Google refresh also checks the encrypted grant it originally read. A stale refresh
response cannot overwrite or expire a different connection installed while that
refresh was pending. Disconnect removes only this service's local connection.

## Personal Home

`GET /v1/home` returns one ordered list of sections. Recently opened and Just
saved are computed from the current library. Editorial sections contain a
title and ordered cards. Completion, archive, deletion, ownership, and format
eligibility are checked during every read, so a finished, archived or deleted
save leaves every section on the next read. No card appears twice in one
response; sections fill in order and earlier ones win duplicates.

Section sizes are structural; there is no overall card cap:

| Section                    | `kind`       | Cards                                         | Omitted when         |
| -------------------------- | ------------ | --------------------------------------------- | -------------------- |
| Recently opened            | `resume`     | up to 6, most recently updated progress first | none started         |
| Just saved                 | `recent`     | up to 5 newest saves not in Recently opened   | none                 |
| Each collection (up to 12) | `collection` | up to 4                                       | fewer than 2 to show |
| The ones that got away     | `missed`     | up to 10                                      | fewer than 3 qualify |

An edition collection is an ordered list of 2–20 item ids, strongest first.
It shows the first four of its ids that are currently eligible and not
already shown in a section above it. The remaining eligible ids are its
backlog: when a shown card is finished or archived, the next backlog id takes
the vacated place on the next read and the other cards keep their order. The
section's `backlog` number (collections only; 0 when empty) says how many
eligible ids wait behind the shown cards. When fewer than two ids remain to
show, the collection is omitted and the following collections move up; a new
edition is needed to refill it. Deleting a save removes every collection that
lists it from the stored edition, backlog included, because a collection's
title can reflect that save's material. With `leadBeforeRecent` the first
collection is placed before Just saved. Since 5 Dec 2026 the Home clients
(apps/ios and apps/next-web) still show Just saved first on the page.

The last section, `kind: "missed"` (id `missed`, title "The ones that got away"),
is a horizontal rail of older saves. A card qualifies when it meets the usual
Home rules (saved, unarchived, unfinished, one of the four Home formats), was
saved more than 120 days ago (`COALESCE(saved_at, created_at)`), was never
started (no progress or position 0), is not shown in another section of the
same response, and is not listed anywhere in the current edition (shown or in a
backlog), so the rail never uses up a backlog. Candidates are the newest 2,000
qualifying saves past the cutoff. Each is scored with a hash of owner, UTC date
and item id and the lowest ten are shown, so every read in one UTC day agrees,
the selection changes the next day, and removing one save does not reshuffle
the others. Clients should ignore section kinds and fields they do not
recognize.

Each card carries `id`, `status`, `archived`, `savedAt`, `progress`, `content`
and `enrichment`, named as on the item so one client model can read both.
`content` holds the card fields (`url`, `platform`, `type`, `title`,
`thumbnail`, `creator`, `creatorImageUrl`, `durationSeconds`, `summary`,
`description`, `publishedAt`, and the card-only `preview`, `readMinutes` and
`threadPosts`); absent values are omitted. `enrichment.fields` holds only
`thread`, when the item keeps a conversation (`GET /v1/items/{id}/thread`).
Chapters, links, entities, notes and tags come from `GET /v1/items/{id}`.

It also returns `counts` for clients that label their filters with numbers:
`saved` and `inbox` totals and `savedByType`, all over unarchived items.

`POST /v1/home/preview` renders an unpublished draft through the same
assembler. Both read operations require `library:read` for personal tokens.
An authorized editorial caller can use `PUT /v1/home/edition` with
`library:write`, supplying `expectedEditionId` from its Home read (or null
before the first edition) and the `draft` returned by the preview tool.
A draft holds at most 12 collections of 2–20 ids each and at most 120 unique
ids in total; an id may appear only once in the edition. Every id must be
saved, unarchived, unfinished and a Home format when it is published.
Publication uses a conditional atomic write; a 409 means to rebuild using
current state. Preview and model failures leave the published edition intact.

Collection titles in a preview or publish must be plain: at most 90
characters, no emoji, no em or en dashes (a 422 names the title). Editions
stored before this rule still read.

`GET /v1/home/candidates?days=120&limit=250` (`library:read`) is what an
editor builds the next edition from in one read: compact rows (title, type,
creator, dates, tags, a short `about`, `hasImage`, `started`) for the open
saves from the last `days`, newest first, plus every id the current edition
still holds; each row's place on Home (`live`: `recentlyOpened` or
`justSaved`; `edition`: collection index and whether it is in that
collection's shown four); the current edition's full membership and id
(`dropped` counts ids no longer open); and `eligible`, the count of open
Home saves. No article or thread text is read. Add `include=about` for a
short summary per row; it is off by default to keep the read small. The MCP
tool returns the same read as one compact row per save (`columns`, `rows`).

`GET /v1/home/pick?type=article&seen=itm_a,itm_b` (`library:read`) is Home's
"Pick for me": one open save at random (`card`, or null) and how many it was
picked from (`total`). Finished and archived saves are never picked; started
ones are. `type` narrows it to a category. `seen` lists the ids already shown,
oldest first: they come round again only once everything has been shown.

`GET /v1/home/mood?seed=4821&swipes=itm_a:pass,itm_b:like` (`library:read`) is
Pick for me by swiping. It answers with the `card` to ask about, the cards each
answer would bring (`onLike`, `onPass`), how many saves are still in the running
(`left` of `total`) and what they share (`leaning`, a few short labels). A like
keeps the half of them closest to the mood so far; a pass drops the closest to
what was passed on. At three or fewer there is no `card`: `finalists` holds them,
best match first, and `liked` the latest saves swiped right. Nothing is stored:
send every swipe each time, and leave the last one out to undo it. `type` narrows
as above, `seed` (0 to 999999) chooses the deck. The rules are in `src/mood.ts`.

Agents use the MCP tools `zine_home_candidates` and `zine_home_edition`
(`mode` `preview`, the default, or `publish` with `expectedEditionId`) and
the `daily_home_edition` prompt. The editorial guidance they follow, written
for any library size, lives in `src/home-guidance.ts`; see
[home-editions.md](home-editions.md).

Agents build and publish zines with `zine_list_zines` (which returns the zine
guidance), `zine_create_zine`, `zine_update_zine`, `zine_get_zine` and
`zine_publish_zine` (republishing needs `republish: true`), and the
`zine_editorial` prompt. They make no share links; see [zines.md](zines.md).

From `apps/api`, the `scripts/home-preview.ts` command supports three modes:

- `candidates` checks recent saves and hybrid search and prints only counts.
  It works against the existing Next deployment with the approved Clerk login.
- `draft` makes one OpenAI Responses call and prints the validated draft and
  token usage. It requires an allowlisted `OPENAI_API_KEY` for a Zine project
  under the linked API organization. The request sends bounded titles,
  summaries, and card metadata. It sets `store: false`.
- `preview` runs the same generation and adds the assembled Home response.
  Use an API environment with the preview route deployed. The command does
  not publish or print credentials. Treat draft and preview output as private.

The model defaults to `gpt-6.1-sol` and can be overridden with
`ZINE_HOME_MODEL`. Set `ZINE_HOME_IMPORT_THROUGH` to the end of a known bulk
import when those timestamps should be treated as unknown recency. This setting
does not rewrite saves or change the live Just saved order. Set
`ZINE_HOME_COMPARE_MODEL=gpt-6.1-terra` to compare both models on the same
shortlist before enabling a daily trigger.
