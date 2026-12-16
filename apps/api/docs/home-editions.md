# Daily Home editions

A Home edition is the set of themed collections Home shows under Just saved. Any agent connected
to Zine's MCP server (`/mcp`, Clerk OAuth) can build and publish one for the signed-in reader at
any time. The server also builds one a day for every reader itself (below).

## How an agent builds one

1. `zine_home_candidates` reads the open saves from the last 120 days (adjustable), which of
   them are fresh (saved in the last 14 days), where each sits on Home, the current edition and
   its id. The result starts with the guidance.
2. `zine_home_edition` with `mode: "preview"` (the default) shows how Home would look and lists
   editorial warnings. Nothing is saved.
3. `zine_home_edition` with `mode: "publish"` and the `expectedEditionId` from step 1 replaces the
   edition atomically. A conflict means Home changed since step 1; read again.

The `daily_home_edition` MCP prompt carries the same guidance for clients that use prompts.

## Who decides what

The server enforces: the reader owns every id, every id is an open Home save, no id repeats, at
most 12 collections of 2 to 20 ids and 120 ids in all, plain titles (90 characters, no emoji, no
em or en dashes), and the compare-and-swap on the current edition.

The server warns but does not block (preview and publish both return these): a collection Home
will not show (fewer than two open saves left after the live sections), a lead card with no
image, a full collection of one format, a collection over a quarter of the edition, two
collections with one title, and fewer than three quarters of the cards shown in collections
saved in the last 14 days.

The agent decides the themes, which saves go where, their order, the titles, and whether to
publish at all.

## The guidance

The text agents receive is `DAILY_HOME_EDITION_GUIDANCE` in `src/home-guidance.ts`; change it
there. In short:

- The last two weeks come first (Erik, 16 Dec 2026: Home should heavily favor what he took in
  recently). Saves from the last 14 days (`HOME_FRESH_DAYS` in `src/home.ts`, `fresh` in the
  candidates) decide the themes, lead every collection and make up at least three quarters of
  the shown cards while any remain. Saves from 15 to 120 days back only support a theme the
  fresh saves established. With fewer than 8 fresh saves the edition still leads with them and
  fills with the newest older ones. Older than 120 days belongs to "The ones that got away".
- Size to the library: under 8 open saves, no edition; 8 to 30, 1 to 3 collections of 4 to 8; 30
  to 150, 3 to 6 of 6 to 12; over 150, 6 to 10 of 8 to 14. Never pad.
- Themes come from the reader's own fresh saves, need at least 4 saves (3 of them fresh while
  fresh saves remain), take at most about a quarter of the edition, and mix formats where the
  pool allows.
- Top four: fresh saves first, strongest and newest leading, lead with an image, nothing from
  Recently opened or Just saved. Backlog newest first. The collections with the most fresh saves
  lead; Just saved stays above.
- Day to day: keep themes that still hold in the fresh saves under the same title, change at
  least half of the shown cards when the pool allows, retire a theme after 14 days with nothing
  new or fewer than 4 open saves, add at most 3 new themes a day, and skip publishing when
  nothing changed.

"Fresh" is measured on the save date (`savedAt`), the same date the candidates are ordered by.
A save imported from a platform carries the date it was saved there, so an old bookmark imported
today is not fresh.

- Titles: plain, one line of about 5 to 12 words, no clickbait, emoji or dashes.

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
