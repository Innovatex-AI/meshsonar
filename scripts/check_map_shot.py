#!/usr/bin/env python3
"""Blank-map detector for release screenshots (used by scripts/upload_gate.sh).

  python3 scripts/check_map_shot.py <image> [<image> ...]

For each image: crop the middle 60% (drops status bar, nav bar and side chrome), downscale to 200 px wide, then measure
  stddev    luminance standard deviation (0-255)
  colours   distinct colours after quantising each channel to 32 levels
  top%      share of pixels taken by the single most common quantised colour
BLANK when stddev < MIN_STDDEV, colours < MIN_COLOURS or top% > MAX_TOP_SHARE. A flat graphite map with a few UI pills is
blank; real tiles (roads, labels, water, coverage hexes) pass. Exit 0 only when every image passes.
"""
import sys

MIN_STDDEV = 8.0
MIN_COLOURS = 12
MAX_TOP_SHARE = 92.0
LEVELS = 32  # per channel
WIDTH = 200

try:
    from PIL import Image
except ImportError:
    print("check_map_shot.py needs Pillow: run `python3 -m pip install --user pillow`, then re-run the gate.")
    sys.exit(2)


def measure(path):
    im = Image.open(path).convert("RGB")
    w, h = im.size
    im = im.crop((int(w * 0.2), int(h * 0.2), int(w * 0.8), int(h * 0.8)))
    cw, ch = im.size
    im = im.resize((WIDTH, max(1, round(ch * WIDTH / cw))), Image.BILINEAR)
    px = list(im.get_flattened_data() if hasattr(im, "get_flattened_data") else im.getdata())
    n = len(px)
    lum = [0.299 * r + 0.587 * g + 0.114 * b for r, g, b in px]
    mean = sum(lum) / n
    std = (sum((v - mean) ** 2 for v in lum) / n) ** 0.5
    step = 256 // LEVELS
    counts = {}
    for r, g, b in px:
        k = (r // step, g // step, b // step)
        counts[k] = counts.get(k, 0) + 1
    top = max(counts.values()) * 100.0 / n
    return std, len(counts), top


def main(paths):
    if not paths:
        print(__doc__)
        return 2
    bad = 0
    for p in paths:
        try:
            std, colours, top = measure(p)
        except Exception as e:  # unreadable image counts as a failure
            print(f"BLANK  {p}: cannot read image ({e})")
            bad += 1
            continue
        why = []
        if std < MIN_STDDEV:
            why.append(f"stddev<{MIN_STDDEV:g}")
        if colours < MIN_COLOURS:
            why.append(f"colours<{MIN_COLOURS}")
        if top > MAX_TOP_SHARE:
            why.append(f"top%>{MAX_TOP_SHARE:g}")
        verdict = "BLANK " if why else "OK    "
        print(f"{verdict} {p}: stddev={std:.1f} colours={colours} top%={top:.1f}" + (f"  ({', '.join(why)})" if why else ""))
        bad += bool(why)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
