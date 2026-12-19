#!/usr/bin/env bash
# Stops the macOS "identityservicesd quit unexpectedly" popups that iOS 27.3 beta
# Simulators cause. Apple's copy of that service (iMessage/FaceTime accounts)
# crash-loops in the 27.3 runtime; 27.2 is fine. Zine does not use the service, so
# this marks it disabled in each simulator. Nothing outside the simulators changes.
#
#   scripts/simulator-quiet-crashes.sh [udid...]         # default: every 27.3 simulator
#   scripts/simulator-quiet-crashes.sh --undo [udid...]
#
# Run it after `simctl create` and before the first `simctl boot`.
set -euo pipefail

service="com.apple.identityservicesd"
undo=0
if [[ "${1:-}" == "--undo" ]]; then
  undo=1
  shift
fi

# Prints "<udid> <state>" for each iOS 27.3 simulator, limited to any udids given.
targets="$(xcrun simctl list devices available --json | node -e '
  const wanted = process.argv.slice(1);
  const { devices } = JSON.parse(require("node:fs").readFileSync(0, "utf8"));
  for (const [runtime, list] of Object.entries(devices)) {
    if (!/\.iOS-27-3(-|$)/.test(runtime)) continue;
    for (const { udid, state } of list) {
      if (!wanted.length || wanted.includes(udid)) console.log(udid, state);
    }
  }
' "$@")"

while read -r udid state; do
  [[ -n "$udid" ]] || continue
  if [[ "$state" == "Booted" ]]; then
    if ((undo)); then
      xcrun simctl spawn "$udid" launchctl enable "user/$(id -u)/$service" </dev/null
    else
      xcrun simctl spawn "$udid" launchctl disable "user/$(id -u)/$service" </dev/null
      # Already stopped is fine: disable alone keeps it from loading again.
      xcrun simctl spawn "$udid" launchctl bootout "user/$(id -u)/$service" </dev/null 2>/dev/null || true
    fi
  else
    # launchd_sim reads this per-simulator file at boot.
    state_dir="/private/var/tmp/com.apple.CoreSimulator.SimDevice.$udid"
    plist="$state_dir/disabled.plist"
    if [[ ! -f "$plist" ]]; then
      ((undo)) && continue
      mkdir -p -m 700 "$state_dir"
      plutil -create xml1 "$plist"
    fi
    /usr/libexec/PlistBuddy -c "Delete :$service" "$plist" >/dev/null 2>&1 || true
    ((undo)) || /usr/libexec/PlistBuddy -c "Add :$service bool true" "$plist"
  fi
  if ((undo)); then
    echo "Restored $service in simulator $udid (restart it to load the service)."
  else
    echo "Disabled $service in simulator $udid."
  fi
done <<<"$targets"
