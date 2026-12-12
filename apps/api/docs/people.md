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

## Finding socials

`src/people-profiles.ts` looks up the personal socials of every real person a resolved source
names (full names only), once for every account, in `people_profiles` (migration `0036`), keyed by
normalised name. Context is public only: the name and up to 5 sources that name them (name,
platform, URL, role).

- **Lookup:** Claude (`claude-sonnet-5-5`, `PEOPLE_MODEL` overrides; effort low; server-side
  fallback) with Anthropic's server-side web search (at most 4 searches) and web fetch (at most 3),
  both called directly so every result comes back to us, and a `record_socials` tool for the answer:
  X, Instagram, Threads, LinkedIn and TikTok profiles, each with the page that confirms it.
  Paused turns are resumed, up to 4 requests.
- **Verification:** a profile is kept only when it parses as a profile on the platform claimed and
  the confirming page, or the profile itself, actually came back from that lookup's searches or
  fetches. One per platform. Everything else is dropped and counted. Kept socials show on the person
  with `source: "web"` and join people like any other social.
- **Photo:** the same lookup asks for one clear photo of the person (a portrait or their avatar)
  and the page that shows it. It is kept only when that page came back from the lookup, the image
  is https on that page's own site or a known avatar host (Wikimedia, X, YouTube, Substack,
  LinkedIn, Spotify, Gravatar, GitHub), and it loads as an image within the proxy's limits. People
  serves it through `GET /v1/img/people/{key}` (public like the item image route; it fetches only
  the stored photo). A host's photo replaces show artwork; a person's own channel picture is kept,
  with the photo filling in when there is none.
- **When and how much:** at the end of each cron run, up to 6 lookups (3 at a time), never-looked-up
  first (newest seen first), then any looked up more than 90 days ago. At most
  `PEOPLE_LOOKUPS_PER_DAY` (default 60) start in any 24 hours, across everyone. A search costs
  $0.01; a lookup is roughly 5 to 12 cents with tokens. A failure is retried on later runs, then
  weekly after 3 in a row. People no library has shown for 180 days are deleted.

## Pictures

A person's picture is, in order: their **X avatar**, when they have an X link (one the owner added
first, else the first found in show notes, the account itself or the web lookup); then their own
channel or account picture; then the photo the web lookup found; then a host's single show's
artwork. X avatars live in `people_x_avatars` (migration `0038`, shared, keyed by lowercase
handle). `src/people-avatars.ts` records the handles People shows (writing only new ones, or ones
not marked seen for a day). Avatars come free from [unavatar.io](https://unavatar.io) (no X API, per
Erik on Dec 11): its anonymous tier allows 25 requests a day per IP and requires a visible credit
(to add to the web app, not the iOS app; per Erik on Dec 12, later). Without a key that allowance is
per IP, and Cloudflare Workers share IPs with every other Worker, so it is often spent before we ask.
With the app's own free key (`UNAVATAR_API_KEY` Worker secret, sent as `x-api-key`) we get 50 a day
for us alone; unavatar bills past that, so the cap stays at 48 (`avatarLimits`):

- **On demand:** opening a person whose picture isn't an X avatar yet looks up their never-checked
  handle right away, and **Look again** always looks it up again, while the day's cap (any kind of
  lookup in the last 24 hours) isn't reached: 48 with the key, 22 without.
- **Background:** the cron makes one lookup every 30 minutes with the key (90 without): a
  never-checked handle (newest seen first), else one checked more than two weeks ago, else a failure
  from over a day ago.
  It asks for JSON (`{status, data:{url}}`; `fail` is no avatar, any other answer an error to retry) and stores the avatar's own URL, so views never spend requests. `_normal` X
  avatars are stored at 400×400. Cloudflare Workers share egress IPs, so the free allowance can run
  out early; a 429 marks the handle and it is retried a day later.
  Served by `GET /v1/img/x/{handle}`. Handles no People list has shown for 180 days are deleted.

## Progress and redoing

- **Progress:** `GET /v1/people` (the overview) carries `status`: of your sources, how many are
  resolved and how many are failing; of the people they name, how many were looked up, how many
  have socials or a photo and how many are failing; lookups started across everyone in the last 24
  hours against the cap; and when anything of yours last changed. The app shows it as a "Behind the
  scenes" line at the bottom of People.
- **Prompt versions:** each source and person row stores the `prompt_version` its answer came from
  (`SOURCE_PROMPT_VERSION` in `people-sources.ts`, `PROFILE_PROMPT_VERSION` in `people-profiles.ts`).
  Raise the constant whenever the prompt, schema, tools or checks change: older answers are then
  redone after new rows and requests, within the same per-run limits and daily cap.
- **Look again:** `POST /v1/people/{id}/refresh` sets `requested_at` on the person's sources and
  their own profile row(s). Requested rows go first on the next run, whatever their age or failures
  (socials still within the daily cap); the request clears once the redo succeeds or fails.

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
mentioned in. Socials for people whose sources are not yet resolved (they keep show-notes links
only). Guests who appear more than once
will count toward Network (Erik, Dec 10). People not in the library (X follows) and people from tags are not planned.
