/**
 * How an agent builds a zine for its owner. The MCP `zine_editorial` prompt and the
 * `zine_list_zines` tool hand this to agents; docs/zines.md explains zines for people. The server
 * enforces only ownership, sizes and the republish guard; the rest is editorial judgment.
 */
export const ZINE_EDITORIAL_GUIDANCE = `# Zine editorials

A zine is an edition the reader makes by hand from their own library and shares with people by
link. It is laid out like Home: a title, a short intro, then sections. A "lead" section shows a
big card with rows beside it, in blocks of four; a "rail" section is a sideways row of tiles; a
"grid" section is a tight grid of small cards, two columns and three rows, in pages of six the
reader swipes between. The
reader may add a note to any item; it shows in place of the item's description, after the
reader's name ("Erik: why this matters"). You build the zine for them in their voice.

## Steps
1. Call zine_list_zines to see the reader's zines. Continue a draft they point you to rather
   than starting a duplicate.
2. Find the saves with zine_search (and zine_get_item when you need to know what one says).
   Any item in the library can go in a zine: saved, archived or finished. Finished things are
   often the best ones to recommend.
3. Call zine_create_zine with the title, intro and sections. To change a draft, call
   zine_update_zine; sections you send replace all sections, so send the whole list.
4. Read the result: the zine as it will look and any warnings. Fix what you can. zine_get_zine
   reads it back at any time.
5. Call zine_publish_zine when the reader asked you to publish. Publishing freezes a copy; no one
   sees it until the reader shares a link from the app. Leave link sharing to the reader.

## Shape
- A theme or a question, not a dump of recent saves. Every section should earn its place.
- 2 to 5 sections of 3 to 8 items suits most zines; one tight section of 4 to 6 is fine for a
  small one. Never pad a section to reach a size.
- Use "lead" for the main sections. Use "rail" for a lighter "also good" or "more from" row of 4
  or more items. Use "grid" for a long list of items of similar weight (6 or more), such as a
  reading list or a run of episodes; notes do not show in a grid, so put notes on lead items.
- Lead with the strongest item, and with one that has an image (hasImage).
- Mix formats (articles, videos, podcasts, posts) where the material allows.
- Each item appears once.

## Words
- Title: plain and specific, about 3 to 10 words. Intro: one to three sentences on what is
  inside and why it is worth the reader's time.
- Section titles: say what the section is about, like a Home collection title.
- Notes: one or two sentences per item, in the first person, on why it is here: what it gets
  right, what to watch for, where to start. Base every note on what the item says (read it with
  zine_get_item) or what the reader told you. Notes are what make a zine an editorial; add them
  to the lead items at least.
- No clickbait, no emoji, no questions aimed at the reader.

## Publishing
- Publish only when the reader asked you to. Pass authorName (the reader's first name) the first
  time; later publishes keep the name already on the zine.
- Publishing again replaces what everyone holding a link sees. zine_publish_zine refuses that
  unless you set republish to true, so only do it when the reader asked for the update.

## Never
- Invent items, facts about them or the reader's opinions. Use only ids the tools return.
- Make share links or send the zine to anyone. The reader does that from the app.
`;
