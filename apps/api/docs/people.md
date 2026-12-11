# People

The People tab is grounded in people, not feeds. Three groups:

- **Inner circle**: people you have shared a zine with by personal link, once they opened it
  (`circle_members`, see [zines.md](zines.md)). Shown with what they received and opened.
- **Following**: people behind creators you subscribe to. A one-person channel or account is that
  person; a show's regular hosts count too (All-In's four hosts are four people you follow).
- **Network**: everyone else who makes something in your library, ranked by how much of it you have.

Public sharing of a zine is a way to share, not a group of people.

## Resolving sources

A source is a creator as the library groups it (platform + shown name): a show, channel,
publication or account. `src/people-sources.ts` keeps one record per source for every account in
`people_sources` (migration `0035`), keyed `<platform>:<normalised name>`:

- **Facts:** the name, platform, kind, URL, up to 6 recent titles and descriptions (600 characters
  each) and profile links seen in them. Public content metadata only, never the owner who saved it.
  Recorded whenever an owner's People is rebuilt; richer facts replace poorer ones.
- **Resolution:** Claude (`claude-sonnet-5-5`, `PEOPLE_MODEL` overrides; effort low; structured
  output; server-side fallback on a refusal) says the source's kind (person, show, publication,
  company, other) and the real people who own, host, co-host or write it, by full name, each with
  one line of evidence. Guests, people mentioned and anyone uncertain are left out.
- **When:** every cron run (5 minutes) resolves up to 24 sources, never-resolved first (newest seen
  first), then any resolved more than 30 days ago. Only with the app's own `ANTHROPIC_API_KEY`
  Worker secret; without it nothing is resolved and People falls back to the rules below. A failed
  source is retried on later runs, up to 3 times. Sources no library has shown for 180 days are
  deleted.

## How people are worked out

`src/people-derive.ts` is pure; `src/people.ts` reads the library, records its sources and caches
the result.

- **Resolved source:** only the people Claude named, and only full names (two words or more).
  A person-kind source is that person (`c:<creator>`, shown under their real name, so PowerfulJRE
  is Joe Rogan). Any other kind adds one part `h:<name>` per person: owners and authors "make" it,
  hosts and co-hosts "host" it. A show, publication or company with nobody named adds no one.
- **Unresolved source** (no key yet, or not reached): every creator is a part `c:<name>`, unless
  its items name the same people in at least 60% (and at least 3) of its 6 most recent items; those
  are its hosts, `h:<name>`. First-name-only hosts are dropped.
- A creator's own socials (X, Instagram, Threads, LinkedIn, TikTok profile pages) are profile links
  seen in at least two items and at least half of them, or whose handle matches the creator's name.
  A show's go to the host whose name matches the handle.
- Parts with the same full name (titles such as "Dr." ignored), or the same social account, are one
  person. A bare first name never joins anyone.
- The owner's corrections win: merge, "not them" (split), rename, hide, add or remove a creator,
  add or remove a link. They are kept per part in `person_edits`, so they survive rebuilds.
- A person's id is `per_` + base64url of their lead part, stable while that part exists.
- The result is cached per owner in `people_builds`, rebuilt when the library changes (item count,
  latest update, active subscriptions), any source is newly resolved, or the owner edits a person.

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

Planned in [the People pipeline proposal](https://claude.ai/artifact/2fVbEBEv53jnyxbqMSAgP1):
roles per item (host, guest, mentioned) so a person page lists what they appear on and are
mentioned in; socials from platforms, Wikidata and a cited search. Guests who appear more than once
will count toward Network (Erik, Dec 10). People not in the library (X follows) and people from tags are not planned.
