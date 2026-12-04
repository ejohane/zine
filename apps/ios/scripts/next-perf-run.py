#!/usr/bin/env python3
"""One timed run of new Home and the bookmark page in the Simulator (see apps/ios/README.md,
"Performance measurements"). Launches the installed app on the perf fixture with `-next-perf-log`,
captures its NEXTPERF lines and stops it.

usage: next-perf-run.py <out.log> <api-latency-ms> <image-latency-ms> [--cold] [--no-drive] [app args...]

  --cold      remove the image disk cache, new Home's cached answers and the bookmark page's item
              and colour caches first (the fixture's generated JPEGs stay)
  --no-drive  launch only: stop once Home has fully loaded (a relaunch measurement)

Environment: ZINE_PERF_SIMULATOR (UDID, required), DEVELOPER_DIR (the Xcode to use).
Fixtures only: no sign-in, no network, nothing reaches a real account.
"""
import os
import shutil
import subprocess
import sys
import time

BUNDLE = "app.zine.native"


def main() -> None:
    udid = os.environ.get("ZINE_PERF_SIMULATOR")
    if not udid or len(sys.argv) < 4:
        sys.exit(__doc__)
    out, api, img = sys.argv[1], sys.argv[2], sys.argv[3]
    rest = sys.argv[4:]
    cold = "--cold" in rest
    drive = "--no-drive" not in rest
    extra = [a for a in rest if a not in ("--cold", "--no-drive")]

    subprocess.run(["xcrun", "simctl", "terminate", udid, BUNDLE], capture_output=True)
    time.sleep(1)
    if cold:
        data = subprocess.run(["xcrun", "simctl", "get_app_container", udid, BUNDLE, "data"],
                              capture_output=True, text=True, check=True).stdout.strip()
        shutil.rmtree(os.path.join(data, "Library", "Caches", "app.zine.native.images"), ignore_errors=True)
        # New Home's cached answers (`NextHomeCache`): a cold run starts with none.
        shutil.rmtree(os.path.join(data, "Library", "Caches", "app.zine.native.next-home"), ignore_errors=True)
        # The bookmark page's kept items and lists, and its page colours (`NextItemCache`,
        # `NextBookmarkTintReader`), so a cold run opens every page for the first time.
        shutil.rmtree(os.path.join(data, "Library", "Caches", "ZineNative"), ignore_errors=True)

    args = ["-screenshot-app-shell-fixture", "-shell-next-home", "on", "-shell-next-bookmark", "on",
            "-zine.nextBookmark.pageColour", "YES", "-screenshot-light-mode",
            "-next-perf-fixture", "-next-perf-log",
            "-next-fixture-latency-ms", api, "-next-fixture-image-latency-ms", img]
    if drive:
        args.append("-next-perf-drive")
    with open(out, "w") as log:
        proc = subprocess.Popen(
            ["xcrun", "simctl", "launch", "--console-pty", "--terminate-running-process", udid, BUNDLE]
            + args + extra, stdout=log, stderr=subprocess.STDOUT)
        deadline = time.time() + (180 if drive else 30)
        while time.time() < deadline:
            time.sleep(1)
            with open(out, errors="replace") as current:
                text = current.read()
            if "NEXTPERF driver.done" in text or (not drive and "NEXTPERF launch.home.loaded" in text):
                time.sleep(1 if drive else 3)
                break
        subprocess.run(["xcrun", "simctl", "terminate", udid, BUNDLE], capture_output=True)
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            proc.kill()
    lines = sum(1 for line in open(out, errors="replace") if "NEXTPERF" in line)
    print(f"{out}: {lines} NEXTPERF lines")


if __name__ == "__main__":
    main()
