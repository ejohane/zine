# Zine Native iOS

This is Zine's canonical, supported mobile client. It is a native SwiftUI app
with the `app.zine.native` bundle identifier and uses the same Zine account and
production data as the rest of the product.

## Configure

The production Clerk publishable key, native application registration, callback
scheme, associated domain, Apple Team ID, and Sign in with Apple entitlement are
configured for `app.zine.native`.

For the normal Simulator development flow, run `ZINE_DEV_HOST=localhost bun run
dev:worktree` from the repository root. It supplies the selected local API URL
and host-scoped HTTP allowance to both the app and share extension while using
the checked-in native Clerk key. See [the local development guide](../../docs/local-development.md).
No local configuration file is required for this flow.

Manual Xcode builds default to `https://api.myzine.app`. For manual local builds,
set `ZINE_API_BASE_URL` in `Configuration/Local.xcconfig` and add the HTTP allowance
for that specific host:

```xcconfig
ZINE_API_BASE_URL = http:/$()/localhost:8770
INFOPLIST_PREPROCESSOR_DEFINITIONS = $(inherited) ZINE_ALLOW_INSECURE_LOCAL_API=1 ZINE_ATS_EXCEPTION_DOMAIN=localhost
```

Replace the example port with the running local Worker's port. Verify the built
API URL before manual verification writes. Production builds must omit the local
HTTP allowance to retain strict ATS in the app and extension.

Use `Configuration/Local.xcconfig.example` as a reference for intentional
configuration overrides, such as a development Clerk instance or provider app.
Its Clerk override is commented out to retain the checked-in native key. Enable
it only after replacing `pk_test_replace_me` with the real key for the intended instance.
A development Clerk instance also needs matching Worker JWKS and local data
identity as described in the local guide.

## Build

Open `ZineNative.xcodeproj`, select the `ZineNative` scheme, and run it on an
iOS 18 or newer simulator or device.

All new iOS product work, verification, and deployment belongs in this project.

After a Release build or archive, check its processed app configuration:

```sh
node scripts/check-ios-app-config.mjs '<built app>/Info.plist'
```

Run from the repository root. This catches missing iPad multitasking orientations
while preserving the existing iPhone orientations and device support.

## Tests

Select the `ZineNative` scheme in Xcode and use Product → Test to run
`ZineNativeTests`. These tests are separate from the root JavaScript test command.

On a simulator borrowed from the [shared pool](../../docs/simulators.md), which gives
you `SIMULATOR_UUID` as `$ZINE_SIMULATOR_UDID`:

```sh
xcodebuild -project apps/ios/ZineNative.xcodeproj -scheme ZineNative \
  -destination 'platform=iOS Simulator,id=SIMULATOR_UUID' test
```

Run this command from the repository root.

## Run in Apple Simulator

Start the worktree stack and native app:

```sh
ZINE_DEV_HOST=localhost bun run dev:worktree
```

The command borrows an iPhone Duo from the shared pool, builds and installs the current
`ZineNative` checkout against the selected local API, launches `app.zine.native`,
and opens the device in Apple Simulator. Use computer use directly in the
Simulator app for login, taps, scrolling, and visual verification. Follow the
[verified sign-in procedure](../../docs/local-development.md#sign-in-directly-in-apple-simulator):
retrieve allowlisted Bitwarden credentials with `secretsctl` and use the native
`setValue` action on the current settable Clerk fields. Generic typing and paste
are not proof that credential entry worked.

Set `ZINE_SKIP_IOS_BUILD=1` to relaunch an already installed build; startup checks
that both the app and share extension target this worktree's local API.

To build and launch against an already running local stack:

```sh
ZINE_LOCAL_API_URL=http://localhost:WORKER_PORT bun run ios:simulator
```

This workflow requires macOS, Xcode command-line tools, and the Node 22 version
pinned by the repository. Use only the shared simulator pool.
Stopping the stack stops its services and any in-progress native build; the
Simulator remains available for inspection.

## Reader routing fixture

For deterministic screenshot tests only (not manual runtime verification), after building and installing a Debug app, launch with `-screenshot-fixtures`
and `-screenshot-reader-routing-fixtures` to exercise Library → bookmark detail →
Read in Zine with Substack, custom-domain Substack, and regular web articles.
This uses the real navigation and reader views with synthetic article responses;
it does not verify authentication or production article extraction.

## Design system

The native color palette, semantic roles, usage rules, exceptions, and
verification expectations are documented in [`DESIGN_SYSTEM.md`](DESIGN_SYSTEM.md).
Use `ZineNative/Core/ZineTheme.swift` rather than introducing view-local palette
values.

## Share extension

The `ZineShareExtension` target appears as Zine in the iOS share sheet for web
links. It loads a preview from the new API (`ZINE_NEXT_API_BASE_URL`, `POST /v1/saves/preview`;
production by default) and lets the user save the link with `POST /v1/saves` without opening the
full app. The in-app Add Bookmark sheet uses the same client. A Debug build pointed at a loopback
`apps/api` copy uses `ZINE_NEXT_API_LOCAL_TOKEN` there, by the same rule as the app.

The app and extension share the Clerk session through the
`app.zine.native` keychain access group. A user who is not signed in is prompted
to open Zine and sign in before trying the share action again. The share modal
loads the user’s existing tags and supports selecting or creating tags before
saving the bookmark.

## Native CLI development and testing

Start with [the developer quickstart](../../docs/native-cli-development.md) for the
headless edit/test loop, Simulator integration, and adding regression coverage.

See [the first native agent experiment](../../docs/native-agent-experiment.md) for
shared desktop tests, deterministic offline scenarios, and explicitly enabled
Simulator commands against the authenticated local app.
See [workflow coverage and commands](../../docs/native-agent-workflows.md) for the expanded CLI.

Local manual verification uses real Clerk login and sanitized local D1/R2. See [the authenticated local workflow](../../docs/local-development.md). `dev:worktree` passes its selected local API URL as a build setting, overriding production defaults.

## Performance measurements

New Home and the new bookmark page are timed by `NextPerf`
(`ZineNative/Core/NextAPI/NextPerf.swift`). It always emits signposts (subsystem
`app.zine.native`, category `perf`, visible in Instruments' Points of Interest /
os_signpost lanes). Launched with `-next-perf-log` it also prints one line per
interval or event, `NEXTPERF <name> <ms> <detail> t=<ms since process start> thread=<main|bg>`,
to stdout and the unified log, and counts main-thread hitches
(`NextPerfFrames`, a display link). Without the flag nothing is printed.

| Name                                       | From → to                                                                                           |
| ------------------------------------------ | --------------------------------------------------------------------------------------------------- |
| `launch.app-init`                          | process start → `ZineNativeApp.init`                                                                |
| `launch.home.first-content`                | process start → first frame with Home's "All" cards                                                 |
| `launch.home.loaded`                       | process start → "All" and its neighbour loaded, no picture loading                                  |
| `home.filter` / `home.filter.settled`      | selection change (pill tap or swipe past the midpoint) → that page's cards drawn / pager at rest    |
| `bookmark.open.shell` / `.first` / `.full` | card tapped → page on screen / item's content drawn / item re-read, siblings, colour, pictures done |
| `back.home` / `back.transition`            | Back → Home appears / the page has gone                                                             |
| `bookmark.toggle.ui` / `.server`           | bookmark or finished tapped → toggle drawn / the server accepted the change (its 2xx)               |
| `bookmark.tint.applied`, `tint.read`       | card tapped → page colour set (`first-frame=1`: known when the page was made); the colour's read    |
| `api`                                      | one `/v1` request: path, status, bytes, `token` wait, `dup=inflight/recent/no`                      |
| `visit.requests`                           | `/v1` requests (and duplicates) made while a screen was shown                                       |
| `image`, `image.process`, `image.decode`   | one picture: `cache=memory/disk/network`, total ms, target vs output pixels; the resize; the decode |
| `bookmark.hero.picture.first` / `.full`    | tap → artwork appears (`shown=picture/standin/placeholder`) / at its own size; also `hero.avatar`   |
| `home.elements`, `bookmark.layout`         | each computation of Home's page elements / the bookmark page's layout                               |
| `hitch`, `hitches`                         | a frame gap over 50 ms; per driver step, count and worst gap of gaps over 1.5 frames                |

The perf fixture (`-next-perf-fixture`, Debug only, `NextPerfFixture.swift`) serves a
production-sized account from the in-process fixture server: 160 open saves, 24 in the
inbox, an edition with six sections, real-sized JPEGs, paging, items with chapters, links,
people and notes. `-next-fixture-latency-ms <ms>` delays every API answer (300 by default)
and `-next-fixture-image-latency-ms <ms>` every picture (0 by default).
`-next-perf-drive` runs a scripted journey (scroll Home, swipe and tap the filters, open
three cards with Back between them and one again, flip the toggles) and ends with
`NEXTPERF driver.done`. The drive moves scroll views programmatically, so it measures
rendering and loading, not touch handling.

Measure an optimised build. The fixtures are compiled only into Debug, so build Debug with
optimisation on (and fixture-only API hosts, so nothing can reach production), install it and run
the drive, from the repository root:

```sh
export DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer ZINE_PERF_SIMULATOR=<simulator UDID>
xcodebuild -project apps/ios/ZineNative.xcodeproj -scheme ZineNative -configuration Debug \
  -destination "platform=iOS Simulator,id=$ZINE_PERF_SIMULATOR" -derivedDataPath /tmp/zine-perf-dd \
  SWIFT_OPTIMIZATION_LEVEL=-O SWIFT_COMPILATION_MODE=wholemodule GCC_OPTIMIZATION_LEVEL=s \
  ENABLE_DEBUG_DYLIB=NO ZINE_API_BASE_URL=https://perf-legacy.invalid \
  ZINE_NEXT_API_BASE_URL=https://perf-next.invalid build
xcrun simctl install "$ZINE_PERF_SIMULATOR" "/tmp/zine-perf-dd/Build/Products/Debug-iphonesimulator/Zine Native.app"
mkdir -p /tmp/zine-perf
for lat in 0 150 600; do for i in 1 2 3 4 5; do
  python3 apps/ios/scripts/next-perf-run.py /tmp/zine-perf/cold-$lat-$i.log $lat $lat --cold
  python3 apps/ios/scripts/next-perf-run.py /tmp/zine-perf/warm-$lat-$i.log $lat $lat --no-drive
done; done
python3 apps/ios/scripts/next-perf-summary.py /tmp/zine-perf
```

`cold` runs start without the image disk cache (and without the bookmark page's kept items and
page colours) and run the drive; `warm` runs are the
relaunch that follows, with whatever the previous run left on disk. A drive run without
`--cold` (name its log `warmdrive-<latency>-<n>.log`) opens every bookmark page from what an
earlier run kept. The summary prints the
median and worst of every interval per latency, requests per screen visit, and picture
cache hits by phase. For a single look, launch with `--console-pty` and the same arguments,
or stream the unified log: `xcrun simctl spawn <udid> log stream --predicate 'subsystem == "app.zine.native" AND category == "perf"'`.

The bookmark page opens on what is already known: a Home card hands over its data
(`NextCardItem.seed` → `NextItem(preview:)`), and `NextItemCache` (per signed-in user, memory
plus a file under Caches, cleared on sign-out) keeps item details and "More from" lists, so a
page opened again shows at once and is read again quietly. A change made on the page goes into
the cache at once and no older read can undo it. Page colours are kept by picture address
(`NextBookmarkTintReader`). For Home: `NextItemCache.forUser(userID).prefetch(ids:using:)` warms
details of cards likely to be opened, and `NextBookmarkTintReader.prewarm(_:)` their colours.

## Immersive reader

The reader shows its top controls on entry and whenever it is at the beginning.
The article header starts below those controls. The document itself scrolls
through the top and bottom screen edges; header clearance scrolls away with it.
Away from the top, a single tap on ordinary content toggles the controls;
sustained upward scrolling reveals them and downward scrolling hides them.
Links and WebKit text selection keep their native interactions. VoiceOver keeps
the controls available, and Reduce Motion disables the chrome transition.
Appearance and tagging use native sheets. A settled scroll to the bottom reveals
both control bars without changing completion state. The bottom tag, links, and
completion controls share the top controls’ scroll and tap visibility. The
completion control updates the article directly with optimistic feedback and a
retry alert if persistence fails. Completion remains reversible from the same
control and the More menu. The reader adds no end-of-article footer or divider;
publisher-provided body content remains intact.

Appearance persists in local preferences (System, Charter, or Georgia, plus text
scale) and combines with Dynamic Type. Legacy size presets migrate on first use.
Changing appearance updates CSS in place instead of reloading the article.

Reading positions are local to the account and device, stored as protected
`.json.position` files alongside the article cache. A content hash, text-node
index, character offset, text quote, and viewport position restore the passage
across font reflow and late image layout. An incompatible document falls back to
its saved fraction. Existing queued server progress and save-and-complete behavior
remain unchanged. The reader's own script runs in a separate `WKContentWorld`;
article JavaScript remains disabled and the restrictive content policy remains.

The routing fixture above now includes a long synthetic article, a source link,
and local tag/completion responses. Its reading position persists in a separate
fixture account cache. Use `-screenshot-light-mode` or `-screenshot-dark-mode` for
explicit appearance coverage. These fixtures do not establish production API or
authentication health.

Focused reader checks:

```sh
xcodebuild -project apps/ios/ZineNative.xcodeproj -scheme ZineNative \
  -destination 'platform=iOS Simulator,id=SIMULATOR_UUID' \
  -parallel-testing-enabled NO \
  -only-testing:ZineNativeTests/ArticleReaderTests \
  -only-testing:ZineNativeTests/ArticleReaderWebTests \
  -only-testing:ZineNativeTests/ZineThemeTests test
```

The reader’s Links control opens a sheet of unique web destinations from the article body, in article order, with linked text, surrounding context, and domain. Each row can save its destination to Zine and fills the bookmark immediately, rolling back with retry feedback if the request fails. Successful saves refresh Home and Library through the app’s bookmark-save event. It excludes direct media/assets, downloads, same-article anchors, and navigation regions, and opens destinations using the system URL handler. No preview metadata is fetched.

### Inbox mutation fixture

A Debug build launched with `-screenshot-inbox-mutations-fixture` opens the real
Home/Inbox shell with two synthetic podcast items, an isolated temporary cache,
and a fixture-only URLSession transport. Use **Rebuild shell**, open Inbox, archive
an item, and return Home to exercise shared session lifetime and preview membership.
The fixture makes no Clerk or production requests and is not authenticated runtime
verification. Restart the fixture app to reset its synthetic archive state.

## Jump Back In widget

`ZineWidgetExtension` provides medium and large Home Screen widgets with recently
opened bookmarks in condensed horizontal cards. Medium shows up to four entries
in two rows; large shows up to six in three rows, both in two columns. Its items are a projection of `HomeStore`'s
Jump Back In section, including its ordering, complete-row cropping, optimistic
updates, completion/archive/removal exclusions, rollback, and older-history refill.
Accessibility text sizes use one column with up to two or three entries respectively.
The widget has no heading or disclosure icon. Zine supplies a clear container background;
iOS still controls the outer container in Default/Dark appearances. Home Screen
Clear/Tinted appearances use the system glass and omit solid card fills.

The authenticated app writes presentation metadata and small cached thumbnails
into the `group.app.zine.native` App Group and requests a WidgetKit reload when
the snapshot changes. The extension makes no authenticated API requests and
receives no Clerk tokens. iOS schedules widget rendering; it may delay a requested
refresh. Changes on another device appear after this app refreshes. Sign-out and
account/API-environment switches clear the shared snapshot.

A tile opens the item where it lives, except an article, which opens its page in Zine
(a Substack post with a `substack.com` link opens in Substack). `JumpBackInWidgetItem.nativeLink`
picks the link when the app writes the snapshot. An https link is an `OpenInAppIntent` button,
which iOS hands to the app that claims it without showing Zine. A Kindle book uses
`NextKindle.webURL`, which brings the Kindle app forward but does not open the book there. iOS refuses
custom schemes from a widget, so such a link is a `zine://widget/open` link that Zine passes on at once.
Either way the tap waits in `WidgetOpenOutbox` (the extension has no sign-in) and the app
sends it as an open from `widget`, with the time of the tap, when it next runs.

Other tiles have a scoped `zine://widget/bookmark` link. The app waits for sign-in,
checks the account and API environment, then fetches that bookmark through the
existing REST client. Articles resume in the normal bookmark reader. Unavailable
bookmarks show a recoverable error. Tapping unused widget space opens Home.

For device signing, enable the App Group for both `app.zine.native` and
`app.zine.native.widgets` in the Apple developer account and regenerate their
provisioning profiles. The share extension does not use this group. The widget
is embedded by the canonical app target; no separate installation is required.
After installation, open Zine, then add **Zine → Jump Back In** from the Home
Screen widget gallery.

Focused widget checks:

```sh
bun run test:native:core
xcodebuild -project apps/ios/ZineNative.xcodeproj -scheme ZineNative \
  -destination 'platform=iOS Simulator,id=SIMULATOR_UUID' \
  -only-testing:ZineNativeTests/JumpBackInWidgetPublisherTests test
```

### Custom widget backgrounds

In Zine, open **Settings → Appearance → Widget backgrounds**, add a named color
with the system color picker (including its sRGB hex input), and Save. Touch and
hold a widget, choose **Edit Widget → Background**, then choose Clear, Automatic,
or a saved color. Each widget stores its own selection. Editing a saved color
updates widgets using that color; deleting it falls back to Automatic. Saved
colors are device preferences shared through the App Group, separate from the
account-scoped bookmark snapshot, and remain available after sign-out.

Custom backgrounds use an opaque sRGB fill with black or white foreground text,
chosen for at least 4.5:1 WCAG contrast. Solid card fills are removed on custom
backgrounds so all labels use that contrast. Clear/Tinted Home Screen appearances
use iOS's own rendering; use Default to display your custom background color.
The `zine://widget/appearance` link also opens these device-only preferences.

## Usage history, alerts and diagnostics

The app's half of the observability and analytics plan (API side: `apps/api/docs/activity.md`
and `apps/api/docs/observability.md`).

- **Usage events** (`Core/NextAPI/NextActivity.swift`, `NextActivityLog.swift`): `session_started`
  (cold launch, and back after 30 minutes away), `screen_viewed`, `item_shown` (a card at least half
  on screen for a second, once per item per surface per local day), `item_progressed` (25, 50 and 90
  percent in the reader) and `search_run` (mode, result count, opened position; never the words).
  `NextActivityRecorder` keeps them in Application Support (`NextActivity/<user>.json`, at most
  2,000) and sends batches of 100 to `POST /v1/activity` every 30 seconds, at launch and when the
  app goes to the background. A batch stays on no connection, 401, 429 and 5xx, and is dropped on
  any other 4xx. Saves, Inbox triage, archives and finishes are recorded by the API itself.
- **Opens** carry where they happened (`NextOpenContext`: surface, section, position, edition,
  destination) as the body of `POST /v1/items/{id}/opened`. A screen sets `nextOpenOrigin` (Home
  cards through `NextCardSourceID.origin` and `NextBookmarkRoute.origin`); the button adds the
  destination (`reader`, `platform`, `safari`).
- Nothing is recorded signed out, in previews or in screenshot fixtures (`ZineAppDelegate.isFixture`).
- **Push** (admins only): Settings > Alerts asks for permission (never at launch). The APNs token goes to
  `POST /v1/devices` on each signed-in launch (`sandbox` for Debug, `production` for Release) and
  is deleted before sign-out. The entitlement is `aps-environment = $(ZINE_APS_ENVIRONMENT)`,
  `development` for Debug and `production` for Release; the App Store profile already includes
  push. A notification's `zine://status` link opens Settings > Status.
- **Status** (`GET /v1/status`) and **Your stats** (`GET /v1/stats`) are in Settings > Insights.
- **Admins only**: Settings > Insights (Your stats, Status, Alerts), push permission and device
  registration, and `zine://status` are for admins. `ZineAdmin` reads `admin` from `GET /v1/me`
  once after sign-in and keeps it for the session; a missing field or an error means not admin.
  Usage events still record for everyone; they feed the admin web view (apps/api/docs/admin.md).
- **MetricKit**: `ZineDiagnostics` keeps 30 days of crashes, hangs, CPU and disk exceptions and
  launch and hang times on the device and shows them on Status. Nothing is uploaded yet.
