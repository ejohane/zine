# Simulators and filming on Erik's Mac

Every agent shares three iPhone Duo simulators: `Zine Pool 1`, `Zine Pool 2` and
`Zine Pool 3`. iPhone Duo is the only device Erik uses, so it is the only one to
build for, test on and film.

## Rules

- Borrow a simulator with `scripts/sim-pool run`. Never create, clone, erase or
  delete one for a task, and never boot one outside the pool.
- Drive the app with a UI test and record it from the command line. Do not use the
  Claude desktop app's simulator panel tools: they ask Erik for approval each time
  they meet a simulator. The same goes for desktop computer use, unless Erik asks.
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

## Film a change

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

The film shows the Duo closed. Opening the hinge has no command-line control, so an
open-Duo film needs Erik's approval in the desktop app; ask him first. Then set
`ZINE_FILM_DISPLAY=3` to record the inner screen.

## Set up the pool

Only on a new Mac, or if a pool simulator is missing: `scripts/sim-pool setup`
creates what is missing, up to three, on iOS 27.2.
