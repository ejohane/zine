# Zines

A zine is an edition its owner builds by hand, publishes and shares by link. It is laid out like
Home: sections, each either a lead card with rows beside it (`lead`) or a rail of tiles (`rail`),
with an optional note from the owner on any item. Design: Erik's thread "Design publishing and
sharing zines" (Dec 2026), mockups round 4.

## Lifecycle

1. `POST /v1/zines` with a title starts a draft.
2. `PATCH /v1/zines/{id}` changes the title, intro or sections. Sections are replaced whole; every
   item must be one of the owner's items that still exists (any state: saved, archived, finished,
   inbox), each once. At most 12 sections, 20 items a section, 120 in all.
3. `POST /v1/zines/{id}/publish` freezes the draft as it is now: each item becomes a Home card
   without the owner's state (no saved date, progress, status) plus the note. Publishing again
   replaces what every link shows and keeps the links. Editing the draft never changes the
   published copy on its own.
4. Sharing is by link, `https://myzine.app/z/{code}`, of two kinds (Erik, 10 Dec 2026):
   - **Personal** (`POST /v1/zines/{id}/invites`): one link per person. The first person other
     than the owner to open it signed in (`POST /v1/zine-links/{code}/open`) spends it, and the
     two join each other's circle (`circle_members`, read with `GET /v1/circle`). They can open
     it again; anyone else gets 410 `invite_spent` with the title and who it is from, so the app
     can say "Ask Erik for your own link".
   - **Public** (`publish` with `public: true`, or `POST /v1/zines/{id}/public-link`): reusable,
     connects nobody. `DELETE .../public-link` ends it; personal links keep working.
5. `GET /v1/shared/zines/{code}` reads a link without signing in: a public link gives the copy; a
   personal link only its title, author and whether it is spent. Cards whose items were deleted
   since are left out; images go through the public image proxy.
6. `POST /v1/zines/{id}/unpublish` ends every link, public and personal.

## Received zines and following their sources (friends alpha, Dec 2026)

- Opening a link signed in (`POST /v1/zine-links/{code}/open`, personal or public) records a
  receipt in `zine_receipts` (reader, zine, the code opened, first received, last opened).
  Opening your own zine records nothing.
- `GET /v1/zines-received` lists the reader's receipts for zines still published, last received
  first, with title, intro, author, item count and a cover item. The app shows them in
  Settings, under Zines, after your own. Unpublished zines drop out; receipts stay so republishing brings them back.
- `POST /v1/zine-links/{code}/follow` follows the sources behind the zine's cards (the creators
  of its items: shows, channels, publications), as `POST /v1/sources/follow` would. Only for a
  public link, the owner, or a reader with a receipt (403 `zine_not_opened` otherwise). X
  accounts are skipped (X subscriptions are off). Rules for following: [following.md](following.md).
- Account erasure removes the reader's receipts.

## Agents (MCP)

An agent builds zines for its owner through the MCP server (`/mcp`):

- `zine_list_zines` lists the owner's zines and returns the editorial guidance
  (`src/zine-guidance.ts`); the `zine_editorial` prompt hands over the same guidance.
- `zine_create_zine` and `zine_update_zine` write the draft (sections replace whole) and return it
  read back compactly (each item's type, title, creator, `hasImage`, note) with editorial
  warnings: no intro, empty or thin sections, a section leading with no image, a lead section
  without notes, repeated section titles. Warnings never block.
- `zine_get_zine` reads a draft back the same way, with `unpublishedChanges` when the draft moved
  on since the published copy.
- `zine_publish_zine` publishes. It makes no link and sends nothing; the owner shares from the
  app. Publishing an already published zine changes what everyone holding a link sees, so it
  needs `republish: true`.

Link creation (personal and public) is deliberately not a dedicated tool: sharing is the owner's
call, made in the app. The generic `zine_request` tool can still reach those routes, as it can
every `library:write` route.

`publish` without `authorName` keeps the name on the earlier published copy (none on a first
publish), so an agent republishing does not erase the owner's name.

## Privacy

The published copy holds no owner id. Item ids appear (as on any card) so images can load through
the existing public image proxy; ids are unguessable and reveal nothing else. Zines are part of
the owner export (`/v1/export/zines`, `zineInvites`, `circle`) and are erased with the account;
erasing a reader removes them from circles and leaves links they spent spent.

Sharing one bookmark rather than a zine: [item-shares.md](item-shares.md).

## Not yet

Agent drafting from inside the app ("Draft one for me"); agents work through MCP today.
a web reading page (the link opens the app; without the app it shows a small page).
