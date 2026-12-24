# Following sources

Friends alpha, stage 2 (Dec 2026). A reader brings what they already follow in one go, and every
new episode, video or post from it arrives in Inbox. Code: `src/follow.ts`.

## Routes

- `POST /v1/sources/follow {urls}` follows up to 150 addresses (a YouTube channel, a podcast
  feed or Apple/Overcast page, a Substack, a blog). Each is resolved like `POST /v1/sources/resolve`,
  given its feed route and subscribed with the same writes as `POST /v1/subscriptions`. Answers
  `{followed, already, failed, results[]}`; one address failing never fails the rest. Runs six at
  a time.
- `POST /v1/sources/opml {opml}` reads every `outline xmlUrl` (http or https, entities decoded,
  duplicates dropped) and follows them as above, 150 at a time from `offset` (default 0). Adds
  `total` (feeds in the file), `offset` and `next`: the offset of the next batch, or null when
  this one reached the end, so the app sends the same file again until `next` is null. Overcast:
  Settings, Export OPML. Castro: Settings, User Data, Export Subscriptions. NetNewsWire: Settings,
  Export Subscriptions. 422 `no_feeds` when the file has none.
- `GET /v1/youtube/subscriptions` lists the channels the reader subscribes to on YouTube
  (`subscriptions.list mine=true`, up to 500), each with `following` when Zine already follows it.
  Uses the reader's Google connection (the one YouTube imports use); the app connects it first.
- `GET /v1/following` lists active subscriptions with their source's name, address, platform,
  last success or error, how many arrivals still wait in Inbox, and `podcast` (something that
  arrived from it was an audio episode; tells a podcast feed from a blog, both platform `rss`). The app's "Your sources";
  unfollowing is `DELETE /v1/subscriptions/{id}`.
- `GET /v1/following/site?url=` answers `{subscription}`: the active subscription that brings what a
  post or site address belongs to, or null. The article page's More menu shows Follow or Following
  from it.
- Following is one subscription per route. `POST /v1/subscriptions` on a route already followed
  returns the one there is; `DELETE` ends every active one on the same route.
- A creator counts as followed (`subscription` in `GET /v1/creators`) when a follow delivered one
  of their items or when a followed source's address is theirs (`followsOf`). The address matters:
  randsinrepose.com's feed credits posts to "rands" while its pages say "Rands in Repose", so by
  deliveries alone that page said "Not following" however often it was followed (Erik, 24 Dec 2026). New arrivals
  signed with a login that is a word of the feed's title now take the title as creator
  (`namedCreators` in `src/providers/feed.ts`), so they sit on the site's page.
- `POST /v1/zine-links/{code}/follow`: see [zines.md](zines.md).

## Overcast episodes

`https://overcast.fm/+{id}` links (the Overcast share sheet) are their own identity
(`overcast:episode:{id}`, platform `overcast`, a podcast episode), so a save from Overcast keeps
its link instead of failing to resolve.

## Castro episodes

`https://castro.fm/episode/{id}` links (Castro's share sheet) are `castro:episode:{id}`, platform
`castro`, a podcast episode. Castro's page says `og:type website` and titles itself
"Show: Episode (46m)", so the web extractor reads its own markup first (`castroEpisode` in
`src/providers/web.ts`): the episode title, the show as creator, the date and the length.
Castro exports subscriptions as OPML (Settings, User Data, Export Subscriptions), which
`POST /v1/sources/opml` reads like Overcast's.

## Not yet

- Reddit and Instagram saves: the share extension saves the link; previews depend on what those
  sites return to the Worker and have not been checked against production.
- Following a Reddit community or an Instagram account.
