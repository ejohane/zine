# Current iOS design patterns (reference for sharing mockups)

Written from screenshots of build `718a8ca1` on an iPhone 18 Pro simulator with iOS 27.2,
in dark mode, using Debug screenshot fixtures. The screenshots stay on Erik's Mac in
`~/dev/zine/.zine-ref-shots/` and are not committed, because they include third-party
artwork. Colors are named by `ZineTheme` role. See `apps/ios/DESIGN_SYSTEM.md` and
`apps/ios/ZineNative/Core/ZineTheme.swift`.

## Shell and navigation
- Floating capsule tab bar at the bottom, inset from the screen edges. It uses a dark
  translucent material, and content scrolls under it.
  - Current shell has three tabs: Home, Library, Inbox. The "Rebuild shell" variant has
    four: Home, Library, Search, Inbox.
  - Each tab is a filled SF Symbol above a label. The selected tab gets an orange icon and
    label on a darker inner capsule. Unselected tabs are white.
- No standard navigation bar. Pushed pages have a circular back button (chevron.left)
  floating at top-left on a translucent fill.
- Top-level pages start with a large, bold, left-aligned title (Library, Inbox). On the
  same row, at the right, sit circular icon buttons (about 44pt) on a dark fill, for
  example search and +.
- Home has no title. It opens on a row of filter pills with a circular settings button at
  the right.

## Filter pills
- A horizontally scrolling row: All, Videos, Podcasts, Articles, and more.
- Each pill is a capsule with an icon and a label.
  - Current shell: the selected pill is near-white with dark text. Unselected pills are
    dark with white text. Icons are orange in both.
  - Rebuild shell (Inbox): the selected pill is solid orange. Unselected pills are dark
    with a hairline outline and grey icons.

## Lists and cards
- Home "Just saved" is a typographic feed with no thumbnails.
  - The lead item has a big bold title. The other items have a medium bold title.
  - Under the title: a small circular monogram avatar and the source name.
  - Then a muted meta line ("12 min read · Saved 1w ago"), with hairline dividers between
    items.
- Library hub has a 2-column grid of rounded-capsule stat tiles. Each tile has an orange
  outline icon, a label, and a muted count (In progress, Saved, Finished, Archived,
  Creators, Tags).
- Sections use a bold heading with a muted "See all >" at the right.
- Library grid: 2-column cards with rounded 16:10 artwork.
  - A thin white progress bar sits inside the bottom of the artwork.
  - Below the artwork: a one-line title, then a muted "Source · Today" line.
- Inbox rows: a rounded square thumbnail on the left, a bold title, then a line with a
  monogram, the source and the duration, and a chevron at the right.

## Bookmark detail page
- The background is tinted from the artwork color: a dark olive or maroon wash, not
  neutral black.
- Large rounded artwork at the top, centered.
- A centered bold title, then the creator avatar and name, then a muted
  "Provider · duration" line.
- The primary action is a full-width white capsule button with black text and the
  provider logo ("Open in Spotify"). It is not orange.
- Below that is a row of circular secondary icon buttons on a translucent fill:
  - At the left: bookmark, finished (checkmark), tag.
  - At the right: share (square.and.arrow.up) and more (ellipsis).
  - So share already has a slot. A sharing flow should start from that button.
- A hairline divider, then the description in large muted text, then tag chips (small
  capsules).
- The "more" menu is the system glass context menu: "Open Original", "Copy Link".

## Type and color
- SF Pro throughout. Titles are heavy and tightly tracked. Meta text is regular weight in
  a secondary grey.
- Orange is used only for the selected tab, selected or filter icons, and stat icons. It
  is not used for card surfaces, and in the current shell it is not used for primary
  buttons.
- Surfaces are true black or near-black, with fills one step lighter for pills, tiles and
  buttons.
