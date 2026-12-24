#!/usr/bin/env bash
# The core flows, run on the app itself before every upload: the map loads, the location question comes and works, a radio connects,
# messages go both ways, and a drive starts, runs and stops. Once as a new install and once as an update from the version people have.
# Then once more with the location answer dropped by the phone (what broke 138). scripts/upload_gate.sh refuses an upload
# without a pass for exactly this code.
#
#   scripts/core_flows.sh ios     NEW.app OLD.app      (simulator builds of this code and of the last shipped version)
#   scripts/core_flows.sh android NEW.apk OLD.apk
#
# Env: UDID (default: the first iPhone of the simulator list), SERIAL (default emulator-5554), OUT (default ~/MeshSonar/core-flows/<version>).
# ONLY=update runs just the update from the last version again after a failed iPhone run of the same code and the same app;
# ONLY=screen-off runs just the drive with the app out of sight, on the app that run left installed.
# The radio is tool/standin_radio.dart on this computer: nothing goes on the air. Use a simulator or emulator only, never a phone.
set -uo pipefail
cd "$(dirname "$0")/.."
PLATFORM="${1:?ios or android}"; NEW="${2:?the new app}"; OLD="${3:?the last shipped app}"
VER=$(sed -n 's/^version: *//p' pubspec.yaml | head -1 | tr -d '[:space:]')
OUT="${OUT:-$HOME/MeshSonar/core-flows/$VER}/$PLATFORM"; ID=com.meshsonar.app; PORT="${PORT:-5077}"
code() { for p in lib ios android assets pubspec.lock; do echo "$p $(git rev-parse "HEAD:$p")"; done; shasum "$NEW/Runner" "$NEW/Frameworks/App.framework/App" "$NEW" 2>/dev/null; }
ONLY="${ONLY:-}"
if [ -n "$ONLY" ]; then # the kinds that passed stay, but only for the same code and the same app
  [ "$PLATFORM" = ios ] || [ "$ONLY" = screen-off ] || { echo "ONLY=$ONLY is for the iPhone"; exit 2; }
  [ -f "$OUT/code.txt" ] && [ "$(code)" = "$(cat "$OUT/code.txt")" ] || { echo "ONLY=$ONLY needs an earlier run of this same code and app"; exit 2; }
  case "$ONLY" in update) AGAIN="old|update";; screen-off) AGAIN="new screen-off[a-z-]*";; *) echo "ONLY=update or ONLY=screen-off"; exit 2;; esac
  grep -vE "^(FLOW|NOTE) ($AGAIN) " "$OUT/result.txt" > "$OUT/result.keep"; mv "$OUT/result.keep" "$OUT/result.txt"
else
  [ -d "$OUT" ] && mv "$OUT" "$OUT.$(date +%s)"
  mkdir -p "$OUT"; code > "$OUT/code.txt"
fi
RADIO_PID=
radio() { # radio [empty]
  [ -n "$RADIO_PID" ] && { kill "$RADIO_PID"; wait "$RADIO_PID"; } 2>/dev/null
  dart "$OUT/radio.dill" "$PORT" ${1:-} >> "$OUT/radio.txt" 2>&1 & RADIO_PID=$!
}
trap '[ -n "$RADIO_PID" ] && kill "$RADIO_PID" 2>/dev/null' EXIT
dart compile kernel tool/standin_radio.dart -o "$OUT/radio.dill" > "$OUT/radio-build.txt" 2>&1 || { tail -5 "$OUT/radio-build.txt"; echo "the pretend radio does not build"; exit 2; }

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
  sent() { grep -cE '^(COMMAND|SENT channel MS:)' "$OUT/radio.txt"; }
  screen_off() { # the car stands for 200 s with the app out of sight, then drives: checks have to go on
    mv "$OUT/screen-off.start" "$OUT/screen-off.before" 2>/dev/null
    xcrun simctl location "$UDID" start --speed=3 39.9512,-83.0007 40.0612,-83.0007 # a parked simulator sends no position at all, a phone does
    run testScreenOff new & local t=$!
    until [ -f "$OUT/screen-off.start" ] || ! kill -0 $t 2>/dev/null; do sleep 1; done
    xcrun simctl location "$UDID" set 39.9612,-83.0007
    sleep 210; xcrun simctl location "$UDID" start --speed=20 39.9612,-83.0007 40.0612,-83.0007
    sleep 20; local a; a=$(sent); sleep 50; local b; b=$(sent)
    wait $t; xcrun simctl location "$UDID" clear
    local trace; trace=$(ls -t "$(xcrun simctl get_app_container "$UDID" $ID data)/Library/Application Support/meshsonar/sessions/"*/trace.jsonl | head -1)
    cp "$trace" "$OUT/screen-off-trace.jsonl"
    if ! grep -q '"mode":"parked"' "$trace"; then echo "FLOW new screen-off FAIL the drive never went to its parked location settings"
    elif [ "$b" -gt "$a" ]; then echo "FLOW new screen-off PASS ($((b - a)) sends in 50 s, out of sight)"
    else echo "FLOW new screen-off FAIL nothing was sent any more after the car stood for three minutes"; fi | tee -a "$OUT/result.txt"
  }
  [ -z "$ONLY" ] && { radio; fresh "$NEW"; run testNewInstall new; screen_off; }
  [ "$ONLY" = screen-off ] && { radio; screen_off; }
  [ "$ONLY" != screen-off ] && { radio; fresh "$OLD"; run testBeforeUpdate old; update; run testUpdated update; }
  [ -z "$ONLY" ] && { xcrun simctl privacy "$UDID" reset location $ID; run testUpdatedAnswerDropped dropped; }
  xcrun simctl terminate "$UDID" $ID 2>/dev/null
  WANT="new:map new:location new:connect new:messages new:drive new:screen-off update:map update:location-kept update:connect update:messages update:drive dropped:location dropped:drive-after-drop"
else
  ONLY="$ONLY" RADIO_HOST=10.0.2.2 PORT=$PORT OUT="$OUT" SERIAL="${SERIAL:-emulator-5554}" python3 scripts/core_flows/android.py new "$NEW" "$OLD"
  WANT="new:map new:location new:connect new:messages new:drive new:screen-off update:map update:location-kept update:connect update:messages update:drive dropped:location dropped:drive"
fi
BAD=
for w in $WANT; do grep -q "^FLOW ${w%%:*} ${w#*:} PASS" "$OUT/result.txt" || BAD="$BAD $w"; done
grep -q "SENT channel From the phone" "$OUT/radio.txt" || BAD="$BAD radio-got-no-message"
if [ -n "$BAD" ]; then echo "CORE FLOWS FAILED on $PLATFORM:$BAD"; exit 1; fi
{ echo "version $VER"; for p in lib ios android assets pubspec.lock; do echo "$p $(git rev-parse "HEAD:$p")"; done; } > "$OUT/PASSED.txt"
echo "CORE FLOWS PASSED on $PLATFORM ($VER)"
