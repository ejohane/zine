# Daily Home editions

A Home edition is the set of themed collections Home shows under Just saved. Any agent connected
to Zine's MCP server (`/mcp`, Clerk OAuth) can build and publish one for the signed-in reader at
any time. The server also builds one a day for every reader itself (below).

## How an agent builds one

1. `zine_home_candidates` reads the open saves from the last 120 days (adjustable), where each
   sits on Home, the current edition and its id. The result starts with the guidance.
2. `zine_home_edition` with `mode: "preview"` (the default) shows how Home would look and lists
   editorial warnings. Nothing is saved.
3. `zine_home_edition` with `mode: "publish"` and the `expectedEditionId` from step 1 replaces the
   edition atomically. A conflict means Home changed since step 1; read again.

The `daily_home_edition` MCP prompt carries the same guidance for clients that use prompts.

## Who decides what

The server enforces: the reader owns every id, every id is an open Home save or an item waiting
from a followed source (see [starter-edition.md](starter-edition.md)), no id repeats, at
most 12 collections of 2 to 20 ids and 120 ids in all, plain titles (90 characters, no emoji, no
em or en dashes), and the compare-and-swap on the current edition.

The server warns but does not block (preview and publish both return these): a collection Home
will not show (fewer than two open saves left after the live sections), a lead card with no
image, a full collection of one format, a collection over a quarter of the edition, two
collections with one title.

The agent decides the themes, which saves go where, their order, the titles, and whether to
publish at all.

## The guidance

The text agents receive is `DAILY_HOME_EDITION_GUIDANCE` in `src/home-guidance.ts`; change it
there. In short:

- Pool: open saves from the last 120 days, newest weighted highest. Older saves belong to "The
  ones that got away".
- Size to the library: under 8 open saves, no edition; 8 to 30, 1 to 3 collections of 4 to 8; 30
  to 150, 3 to 6 of 6 to 12; over 150, 6 to 10 of 8 to 14. Never pad.
- Themes come from the reader's own saves, need at least 4 saves, take at most about a quarter
  of the edition, and mix formats where the pool allows.
- Top four: strongest and newest first, lead with an image, nothing from Recently opened or Just
  saved. Backlog newest first. The collection with the newest saves leads; Just saved stays above.
- Day to day: keep themes that still hold under the same title, change at least half of the shown
  cards when the pool allows, retire a theme after 30 days with nothing new or fewer than 4 open
  saves, add at most 3 new themes a day, and skip publishing when nothing changed.
- Titles: plain, one line of about 5 to 12 words, no clickbait, emoji or dashes.

A reader under 8 open saves gets a starter edition instead; see
[starter-edition.md](starter-edition.md).

## The server's daily run

`src/home-daily.ts`, called from the cron (Erik, 14 Dec 2026, for the friends alpha: friends
can't be assumed to run an agent). With the app's own `ANTHROPIC_API_KEY`, Claude
(`HOME_EDITION_MODEL`, default `claude-sonnet-5-5`) gets this guidance and the reader's
candidates (with `about`) and answers with the draft as JSON. The server keeps only candidate
ids, each once, drops collections under two saves or with a title it would refuse, and
publishes with the usual compare-and-swap. Activity records the publish with source `server`.

- First edition: as soon as a reader has 8 open saves, at any hour.
- After that: once a UTC day from `HOME_DAILY_HOUR_UTC` (default 10), skipped as `unchanged`
  when nothing was saved since the current edition, rebuilt anyway after 7 days.
- At most 3 readers a cron run and `HOME_DAILY_PER_DAY` (default 40) a UTC day; a failure is
  retried up to 3 times that day.
- `HOME_DAILY_EXCLUDE` lists owners whose edition something else builds (Erik's scheduled
  agent). `HOME_DAILY_MODE=off` stops it.
- Each reader's last run is in `home_daily_runs` (migration `0043_home_daily.sql`); erased
  with the account.
