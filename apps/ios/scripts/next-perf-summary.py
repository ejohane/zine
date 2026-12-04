#!/usr/bin/env python3
"""Summarise the NEXTPERF logs of `next-perf-run.py` (see apps/ios/README.md, "Performance
measurements"): median / worst (n) of every interval per latency, requests per screen visit,
picture cache hits by phase of the drive.

usage: next-perf-summary.py <dir with cold-<latency>-<n>.log and warm-<latency>-<n>.log>

Labels: bookmark visits are `inbox` (an inbox card), `save`, `save2` (first visits), `reopen`
(the first save again) and `toggle-page`; Home filter changes are `swipe` or `tap`. Picture
segments: `home.first` (first Home), `home.scroll`, `pager`, `bookmark.first`,
`bookmark.reopen`, `home.back` (Home after Back), `home.relaunch` (the warm launch).
"""
import glob, os, re, statistics, sys
from collections import defaultdict

root = sys.argv[1]
LINE = re.compile(r"NEXTPERF (\S+) (-?[\d.]+) ?(.*?) t=(\d+) thread=(\w+)")


def parse(path):
    out = []
    for raw in open(path, errors="replace"):
        m = LINE.search(raw)
        if m:
            name, ms, detail, t, thread = m.groups()
            kv = dict(p.split("=", 1) for p in detail.split() if "=" in p)
            out.append((name, float(ms), detail, kv, int(t), thread))
    return out


def stats(values):
    if not values:
        return "-"
    return f"{statistics.median(values):.0f} / {max(values):.0f} (n={len(values)})"


results = defaultdict(lambda: defaultdict(list))  # latency -> metric -> values
images = defaultdict(lambda: defaultdict(lambda: defaultdict(int)))  # lat -> segment -> counter
process_ms = defaultdict(lambda: defaultdict(list))
requests = defaultdict(lambda: defaultdict(list))

for path in sorted(glob.glob(os.path.join(root, "*.log"))):
    kind, lat, _ = os.path.basename(path)[:-4].split("-")
    events = parse(path)
    segment = "home.first" if kind == "cold" else "home.relaunch"
    phase = "scroll"
    opens = 0
    for name, ms, detail, kv, t, thread in events:
        R = results[lat]
        key = lambda m: f"{kind}:{m}"
        if name.startswith("launch."):
            R[key(name)].append(ms)
        elif name == "hitches":
            w = kv["window"]
            R[f"hitch-worst:{w.rstrip('0123456789.')}"].append(ms)
            R[f"hitch-count:{w.rstrip('0123456789.')}"].append(float(kv["count"]))
            if w == "launch":
                segment = "home.scroll"
            if w == "home.scroll.up":
                phase = "swipe"
                segment = "pager"
            if w == "pager.swipes":
                phase = "tap"
            if w.startswith("bookmark.open"):
                segment = "home.back"
            if w.startswith("bookmark.back"):
                segment = "bookmark"
        elif name in ("home.filter", "home.filter.settled"):
            R[f"{name}:{phase}"].append(ms)
        elif name.startswith("bookmark.open"):
            if name == "bookmark.open.shell":
                opens += 1
                segment = {4: "bookmark.reopen", 5: "bookmark.toggle-page"}.get(opens, "bookmark.first")
            label = {1: "inbox", 2: "save", 3: "save2", 4: "reopen", 5: "toggle-page"}.get(opens, "?")
            R[f"{name}:{label}"].append(ms)
            R[f"{name}:all-first"].append(ms) if opens in (1, 2, 3) else None
        elif name in ("back.home", "back.transition", "tint.read"):
            R[f"{name}:{kv.get('cache', '')}"].append(ms)
        elif name == "bookmark.tint.applied":
            R[f"{name}:{kv['cache']}"].append(ms)
        elif name.startswith("bookmark.toggle"):
            R[f"{name}:{kv['toggle']}"].append(ms)
        elif name == "visit.requests":
            requests[lat][f"{kind}:{kv['screen']}"].append((ms, float(kv["duplicates"])))
        elif name == "api":
            R[f"api-ms:{kind}"].append(ms)
            R[f"api-token:{kind}"].append(float(kv.get("token", 0)))
            if kv.get("dup") != "no":
                R["api-dup"].append(1)
        elif name == "image":
            images[lat][segment][kv["cache"]] += 1
            process_ms[lat][f"image-total:{kv['cache']}"].append(ms)
            tw, th = map(int, kv["target"].split("x"))
            images[lat][segment]["targetpx"] += tw * th
            if kv["cache"] != "memory":
                # The picture a view was handed against the pixels it shows, for loads that
                # decoded (memory hits excluded).
                ow, oh = map(int, kv["out"].split("x"))
                images[lat][segment]["loaded_outpx"] += ow * oh
                images[lat][segment]["loaded_targetpx"] += tw * th
        elif name == "image.decode":
            # Pixels made by the decoder: the whole picture before decode-time thumbnailing
            # (`thumb=0`, resized after by `image.process`), the shown size with it (`thumb=1`).
            iw, ih = map(int, kv["px"].split("x"))
            process_ms[lat]["decode"].append(ms)
            images[lat][segment]["decodedpx"] += iw * ih
            images[lat][segment]["decode_ms"] += ms
        elif name == "image.process":
            process_ms[lat]["process"].append(ms)
            images[lat][segment]["process_ms"] += ms
        elif name.startswith("bookmark.hero."):
            # What the bookmark page's artwork / avatar drew when it appeared, and when the
            # picture was drawn, from the card tap.
            label = {1: "inbox", 2: "save", 3: "save2", 4: "reopen", 5: "toggle-page"}.get(opens, "?")
            if name.endswith(".first"):
                R[f"{name}:{kv.get('shown', '?')}"].append(ms)
            else:
                R[f"{name}:{label}"].append(ms)
        elif name == "image.cancelled":
            images[lat][segment]["cancelled"] += 1
        elif name == "home.elements":
            R["home.elements"].append(ms)
            R["home.elements.count"].append(1)
        elif name == "bookmark.layout":
            R["bookmark.layout"].append(ms)

for lat in sorted(results, key=int):
    print(f"\n## latency {lat} ms")
    for metric in sorted(results[lat]):
        print(f"  {metric:45s} {stats(results[lat][metric])}")
    print("  requests per visit (median count / median duplicates):")
    for screen, vals in sorted(requests[lat].items()):
        print(f"    {screen:30s} {statistics.median(v[0] for v in vals):.0f} / {statistics.median(v[1] for v in vals):.0f}  max {max(v[0] for v in vals):.0f}")
    print("  images by segment (all runs summed):")
    for seg, c in images[lat].items():
        ratio = c["decodedpx"] / c["targetpx"] if c["targetpx"] else 0
        out = c["loaded_outpx"] / c["loaded_targetpx"] if c["loaded_targetpx"] else 0
        print(f"    {seg:18s} memory={c['memory']} disk={c['disk']} network={c['network']} cancelled={c['cancelled']} decodedpx/targetpx={ratio:.1f} out/target(loaded)={out:.2f} decode_ms_total={c['decode_ms']:.0f} process_ms_total={c['process_ms']:.0f}")
    for m, v in sorted(process_ms[lat].items()):
        print(f"  {m:45s} {stats(v)}")
