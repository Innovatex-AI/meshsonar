#!/usr/bin/env bash
# Upload gate: refuses any App Store / TestFlight / Play upload unless the screenshots for THIS build exist, were reviewed,
# and include a map shot that is not blank, and unless the core flows passed (scripts/core_flows.sh). Called by scripts/release_ios.sh --upload and scripts/build_android_release.sh
# before the build starts. There is no bypass. See docs/DEVELOPMENT.md "Upload gate".
#   scripts/upload_gate.sh [ios|android]         (version+build from pubspec.yaml; both phones when not said)
#   SHOTS_DIR=/path/to/shots scripts/upload_gate.sh
set -uo pipefail
cd "$(dirname "$0")/.."
VER=$(sed -n 's/^version: *//p' pubspec.yaml | head -1 | tr -d '[:space:]')
DIR="${SHOTS_DIR:-$HOME/MeshSonar/shots/$VER}"
DIR="${DIR%/}"
PLATFORMS="${1:-ios android}"  # which phone the upload is for; both when not said

refuse() {
  echo "UPLOAD REFUSED: $1"
  echo "What the release job must do (do it yourself; do not ask Andy):"
  echo "  1. Install build $VER on the simulator/device and take the screenshots the ask's checklist lists, including at least"
  echo "     one map screen with tiles loaded; name map shots *map*.png|jpg. Save them in $DIR/"
  echo "  2. Look at EVERY shot yourself against the ask's checklist; fix and re-shoot anything wrong."
  echo "  3. Only then write $DIR/REVIEWED.txt (after the last shot) with a line 'checklist: <path or url of the checklist>'"
  echo "     and one line per shot saying what you checked."
  echo "  4. Re-run the upload. This gate has no bypass."
  exit 1
}

echo "== upload gate for $VER: $DIR"
[ -n "$VER" ] || refuse "no version: line in pubspec.yaml"

# The core flows (location question, Start drive, radio, messages both ways, map) on the phone this upload is for, as a new
# install and as an update, for exactly this code. Written only by scripts/core_flows.sh when every flow passed.
CORE="${CORE_FLOWS_DIR:-$HOME/MeshSonar/core-flows/$VER}"
for P in $PLATFORMS; do
  F="$CORE/$P/PASSED.txt"
  [ -f "$F" ] || refuse "the core flows have not passed on $P: run scripts/core_flows.sh $P <new app> <last shipped app> ($F is missing)"
  for D in lib ios android assets pubspec.lock; do
    grep -qx "$D $(git rev-parse "HEAD:$D")" "$F" || refuse "the core flows on $P ran on other code ($D changed since): run scripts/core_flows.sh $P again"
  done
done
git diff --quiet HEAD -- lib ios android assets pubspec.yaml pubspec.lock || refuse "there are changes that are not committed"
echo "   core flows passed on $PLATFORMS, new install and update"

# The App Store refuses a build with a font that fails Apple's own check (technote TN3214); TestFlight takes the same build without a word.
if [[ " $PLATFORMS " == *" ios "* ]]; then
  FV=/System/Library/Frameworks/ApplicationServices.framework/Frameworks/ATS.framework/Support/FontValidator
  APP=$(ls -d build/ios/archive/Runner.xcarchive/Products/Applications/*.app 2>/dev/null | head -1)
  [ -x "$FV" ] || refuse "Apple's FontValidator is not on this Mac ($FV)"
  "$FV" -platform iOS -level strict -reportType detailed -onlyFailures -appleFonts assets ${APP:+"$APP"} > /tmp/font-check.json 2> /dev/null \
    || refuse "a font fails Apple's check, the App Store would refuse this build: $(grep -E '"(path|messages)"' /tmp/font-check.json | head -6 | tr -s ' ' | tr '\n' ' ') (/tmp/font-check.json)"
  echo "   Apple's font check passed (strict) on assets${APP:+ and the archived app}"
fi
[ -d "$DIR" ] || refuse "no screenshot folder for build $VER ($DIR does not exist)"
SHOTS=(); MAPS=()
while IFS= read -r -d '' f; do
  SHOTS+=("$f")
  case "$(basename "$f" | tr '[:upper:]' '[:lower:]')" in *map*) MAPS+=("$f");; esac
done < <(find "$DIR" -maxdepth 1 -type f \( -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \) -print0 | sort -z)
[ ${#SHOTS[@]} -gt 0 ] || refuse "no screenshots (*.png|*.jpg) in $DIR"
echo "   ${#SHOTS[@]} shot(s), ${#MAPS[@]} map shot(s)"
[ ${#MAPS[@]} -gt 0 ] || refuse "no map shot (no filename containing 'map') in $DIR"
R="$DIR/REVIEWED.txt"
[ -f "$R" ] || refuse "screenshots not reviewed: $R is missing"
grep -Eq '^checklist:[[:space:]]*[^[:space:]]+' "$R" || refuse "$R has no 'checklist: <path or url>' line"
for f in "${SHOTS[@]}"; do
  [ "$R" -nt "$f" ] || refuse "$(basename "$f") is newer than REVIEWED.txt: it was never reviewed"
done
OUT=$(python3 scripts/check_map_shot.py "${MAPS[@]}" 2>&1); RC=$?
echo "$OUT" | sed 's/^/   /'
[ $RC -ne 2 ] || refuse "blank-map check could not run (Pillow missing: python3 -m pip install --user pillow)"
GOOD=$(echo "$OUT" | grep -c '^OK ' || true)
BAD=$(echo "$OUT" | grep '^BLANK ' | sed -E 's#^BLANK +([^:]*):.*#\1#' | xargs -n1 basename 2>/dev/null | tr '\n' ' ')
[ -z "$BAD" ] || refuse "map shot(s) BLANK (no tiles rendered): $BAD- fix the map, re-shoot and re-review"
[ "$GOOD" -gt 0 ] || refuse "no map shot passed the blank-map check; fix the map, re-shoot and re-review"
echo "UPLOAD GATE PASSED ($VER: ${#SHOTS[@]} shots reviewed, $GOOD non-blank map shot(s))"
