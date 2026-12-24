#!/usr/bin/env bash
# The core flows, run on the app itself before every upload: the map loads, the location question comes and works, a radio connects,
# messages go both ways, and a drive starts, runs and stops. Once as a new install and once as an update from the version people have.
# On the iPhone also with the location answer dropped by the phone (what broke 138). scripts/upload_gate.sh refuses an upload
# without a pass of both phones for exactly this code.
#
#   scripts/core_flows.sh ios     NEW.app OLD.app      (simulator builds of this code and of the last shipped version)
#   scripts/core_flows.sh android NEW.apk OLD.apk
#
# Env: UDID (default: the first iPhone of the simulator list), SERIAL (default emulator-5554), OUT (default ~/MeshSonar/core-flows/<version>).
# The radio is tool/standin_radio.dart on this computer: nothing goes on the air. Use a simulator or emulator only, never a phone.
set -uo pipefail
cd "$(dirname "$0")/.."
PLATFORM="${1:?ios or android}"; NEW="${2:?the new app}"; OLD="${3:?the last shipped app}"
VER=$(sed -n 's/^version: *//p' pubspec.yaml | head -1 | tr -d '[:space:]')
OUT="${OUT:-$HOME/MeshSonar/core-flows/$VER}/$PLATFORM"; ID=com.meshsonar.app; PORT="${PORT:-5077}"
[ -d "$OUT" ] && mv "$OUT" "$OUT.$(date +%s)"
mkdir -p "$OUT"
RADIO_PID=
radio() { # radio [empty]
  [ -n "$RADIO_PID" ] && { kill "$RADIO_PID"; wait "$RADIO_PID"; } 2>/dev/null
  "$OUT/standin_radio" "$PORT" ${1:-} >> "$OUT/radio.txt" 2>&1 & RADIO_PID=$!
}
trap '[ -n "$RADIO_PID" ] && kill "$RADIO_PID" 2>/dev/null' EXIT
dart compile exe tool/standin_radio.dart -o "$OUT/standin_radio" > "$OUT/radio-build.txt" 2>&1 || dart build cli --target tool/standin_radio.dart -o "$OUT/radio" >> "$OUT/radio-build.txt" 2>&1
[ -x "$OUT/standin_radio" ] || { B=$(find "$OUT/radio" -type f -name 'standin_radio*' -perm -u+x 2>/dev/null | head -1); [ -n "$B" ] && ln -s "$B" "$OUT/standin_radio"; }
[ -x "$OUT/standin_radio" ] || { echo "the pretend radio does not build: $OUT/radio-build.txt"; exit 2; }

if [ "$PLATFORM" = ios ]; then
  UDID="${UDID:-$(xcrun simctl list devices available | grep -oE '\([0-9A-F-]{36}\)' | head -1 | tr -d '()')}"
  RUBY_HOME=$(sed -n 's/^GEM_HOME="\([^"]*\)".*/\1/p' "$(command -v pod)")
  mkdir -p "$OUT/project"
  GEM_HOME="$RUBY_HOME" "$(sed -n '1s/^#!//p' "$RUBY_HOME/bin/pod")" scripts/core_flows/ios/project.rb "$OUT/project" || exit 2
  DD="${DERIVED:-$HOME/MeshSonar/core-flows/derived}"
  xcrun simctl boot "$UDID" 2>/dev/null; xcrun simctl bootstatus "$UDID" >/dev/null
  xcodebuild build-for-testing -project "$OUT/project/CoreFlows.xcodeproj" -scheme CoreFlows -destination "id=$UDID" -derivedDataPath "$DD" > "$OUT/uitest-build.txt" 2>&1 || { tail -20 "$OUT/uitest-build.txt"; exit 2; }
  run() { # run TEST KIND
    TEST_RUNNER_RADIO="127.0.0.1:$PORT" TEST_RUNNER_KIND="$2" TEST_RUNNER_SHOTS="$OUT" \
      xcodebuild test-without-building -project "$OUT/project/CoreFlows.xcodeproj" -scheme CoreFlows -destination "id=$UDID" -derivedDataPath "$DD" \
      -only-testing:"CoreFlows/CoreFlows/$1" > "$OUT/$1.txt" 2>&1
    grep -E '^(FLOW|NOTE|ONSCREEN) ' "$OUT/$1.txt" | sed "s/^FLOW /FLOW $2 /" | tee -a "$OUT/result.txt"
  }
  fresh() { xcrun simctl uninstall "$UDID" $ID 2>/dev/null; xcrun simctl privacy "$UDID" reset all $ID; xcrun simctl install "$UDID" "$1"; xcrun simctl location "$UDID" set 39.9612,-83.0007; }
  update() { xcrun simctl terminate "$UDID" $ID 2>/dev/null; xcrun simctl install "$UDID" "$NEW"; }
  radio; fresh "$NEW"; run testNewInstall new
  radio; fresh "$OLD"; run testBeforeUpdate old; update; run testUpdated update
  xcrun simctl privacy "$UDID" reset location $ID; run testUpdatedAnswerDropped dropped
  xcrun simctl terminate "$UDID" $ID 2>/dev/null
  WANT="new:map new:location new:connect new:messages new:drive update:map update:location-kept update:connect update:messages update:drive dropped:location dropped:drive-after-drop"
else
  RADIO_HOST=10.0.2.2 PORT=$PORT OUT="$OUT" SERIAL="${SERIAL:-emulator-5554}" python3 scripts/core_flows/android.py new "$NEW" "$OLD" & A=$!
  radio; wait $A
  WANT="new:map new:location new:connect new:messages new:drive update:map update:location-kept update:connect update:messages update:drive"
fi
BAD=
for w in $WANT; do grep -q "^FLOW ${w%%:*} ${w#*:} PASS" "$OUT/result.txt" || BAD="$BAD $w"; done
grep -q "SENT channel From the phone" "$OUT/radio.txt" || BAD="$BAD radio-got-no-message"
if [ -n "$BAD" ]; then echo "CORE FLOWS FAILED on $PLATFORM:$BAD"; exit 1; fi
{ echo "version $VER"; for p in lib ios android assets pubspec.lock; do echo "$p $(git rev-parse "HEAD:$p")"; done; } > "$OUT/PASSED.txt"
echo "CORE FLOWS PASSED on $PLATFORM ($VER)"
