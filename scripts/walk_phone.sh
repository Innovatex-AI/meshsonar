#!/usr/bin/env bash
# Taps every item of the app on one simulator or emulator and keeps the log and the pictures.
#   scripts/walk_phone.sh ios <simulator udid> <out folder> [areas] [minutes per area]
#   scripts/walk_phone.sh android <emulator serial> <out folder> [areas] [minutes per area]
# Areas: "all" (default), "setup" (the first set-up pages, needs a phone without the app) or a comma list; see _every in
# integration_test/crawl_test.dart. Location, notifications and the camera are allowed for the app, so the location
# buttons work. With LATE=1 (default) delete, reset and disconnect are pressed too: the radio is simulated, the account made up, and
# nothing but reads reaches the server. SEEN="<log> <log>" leaves out the pages those walks worked, for a walk that goes on.
# PRESSED="<log> <log>" opens every page again but leaves out the switches, links and choices those walks pressed, for a second walk
# after the walker learned something new. Runs by itself for hours: start it with nohup.
set -uo pipefail
KIND=$1 ID=$2 OUT=$3 AREAS=${4:-all} MIN=${5:-30} APP=com.meshsonar.app
cd "$(dirname "$0")/.."
mkdir -p "$OUT"
LOG="$OUT/walk.txt"
grant() { # until the app is there and the permissions took
  for _ in $(seq 1 400); do
    if [ "$KIND" = ios ]; then
      if xcrun simctl get_app_container "$ID" $APP >/dev/null 2>&1; then
        for s in location-always camera; do xcrun simctl privacy "$ID" grant $s $APP; done
        xcrun simctl location "$ID" set 39.9612,-82.9988
        return
      fi
    elif adb -s "$ID" shell pm path $APP 2>/dev/null | grep -q package; then
      for p in ACCESS_FINE_LOCATION ACCESS_COARSE_LOCATION POST_NOTIFICATIONS CAMERA BLUETOOTH_SCAN BLUETOOTH_CONNECT; do adb -s "$ID" shell pm grant $APP android.permission.$p 2>/dev/null; done
      adb -s "$ID" emu geo fix -82.9988 39.9612 >/dev/null 2>&1
      return
    fi
    sleep 1
  done
}
picture() {
  if [ "$KIND" = ios ]; then xcrun simctl io "$ID" screenshot --type=jpeg "$1" >/dev/null 2>&1; else adb -s "$ID" exec-out screencap -p >"${1%.jpg}.png"; fi
}
pressed64() {
  [ $# -eq 0 ] || cat "$@" | python3 -c '
import base64, json, sys
out = set()
for l in sys.stdin:
    if "ITEM {" in l:
        try: d = json.loads(l[l.index("ITEM {") + 5:])
        except ValueError: continue
        if d["result"] in ("nothing", "painted", "outside") or d["result"] == "changed" and (d["kind"] == "switch" or d["in"].startswith(("AppSwitchTile", "ChoiceChip", "FilterChip"))): out.add(d["screen"] + "|" + d["id"])
print(base64.b64encode("\n".join(sorted(out)).encode()).decode(), end="")'
}
# The page a log ends on may be half done, and so is one the time ran out on: they are worked again.
seen64() {
  [ $# -eq 0 ] || cat "$@" | python3 -c '
import base64, json, sys
pages, short = [], set()
for l in sys.stdin:
    if "ITEM {" in l:
        try: d = json.loads(l[l.index("ITEM {") + 5:])
        except ValueError: continue
        if d["result"] == "unworked": short.add(d["screen"])
        if len(d["path"]) > 1 and d["result"] not in ("unreached", "tripped") and not d.get("late") and d["screen"] != "Shell ": pages.append(d["screen"])
last = pages[-1:]
print(base64.b64encode("\n".join(sorted(set(pages) - set(last) - short)).encode()).decode(), end="")'
}
# The areas of a run that never came to their end, and how often each was the one a run broke or stopped in.
left() {
  python3 - "$LOG" <<'PY'
import re, sys
areas, run, done, tries = [], [], set(), {}  # run: the areas the run at hand has yet to end
for l in [*open(sys.argv[1], errors="replace"), "CRAWL_AREAS -"]:
    if m := re.search(r"CRAWL_AREAS (\S+)", l):
        if run: tries[run[0]] = tries.get(run[0], 0) + 1
        run = m[1].split(",")
        areas = areas or run
    elif m := re.search(r"CRAWL_DONE (\S+)", l):
        done.add(m[1])
        run = [a for a in run if a != m[1]]
print(",".join(a for a in areas if a not in done and tries.get(a, 0) < 2), end="")
PY
}
# One page that breaks the app, or the time limit, ends a run: the app starts again for the areas left. An area that stopped two runs is
# left out and listed at the end.
# shellcheck disable=SC2086
PRESSED64=$(pressed64 ${PRESSED:-})
for RUN in 1 2 3 4 5 6; do
  grant &
  # shellcheck disable=SC2086
  SEEN64=$(seen64 ${SEEN:-} $([ "$RUN" -gt 1 ] && echo "$LOG"))
  flutter test --no-pub -d "$ID" integration_test/crawl_test.dart --dart-define=CRAWL_ROOT="$AREAS" --dart-define=CRAWL_MINUTES="$MIN" --dart-define=CRAWL_LATE="${LATE:-1}" --dart-define=CRAWL_SEEN="$SEEN64" --dart-define=CRAWL_PRESSED="$PRESSED64" 2>&1 |
    while IFS= read -r l; do
      printf '%s\n' "$l" >>"$LOG"
      case "$l" in *"SCREEN "*) picture "$OUT/${l##*SCREEN }.jpg" ;; esac
    done
  AREAS=$(left)
  [ -n "$AREAS" ] || break
  echo "RUN_AGAIN $(date -u +%H:%M) $AREAS" >>"$LOG"
done
echo "WALK_ENDED $(date -u +%H:%M)" >>"$LOG"
