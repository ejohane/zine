# Books

A book is an ordinary item of type `book`: it is saved, tagged, shared and searched like the rest.
What is different is its reading state, how books are found, and where they came from.

## Reading states

| State        | Item                       | `PATCH /v1/items/{id}/progress`            |
| ------------ | -------------------------- | ------------------------------------------ |
| Want to read | open save, never started   | `{ "started": false, "completed": false }` |
| Reading      | open save with `startedAt` | `{ "started": true, "completed": false }`  |
| Read         | `completedAt`              | `{ "completed": true }`                    |

`progress.startedAt` exists because a book has no playback position to say it is under way.
`GET /v1/items?type=book&started=true&completed=false` lists what is being read; `started` also
matches items with a position. Starting a finished book again gives it a
new start date, unless it was finished within the day (then the finish was a slip).

## Audiobooks

For a book, `GET /v1/items/{id}/books` also answers with `audiobook`, its page on Spotify, found with
Spotify's own search (US market) and shown only when title and author match (`findAudiobook`). The
answer is kept in `book_searches` under `spotify1:`: 30 days, or 7 for "none". When Spotify does not
answer, there is no link and nothing is remembered.

## On the iPhone

Home's last tab is Books (`NextHomeBooks`). A book saved from a Kindle edition's Amazon link has
"Open in Kindle" (`NextKindle`): `kindle://book?action=open&asin=`, which Amazon does not document
(Kindle comes forward but does not open the book, checked 28 Dec 2026; no form that does is known),
and the shop's page when the app is missing. Opening one there moves it from Want to read to
Reading. Any other book has "Find on Kindle", a Kindle Store search, because no catalogue we can ask
knows Kindle numbers.

## Where books come from

- **A link.** Amazon products and any page that says it is one book (`src/providers/books.ts`),
  Apple Books and Open Library links (`src/providers/book-catalogue.ts`). When Amazon refuses to
  answer, the product's number is looked up in the catalogues.
- **The catalogue.** `GET /v1/books/search?q=` asks Apple Books' public search, then Open Library.
  Answers are shared and public, kept in `book_catalogue` and `book_searches` for 30 days. In
  production Apple answers 429 to nearly every request, because its limit is per address and
  Workers share theirs, so in practice the answers are Open Library's.
- **A save that names it.** `GET /v1/items/{id}/books`, asked when the item's page opens. The text
  (description, article, thread, transcript) is read only if it mentions books at all, and of long
  ones only the passages that do. Workers AI lists the titles, each is dropped unless it is in the
  text, and only those a catalogue has are kept (`item_books`, per owner). Nothing is added to
  anyone's library by this. The prompt must spell out the JSON shape: with the schema alone the
  model answers every text with an empty list. An answer of
  "none" is asked again after a day. Raise `FINDER` in `src/books.ts` when the prompt or
  the matching changes, so that remembered answers are asked again.

`POST /v1/books { bookId, state, fromItemId }` adds one, or moves the copy the owner already has:
the same title before its subtitle and an author's family name in common is the same book, whatever
the edition or the shop (`sameBook`). With `itemId` instead of `bookId` it moves one of the owner's
own books, which no catalogue has to know (a Kindle link, say); `GET /v1/books?q=` finds those by
the words of their title and author. `fromItemId` is kept as a `references` relationship, and a
book's own `GET /v1/items/{id}/books` answers with those saves as `from`.

## For agents

`zine_find_book` asks the owner's books and the catalogue at once and answers with `yours` (itemId and
state) and `catalogue` (bookId); `zine_set_book` adds or moves one. `state` has no default there, so
that "add it to my list" never quietly moves a finished book back to Want to read. When the
catalogue is down, the owner's own books can still be found and moved.
