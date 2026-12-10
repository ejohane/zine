# People

The People tab is grounded in people, not feeds. Three groups:

- **Inner circle**: people you have shared a zine with by personal link, once they opened it
  (`circle_members`, see [zines.md](zines.md)). Shown with what they received and opened.
- **Following**: people behind creators you subscribe to. A one-person channel or account is that
  person; a show's regular hosts count too (All-In's four hosts are four people you follow).
- **Network**: everyone else who makes something in your library, ranked by how much of it you have.

Public sharing of a zine is a way to share, not a group of people.

## How people are worked out

`src/people-derive.ts` is pure; `src/people.ts` reads the library and caches the result.

- Every creator (grouped by shown name, as Library groups them) is a part `c:<name>`.
- A show's hosts are person names the item understanding found in at least 60% (and at least 3) of
  the creator's 6 most recent items. Each host is a part `h:<name>`.
- A creator's own socials (X, Instagram, Threads, LinkedIn, TikTok profile pages) are profile links
  seen in at least two items and at least half of them, or whose handle matches the creator's name.
- Parts with the same name (titles such as "Dr." ignored), or the same social account, are one
  person. So a YouTube channel and a podcast by the same person meet.
- The owner's corrections win: merge, "not them" (split), rename, hide, add or remove a creator,
  add or remove a link. They are kept per part in `person_edits`, so they survive rebuilds.
- A person's id is `per_` + base64url of their lead part, stable while that part exists.
- The result is cached per owner in `people_builds`, rebuilt when the library changes (item count,
  latest update, active subscriptions) or the owner edits a person.

## API

All under `library:read` / `library:write`:

- `GET /v1/people`: circle (members and recent activity), following and network previews.
  `?section=following|network&cursor=&limit=` pages one group; `?creator=` lists the people who
  make that creator.
- `GET /v1/people/{personId}`: the person, what they make (with co-hosts), links, and same-name
  suggestions to merge.
- `PATCH /v1/people/{personId}` `{name?, hidden?}`; `POST .../merge` and `.../split`
  `{personId}`; `POST .../creators` `{creator, action}`; `POST .../links` `{url, action}`.

Edits are part of the owner export (`personEdits`) and erased with the account.

## Not yet

People not in the library (pulled from X follows), people from tags, and links found outside item
notes.
