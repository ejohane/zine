# Zine Next web experiment channel

Erik explicitly requested this independent PWA as the experiment channel, recreating
`apps/next-ios` build 4. This is an exception to the root mobile-only default and
the legacy `apps/web` visual baseline. Do not alter the production iOS app or
legacy web app as part of these experiments.

- Home (2026-11-27) is "Spotlight": one big Zine Next card beside three rows, block after block,
  with the inbox as a sideways rail after the first block and the API's "The ones that got away" saves
  (its `missed` section, shown with three or more) as another after the third, or the last when
  there are fewer (`SpotlightHome.tsx`, `spotlight.ts`; the iOS Home does the same).
  Cards come from `@zine/next-ui` and are magnified whole; the one exception (2026-12-02) is the
  big card, whose type matches the rows': compact type sizes and the rows' magnification. Erik chose it from the
  options in `design-lab/`; the rules are in `packages/next-design/DESIGN.md`.
- In step with the iOS Home (2026-12-04): an edition's Spotlight section is one block, its big
  card and at most three rows (Erik: "a spotlight card with list of 3 next to it, not 4";
  `SECTION_CARD_LIMIT` in `spotlight.ts`). Its later cards wait as its backlog, neither shown nor
  in "Everything else", so finishing a shown card moves the next one up in the same section.
  Rail tiles keep fixed room for a three-line title, the creator, one line of description and
  the footer, so every tile is one height with nothing cut off (`cards.css`). Filter tabs are
  16px apart.
- The filter tabs float (2026-12-04, Erik after an Apple Health screenshot: "spaced out more",
  "they do have transparency, and they're also spaced out more from the top"): separate frosted
  pills that stay at the top of the page column while Home scrolls under them, with no strip
  behind them, only a soft frosted fade at the very top; 28px from the top and 20px apart on
  wide screens, 16px apart elsewhere; the chosen tab stays solid ink. Solid tabs when the browser
  has no `backdrop-filter` or the reader asks for reduced transparency. Library uses the same
  tabs and floats them too. The upright menu button stays unpinned above them and scrolls away.
- The format filters are tabs with names only (`LibraryTabs.tsx`); Erik asked on 2026-11-28 for
  no counts there or beside the Inbox rail. Home also draws its cards at a 0.88 type scale
  (`TYPE_SCALE` in `SpotlightHome.tsx`) and pins the list rows' footer to the bottom of the row, 20px below the text. Since 2026-12-19 (Erik: the web app should have "the same design language and look and feel"
  as the redesigned iPhone app) navigation is the iPhone tab bar on every screen size: a floating
  frosted capsule at the bottom with Home, Library, People and Inbox, Search in its own circle
  (`DestinationNav.tsx`; this replaces the sidebar Erik chose on 2026-11-27). Home's filter row is
  All, Videos, Podcasts, Articles, Posts with round Save and Settings buttons at its right;
  Settings holds what was the footer. Library is the iPhone's "Shelves and artwork" and People its
  three sections (`LibraryPage.tsx`, `PeoplePage.tsx`, `library-page.css`); Inbox and Search show
  the same artwork tiles.
- Desktop (2026-12-20, Erik: the web "went too far" looking exactly like the iPhone; the stretched
  Home was "too much white space" and a desktop should "see much more information and have a
  richer experience"): from 1180px wide the tab bar is a slim header across the top (name, tabs,
  a search field) and Home is `DeskHome.tsx` (`desk-home.css`): the first section leads with one
  save large beside a list of the next four, the rest are dense grids, and a sticky side column
  holds Recently opened, the Inbox and the ones that got away as compact lists. Same content and
  order as `homePage`; below 1180 (phones, iPad mini, iPad upright) nothing changed.
- Every card opens the bookmark page (2026-11-29; `BookmarkPage.tsx`, address `?bookmark=<id>`);
  the page's main button opens the original and the three dots still open the sheet (`#item=`).
  With "Page colour" on (a footer setting, off by default since 2026-12-02 while Erik tries the
  page without it) the whole app takes a colour read from the creator's avatar, by re-pointing
  the `--zn-*` tokens on `:root[data-bookmark]`; do not tint from the item's picture when there
  is an avatar. Home stays mounted but hidden behind it so going back keeps the scroll position.
  Its "More from" list needs the API's `creator` filter on `/v1/items`. Since 2026-12-04 it
  follows the rebuilt native page (Erik asked for the iOS visual changes on the web too): a hero
  (artwork, centred 17px title, creator with picture, one meta line, buttons, two-line
  description with MORE) beside a hairline list, then a darker band; the main pill reads "Open"
  beside the platform's mark. Later that day Erik moved the description's links down to the band
  and had the small facts (how it arrived, when it was saved, finished, the original's address)
  taken off the page; do not bring either back up. Rules:
  `packages/next-design/DESIGN.md`. Check it at the same sizes as Home, for a video, a podcast,
  an article and a post.
- Look at Home before calling a layout change done, at the sizes Erik uses: his iPad mini in
  Safari is about 676 wide upright (not the nominal 744) and about 1000 wide in landscape, with
  roughly 140 of height lost to Safari's bars; check the sidebar open and collapsed, plus a
  larger iPad (1180), a desktop and a phone. When a screenshot from him disagrees with a local
  render, measure his screenshot rather than assume the device's nominal size. Two columns must survive every landscape size; a 2026-11-27 change that
  was only checked at 1440 and on a phone collapsed Home to one column on his iPad.
- Erik authorized production-account integration on 2026-11-10. The connected
  app uses real Clerk sessions and the independent production `/v1` service.
- Serve at `https://myzine.app/` (since 2026-12-19, Erik: "make that latest one ... become the
  one on myzine.app"): the apps/web Worker hands it every non-public path; `api-next.myzine.app/next/`
  pages redirect there. See README "Hosting boundary". Merging to `main` publishes it
  (`.github/workflows/next-web-release.yml`). Preserve the backend deployment and auth policies.
- Local development uses `apps/api` `local:pull`/`local:dev` data through the Vite
  proxy; see `../api/docs/environments.md` (also branch previews and phone access). Never point local work at production.
- Never substitute mock content on network/auth failure or import old mock edits.
- Private caches are account-scoped and cleared at sign-out/account changes.
  Never cache authenticated API responses in the public shell service worker.
- Keep storage errors visible, personal saves durable, and completion, archive,
  progress and lifecycle independent. Existing saved data must survive updates.
- Test the production build/service worker, including cold offline navigation,
  artwork, local edits and reload; a manifest alone is not PWA verification.
- Browser tests and native observation are separate. Never claim physical iPad
  haptics or Safari installation from desktop/headless evidence.
