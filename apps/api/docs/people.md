# People

The People tab is grounded in people, not feeds. Three groups:

- **Inner circle**: people you have shared a zine with by personal link, once they opened it
  (`circle_members`, see [zines.md](zines.md)). Shown with what they received and opened.
- **Following**: people behind creators you subscribe to. A one-person channel or account is that
  person; a show's regular hosts count too (All-In's four hosts are four people you follow).
- **Network**: everyone else who makes something in your library, ranked by how much of it you have.

Public sharing of a zine is a way to share, not a group of people.

## Lately

`GET /v1/people/lately` is where the people in your People tab (Following and Network) turned up
in the last two weeks, newest first, from what Zine already ingests for you: no X, no new fetching.
`src/people-lately.ts`:

- **Pool:** your own items from the last 15 days (your Inbox and saves, with the fields you may
  see, your corrections first), plus public items from anyone's subscriptions (Erik, 19 Dec
  2026). A public item came in through a subscription to a source known to be public from what
  it is, not how its address looks (`publicRoute`): a YouTube channel's feed or uploads, or a
  Spotify show. A video only a channel's uploads playlist brought in also has to be public when
  YouTube is asked with the app's key and nobody's sign-in (`publicVideos`), since a signed-in read
  lists that account's private videos. Podcast and newsletter feeds and other playlists stay out, since any of them can
  be paid or private. Only what the source published is read: Zine's provider fields
  (`zine:provider`, category `source`) recorded for an account whose public subscription brought
  it in, or for none. Summaries and their people stay out (they can be drawn from someone's
  private copy), so a public item matches by a whole full name in its title, or its creator. Never
  who has it, and hand saves never count. That pool is worked out at most once an hour for
  everyone and kept in R2 (`people-lately/public-v2.json`). Your own copy of an item wins over
  the public one.
- **Matching:** a person's full name as People joins names (and the names they were joined from),
  or a social handle written as a name ("Chris Willx"). Bare first names never match.
- **Kinds:** `made` (from something they make), `appeared` (the title names them: a guest spot),
  `mentioned` (only the summary names them).
- **Folding:** per person and show, a guest spot takes that show's other entries for them (its
  clips) under the longest one; other mentions fold under the newest; their own things show the
  newest two. The rest is counted in `more`. Things you dismissed are left out.
- **Cards** (Erik, 19 Dec 2026): one entry per thing, with everyone on it in `people`, led by a
  guest before a mention before its maker, people you follow first (`latelyCards`). Without
  `kind` or `person`, people's own things are left to `kind=made`, since the Inbox already shows
  them; a thing still shows when someone else turned up on it.
- **Where it lives:** `itemId` and `status` (`saved` or `inbox`) when it is yours; a public item
  has only its link and picture, and opens where it lives.
- **Filters:** `kind`, `person` (a person id), `limit` and `cursor`.

`GET /v1/people/lately/picks` gives Home at most three from the last week, one per person: guest
spots first (more so on shows you don't follow, never one you saved), then someone three or more
shows talked about (`talked`, with `shows`), then their own new things; people you follow go ahead
on a tie. Only someone with a real picture who you follow or have saved several times (3 saves
from or naming them, `homeWorthy`) gets a pick (Erik, 19 Dec 2026), so strangers who happened to
guest somewhere stay on the full timeline.

**Quotes** (`src/people-quotes.ts`, Erik, 19 Dec 2026): a guest spot in your own items carries
`quote`, one line the guest said, pulled from your transcript by Workers AI (their own lines when
the transcript names speakers, else a window past the introduction). It is kept only when it is
word for word in the transcript and 8 to 45 words long. Quotes are worked out in the background,
two per request, only for items that have a transcript, and kept per owner, item generation and
transcript in `people_quotes` (a row with no quote means none was found in that transcript; a
newer transcript is read again). A quote is written only if the item is still theirs at the same
generation and transcript, is removed with the item, and is erased with the account. Public items have no quote.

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
  X, Instagram, Threads, LinkedIn, TikTok, Bluesky, Mastodon and blog profiles, each with the
  page that confirms it (see "In their own words" for the extra checks on the last three).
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
first, else one whose handle matches their name, else the first found in show notes, the account
itself or the web lookup); then their own channel or account picture; then the photo the web lookup
found; then a host's single show's artwork. That order holds across every source a person is made
of (`PICTURE` in `people-derive.ts`), so a show's logo never covers their own channel's photo. X avatars live in `people_x_avatars` (migration `0038`, shared, keyed by lowercase
handle). `src/people-avatars.ts` records the handles People shows (writing only new ones, or ones
not marked seen for a day). **With the app's X credentials** (`X_BEARER_TOKEN`, or `X_CLIENT_ID` and `X_CLIENT_SECRET`)
avatars come from the X API (`users/by`, up to 100 handles a call, $0.01 a profile; Erik chose this
on Dec 12 after unavatar.io's shared free tier stalled): each cron run checks every due handle (never
checked first, newest seen first; then those checked two weeks ago; then failures from over a day
ago) under the `provider:x:people-avatars` budget, and opening a never-checked person or **Look
again** checks theirs right away. **Without them** avatars come from [unavatar.io](https://unavatar.io)'s
free tier (25 a day per IP, shared by Cloudflare Workers; a visible credit is owed in the web app):
one every 90 minutes, plus on-demand lookups, at most 22 a day. Either way the avatar's own URL is
stored, so views never spend lookups, and `_normal` X avatars are stored at 400×400.
`GET /v1/ops/people-pictures` (ops:read; logged by the scheduled API monitor) reports the source,
counts and error codes, never handles. Served by `GET /v1/img/x/{handle}`. Handles no People list has shown for 180 days are deleted.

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
- **Named on saves:** anyone the items' entities name as a person, by full name, on at least two
  saves in the library is a part `m:<name>` (`mentionsOf`), under the spelling most saves use. It
  joins whoever has the same full name (a host named on saves stays one person, under their
  show's key); otherwise it is a person of their own with no shows, counted by those saves. Their
  page lists the saves (`mentionedIn`, newest first). Builds read every item's entities for this.
- Parts with the same full name (titles such as "Dr.", single-letter middle initials and quoted
  nicknames like "Robert 'Uncle Bob' Martin" ignored, `joinKey`), or the same social account, are
  one person. A bare first name never joins anyone.
- A name on saves that is really someone's handle run together ("Chris Willx" for @chriswillx,
  "Lil Dicky" for @lildickytweets, allowing usual handle words such as real…, …tweets, …official)
  joins that person. Generic words ("the author") are never people.
- A resolved source keeps a one-word host or owner only when the name is plainly an alias (all
  lower case like "swyx", camel case like "ThePrimeagen", or with digits); it joins the same
  letters spelled as words ("The Primeagen"). Same-surname, same-initial people ("Jen Tuohy",
  "Jennifer Pattison Tuohy") are suggested as likely duplicates for the owner to merge.
- The owner's corrections win: merge, "not them" (split), rename, hide, add or remove a creator,
  add or remove a link. They are kept per part in `person_edits`, so they survive rebuilds.
- A person's id is `per_` + base64url of their lead part, stable while that part exists.
- The result is cached per owner in `people_builds`, rebuilt when the library changes (item count,
  latest update, active subscriptions), any source is newly resolved, or the owner edits a person.

## API

All under `library:read` / `library:write`:

- `GET /v1/people`: circle (members and recent activity), following and network previews.
  `?section=following|network&cursor=&limit=` pages one group; `?creator=` lists the people who
  make that creator; `?name=` (repeatable, at most 40) adds the people of those names, matched
  as people are joined (case, accents and titles ignored), so a bookmark page can open the
  people its item names.
- `GET /v1/people/{personId}`: the person, what they make (with co-hosts), links, the saves that
  name them (`mentionedIn`, at most 12), and same-name suggestions to merge. Summaries carry
  `mentioned`, how many saves name them.
- `PATCH /v1/people/{personId}` `{name?, hidden?}`; `POST .../merge` and `.../split`
  `{personId}`; `POST .../creators` `{creator, action}`; `POST .../links` `{url, action}`.

Edits are part of the owner export (`personEdits`) and erased with the account.

## In their own words

`src/people-posts.ts` (migration `0051`) shows a person's own posts and writing next to their
appearances, from platforms open to read: **Bluesky**, **Mastodon** and their **blog or
newsletter** (RSS or Atom). X is left out (Erik, Dec 20 2026: it bills every post); Threads,
Instagram, LinkedIn and TikTok are not readable.

- **Finding accounts:** the socials lookup ("Finding socials") also asks for Bluesky
  (`bsky.app/profile/<handle>`, a custom-domain handle included), Mastodon (`https://<instance>/@user`)
  and blog (the home page of their own site, blog or Substack) profiles, under the same rule: the
  confirming page must have come back from the lookup. Then a Bluesky handle must resolve through
  Bluesky's public `com.atproto.identity.resolveHandle` (its DID is kept), and a blog must have a
  feed that parses with entries (its `<link rel="alternate">` feed, else Substack's `/feed`; the
  feed URL is kept). Anything else is dropped and counted. Mastodon profiles and blogs are only
  read from the lookup, never from show notes (too many `/@name` pages and sites are something
  else); Bluesky profile links count in show notes like other socials. `PROFILE_PROMPT_VERSION` 2
  redoes earlier lookups within the daily cap, people someone follows first.
- **Who is read:** people a creator someone subscribes to names (`people_profiles.followed_at`,
  set when a People build sees them, counted for 30 days), with a readable account. At most 8
  people per cron run, each at most hourly, least recently read first. Every read counts against
  its host's provider budget (`host:public.api.bsky.app`, the Mastodon instance, the blog); a busy
  host waits for the next hour.
- **What is kept:** in `person_posts`, shared, keyed by the person's profile key: platform, handle,
  post id, URL, text (at most 1,000 characters), when, and the link or article it shares
  (`{url,title,image,domain}`). Public content only, never whose People they are in. Bluesky:
  `app.bsky.feed.getAuthorFeed` with `posts_no_replies`, reposts dropped. Mastodon:
  `accounts/lookup` then `statuses` without replies or boosts, public only, HTML stripped. A post is
  kept only when it shares a link or an embed or says at least 80 characters. Blog entries are
  `writing`. Posts are kept 30 days and writing 180 days; posts of accounts the lookup no longer
  backs, and of people no longer known, go too.
- **API:** `GET /v1/people/{personId}/posts?kind=post|writing&limit=&cursor=` gives `posts`
  (newest first), `sources` (the accounts read: found by the lookup and still among the person's
  links, so an owner's removal hides one) and `unsupported` (the platforms they are on that Zine
  cannot read). The app hides the section without sources.
- **Lately:** `posted` entries are the writing, and the posts that share a link, of people you
  follow, at most one per person a day (writing first, else the newest). They show on the timeline
  and with `kind=posted`; a person's own Lately leaves them to their "In their own words" section.
  They are not Home picks.

## Not yet

Planned in [the People pipeline proposal](https://claude.ai/artifact/2fVbEBEv53jnyxbqMSAgP1):
roles per item (host, guest, mentioned) so a person page lists what they appear on and are
mentioned in. Socials for people whose sources are not yet resolved (they keep show-notes links
only). Guests who appear more than once
will count toward Network (Erik, Dec 10). People not in the library (X follows) and people from tags are not planned.
