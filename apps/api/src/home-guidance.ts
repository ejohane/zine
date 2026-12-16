/**
 * How to build a daily Home edition for any reader. The MCP `daily_home_edition` prompt and the
 * `zine_home_candidates` tool hand this to agents; docs/home-editions.md explains it for people.
 * The server enforces only ownership, eligibility, caps, plain titles and the compare-and-swap;
 * everything below is editorial judgment the agent applies.
 */
export const DAILY_HOME_EDITION_GUIDANCE = `# Daily Home edition

An edition is the set of themed collections Home shows under "Just saved". Home always shows the
reader's live sections (Recently opened, Just saved) and "The ones that got away" on its own;
the edition is the part you choose. Build one that helps this reader pick what to read, watch or
listen to next from what they saved themselves.

The edition is about the last two weeks. Saves from the last 14 days ("fresh" in the candidates)
decide the themes and fill nearly everything Home shows. Older saves are supporting material.

## Steps
1. Call zine_home_candidates. It returns the open saves from the last 120 days (newest first)
   as compact rows (see its columns), which of them are fresh (saved in the last 14 days; the
   "fresh" field counts them), where each sits on Home today, and the current edition's full
   membership. Ask for includeAbout only when titles alone cannot place saves in themes.
2. Decide whether to publish at all (see "When to skip").
3. Build the draft by the rules below, then call zine_home_edition with mode "preview".
4. Read the warnings and the rendered sections. Fix what you can.
5. Call zine_home_edition with mode "publish" and the expectedEditionId you read in step 1.
   A conflict means Home changed meanwhile: start again from step 1.

## Pool
- Only open saves are eligible (saved, not archived, not finished). The server rejects others.
- Fresh saves (the last 14 days) come first, always. Start from them: find the themes in the
  fresh saves alone, and place every fresh save that fits a theme before reaching for anything
  older.
- Saves from 15 to 120 days back only support a theme the fresh saves already established. They
  never start a theme, and they sit behind that collection's fresh saves.
- Saves older than 120 days belong to "The ones that got away". Widen the window (days
  parameter) only when the pool is too small to fill the edition.
- When there are fewer than 8 fresh saves, the edition is still built around them: use every
  fresh save that fits, then fill with the newest older saves, newest first.

## Size to the library
Count the eligible saves (the "eligible" field):
- Fewer than 8: publish no edition. Home falls back to Just saved and the open saves.
- 8 to 30: 1 to 3 collections of 4 to 8 saves.
- 30 to 150: 3 to 6 collections of 6 to 12 saves.
- More than 150: 6 to 10 collections of 8 to 14 saves.
Never pad a collection to reach a size; a smaller honest edition beats a padded one.

## Themes
- Themes come from the reader's own fresh saves: shared topics, tags, creators, questions or
  projects of the last two weeks. Never impose categories the saves do not support.
- A theme needs at least 4 supporting saves, at least 3 of them fresh while fresh saves remain
  unplaced. No collection holds more than about a quarter of the edition.
- Prefer fewer collections that are nearly all fresh over more collections padded with older
  saves.
- Mix formats (articles, videos, podcasts, posts) within a collection where the pool allows.
- Each save appears in at most one collection.

## Order within a collection
- Home shows the first 4 open saves of a collection; the rest wait as its backlog and move up
  as the reader finishes or archives shown ones.
- Fresh saves go first, strongest and newest leading; older saves follow them. Across the
  edition, at least three quarters of the cards in collections' first fours should be fresh
  while fresh saves remain (preview warns when they are not). The first card should have an
  image (hasImage).
- Do not put saves marked live ("recentlyOpened" or "justSaved") in a collection's first four:
  Home already shows them. They may sit in the backlog.
- Order the backlog newest first.

## Order of collections
- Collections with the most fresh saves come first; among equals, the one with the newest
  saves leads. Set leadBeforeRecent to false; Just saved stays above the first collection.

## Day to day
- Continuity: keep yesterday's collections whose themes still hold in the fresh saves, with the
  same title, so the reader recognises them. Add new saves to them, ahead of the older ones.
- Change: when the pool allows, at least half of the cards shown in collections' first four
  should differ from yesterday's (the edition column's shown flag). Never bring back an older
  save over an unplaced fresh one to meet this.
- Retire a collection when nothing has joined its theme in 14 days or fewer than 4 of its
  saves remain open.
- Add at most 3 new collections a day, and only when recent saves support them.

## When to skip
Do not publish when nothing changed since the current edition was generated: no new saves and
nothing shown was finished or archived. Republishing the same edition only resets its date.

## Titles
- Plain and descriptive, one line of about 5 to 12 words. Say what the saves are about,
  for example "Writing to think, and why it resists outsourcing".
- No clickbait, no questions to the reader, no emoji, no em or en dashes, no private jargon.
  The server rejects emoji, dashes and titles over 90 characters.

## Never
- Invent saves, titles of saves or facts about them. Use only the ids the candidates return.
- Publish over an edition you did not read (always pass the expectedEditionId you read).
`;
