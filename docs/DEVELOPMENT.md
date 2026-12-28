# Developing MeshSonar

Set-up, building, installing on an iPhone with a free Apple ID, running every kind of test, releases and versions.
Development so far has used Flutter 3.47.7 stable (Dart ≥ 3.13.5); `pubspec.lock` requires Flutter ≥ 3.44.

## 1. Set-up on a Mac

1. **Xcode** from the App Store (it includes the iOS SDK and simulators). Open it once to accept the licence and
   install the extra components, then run:
   ```sh
   sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
   sudo xcodebuild -runFirstLaunch
   ```
2. **Flutter** via Homebrew:
   ```sh
   brew install --cask flutter
   flutter doctor            # follow anything it flags for iOS / macOS
   ```
   The iOS and macOS projects use **Swift Package Manager** for plugins (`FlutterGeneratedPluginSwiftPackage` in the
   Xcode projects, no `Podfile`), so CocoaPods isn't needed.
3. **Get the code and packages:**
   ```sh
   git clone https://github.com/Innovatex-AI/meshsonar && cd meshsonar
   flutter pub get
   flutter analyze           # must say "No issues found!"
   flutter test              # ~3–4 min; see TESTING.md
   ```
4. Optional, for the contract and end-to-end tests: [bun](https://bun.sh) and a checkout of
   [meshcore-insights](https://github.com/Innovatex-AI/meshcore-insights) (CMAT). See §4.

### Working in a Linux container (no Mac)

Analysis, every unit and widget test, and the Linux reference pictures run in a cloud container; iOS builds, APK builds, simulators and
the Mac reference pictures do not (the Android SDK's download host is not reachable there).

- Flutter: `git clone --depth 1 --branch 3.47.7 https://github.com/flutter/flutter.git`, then `flutter precache --linux`. `apt install libh3-1`
  for the H3 tests.
- Kotlin can still be type-checked: a `kotlinc` release from GitHub, Robolectric's `android-all` jar from Maven Central, the Flutter embedding
  jar from `storage.googleapis.com/download.flutter.io`, and a few stub classes for `R`, `FragmentActivity` and `NotificationCompat`. That finds
  wrong names and types, not manifest or resource errors, so an APK still has to be built on the Mac.


### Tapping every item

`integration_test/crawl_test.dart` works the app the way a person would: from each area it taps every row, button, switch, chip and tab,
follows what opens, and prints one `ITEM {json}` line per tap. It uses the simulated radio, and every request that is not a read is refused.

```
flutter test -d <simulator or emulator> integration_test/crawl_test.dart --dart-define=CRAWL_ROOT=all --dart-define=CRAWL_MINUTES=8 > walk.txt
```

- `CRAWL_ROOT` is `all`, or a comma list such as `settings:radio,contacts,tools:network:packets` (the full list is `_every` in the file). `CRAWL_MINUTES` is the most time for one area.
- Area `drive` starts a drive on the simulated radio, works the map while it records and stops it, so `tools:drives` after it has a drive and a report. `msradio` is the simulated MeshSonar radio, `account` a made-up account answered on the phone. `admin`, `admin:guest` and `admin:room` log in to the pretend repeater of the unit tests (test/support/repeater_admin_fake.dart) and work its pages, because the simulated radio has no repeater with a password.
- A row that answers a long press or a swipe is worked that way too (kinds `hold`, `swipe-left`, `swipe-right`). `unworked` is what an area had no time left for: walk that area again. `PRESSED="<log> <log>" scripts/walk_phone.sh ...` is a second walk after the walker learned something: it opens every page again and leaves out the switches, links and choices those logs have.
- `CRAWL_LOOK=ios` (environment, Linux desktop) draws the iPhone's menus, questions and switches: try a change to the walker there before a phone runs it.
- `CRAWL_TEXT=2.0` walks with larger phone text (a row that does not fit is an `error`), `CRAWL_DARK=1` in dark mode.
- `CRAWL_LATE=1` presses delete, reset, reboot and disconnect at the end of each area and answers yes. `CRAWL_CLAIMS=<folder>` shares the pages between walks that run at once. `SEEN="<log> <log>" scripts/walk_phone.sh ...` goes on after an earlier walk: the pages in those logs are left out. `ERR` lines are errors nobody awaited; the walk goes on after them. When a page breaks the app or a run hits its time limit, the script starts the app again for the areas left (`RUN_AGAIN` in the log); an area that stopped two runs is left out.
- `"result":"error"` is a fault. `unreached` means an earlier tap changed the page and the way back was not found. `skipped` would end the walk
  (disconnect, delete, camera). `CRAWL_DONE` ends each area.
- `SCREEN <name>` is printed when a page opens, and the test waits so a script can take the picture. Look at the pictures too.

## 2. Running on an iPhone with a free Apple ID

A free Apple ID ("Personal Team") is enough to run MeshSonar on **your own** devices. Builds signed this way **stop
launching after 7 days** and must be rebuilt and reinstalled. Free teams are also limited to a few apps per device and
a few new app ids per week. A paid Apple Developer account ($99/yr) removes the 7-day limit and allows TestFlight /
App Store distribution.

### 2.1 Signing: keep the team id out of the repo

The Xcode projects in the repo have **no `DEVELOPMENT_TEAM`** and use automatic signing. Your 10-character team id is
personal, so it goes in an **untracked** file instead of the project:

1. Xcode → Settings → Accounts → add your Apple ID. A "Personal Team" appears. Note its team id (also shown on
   developer.apple.com → Membership, or in Keychain Access on your "Apple Development" certificate as *OU*).
2. Create your signing file from the template and put your id in it:
   ```sh
   cp ios/Flutter/Signing.xcconfig.example ios/Flutter/Signing.xcconfig
   # edit it: DEVELOPMENT_TEAM = ABCDE12345
   ```
   `ios/Flutter/Debug.xcconfig` and `Release.xcconfig` (Release also serves Profile) end with
   `#include? "Signing.xcconfig"`. The `?` makes it optional, so builds without the file (CI, other contributors) still
   work. `ios/.gitignore` ignores `Flutter/Signing.xcconfig`, so `git status` never shows it.
3. **Don't pick the team in Xcode's *Signing & Capabilities* tab.** That writes `DEVELOPMENT_TEAM = …` into
   `ios/Runner.xcodeproj/project.pbxproj`, and a value there overrides the xcconfig. If it happened, revert those lines
   (`git diff ios/Runner.xcodeproj/project.pbxproj`) and the tab will show the team from `Signing.xcconfig`.
   - If Xcode says the bundle id `com.meshsonar.app` is unavailable (an id belongs to one team), you still
     have to change it locally in the project (e.g. `com.meshsonar.app.<yourname>`) and not commit that; the
     bundle id is set per target in `project.pbxproj`, so the xcconfig can't override it. To keep that local edit out
     of `git status`:
     ```sh
     git update-index --skip-worktree ios/Runner.xcodeproj/project.pbxproj   # undo with --no-skip-worktree
     ```

### 2.2 Prepare the phone

1. Plug the iPhone in with a cable, unlock it, and tap **Trust This Computer**.
2. Turn on **Developer Mode**: Settings → Privacy & Security → Developer Mode → On → restart → confirm. The switch
   appears only after the phone has been connected to Xcode once (Window → Devices and Simulators).
3. Find its identifier:
   ```sh
   xcrun devicectl list devices            # note the Identifier (UUID) of your phone
   ```
   After the first cable pairing, Xcode can also reach the phone over Wi-Fi on the same network.

### 2.3 Build and install

```sh
flutter build ios --release
xcrun devicectl device install app --device <device-identifier> build/ios/iphoneos/Runner.app
xcrun devicectl device process launch --device <device-identifier> com.meshsonar.app   # optional
```

On the first install, iOS refuses to open an app from an untrusted developer. Go to Settings → General → **VPN & Device
Management** → your Apple ID → **Trust**. You can also skip the CLI and use `flutter run --release -d <device>`, or
Run in Xcode.

**7-day expiry:** when the app stops opening ("no longer available"), run the build and install steps again. Your
drives aren't lost: reinstalling over the existing app keeps its data container. Deleting the app deletes its drives,
so export or sync them first.

## 3. Other platforms

| Target | Build | Notes |
|---|---|---|
| macOS | `flutter build macos` / `flutter run -d macos` | Sandbox entitlements include Bluetooth and location. Signing as above in `macos/Runner.xcworkspace`. |
| Android | `flutter build apk` / `flutter run -d <android>` | Release builds are signed with the **debug key** (template TODO in `android/app/build.gradle.kts`). See [PORTING.md](PORTING.md#android). Mac mini setup (2026-11-28): JDK 21 + SDK in `~/Library/Android/sdk`; emulator `MS-Pixel9` (API 36) lives on the external drive `/Volumes/4TB-EXT-HDD/Android` and needs it mounted; start it with `emulator -avd MS-Pixel9 -no-snapshot-save -no-audio &`. `flutter test integration_test/... -d emulator-5554` overwrites `build/app/outputs/flutter-apk/app-debug.apk` with the test build and uninstalls the app afterwards: rebuild before side-loading. |
| Linux | see §5 | |
| Windows | `flutter build windows` | Configured, not tested. |

## 4. Running the tests

See [TESTING.md](TESTING.md) for what each file covers. The commands:

```sh
flutter test                                   # everything (unit, widget, contract, end-to-end; live smoke skips)
flutter test test/core                         # storage, sync, settings, GPS filter, directory, CMAT client
flutter test test/radio                        # protocol, packets, crypto, link, engine, cadence
flutter test test/ui test/app                  # widgets and AppState upload behaviour
flutter test test/radio/packet_test.dart --plain-name "matchEcho"   # one test by name
```

### Contract and end-to-end tests (bun + CMAT)

`test/core/cmat_contract_test.dart` and `test/integration/end_to_end_test.dart` start
`test/fixtures/cmat_server.ts` with bun. That fixture imports **CMAT's real endpoint code**
(`src/lib/drive/handlers.ts` + `validate.ts`, with an in-memory store) and listens on a free localhost port.
Requirements:

- A CMAT checkout at **`/home/claude/meshcore-insights`**. This path is hard-coded in both tests and in the fixture's
  `import`. On a Mac, either clone it there (or symlink it), or edit the three paths locally.
- bun: the contract test looks in `$BUN`, `/root/.bun/bin/bun`, `$HOME/.bun/bin/bun`, then `which bun`. The
  end-to-end test only looks at **`/root/.bun/bin/bun`**.
- Install bun with `curl -fsSL https://bun.sh/install | bash`. The handlers only import their own sibling files
  (`validate.ts`, `types.ts`), so the checkout doesn't need `bun install`.

When either is missing, these tests **skip** (they don't fail).

### Live smoke test (opt-in)

`test/integration/live_smoke_test.dart` drives the simulator through the real engine and store, then syncs to a
**deployed** server and re-syncs (expecting duplicates only). It's skipped unless both variables are set:

```sh
MESHSONAR_LIVE_URL=https://meshsonar.com \
MESHSONAR_LIVE_KEY=<an APPROVED driver key> \
flutter test test/integration/live_smoke_test.dart
```

Use a test driver. It uploads a real (simulated) drive, so reject or revoke the key afterwards to keep it off the
public map.

### On-device flow test (integration_test) and screenshots

`integration_test/app_flow_test.dart` runs the **real app** (real wiring, storage and engine) with the Simulator
radio: first run → simulator drive → full-screen map → ping log → stop → drives list → drive detail → settings. It
prints `SCREEN <name>` and then holds still for 4 s at each key screen (`onboarding`, `drive-empty`, `connect`,
`drive-active`, `fullscreen-map` (the expanded Drive map), `log`, `drive-stopped`, `drives`, `detail`, `settings`), so a script can take
screenshots.

On the iOS Simulator:

```sh
open -a Simulator
xcrun simctl boot "iPhone 16" 2>/dev/null || true          # any installed device type
xcrun simctl erase booted                                    # optional: clean first run (shows onboarding)
mkdir -p shots
flutter test integration_test/app_flow_test.dart -d "$(xcrun simctl list devices booted | awk -F'[()]' '/Booted/{print $2; exit}')" \
  | while IFS= read -r line; do
      echo "$line"
      case "$line" in *"SCREEN "*)
        name="${line##*SCREEN }"; xcrun simctl io booted screenshot "shots/${name}.png" ;;
      esac
    done
```

The same test runs on an Android emulator or a real device (`-d <id>`; take screenshots with `adb exec-out screencap -p`).

## 5. Linux build and Xvfb screenshot checks

Prerequisites (Debian/Ubuntu): `clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev`. Then:

```sh
flutter build linux --release            # → build/linux/x64/release/bundle/meshsonar
```

Headless screenshot check (used during development; `Xvfb` and ImageMagick `import` are needed, and `xdotool` for
clicks):

```sh
export DISPLAY=:97
Xvfb :97 -screen 0 1280x900x24 &         # the app opens a 1280×720 window
export XDG_DATA_HOME="$(mktemp -d)"      # fresh data dir → first-run intro, no old drives
MESHSONAR_THEME=dark build/linux/x64/release/bundle/meshsonar > app.log 2>&1 &
sleep 10 && import -window root shots/01-start.png
# drive the UI with xdotool, e.g.:  xdotool mousemove 1186 674 click 1   (the intro's Next button)
```

- `MESHSONAR_THEME=dark|light` forces the theme on desktop builds (`lib/ui/theme.dart`).
- Data goes to `$XDG_DATA_HOME/com.meshsonar.app/meshsonar/`.
- Use the **Simulator** under Xvfb. There is no BlueZ/D-Bus in a bare container: a Bluetooth scan fails, and an
  earlier run logged an unhandled `SocketException` from the D-Bus client. There's no GeoClue either, so real-GPS
  drives can't start.
- Expect harmless `libEGL ... DRI3` and `atk_socket_embed` warnings.

## 6. Bumping the version

One place holds the version: `pubspec.yaml` `version: X.Y.Z+N`. `X.Y.Z` becomes `CFBundleShortVersionString` /
Android `versionName`, and `N` becomes `CFBundleVersion` / `versionCode`. **Increase `N` on every build you
distribute.**

Since 0.3.0 the app reads it at run time with `package_info_plus` (`lib/platform/app_version.dart`, called from
`buildRealServices()` in `lib/app/wiring.dart`). That value is shown in Settings/About and sent as `app.version` in
every upload and export. If the platform can't report it, the version is sent as `null` (unknown), never guessed. The
defaults in `AppServices.appInfo` and `DefaultSyncService.app` carry no version; only tests use them.
`test/app/app_version_test.dart` fails if a Dart file under `lib/` hard-codes a version again.

Then add a section to [CHANGELOG.md](CHANGELOG.md).

## 7. Release checklist

- [ ] `flutter pub get`, then `flutter analyze` → *No issues found!*
- [ ] `flutter test` → all pass. Contract and end-to-end tests ran, not skipped: bun + CMAT checkout present.
- [ ] If the wire format changed: CMAT's `docs/MESHSONAR_DRIVE_FORMAT.md` and `validate.ts` agree, and the contract
      test passes against the CMAT commit that's deployed.
- [ ] Optional: the live smoke test against the deployed server with a test key (then revoke the key).
- [ ] `integration_test/app_flow_test.dart` on the iOS Simulator; check the screenshots by eye.
- [ ] Field check on a real radio: connect, join `#wardriving`, auto-pings and Ping now, echoes from a known repeater,
      heard box hold, Stop → upload → drive report.
- [ ] Version bumped in **both** places (§6); CHANGELOG updated; README version line updated.
- [ ] `THIRD_PARTY_NOTICES.md` up to date for any newly ported code. Bluetooth package licence still permissive (flutter_reactive_ble, BSD-3-Clause).
- [ ] No personal data committed: no `DEVELOPMENT_TEAM`, driver keys, or local bundle-id changes.
- [ ] iOS: `flutter build ios --release` and install (§2.3). Remember the 7-day expiry for free-team builds.
- [ ] TestFlight: `scripts/release_ios.sh --upload` (archive, sign and upload once; removes `build/ios` after a successful upload).
      It authenticates with the App Store Connect API key when `~/.appstoreconnect/meshsonar.env` (`ASC_KEY_ID`, `ASC_ISSUER_ID`)
      and `~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8` exist (Admin key "MeshSonar uploads (Andy Mac)", created
      Nov 8 2026; the .p8 is never committed and can be downloaded only once), so Xcode losing the Apple ID no longer blocks uploads.
- [ ] Upload gate passed (below): `scripts/upload_gate.sh` prints `UPLOAD GATE PASSED`.
- [ ] Pictures and text are current: the rows marked "app" in `meshsonar-infra/docs/keep-current.md` (guide, public pages, What's
      new, App Store, Google Play, Discord, READMEs). App Store pictures go in with the build, so have them ready before the upload.
- [ ] Tag and push (the maintainer commits; agents working on this repo don't run git).

## One build, every place

The aim is the same build number everywhere: TestFlight (both groups), the App Store, GitHub (Android), Google Play and
the owner's phone. Set on Dec 26 2026, after 138, 149, 162, 165 and 166 were each stuck behind a different review.

1. **Collect fixes.** They wait on `main` until a build is due. Do not make a build for a single small fix unless it
   repairs something serious: a crash, lost messages or drives, a security fault, or a screen nobody can use.
2. **Prove one build**: whole test run, main functions on the iPhone simulator and the Android emulator, then TestFlight
   and the main functions on a real iPhone over Bluetooth.
3. **Send that build to every place the same day:** both TestFlight groups, App Review, GitHub, Google Play.
4. **Read the open reviews before sending anything.** `store.py check` shows the App Store, the Play Console's *Publishing
   overview > Submission activity* shows Google.
   - **App Store, still waiting for review:** the build may be swapped. That starts the wait again, so do it once, and
     only for a build that already passed step 2 on a real iPhone.
   - **App Store, in review:** leave it. Send the new build the moment the old one is approved.
   - **Google Play, in review:** never replace it. On Dec 24 2026 replacing 134 with 138 canceled a review that had
     run for 37 hours. Google's first review of a new app can take seven days or longer.
5. **Write down the state of each place with the minute** after every release. A build counts as out only where a person
   can install it.
6. **Finish the rows marked "app" in `meshsonar-infra/docs/keep-current.md`.** The release is done when each is right or says
   what it waits for.

## Upload gate (core flows and screenshots before any store upload)

`scripts/release_ios.sh --upload` and `scripts/build_android_release.sh` (the Play `.aab`) run `scripts/upload_gate.sh`
before they build. Plain `scripts/release_ios.sh` (export, no upload) is not gated. The gate refuses unless:

1. `$SHOTS_DIR` (default `~/MeshSonar/shots/<version>+<build>/`, from `pubspec.yaml`, e.g. `1.0.24+127/`) holds the
   screenshots of this exact build (`*.png`/`*.jpg`), with at least one map shot (filename contains `map`).
2. `REVIEWED.txt` in that folder is newer than every shot and has a line `checklist: <path or url>`. The release job
   writes it only after it has looked at every shot against the ask's checklist.
3. At least one map shot is not blank: `scripts/check_map_shot.py` crops the middle 60%, scales to 200 px wide and calls
   a shot BLANK when luminance stddev < 8, distinct colours (32 levels per channel) < 12, or one colour covers > 92%.
   It cannot tell a blank map hidden behind large cards in the middle of the screen; the review in step 2 must.

4. **The core flows passed for exactly this code** (below): on the iPhone simulator for an iPhone upload, on the Android
   emulator for an Android one, on both when the gate is run without a platform.

5. **Every font passes Apple's own check** (iPhone uploads): `FontValidator -platform iOS -level strict` on `assets/` and on the
   archived app (macOS 27.2 or newer, Apple's technote TN3214). TestFlight takes a build with a faulty font without a word, the
   App Store refuses it (174, ITMS-90853). Cutting a font down with fontTools drops its names unless `--name-IDs='*'` is given.

There is no bypass variable. Pillow is needed (`python3 -m pip install --user pillow`).

### Core flows (run before every upload)

`scripts/core_flows.sh ios NEW.app OLD.app` and `scripts/core_flows.sh android NEW.apk OLD.apk` install the app on a simulator
or emulator and use it from the outside, by the words on the screen and the real system questions. No permission is granted
ahead of time. Each phone runs twice: a new install, and an update from the last shipped version after that version was used.

| Flow | What has to be true |
|---|---|
| map | the map opens and is drawn |
| location | "Allow location" brings the system question, and after yes the app no longer says location is off |
| connect | a radio connects over the network (`tool/standin_radio.dart`, the real companion protocol, nothing on the air) |
| messages | the radio's waiting messages and a live one are in the chats, and a message typed on the phone reaches the radio |
| drive | Start drive starts, runs 20 seconds with GPS, and stops |
| screen-off | a drive with the app out of sight (iPhone: location "While Using"): the car stands for more than three minutes, drives on, and checks still go out |
| location dropped | the phone forgot its location answer: the app can ask again (on the iPhone by itself), and Start drive works |

A pass writes `~/MeshSonar/core-flows/<version>/<ios|android>/PASSED.txt` with the Git ids of `lib`, `ios`, `android`, `assets`
and `pubspec.lock`. The gate compares them, so any code change after the run needs a new run. The pictures are in the same folder:
look at them. Build 138 went out without this: messaging had been tested on simulators that were given location in advance, and
nobody had run the app on a phone that had lost its location answer.

It does not replace a real radio: Bluetooth and the real GPS are not covered by a simulator.

## Android release (Play upload key)

Play signs the app it ships with its own key (Play App Signing). We sign each upload with an **upload key** that lives
only on the build Mac, never in git or SharePoint.

One-time setup on the Mac mini (Andy runs steps 1 and 2 himself: they ask for the password):

1. Create the keystore: `mkdir -p ~/.android-keys && keytool -genkeypair -v -keystore ~/.android-keys/meshsonar-upload.jks -storetype PKCS12 -keyalg RSA -keysize 4096 -validity 10000 -alias upload -dname "CN=MeshSonar, O=Innovatex-AI, C=US"`
2. Put the same password in the Keychain: `security add-generic-password -a "$USER" -s meshsonar-upload-key -w`
3. `android/key.properties` (git-ignored, no secrets): `storeFile=/Users/<you>/.android-keys/meshsonar-upload.jks` and `keyAlias=upload`.
4. Back up the `.jks` and its password in a password manager plus one offline copy. The `.jks` is also kept in
   SharePoint `Accounting & Finance/_Andy-Private/MeshSonar Android key/` (Andy only; never the password). If it is lost, Google can reset
   the upload key, but that takes days.

Build: `scripts/build_android_release.sh` reads the password from the Keychain into the environment only for the build,
runs `flutter build appbundle --release`, and refuses a bundle signed with the debug key. Output:
`build/app/outputs/bundle/release/app-release.aab`. Without `key.properties` a release build is signed with the debug key
(fine for side-loading, rejected by Play).
