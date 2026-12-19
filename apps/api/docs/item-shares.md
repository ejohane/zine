# Sharing one item

Sharing a bookmark gives a Zine link to that one item, `https://myzine.app/s/{code}` (Erik,
19 Dec 2026: keep it simple, no friends layer). It is not a message: nothing lands in anyone's
Inbox and nobody joins a circle. Whoever opens it sees what the item is and can save it to their
own library from there.

- `POST /v1/items/{itemId}/share` (`library:write`), optional body `{ authorName }`: the link for
  that item. The same item always gives the same link (`item_shares`, unique per owner and item).
  A name given replaces the earlier one; left out, it stays.
- `GET /v1/shared/items/{code}` (public): `{ kind: 'item', code, url, author: { name }, sharedAt,
card }`. The card is the item's Home card as it is now, without the owner's state (no saved
  date, progress or status). Images go through the public image proxy. 404 once the item is
  deleted, or for an unknown code.
- The iPhone app opens `/s/*` links (universal links in `apps/web/src/public-worker.ts`) on a
  page with the item and a Save button, which saves the original URL to the reader's library.
  Without the app, the web worker serves a small page with the item's title, picture and
  "Open original", plus Open Graph tags so Messages shows a preview.
- Part of the owner export (`/v1/export/itemShares`) and erased with the account.
