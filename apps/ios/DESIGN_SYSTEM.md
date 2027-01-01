# Zine Native Design System

This document defines the visual foundation for the canonical native iOS app in
`apps/ios`. The supported implementation is the semantic theme in
`ZineNative/Core/ZineTheme.swift`; update that implementation and its focused
tests whenever this contract changes.

## Color palette

Zine uses a cool, editorial palette with one restrained orange brand accent.
Views consume semantic roles rather than choosing colors directly so that the
same hierarchy works in light and dark appearances.

| Role                      | Light     | Dark      | Intended use                                                  |
| ------------------------- | --------- | --------- | ------------------------------------------------------------- |
| Canvas                    | `#F5F7F8` | `#000000` | Screen backgrounds beneath system navigation chrome           |
| Surface                   | `#FFFFFF` | `#14171A` | Cards, sheets, reader surfaces, and elevated regions          |
| Raised                    | `#E9EDF0` | `#20252A` | Placeholders, subdued controls, and elevated regions          |
| Primary text              | `#151719` | `#F5F7F8` | Titles, body copy, and primary icons                          |
| Reader body text          | `#151719` | `#D8DCE0` | Article body only; headings and controls retain primary text  |
| Secondary text            | `#5D646C` | `#B2BAC2` | Metadata, supporting copy, and inactive controls              |
| Border                    | `#CFD4DA` | `#343A40` | Dividers, outlines, and control boundaries                    |
| Brand accent              | `#EF661F` | `#EF661F` | Selection, primary actions, progress, and small brand moments |
| On accent                 | `#000000` | `#000000` | Text and icons placed directly on the brand accent            |
| Inline link               | `#B64012` | `#FFAD7C` | Links in reading and content surfaces                         |
| Bookmark description link | `#000000` | `#FFFFFF` | Un-underlined links in bookmark descriptions                  |

The Zine logo is a fixed brand asset and must not be recolored or redrawn when
the surrounding theme changes.

## Implementation rules

- Use `ZineTheme.canvas`, `surface`, `raised`, `primaryText`, `secondaryText`,
  `border`, `brandAccent`, `onAccent`, and `inlineLink` in SwiftUI views. Use
  `ZineTheme.tertiaryText` for de-emphasized metadata.
- Use `zineAppTheme()` at an app-level container and `zineScreenChrome()` for
  list-style screens when those modifiers fit the view structure.
- Keep navigation bars and tab bars system-managed. The navigation-bar
  background must remain hidden at both the scroll edge and the collapsed
  scroll position. SwiftUI's automatic background visibility must not own this
  state: UIKit shares the navigation bar across the stack, so an opaque
  scrolled background can otherwise crossfade above the outgoing destination
  during an interactive pop. Screen-owned semantic backgrounds provide visual
  continuity and compact-title readability without global UIKit appearance
  customization; those backdrops must remain in the screen's view hierarchy,
  beneath pushed destinations. Native floating controls may retain their
  system material; pushed destinations cover the intact tab shell instead of
  changing the tab bar's visibility state.
- Keep the shared `TabView` intact inside the app shell's outer
  `NavigationStack`. Pushed destinations cover that shell instead of toggling
  tab-bar visibility. During an interactive pop, the root screen and its tab
  bar are therefore uncovered together from the first frame; do not reintroduce
  navigation-depth or destination-level tab-bar visibility changes. Card and
  bookmark-row routes retain their matched `.zoom` transition; non-card routes
  use the standard stack transition. Bookmark detail owns its over-image back
  control inside the destination view and hides the system navigation bar, so
  the control is present in the matched transition's first frame instead of
  fading in as separate toolbar chrome. The transition style remains independent
  of navigation-bar background ownership and must not be removed as a workaround
  for interactive-pop chrome.
- Keep the root compact-title toolbar registered independently of navigation
  depth. The root entry explicitly requests a visible navigation bar; detail
  and reader entries own their hidden-bar preferences. Do not remove the root
  principal item while pushing a destination: it must survive returning to a
  scrolled list, including interactive swipe-back.
- Do not scatter raw hex, RGB, `Color.primary`, or `Color.secondary` values
  through supported native views. If the product needs a new reusable role,
  add it to `ZineTheme.Role`, define both appearances, and update
  `ZineThemeTests`.
- Keep orange restrained. It is for selection, actions, progress, links, and
  small brand moments—not card backgrounds, large decorative regions, or
  long-form reading surfaces.
- Keep the reading hierarchy neutral: body content uses surface and text roles,
  while links and narrow annotations may use the accent roles.
- When a list intentionally uses surface-backed rows, extend `surface` through
  its title, filters, empty space, navigation chrome, and tab-bar safe area so
  the screen reads as one continuous background. Keep canvas-backed lists on
  `canvas` throughout instead of mixing the two roles.
- Full-screen loading views must fill their container with the destination's
  semantic background. Loading, error, and empty rows inside a `List` must set
  the same `listRowBackground` as the surrounding content instead of falling
  back to a system background.
- Check both light and dark appearances. Preserve Dynamic Type, system control
  behavior, sufficient contrast, and non-color indicators for meaningful
  state.

## Intentional exceptions

Colors outside `ZineTheme` are acceptable when their meaning belongs to the
content or another established system rather than Zine's interface. Examples
include remote artwork, provider logos and provider-specific buttons, media
overlays that require black or white for contrast, and semantic success,
warning, or destructive feedback. Keep these exceptions local and do not use
them to create parallel app chrome or palette logic.

Third-party account UI may inherit its SDK or system appearance. Zine-owned
containers around it should still use the semantic palette where possible.

The media, article, and X post bookmark-detail proof of concept uses the contextual
`ZineTheme.ArtworkPalette` roles. It derives one dark tonal background from a
creator's avatar and uses that color continuously behind the artwork,
title, actions, and description. Its foreground, divider, and control roles are
derived for that surface. Articles and X posts without artwork begin with the
title and creator, without a placeholder hero. Articles flow directly into
their reading content below the header; X posts use a monochrome Open in X action. Both share the
same palette. Other non-media
details retain the standard semantic palette. Home article cards resume in the
same bookmark/content page at their saved reading position; ordinary bookmark
entries begin at the header. The article header offers a quiet Continue reading
row above the divider when an unfinished
article has progress that rounds above zero. A compact tonal pill sits close to
the divider and jumps to the saved text position with a heavy haptic. Its darker
background and compact caption distinguish it from the main action controls;
the touch target remains at least 44 points. Article text begins 32 points below
the divider.
This contextual treatment does not change the app-wide brand accent. Episodes with the same
creator avatar share a palette; missing or failed avatars use the neutral
fallback rather than the episode cover.

The Complete button is the one green control: a soft, borderless circle until the item is
finished, then a solid `ZineNextTokens.Colors.done` disc. The tap that finishes
an item springs the disc in, throws green, gold and orange sparks and plays
`ActionRowHaptics.celebrate()`. Undoing it does neither. Reduce Motion keeps the
colour and the haptic and drops the sparks. Row and reader menus play the same
haptic.

Creator pages use the same contextual avatar palette across their header,
provider action, saved and latest content lists, and empty states. Palette
extraction uses one fixed avatar image-processing size on both creator and
bookmark pages, so display size does not change the resulting colors.

The palette experiment balances colored pixel coverage with a modest saturation
preference. Bright, pale colors receive a gradual penalty rather than being
excluded; grayscale and very dark pixels still fall back to neutral. Colored
surfaces follow Zine's Appearance setting. Light uses the brighter tones at a
shared relative luminance of 0.075, with saturation between 0.50 and 0.80. Dark
uses the deeper tones at HSB brightness 0.22, with saturation between 0.32 and
0.72. System follows the device. Both variants retain the same creator hue;
changing appearance resolves the cached color without reloading the avatar.
White titles retain at least 7:1 contrast; secondary text and metadata retain
at least 4.5:1. Neutral fallback brightness remains unchanged. This applies to
bookmark details, creator pages, and their contextual article bodies.

Reading controls use one bottom bar, ordered bookmark, complete, tag,
appearance, then More. Share, original-source access, copy link, and article
links live in More. The bookmark header controls remain unchanged across
content types. Native back navigation stays in the same place when reader
controls are visible; immersive reading hides the controls together.
The bottom bar uses native regular, interactive Liquid Glass on iOS 26 and
later, with the existing solid capsule on earlier versions. Contextual reading
uses dark glass to maintain contrast with its light controls.

Tags, reader appearance, and article-link sheets use
`ZineTheme.ContentSheetPalette`: an opaque charcoal surface with a restrained
hint of the existing creator palette, lifted slightly above the page. White
primary actions use black text; supporting text, grouped controls, and separators
share sheet-specific semantic roles. Sheets keep native rounding, drag indicators,
and medium/large detents. Standalone reader sheets use neutral charcoal and do
not extract creator colors. System share sheets retain their native appearance.

## Screens rebuilt on the new backend

The app is being replaced screen by screen with screens that read only the new API
(`apps/api`, `/v1`, client in `ZineNative/Core/NextAPI`), starting with Home. Their design
follows the web experiment channel (`apps/next-web`) and the Zine Next "Ember" language in
`packages/next-design/DESIGN.md`. They use `ZineNative/Core/ZineNextTokens.swift`, which
`bun run --cwd packages/next-design generate` writes from `tokens.json`; never edit it by hand.
These screens do not mix `ZineTheme` roles with Ember tokens, and older screens keep `ZineTheme`.

The bookmark page (`Features/NextBookmark`, after `apps/next-web/src/BookmarkPage.tsx` and the
"Bookmark page" section of `packages/next-design/DESIGN.md`) sits behind two Settings switches,
both off by default: "New bookmark page (preview)" opens saves on it (from New Home, and from the
older screens through `NextBookmarkGate` when the new API has the item), and "Page colour from the
creator's picture", which only counts while the first is on. With the colour off the page uses
the Ember tokens in day and night. With it on, the page is the one exception to Ember neutrals:
`NextBookmarkPalette` draws white on a colour derived from the creator's avatar (the item's
picture only when there is no avatar; near-black `#141416` while it loads, for a grey avatar or
a failure), forces dark appearance in day and night, and keeps those whites, the dark band and
the `#FF6A1F` accent inside that one palette file. Nothing is read from the avatar for colour
while the switch is off.

The page is laid out like an album or show page. From 588 points wide it has two columns that
scroll together; narrower, the same parts stack in one column in the same order. The hero (left)
has the artwork (16:9 for video and articles, a square for podcasts; a post shows its own stack,
left-aligned, instead), the title centred and modest beside the artwork (17pt, the reading
token's size, in the title token's bold and -0.03em tracking, one size at every width; a post's
headline matches it), the creator under it smaller and lighter (15pt, the body token's size,
regular, in ink) with their picture in a 26-point circle to its left when there is one (the pair
centred), one muted meta line ("X left" keeps the accent), one centred row of buttons (the
wide ink Open pill between round bookmark and finished buttons), any failure or notice, then the
description: two muted lines (body token, 15pt, line spacing 8) with MORE in 13pt (label token),
bold, to open it in place, and LESS to close; their 44-point targets come from padding, not type.
MORE ends the second line over a fade only when the lines are cut short; when they fit but a
fuller description exists it sits on its own line under them. The
description is the creator's prose, or Zine's summary when there is none, never both; the
summary then shows as "At a glance". Beside the hero (below it when narrow) is one list on
hairlines, never in boxes: chapters when there are any, otherwise "More from {creator}" (date
line, bold title, a small Save or Finish pill, the picture on the right), then the description's
links and the small muted facts (how it arrived, the source). Below both, a full-width darker band
(`palette.band`) holds bold 21pt section titles: people and mentions as a horizontal row of large
circles with a role under each name (the item's creator shows their picture; others, whose data
has no picture, show initials), "More from" as a card carousel only when chapters
took the list, the glance, topics and your notes. With the page colour on, the artwork has no
edge: it feathers into the page colour on all sides over a faint glow (static masks and
gradients). With it off, the picture is a rounded rectangle with a hairline border on the Ember
neutrals. Share and a "more" menu (Open original, and Archive for a save not yet archived) are
ordinary trailing toolbar items in the page's ink like the system back button, never the app's
orange (the page's `.tint` is applied after `.toolbar` so it reaches them); the page draws no bar
or back button of its own. The page leaves
out ratings, reviews, a mini player, shuffle, per-row menus and explicit badges.

New Home (`Features/NextHome`) has no navigation bar over its cards, and no strip behind its
filter row: the filter pills (All, Articles, Videos, Podcasts, Posts; 48 points tall, 20 apart on
a wide page and 16 on a phone, centred when they fit and scrolling sideways when they do not)
float as separate pieces of Liquid Glass, 12 points under a status bar or half a pill's height
(24) from a bare top edge (an opened Duo, a phone on its side). Unselected pills are regular glass
lightly frosted with the canvas; the selected pill is glass tinted with Ember ink (canvas label,
orange icon), so it reads as clearly as the old ink pill over any picture, light or dark. Reduce
Transparency gets opaque ink and bubble pills with a hairline; before iOS 26, a material. Each
page starts below the row at rest and scrolls up under it; the system scroll edge effect is
hidden (its band read as a bar) and a full-width blur and canvas wash fades the top instead.
Settings is a round 48-point glass button with a gear at the row's trailing end (a light press
haptic); on an iPhone Duo with the tab bar in the side strip (whatever its posture) it moves into
that strip, under the status items (244 points down, below where a Live Activity pushes the
clock and signal, so music playing never covers it; higher up the system frosts it) and centred over the tab bar's capsule (`NextHomeLayout.stripSettingsCenter`;
Home reads the capsule, which the Duo draws over a `UITabBar` spanning the whole strip), and otherwise stays in the row. Pages pushed
from Home keep their bars and back buttons; the shell's bar is hidden
through the root chrome's one `barVisibility` (never a second, competing `toolbarVisibility`), so
nothing sits over the row. Under the row each filter is its own page, side by side, in a scroll view
that follows the finger and rests one page per swipe (stopping at either end); a tapped pill
selects at once and slides to its page (without animation under Reduce Motion). The selection
lives in `NextHomePager` (core, unit-tested): it changes as a swipe crosses the midpoint between
two pages, a tap's own scroll never feeds back into it, and a fold or unfold keeps it and puts its
page back in place. Only the pill row reads it; the pages are equatable and never re-render while
the pager scrolls. The selected pill scrolls into view, and a selection haptic (UIKit's
`UISelectionFeedbackGenerator`, prepared when a drag begins) plays once per change, from a tap or
a swipe, never on first load. Each page (one store per filter) loads when first shown, tapped or
settled on, and its neighbours once it has loaded, never part-way through a drag; it keeps its
cards, scroll position, pull to refresh and paging while another is showing, and scrolls under
the tab bar. A swipe that starts on the pills or the inbox rail scrolls those instead. Debug
builds show it with fixture cards under `-screenshot-next-home-fixture` (optionally
`-next-home-select <filter>`, `-next-home-swipe <pages>` and `-next-home-rest-scroll <points>`).

From New Home the page zooms out of the card that was tapped (a full-screen push with the
system zoom transition; each card is its own source, so an item on both a block and the inbox
rail returns to the right one). New Home has its own navigation stack inside the Home tab (as
Library keeps one for its detail); on an opened iPhone Duo (a fold running top to bottom) the
page is pushed there, with the same zoom, so the tab bar stays visible and the system places the
back button and the page's bar items (iOS 27.1's vertical bar, beside the tab bar). "More from"
rows push in the same stack; re-selecting Home returns to its cards, and switching tabs keeps the
page. The page hides no bars, and Zine draws no back control of its own. Its title uses the `title` type token
(21pt) up to 760 points wide and the web's 26-to-30 step beyond (24pt); a post's headline stays
at 21pt. Home is the first tab: Home, Inbox, People, Library, Search.

## Search

Search (`Features/NextLibrary/NextSearchView.swift`) is the Search tab's root. The field stays above the list: a 48-point `bubble` capsule, with Cancel beside
it while the keyboard covers the tab bar. Empty, the page has its large title, recent searches and the
last items opened. With words in the field the title gives way to the type chips, then come people and
creators whose names the words start, the saves with every word (newest first among equals), and, when
fewer than ten match, "Related" saves by meaning. A save found by its text rather than its title or
creator gets up to two 14-point muted lines saying where, the matched words semibold in `ink`. What is
shown stays until the next answer arrives; new results never push shown ones down.

## Library

Library (`Features/NextLibrary/NextLibraryView.swift`) is one list of everything saved, newest first,
dressed as Home is. The large title has Collections beside it as plain words with an `accentText` symbol.
Search and + are Home's round glass buttons, in a Duo's side strip where there is one, else at the
title's trailing end. Search puts a glass field where the title stands, with Cancel.

Under the title are Home's filter pills, All first. They stay at the top while the list scrolls under
them. Then one 44-point line of words, no boxes: status (Everything, Unfinished, In progress, Finished,
Archived, each with its count in the menu), Creators, Tags, and the order at the trailing end. What
narrows the list turns `accentText` with an ✕ that clears it alone; a creator brings their face. The
order is remembered between launches; the filters are not. "Everything" leaves out what was archived,
since turning a bookmark off archives it.

Rows are roomy and have no rules between them: a 16:9 picture (128 points wide, 140 on an opened Duo)
with 12-point corners, a 15-point bold title, the creator with a 17-point face, then a 12-point line with
the length. What is under way says so in `accentText` ("23 min left"); what is finished leads with a
`done` check. Show art stands whole over a blurred copy of itself and a book's cover stands on `bubble`.
A save without a picture is words alone: an article a 17-point title over two lines about it, a post its
author and its own words. A picture whose address turns out to hold none counts as no picture, and a
creator's as no face. Holding a row opens its actions; there is no "•••".

Orders by a date carry 22-point bold headings (Today, Yesterday, This week, then months). From 640 points
of content the list runs two across, either side of an opened Duo's fold. While another filter's answer
is on its way the rows shown dim; they are never cleared first.

Books are a type like the others; their reading lists open from the line over the list when Books is
chosen. Zines live in Settings (`Features/NextZine/NextZinesView.swift`).

## Verification

When changing a semantic role or applying the palette to a new screen:

1. Update or extend `ZineNativeTests/ZineThemeTests.swift` when token resolution
   changes.
2. Build and run the `ZineNative` scheme.
3. Inspect representative content, loading, empty, error, and selected states in
   both light and dark mode.
4. For changes that affect reading or saved content, verify Library, bookmark
   detail, and the article reader rather than checking navigation chrome alone.

Widget background customization is a user-controlled color exception. Saved
opaque sRGB colors are resolved through `ZineTheme.WidgetPalette`, with black or
white labels chosen by WCAG contrast. Custom-background cards inherit that
surface and foreground. Native settings retain the standard semantic app roles;
Clear/Tinted widget appearances defer to system rendering. Core widget color
tests cover contrast across a sampled sRGB cube and stable saved-color identities.

## Adaptive reading and browsing

The older Library (New Home off), and its Search tab, use system split navigation inside the
shared tab shell, retaining the selected bookmark when a window collapses. Both columns start open,
and tapping Search reopens its sidebar, where the search field is. The tab bar spans the
whole window; Library’s Add Bookmark action lives in the shared top trailing
toolbar, matching Home’s Settings position. Home uses one continuous vertical feed at every size. Wide landscape windows
place the featured Jump Back In item beside its two-column tile grid within the
same section, followed by full-width Inbox and saved-content rails. Portrait
and compact windows stack the featured item and grid. Jump Back In keeps
its two-column, three-row tile grid, with one column at accessibility text sizes.

On iOS 27.1, active division reserved regions define a reading face and a
supplementary references face. Reader controls stay within the reading face in
book pose and on the stable lower face in seated pose. Article links remain
available through More at every size. Artwork is bounded by both the current
viewport width and height; wide detail headers can place artwork beside actions.
Expanded landscape bookmark details place artwork, title, metadata and actions
in the left column, with descriptions or article text in the right column. Both
columns share one scroll surface: gestures anywhere scroll the right-hand text,
while the left overview stays fixed. Short text does not require scrolling.
Media overviews anchor directly to the scroll viewport and do not rubber-band.
Expanded media and article scroll views hide the top-edge effect; no horizontal
blur or fade strip overlays the artwork or text. Native trailing controls remain visible.
The expanded page extends through the navigation bar's changing top safe area,
with a fixed 32-point overview gutter, so collapsing chrome cannot move the overview.
Artwork can fill the column's inner width, bounded by 52 percent of its height.
Narrow detail panes retain the sequential layout.
No layout checks identify a device model or infer pose from physical orientation.

Expanded content details use a cover-led composition: bounded artwork, centered
title and creator, quiet provider metadata, and one pill-shaped primary action
flanked by bookmark and completion controls. Share and More use the native
trailing toolbar; Edit tags remains available in More. Articles offer Read or
Continue reading into the right column of the shared scrolling page. Artwork-derived palette
resolution stays unchanged, and compact details keep the sequential layout.

Portrait article reading fills the window across a division. Reader immersion
hides the surrounding navigation and tab chrome and temporarily collapses the
Library sidebar; revealing controls restores its previous visibility. This is
a reading-state exception to the stable tab shell, not a push-depth toggle.
Use the whole window's aspect ratio so narrow landscape detail columns do not
trigger portrait immersion or oscillate as the sidebar expands and collapses.

Reader immersion is sent to the owning shell through an environment action,
with a separate lifetime token for each reader. Do not carry it through a
PreferenceKey: nested navigation containers can stop that preference before
it reaches the TabView. Apply Library/Search tab-bar visibility to their tab
content so the native tab container receives the request.

Bookmark detail content scrolls beneath the transparent navigation bar. Its
artwork-derived background continues through the top safe area; do not overlay
an opaque navigation backdrop that masks the scrolling article or description.
Library’s Add Bookmark toolbar action is shown only while browsing its list.
