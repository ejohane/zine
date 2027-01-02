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

`GET /v1/people/lately/picks` (made for Home, which stopped showing it on 27 Dec 2026 because it
repeated the saves around it) gives at most three from the last week, one per person: guest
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
platform, URL, role, and for a publication up to 3 titles, so an author is searched for by what they
wrote).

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
- **Looking again adds, never takes away:** lookups do not find the same profiles every time, so
  what an earlier one confirmed stays until a later one confirms another on that platform, or
  another photo (`keepFinds`). A wrong one is removed by the owner ("not them", unlink).
- **Photo:** the same lookup asks for one clear photo of the person (a portrait or their avatar)
  and the page that shows it. It is kept only when that page came back from the lookup, the image
  is https on that page's own site or a known avatar host (Wikimedia, X, YouTube, Substack,
  LinkedIn, Spotify, Gravatar, GitHub), and it loads as an image within the proxy's limits. People
  serves it through `GET /v1/img/people/{key}` (public like the item image route; it fetches only
  the stored photo). A host's photo replaces show artwork; a person's own channel picture is kept,
  with the photo filling in when there is none.
- **When and how much:** at the end of each cron run, up to 6 lookups (3 at a time), never-looked-up
  first (newest seen first), then any looked up more than 90 days ago. At most
  `PEOPLE_LOOKUPS_PER_DAY` (200 in production, set in `wrangler.jsonc`; 60 when unset) start in
  any 24 hours, across everyone. A search costs
  $0.01; a lookup is roughly 5 to 12 cents with tokens. A failure is retried on later runs, then
  weekly after 3 in a row. People no library has shown for 180 days are deleted.

## Pictures

A person's picture is, in order: their **X avatar**, when they have an X link (one the owner added
first, else one whose handle matches their name, else one the web lookup found for them, else the
first found in show notes or the account itself); then their own channel or account picture; then the photo the web lookup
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
- **Several authors** (`src/authors.ts`, Erik, 24 Dec 2026): a creator line that names several
  people ("Bradley Hope, Tom Wright", "Ben Gilbert and David Rosenthal") is each of them, a part
  `h:<name>` of their own, so each joins what they make elsewhere and gets the same photo and
  socials lookup as anyone a source names (`withJointAuthors`). It holds for books, articles,
  feeds and shows, resolved or not; only a resolver answer of `company` overrules it. The line
  itself stays the item's `creator`, which lists and filters group by; items also carry `authors`
  when there are two or more (at most 6). A line is taken apart only when every part reads as a
  full name, so "Simon & Schuster" and "Smith, John" stay whole. X accounts are never taken
  apart. A person entity that names several people is given as one each. Pages (JSON-LD, repeated
  author tags, `citation_author`) and feeds keep every author they state, not just the first.
- A web page that states no author takes one from its site's name when that is a possessive full
  name ("Boris Cherny's Blog", `blogOwner` in `providers/web.ts`), and a page's `twitter:creator` or
  `twitter:site` account joins its links when the handle matches its creator's name.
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
- The result is cached per owner in `people_builds`, out of date when the library changes (item
  count, latest update, active subscriptions) or any source or person is newly looked up. An out of
  date build is still shown at once and the new one is made after the response, for the next look.
  Zine waits for the new one only when there is no build yet, the number of follows changed, or the
  request names a creator or person the old build does not have. The owner's edits are applied on
  top of any build, so they always show at once.
- Every cron run (5 minutes) makes People again for accounts that have opened it and whose library
  changed since (`refreshPeople`, at most 5 accounts a run), so the next look is usually current.
  Lookups are shared by everyone and arrive most runs, so on their own they make an account's People
  again at most hourly; opening People still picks them up right after.
- The finished list (the build with the owner's edits applied) is kept in `people_lists`, keyed by
  the build, the edits and the release, so a request reads it instead of working it out.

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

## Under the title

Who a written save is shown as being by (Erik, 26 Dec 2026): the person and their People picture on
their own site, the site and its icon when they wrote it for someone else's. `src/byline.ts`
decides, for articles and newsletters only. `src/bylines.ts` puts it on items and Home cards as
`content.byline`: `{kind: 'person'|'site', name, imageUrl, personId}`, missing when the item's own
creator line stands. It comes with the item, not from a request of its own, so the line under the
title does not change after a page opens.

- **Their own site** when the host is their blog link or Bluesky domain, their name, surname,
  initial and surname, or social handle is a word of the address, or the site is named after them.
- **Otherwise the site**, by the name stored as the item's `source`, else its JSON-LD publisher, else
  its host. The rule errs this way: a personal blog nothing ties to its author shows as its site.
- **None** when nobody is known behind the creator line, the line already is a publication
  ("Stratechery by Ben Thompson"), several authors write on one of theirs, or the page is on a
  shared host (Substack, Medium) with no name of its own.
- A page that names nobody is by the one person whose blog link or full name matches its address.

It goes by the people People last worked out (`people_lists`) and never works them out itself, so an
account that has not opened People has none. What an old save's page says of its site is read from
storage once and kept in `item_sites`; a list reads at most 20 such pages per response. MCP and
exports get items without bylines.

The reader's line keeps the writer's name even on someone else's site, so its picture is the
writer's (Erik, 30 Dec 2026): `GET /v1/items/{itemId}/reader` returns `creatorImageUrl`, their People
picture but never the icon of the site they wrote for (`authorPictureOf`). A publication's line has
the publication's picture; several authors have none. Where the page names nobody, the reader names
the person whose own site it is, as the byline does (`readerAuthor`).

The item's `creator` is unchanged: lists, filters and "More from" still go by it.

## Follow a person

Following a person, not their shows (Erik, 20 Dec 2026), finds their guest spots and talks on any
show and shows them on the person's page and in Lately. It does not bring anything into the Inbox
(Erik, 20 Dec 2026: "I don't like how content is getting pulled in to my inbox ... I don't want
that"). `src/people-follow.ts` (follows, check, take-back) and `src/people-appearances.ts` (the
finder), migration `0048`.

- **Follows** (`person_follows`, private): `PUT /v1/people/{personId}/follow` with an optional
  `{options}` (`guests`, `talks`, `writing`, `clips`, `push`; defaults on, on, on, off, on) follows
  them or changes what it brings; `DELETE` stops it (what arrived stays). A follow is kept by the
  person's full name as People joins names (`joinKey`), with the names they were joined from, their
  handles and their own shows, so a rename or merge keeps it. Only someone with a full name can be
  followed. Person summaries carry `followedEverywhere`; a person's page also `followOptions`.
  Follows are in the owner export (`personFollows`) and erased with the account.
- **The finder** (shared, public metadata only, never who follows whom): every cron run searches up
  to 6 followed names not searched in the last day (deduplicated across everyone; names longest
  without a YouTube search first) in the iTunes Search API (`entity=podcastEpisode`, free), Podcast
  Index `search/byperson` when the `PODCAST_INDEX_KEY` and `PODCAST_INDEX_SECRET` Worker secrets
  exist, and YouTube `search.list` (newest first, since the last search or 14 days) with the app's
  own key, then one `videos.list` for lengths. YouTube allows a project 10,000 quota units a day and
  a search costs 100, so at most 90 searches start in a UTC day across everyone
  (`person_finder_days`); the rest wait for the next day. A result is a candidate in
  `person_appearances` only when it was published in the last 15 days and its title names the
  person by full name (or a name they were joined from) as whole words; on their own show or channel
  it is theirs, left to the subscription. Titles with talk, keynote, lecture or conference are
  `talk`, the rest `guest`. Appearances are forgotten after 60 days or once nobody follows the name.
  `GET /v1/ops/people-finder` reports counts only, with how many Claude called each verdict.
- **Stricter candidates** (Erik, 20 Dec 2026: following MrBeast brought fan and content-farm videos
  about him, such as "MrBeast Success Story 🔥 From Zero Views to a Global Empire" from FactsHub777).
  A candidate has to be at least 15 minutes long: a YouTube video 3 minutes when someone following
  the name wants clips (its length always comes from `videos.list`), a podcast episode only when its
  length is known. A YouTube video's channel has to be one Zine already knows (a show or creator in
  `people_sources`, one in the public pool, or a channel some account subscribes to) or have at
  least 100k subscribers: `channels.list` with `part=statistics` (1 quota unit per 50 channels, on
  the app's key, in the same shared-budget call as the search), kept a week in the shared
  `person_finder_channels` (migration `0052`). Candidates also keep the description (600
  characters) and the channel id.
- **The check:** each cron run, after the finder, Claude (`ANTHROPIC_API_KEY`, `PEOPLE_MODEL` or
  `claude-sonnet-5-5`, effort low, structured output, one retry) checks up to 40 candidates of names
  someone still follows, once per (name, content), up to 8 per call per name. It is told the
  person's name, the aliases on their follows and their own shows, and for each candidate the
  title, channel or show, source, length and description, and says whether they take part (a
  guest, interview, talk, panel, or their own appearance: `appearance`), it is about them
  (commentary, a biography, a reaction, news, a compilation, clips reuploaded by others: `about`),
  or neither (`other`), with a reason (`verdict`, `verdict_reason`). A check that fails three
  times leaves the candidate unchecked. Only `appearance` reaches an Inbox or Lately. Without the
  key nothing is checked: nothing new from YouTube is delivered (podcast episodes that pass the
  rules still are), and the waiting YouTube candidates are logged
  (`person_appearance_check_unavailable`). A podcast episode delivered then and later found not to
  be them is taken back as below.
- **Clean-up of what came before the check** (once, `service_state`
  `person_appearances_recheck_v1`): appearances delivered to anyone and never checked go through
  the candidate rules again (the channel rule when YouTube can be asked, the channel id from
  `videos.list` when not stored) and then Claude, within the same 40 a run. Those that fail are
  marked `about`, so they never come back, and taken back from each owner who got them through
  route `person`, but only while the item still waits in the Inbox (`received`), was never opened
  (`item_opens`) or played (`progress`), and no other route (a subscription, a hand save) brought it
  too: it is dismissed as an automatic decision, in one generation-fenced item write that checks
  all of that again. Saved, opened and dismissed items are left as the owner left them. Once none
  are left the step is marked `done`.
- **Where it came from:** the Inbox item's `reason` also says `foundVia` (`youtube`, `itunes`,
  `podcastindex` or `pool`) and `show` (the channel or show), when known; the app shows "Found on
  YouTube · <channel>" under "Because you follow <name>".
- **Not an appearance:** `POST /v1/people/appearances/not-them` with `{itemId}` (your own item)
  records it for you (`person_appearance_rejections`, owner-scoped, erased with the account; that
  content never arrives from a follow again), dismisses the item if it waits in the Inbox, and when
  a follow brought it, that follow brings nothing more from its channel or show (`blockedShows` in
  the follow's options, kept across option changes, at most 100). Returns
  `{itemId, dismissed, blockedShow}`. In the app: a context-menu action on the Inbox row.
- **Not into the Inbox:** the cron no longer runs the intake (`deliverFollows`, kept for tests and
  a possible opt-in later), so nothing new arrives with route `person` and no push is sent. Each
  run, `withdrawFollowDeliveries` takes back, 200 at a time, every item a follow already brought
  that still waits untouched in an Inbox (same conditions as the clean-up above: `received`, never
  opened or played, no other route), dismissing it as an automatic decision. Opened or saved items
  stay. (When the intake ran it took up to 40 appearances a run into Inboxes with
  `reason: {kind: "person", personName, foundVia?, show?}`, once per owner via
  `person_follow_seen`.)
- **Lately** adds the appearances found for the people you follow (yours only), marked
  `found: true` when no public show brought them in.
- **Not yet:** their own writing (`writing`) is stored as an option but nothing brings it yet.

## Making the rounds

`src/people-rounds.ts` (migration `0049`, Erik, 20 Dec 2026): when someone turns up as a guest on
three or more shows within ten days, Lately shows one card for them instead of a row per show:
why they are touring, the two most different conversations with a line each on what sets them
apart, and the rest folded with the stories they repeat.

- **Detection** (`roundsBursts`, pure) reads Lately's own guest spots (`appeared`, after clips
  fold into their episode), so whatever reaches Lately counts: your items, the public pool and
  appearances of people you follow. Shows are told apart by normalised name. Each person's busiest
  ten-day window (most shows, then the latest) is a burst when it holds 3 or more shows and ends
  in Lately's two weeks. Only for people you follow or who may have a Home pick (`homeWorthy`).
- **Explanation:** one Claude call per burst (`claude-sonnet-5-5`, `PEOPLE_MODEL` overrides;
  effort low; structured output; server-side fallback), given the person's name and each
  episode's title, show, length, date and source description (at most 8 episodes; only a provider
  description the public pool may read: recorded for no account, or for an account whose public
  subscription brought the episode in). For an episode in your own library it reads your copy's description and up to 3,000 characters of your
  transcript (their own lines when it names speakers). It returns `reason` (a short phrase such as
  "around his new book", or none), exactly two `picks` with a `why` line each, and `sameGround`
  (what the rest repeat). Picks must be two different episodes it was given; anything else is
  dropped and the fallback shows.
- **Fallback** (no `ANTHROPIC_API_KEY`, a failure, or not worked out yet): the longest episode and
  the longest on a show you follow (else the newest other one), with no text.
- **Kept** in `people_rounds` by prompt version, person (normalised name) and burst signature (its
  sorted content ids). The row is shared (`owner_id` NULL) only when every episode is in the
  shared public pool, none is in your library and so only public source metadata was read;
  otherwise it is yours, lists the items it read (`item_ids`), goes when any of them is deleted and
  is erased with the account. Worked out in the background, two per request, claimed first so
  overlapping requests ask once; a failure is retried a day later. Rows are forgotten after 30
  days. A new burst signature (another show joins) is explained again.
- **API:** `GET /v1/people/lately` gains `rounds` on its first page: `personId`, `name`,
  `imageUrl`, `showCount`, `days` (calendar days, first to last), `reason`, `picks` (Lately
  entries with `why`), `rest` (Lately entries) and `sameGround`, newest burst first. `rounds=1`
  (sent by clients that show the card) leaves those guest spots out of `entries`; `kind=rounds`
  gives only `rounds`. `rounds` is empty for `kind=made` and `kind=mentioned`, and with `person`
  holds only theirs. In `GET /v1/people/lately/picks`, someone on the rounds has at most one pick,
  their burst's first pick, with `rounds: {showCount}` (otherwise `rounds` is null).
- **iOS:** `NextPeopleRounds.swift` draws the card at the top of Lately (and the Rounds chip);
  rows open like Lately rows.

## Who they talk to

A person page shows who they keep having conversations with, the hosts who keep having them on,
and people to follow explained through people you already follow (Erik, 20 Dec 2026).
`src/people-edges.ts`:

- **Edges:** a title that names a guest by full name on a show whose hosts are resolved (`hosted`,
  guest → host, one per episode); the hosts a resolved show names together (`cohost`); two or more
  full names in one title (`together`). Summaries and their people never count (too noisy), nor
  do bare first names. A video under 20 minutes is a clip and adds nothing: the full episode does.
- **Shared, public only:** `people_edges` (migration `0050`) holds one row per conversation
  (two person keys as `joinKey` makes them, kind, show, the public item's content id or
  `src:<source key>`, when), from the Lately public pool and resolved `people_sources` only, so
  never whose library anything came from. Names are found against every resolved host. Kept
  indefinitely. The cron records the pool and newly resolved shows at most hourly, and backfills
  older public items two weeks per run (the pool's own rules, `buildPublicPool` with a window)
  until none are left (`service_state` `people_edges_backfill`). Since a guest spot only makes an
  edge once its show's hosts are resolved, the finished history is read again from the top when
  sources were resolved after the last pass began, one pass at a time and at most daily
  (`people_edges_backfill_pass`). Appearances other features add to the pool come in the same way.
- **Your view:** on top, edges from your own newest 400 saves and Inbox items, the current public
  pool matched against the names in your People, and your shows' co-hosts, worked out per request
  and never stored. A conversation counts once however it was seen; a co-host counts as three.
- **Following** here means following one of their sources or following the person everywhere
  (`person_follows`). People are known by every name their parts were written with, so a rename or
  merge keeps their history; hiding someone hides every name they go by (a channel's real owner
  too).
- **Suggestions:** people you don't follow with conversations with two or more people you do,
  heaviest first, only with a real picture (their People picture, or the web lookup's photo).
  The reason is put together from the edges: "On 3 shows with Andrej Karpathy and Dwarkesh Patel,
  both of whom you follow", "Hosted Andrej Karpathy twice on No Priors". People you hid never show.
- **API:** `GET /v1/people/{personId}/connections` gives `conversations`, `people` (top 7:
  `personId` when they are in your People, `name`, `imageUrl`, `count`, `kinds`, `shows`,
  `following`, `since`), `hosts` (who had them on most) and `suggestions` (among their
  connections: `personId`, `name`, `imageUrl`, `reason`, `ties`). `GET /v1/people/suggestions`
  gives the top 10 across everyone you follow, for the People tab's "Through people you follow".
- **Limits:** a guest who hosts nothing anywhere is only found in your own items, the last two
  weeks of the pool, or beside people the shared edges already know. Nothing is stored per owner,
  so there is nothing to export or erase.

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
  set when a People build sees them, counted for 30 days), and people someone follows everywhere
  (`person_follows`, by its `joinKey`), with a readable account. At most 8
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
  follow (their sources or them everywhere), at most one per person a day (writing first, else the newest). They show on the timeline
  and with `kind=posted`; a person's own Lately leaves them to their "In their own words" section.
  They are not Home picks.

## Not yet

Planned in [the People pipeline proposal](https://claude.ai/artifact/2fVbEBEv53jnyxbqMSAgP1):
roles per item (host, guest, mentioned) so a person page lists what they appear on and are
mentioned in. Socials for people whose sources are not yet resolved (they keep show-notes links
only). Guests who appear more than once
will count toward Network (Erik, Dec 10). People not in the library (X follows) and people from tags are not planned.
