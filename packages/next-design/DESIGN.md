# Zine Next design language ("Ember")

A fresh visual language for Zine Next across web, iOS and AI chat. It was chosen through seven
rounds of mockups in November 2026 and deliberately does not inherit from the legacy Zine palette,
`NextTheme`, or the `apps/next-web` Home redesign. Nothing consumes these tokens yet.

Mockup canvas (private to Erik): <https://claude.ai/artifact/PXyjQy6YbHiQ4vWRhafSib>. The
"Round 7" row is the reference: foundations, Home, Reader, Library, chat and desktop web.

## Principles

- **Day and night are one system.** Every color role has both values. Day is the base.
- **Flat.** No shadows or elevation. Structure comes from 1px rules and space, not cards.
- **Black, white and one orange.** Neutrals carry no hue. Orange marks the primary action
  (Save), progress, and the "Continue" label. Artwork supplies all other color.
- **Pills for controls, modest corners for content.** Buttons, filters and the nav bar are fully
  rounded. Artwork uses 10 to 14px corners. Content is not boxed.
- **Heavy, tight titles.** Inter 700 with negative tracking for titles; 500 for text.
  No thin weights and no serif. (Space Grotesk was used through Round 19 of the mockups and
  then replaced.)

## Tokens

`tokens.json` is the single source of truth. `bun run generate` writes:

- `generated/tokens.css`: CSS custom properties (`--zn-*`) using `light-dark()`; set
  `data-theme="light"` or `"dark"` on `:root` to force a mode.
- `generated/ZineNextTokens.swift`: adaptive SwiftUI colors and type, radius, size and space
  constants. The same file is also written to `apps/ios/ZineNative/Core/ZineNextTokens.swift`,
  where the native app compiles it (first built 2 Dec 2026, for the native Home on `/v1`).

`bun test` fails if the generated files are stale or a text/background pair drops below 4.5:1.

Day mode has two oranges on purpose: `accent` (`#FF6A1F`) for fills, and the darker `accentText`
(`#C8440A`) for small orange text, because the bright orange is too pale for text on a light
background. Night uses the bright orange for both.

## Item cards

An item card shows one saved thing. Cards are what agents compose replies from, so they matter
more than app chrome. Rounds 19 to 29 of the canvas settled the rules below against real data: the
sample saves in `apps/next-web/src/data/DevSamples.json` and six posts from Erik's feed.

They are built as React components in `packages/next-ui` (`ItemCard`). Run `bun run gallery` there
to see every card rendered from the sample saves.

### Rules for every card

- **Fixed outer sizes, whatever the content**, so cards line up in rows, lists and grids:

  | Size    | Width x height         | Use                                     |
  | ------- | ---------------------- | --------------------------------------- |
  | Large   | 392 x 368              | The lead of a reply                     |
  | Compact | 392 x 84               | Lists                                   |
  | Tile    | 188 x 258              | Pairs, rails and grids                  |
  | Tall    | 392 x 752 or 188 x 532 | Two cards high, for bento-style layouts |

- **One order on every card:** picture (when there is one), title, creator, content, footer.
- **The inside adapts to the content type**, so types are recognisable without a label.
- **Pictures are never cropped in a way that cuts their content.**
- **No rules or boxes** around cards; space separates them. The one exception is a quoted post.
- **No format pill, no overlays on pictures, no open button.** The whole card is the link.
- **Creator line:** small avatar and name, directly under the title. Posts add the handle.
- **Title and content share the space.** The title takes the lines it needs, up to a limit; the
  content gets only the whole lines that are left, and is hidden when none are. Tiles are the
  exception (4 Dec 2026, after the iOS rail tiles): each part keeps fixed room, filled or not
  (a title of up to three lines, the creator, one line of description, the footer), so tiles
  side by side have their text in the same places and nothing is cut off. The parts take 252
  of the tile's 258; the rest sits above the footer. Post tiles keep their own layout in the
  same outer size.
- **Footer pinned to the bottom:** length and when it was saved on the left
  ("13 min · Saved 2d ago"), one three-dots action button on the right.

### By type

| Type    | Picture                                                            | Content                                |
| ------- | ------------------------------------------------------------------ | -------------------------------------- |
| Video   | 16:9 frame on top; on the left in Compact                          | Description, muted                     |
| Podcast | The whole square cover, centred on a blurred copy of itself        | Description, muted                     |
| Article | On top, where a video frame sits; a square on the right in Compact | Description, muted                     |
| Post    | None of its own; media is part of the content                      | The post's own words, at full strength |

- **Article with no picture:** Large and Tall cards become all text, with a larger headline and
  the article's own text filling the card. A Tile keeps its picture area (the source's initial on
  a tinted panel) so tiles still line up. This placeholder is provisional.
- **Compact pictures:** things you play (video, podcast) keep the picture on the left; things you
  read (article, post) keep it on the right.
- **Compact footer (27 Nov 2026):** the footer runs across the whole card, under the picture, so
  the three dots are always at the right edge. The card keeps its 84 height, so the picture is as
  tall as the text above the footer (58) rather than the whole card.
- **Posts:** a post with no title starts with its creator line. Wide media goes under the words;
  tall media goes beside them at Large size and sits whole on a tinted panel elsewhere. A quoted
  post sits in a tinted panel, and shows its own picture only on the Tall card. A link gets a
  tinted bar with its domain. Posts under 90 characters with no media are set larger. Compact
  rows name what is attached in the footer ("Quoting @handle", the link's domain).
- **Tall** is the best size for posts with media or a quote, and for articles in a bento.

### Decisions made by Claude on Erik's behalf (25 Nov 2026)

Erik asked for the open choices to be closed. These are reversible:

- Podcasts use all four sizes in the shared layout, not an always-square card. The square idea
  conflicted with showing a creator line in a tile.
- Compact articles show their picture on the right when they have one.
- Posts keep fixed heights like every other type; rich posts should be given the Tall size.
- Both Tall widths stay.
- Videos moved to title-then-creator to match the other types, which changed the card locked in
  Round 23.

### Cards an agent composes (designed in Round 30, not built)

These wrap item cards and size to their content:

- **Answer with sources:** a "From your library" label, the answer with numbered references,
  then the sources as numbered Compact cards.
- **Highlight:** the passage on a highlight tint, then the item it came from as a Compact card.
- **Collection:** name, a one-line description, a strip of four pictures (the last a "+N"), and a
  footer with counts by type and total length.
- **Confirmation:** an orange tick, what happened ("Saved to Zine"), an Undo button, and the item
  as a Compact card.

Reply patterns explored in Round 14 (one large then a compact list; a pair of tiles then a list;
a rail of tiles; a wide grid) are examples, not a spec. How an agent chooses sizes is undecided.

## Bento layout and Home (25 Nov 2026)

Built in `packages/next-ui` (`Bento`, `packBento`). It was the Home of `apps/next-web` until the
Spotlight Home below replaced it on 27 Nov 2026. It was fed by the
real `/v1/home`; the earlier Home (serif plates, phone edition) is removed. Erik asked for the
screen and left the decisions to Claude; none of the rules below have been reviewed yet.

- **Bands, not a free grid.** A section is a stack of bands. Each band is a full rectangle of one
  height: a row (368, one large card), a double (532, two tiles) or a tower (752, one tall card).
  So a section has no holes; only leftovers that cannot fill a band sit in a short last row.
- **Eight column fillings.** Row: one large, or four compact. Double: four tiles, two narrow tall
  cards, or one narrow tall card beside two tiles. Tower: one tall, two large, or one large over
  four compact.
- **Which band comes next.** Items keep the API's order. Each band is the best-scoring one the rest
  can still follow evenly: bigger cards score higher, a section opens with a big card, mixed
  fillings beat uniform ones, and repeating a filling or the previous band's height costs points.
- **Tall cards are for reading.** Only articles and posts with at least 240 characters of text go
  tall. A tall article shows its own text even when it has a picture.
- **Widths.** One wide column under 560, two under 848, three above; the bento stops at 1208. Cards
  keep their heights and stretch or shrink in width (about 270 to 415; designed at 392). A single
  column stops at 400. A card wider than 392 keeps the designed picture height.
- **In progress.** A started item replaces its length with what is left ("8 min left"), bold in the
  accent text colour, at the start of the footer. Nothing is drawn on the picture. Without a known
  length it says "In progress".
- **Sections.** The sections `/v1/home` composed, in its order, each under a title in the title
  size, 48 apart, 16 between cards. Loaded saves that Home did not use follow as "More from your
  library". Until Home has loaded, the library stands in as "Jump back in" and "Just saved".
- **Opening things (superseded 29 Nov 2026 by the bookmark page below).** A card opens the original in a new tab, as designed. The three dots open the
  item inside the app, where notes, progress and archiving live.
- **The rest of the app.** The app keeps its navigation, filters, sheets and other feeds, but its
  colour and font variables now point at the Zine Next tokens (`apps/next-web/src/bento-home.css`),
  so everything shares the palette and Inter. Those screens have not been redesigned.

Known gaps: `/v1/home` has no picture sizes (post pictures are measured after loading), no quoted
post or link fields, and at most 700 characters of text, so tall cards can end with empty space.
Home has only been seen with made-up data in a local browser, not with a real account.

## Spotlight Home (27 Nov 2026)

Erik found the bento Home too busy once it was live and chose this from a second round of
options (kept in `apps/next-web/design-lab`), after an Apple Health screenshot as inspiration:
much empty space, one big thing, a short list beside it. It replaces the bento as the Home of
`apps/next-web` (`SpotlightHome.tsx`); `Bento` stays in `packages/next-ui` but no app uses it.

- **Blocks of four.** Saves keep their order and are taken four at a time: one Large card beside
  three Compact rows, 1px rules between the rows, sides swapping from block to block. The first
  item with a picture in each four is the big one. Tablets keep the two columns upright as well
  as in landscape, at the cards' designed size; only a phone stacks the big card over its rows.
  (A version with the big card across the top of an upright tablet was built on 27 Nov 2026 and
  dropped the same day: it filled the screen with one item.)
- **One type size (2 Dec 2026).** Erik did not like the big card's type being larger than the
  rows'. The big card now takes the compact card's type sizes and is magnified only as far as
  the rows beside it; it is laid out wider to fill its column, and its picture keeps the size it
  had, except beside a full list of three, where the card is exactly as tall as the list and
  the picture takes the height its text leaves (same day). This supersedes "magnified whole"
  below for the big card. The filter tabs no longer
  start with a "Z" (removed the same day).
- **Cards are magnified, not redesigned.** A card is laid out at its designed width and enlarged
  whole (up to 2.1x for the big card, 1.5x for rows), so every proportion holds. Never smaller
  than designed: a phone shows cards life-size at full width.
- **A section is its card and three rows (4 Dec 2026).** With an edition, each Spotlight section
  (Just saved, a collection) is one block: its big card and at most three rows, at every width
  (Erik: "a spotlight card with list of 3 next to it, not 4"). Its later cards wait as its
  backlog, not in "Everything else", so finishing a shown card moves the next one up in place.
  The open saves after the sections, and pages without an edition, stay blocks of four. Same
  on iOS (`NextHomeFeed.sectionCardLimit`).
- **Just saved leads Home (5 Dec 2026).** With an edition, Home opens on Just saved, then the
  inbox rail, then the other sections; a lead collection the API places before Just saved
  (`leadBeforeRecent`) follows it instead. Sections sit about a sixth closer together than
  before (`--sp-gap` 60/46/36px; iOS `NextHomeLayout.blockGap`). Erik: "Move just saved section
  to the top of the home page. And make the sections slightly closer together."
- **What leads.** Up to four things you have started, those with a picture first, then open saves.
- **The inbox is a sideways rail** of Tiles after the first block, under "Inbox" and its count.
  Its tiles carry a bookmark in place of the three dots (Erik, 2 Dec 2026): it works as on the
  bookmark page, answers at once, and the tile stays for that visit so the tap can be undone.
- **Tabs.** All, Articles, Videos, Podcasts, Posts and Inbox, the chosen one ink on canvas
  flipped. No page heading. (They carried counts until Erik asked for names only on 28 Nov
  2026; they are 16px apart since 4 Dec 2026, as on iOS.)
- **The tabs float (4 Dec 2026).** After an Apple Health screenshot Erik asked for the tabs
  "spaced out more", with transparency and "spaced out more from the top", and no solid bar.
  Each tab is its own frosted pill (blur and saturation over the bubble colour at 78%, a faint
  outline, a soft shadow); the row stays at the top of the page column, beside the sidebar,
  while the page scrolls under it, and a soft frosted fade at the very top keeps text under the
  pills quiet. The pills sit 28px from the top and 20px apart on wide screens (16px elsewhere;
  on upright screens 16px below the menu button, which still scrolls away). The chosen tab stays
  solid ink so it reads over any picture. Without `backdrop-filter`, or with reduced
  transparency, the tabs are solid bubble and the fade solid canvas. Library's tabs match.
- **Navigation is a quiet icon rail** on the left that expands to a labelled sidebar and
  remembers the choice. It sits on the page with no dividing line or panel: muted items, the
  current one marked by an orange icon (and by weight when expanded), Save as a small orange
  circle at the top. Upright screens get a single menu button at the top of the page, which
  scrolls away, and a drawer that holds Save and the destinations. A floating pill and a boxed
  sidebar with a wide Save button were both tried on 27 Nov 2026 and dropped.
- **Orange** marks Save, the current place, tab icons, what is left of something started, and the
  inbox count. Nothing else.

Not yet reviewed in the live app with a real account. Library, Inbox and Search still use the
older feeds and cards.

## Bookmark page (29 Nov 2026)

What a card opens in `apps/next-web` (`BookmarkPage.tsx`, `bookmark.ts`, `bookmark-page.css`).
Erik chose it from five mockups and one refinement round after Apple Music and Podcasts
screenshots; the canvas (private to Erik) is <https://claude.ai/artifact/13FfQvrhSJo8MV434AEvUB>.
This supersedes "a card opens the original" above: every card opens this page, the page's main
button opens the original, and the three dots still open the item's sheet.

- **The page colour is a setting, off by default (2 Dec 2026).** Erik is trying the page without
  it. "Page colour" in the app's footer turns it on per browser (`readPageColour` in
  `bookmark.ts`). Off, the page uses the app's usual day or night colours and reads nothing from
  the avatar; the main button is ink on canvas. The rest of this list describes it on.
- **The page takes a colour, and so does the whole app while it is open.** This is the one place
  neutrals carry a hue. The colour comes from the creator's avatar, not the item's picture, so
  everything from one creator looks the same: the commonest hue among the avatar's coloured
  pixels, darkened to 22% lightness for white text. An avatar that is black, white or grey
  (under 8% coloured pixels; about four in ten of Erik's channels) gives near-black `#141416`.
  An avatar that fails to load also gives near-black. The item's picture is only read when the
  creator has no avatar. The page is dark in day and night.
- **Laid out after the native page (4 Dec 2026).** Erik asked for the visual changes made on the
  rebuilt iOS page (`apps/ios/ZineNative/Features/NextBookmark`, commits `435636d3` to
  `df5ae2a2`) to reach the web. This supersedes the first-screen, "nothing else from the
  creator", "below" and pill-label bullets underneath; the rest stands.
  - A **hero** (artwork, centred title with the creator under it, one muted meta line, the row
    of buttons, then a two-line description) beside a **hairline list**: chapters when the item
    has them, else "More from [creator]". With neither list, "At a glance" and the topics move
    up beside the hero; with none of those the side stays empty (a phone drops it). Then a
    **full-width darker band**: people and things mentioned as circles with a role under the
    name (the creator's circle is their picture; Host, Creator or Author by kind; things by
    their kind), "More from" as sideways cards only when chapters took the list, the
    description's links (at the reading width), "At a glance", topics, and your notes last.
    Narrow pages stack the same parts in that order. Rules live in `pageSections`,
    `heroDescription` and `mentions` in `bookmark.ts`.
  - **Links below, no facts (4 Dec 2026).** Erik: "move the links from description section
    out of like that top part of the bookmarks page, put it underneath. Remove the whole like
    verbiage of arrived from your blank saved blank open link. Like remove that from the
    bookmarks page entirely." The links left the list beside the hero for the band, after
    people and the "More from" cards; they no longer count towards what fills the side. The
    small facts under the list ("Arrived from your [creator] subscription", "Saved [date]", "In
    your inbox, not saved", "Dismissed", "Archived", "Finished", and the original's address as a
    link) are gone from the page, not moved; the Open pill is the way to the original, and the
    bookmark and tick show saved and finished. The native page made the same change.
  - **Type.** The title is 17px bold with the title tracking at every width; a post's headline
    matches it. The creator is 15px regular with a 26px picture beside the name. The meta line
    is 13px semibold, what is left of something started in the accent text colour.
  - **Description.** One source, so nothing is said twice: the creator's prose, else Zine's
    summary (then there is no "At a glance"). 15px muted whether cut to two lines or open.
    MORE and LESS are the label size (13px bold); cut short, MORE ends the second line over a
    fade into the page colour, and when the two lines fit but a fuller description exists it
    sits under them, never over the words.
  - **The pill reads "Open"**, led by the platform's mark in the pill's ink: YouTube, Spotify,
    X and Substack marks, symbols for Apple Podcasts, Overcast and Pocket Casts, a compass for
    any other site (by platform, else by the link's host; `sourceMark`). Screen readers still
    hear where it opens ("Open in YouTube", "Open example.com"). The three dots stay in the
    page's ink, never orange.
  - **Artwork.** Page colour off: a rounded picture with a hairline edge. On: no edge; it
    feathers into the page colour over a faint white glow.
  - **"More from" rows**: the date line over the bold title, a small Save or Finish capsule
    under it, the picture on the right; rules between rows, never boxes. Chapters are one column
    with the time right-aligned and the rule under the title only.
  - Kept from earlier web asks: the bookmark / Open / tick row, no back button, the three dots
    opening the sheet, the bar after scrolling, page colour off by default. Not ported (native
    by nature): haptics, the zoom transition, the Duo tab bar, Share as a navigation-bar item,
    placeholder rows that stand in while the page is pushed.
- **First screen, two columns.** Left: picture (16:9, or the square cover for a podcast; none for
  a post), title, creator with avatar, kind, length and date, then the buttons and Zine's summary.
  Right: "More from [creator]". Two columns hold down to about 590 wide; a phone stacks them.
- **More from the creator, in this order:** saves you have not finished (at most five in the
  short list), then what is in your feed and not saved, then what you have finished, dimmed, to
  fill eight rows; "Show all" lists everything. Feed rows have a save button, unfinished rows a
  finished button. Erik asked for unfinished first and the feed as fill (29 Nov 2026); finished
  rows as a last fill was Claude's addition, because most shows have nothing unfinished.
- **When there is nothing else from the creator** (most articles and posts) the right column holds
  the summary, description and topics instead, and they are not repeated below.
- **Below, one column on a darker band, each part only when the item has it:** chapters (two
  columns; YouTube ones open at that moment), the description's prose and topics, people and
  things mentioned, links named in the description, your notes, then how it arrived and the
  original's address.
- **Buttons (2 Dec 2026, after a screenshot of the native app).** One row: a round bookmark, the
  white pill for the original, a round tick. The bookmark is filled for a save that is not
  archived. Tapping it saves an inbox item; tapping a filled one archives the save, and tapping
  again brings it back (the API cannot un-save, and archiving is the step that can be undone).
  The tick marks a save finished. Both answer the tap at once and settle with the server after;
  a change that fails is put back with a message. The pill says where it opens, as the native app
  does: "Open in YouTube", "Open in Spotify", "Open in X", or "Open example.com" for any other
  site (Erik asked for this over "Watch on…" the same day). It gives up its side padding before
  it cuts a letter; only a long site name is ever shortened. It leads with the service's mark in the pill's one colour,
  never the service's own; a service without a mark gets a play triangle or an arrow. The three
  dots for the sheet (collections, archive, saved text) sit in the page's top right corner.
- **No back button** (Erik removed it on 2 Dec 2026). The browser's back, the swipe-back
  gesture and the navigation leave the page; back still returns the list to where it was.
- **After scrolling** the top collapses to a bar: small picture, title, a short main button
  and the three dots.

- **Posts (30 Nov 2026).** The left column is the post itself, drawn in Zine's own style and
  never an embed of X (Erik ruled the embed out): avatar, name, handle and date; the words as
  written at 16px (20px was tried and Erik found it too big, 30 Nov 2026), line breaks kept, links and mentions underlined; then its pictures
  whole, never enlarged. A long-form post keeps its headline above its opening lines, with a
  line saying the rest is on X. When Zine holds the conversation, the posts being replied to sit
  above, smaller and muted, joined by a rule down the side. The description is not repeated on
  the right.

Not designed yet: articles get this same page with sensible fallbacks, not a design of their own.
Zine stores only the opening lines of most saved long-form posts, and one picture per post unless
it holds the conversation. People have no photos or roles (the API has neither). Not yet seen in the live app
with a real account.

## Open questions

- States are not designed: finished, loading and failed.
- Posts with several photos, threads and replies are untested.
- The article placeholder tile and the composed cards need another design pass before building.
- The desktop web side panel from Round 7 did not feel right and needs another pass.
- Reader body text has not been revisited since the move to Inter.
- Inter comes from Google Fonts in the mockups and gallery; bundling for web and iOS is undecided.
- Save dates in the mockups are invented; the sample data has none. The footer action does nothing yet.
- There is no SwiftUI version of the cards yet. The native app has no Inter font: it falls back to the system font.
