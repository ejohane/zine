# Simulators and filming on Erik's Mac

Every agent shares three iPhone Duo simulators: `Zine Pool 1`, `Zine Pool 2` and
`Zine Pool 3`. iPhone Duo is the only device Erik uses, so it is the only one to
build for, test on and film.

## Rules

- Borrow a simulator with `scripts/sim-pool run`. Never create, clone, erase or
  delete one for a task, and never boot one outside the pool.
- Drive the app with a UI test and record it from the command line. Do not use the
  Claude desktop app's simulator panel tools: they ask Erik for approval each time
  they meet a new simulator. The one exception is opening the hinge, below. Leave
  desktop computer use alone too, unless Erik asks.
- Build before you borrow, and return the simulator as soon as you have what you need.
- Keep build output in the worktree with `-derivedDataPath .local-data/<name>`, so it
  goes away with the worktree. Without that flag, Xcode adds a new folder to
  `~/Library/Developer/Xcode/DerivedData` for every checkout and never removes it.

## Borrow a simulator

```sh
scripts/sim-pool run -- COMMAND...
scripts/sim-pool status
```

`run` takes a free simulator, boots it, sets `ZINE_SIMULATOR_UDID` and
`ZINE_SIMULATOR_NAME` for the command, then shuts it down when the command exits. If
all three are busy it waits up to 30 minutes (`--wait SECONDS` changes that). A
crashed command gives up its place by itself, so there is nothing to unlock.

Tests on a borrowed simulator:

```sh
scripts/sim-pool run -- sh -c 'xcodebuild test \
  -project apps/ios/ZineNative.xcodeproj -scheme ZineNative \
  -destination "platform=iOS Simulator,id=$ZINE_SIMULATOR_UDID" \
  -parallel-testing-enabled NO -derivedDataPath .local-data/ios-tests'
```

`-parallel-testing-enabled NO` matters: otherwise Xcode clones the simulator.

`bun run dev:worktree` borrows one by itself and keeps it until you stop the stack.

## Sign in

Debug fixtures need no account; use one when it can show the change. When the change
needs a real account, the three pool simulators are already signed in to Zine's test
account. Install a Debug build over the old one, launch it with no fixture argument, and
it opens on Home. The sign-in survives a shutdown and a reinstall; uninstalling is
untested, so do not uninstall the app.

If the app shows the sign-in screen, the session has ended. This signs it in again, with a
Debug build that includes `SimulatorTestSignIn.swift`:

```sh
scripts/sim-pool run --only N -- scripts/sim-sign-in "PATH/TO/Zine Native.app"
```

It fails with Clerk's reason if that did not work, and leaves a simulator that is already
signed in as it is. It creates the account on first use and submits Clerk's test code to
the live sign-in service. If your own rules do not let you do that, give Erik the exact
command to run in Terminal and carry on with a simulator that is still signed in.

- An ordinary build talks to production, so what you save there is real data in the test
  account. Never use this account to change anything shared with other people.
- The account itself is empty. To see the app with real content, use the copy of Erik's
  library below; the account is then only what gets the app past the sign-in screen.
- The account is a random `+clerk_test` address in `~/.zine/sim-test-account`. The script
  makes it up on first use, and the app creates the account. There is no password to keep.
- Anyone who knows the address can sign in to the account, so never print, commit or film
  it, and keep nothing private in the account.
- This depends on Clerk's test mode, which Erik chose to leave on for the production
  instance on Dec 24, 2026. If sign-in starts failing with a wrong code, check that first:
  `auth_config.test_mode` in `https://clerk.myzine.app/v1/environment?_is_native=1`.

## Show real content

Erik wants to judge changes in the full app with his real library, not a demo. Unless a
change is about an empty or first-run state, film and check it this way:

```sh
scripts/sim-real-data sh -c 'scripts/sim-film "$ZINE_APP" .local-data/MyFilm.swift .local-data/my-film.mp4'
```

`scripts/sim-real-data` serves a cleaned copy of last night's production backup from the
Mac, builds the app against it as `$ZINE_APP`, runs the command, and stops the copy. Leave
fixture arguments out of the UI test.

- Everything the app opens, saves, finishes or deletes goes to that copy,
  which starts clean on every run. Production is only read, through the nightly backup.
- Search by meaning does not answer there, so the Search page's "Related" list never shows.
- The copy is shared by every checkout, in `~/.zine/real-data`. It refreshes when it is
  about a day old and `CLOUDFLARE_API_TOKEN` is set; without the token the last copy is used.
- The copy stands still: it shows who Erik follows, but no new posts or episodes arrive and
  AI features do not answer.
- What the app keeps on the simulator from the copy stays apart from the test account's own,
  and no usage events are sent.
- Films and screenshots now show Erik's own saves. Send them to him only, and never commit
  them or put them in a pull request: this repository is public.

## Film a change

For real content use `scripts/sim-real-data` above, which also does step 1.

1. Build the app. No simulator is needed yet:

   ```sh
   DEVELOPER_DIR=/Applications/Xcode-27.2.app/Contents/Developer xcodebuild build \
     -project apps/ios/ZineNative.xcodeproj -scheme ZineNative -configuration Debug \
     -destination 'generic/platform=iOS Simulator' -derivedDataPath .local-data/ios-film
   ```

2. Copy `scripts/fixtures/FilmExample.swift` and write the taps and swipes to show.
   Debug fixtures such as `-screenshot-next-library-fixture` need no sign-in.
3. Film it:

   ```sh
   scripts/sim-film ".local-data/ios-film/Build/Products/Debug-iphonesimulator/Zine Native.app" \
     .local-data/MyFilm.swift .local-data/my-film.mp4
   ```

4. Look at frames from the video before sending it or calling the change verified.

To film the test account instead of a fixture, leave the fixture argument out of the test.
`ZINE_FILM_SIGNED_IN=1` in front of step 3 runs `scripts/sim-sign-in` first. On the
Search tab the keyboard covers the tab bar, so tap Cancel before
changing tabs. Tap the keyboard's own keys (`app.keys["a"]`) to type there: `typeText` hides
the keyboard.

### Film the opened Duo

You never need to ask Erik first. Only the desktop app's simulator tool can move the
hinge, and Erik has already allowed it for `Zine Pool 1`, so open films always use
that one. The permission belongs to that exact simulator: never delete or replace it.

1. Run step 3 in the background with `ZINE_FILM_OPEN=1` in front.
2. When it prints a simulator UDID, call the simulator tool's `set_posture` action with
   that `device` and `state: open`. Filming starts by itself once the inner screen lights.
3. When the film is done the simulator shuts down. Nothing else needs the panel.

## Set up the pool

Only on a new Mac, or if a pool simulator is missing: `scripts/sim-pool setup`
creates what is missing, up to three, on iOS 27.2.
