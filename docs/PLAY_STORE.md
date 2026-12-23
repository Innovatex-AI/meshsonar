# Google Play submission: MeshSonar (com.meshsonar.app)

Everything Play Console asks for, matched to what the Android app does on main (checked 2026-12-20 against the manifest,
`lib/`, and the live privacy policy at https://meshsonar.com/privacy). Keep the listing text the same as the App Store
listing (`docs/APP_STORE.md` section 2): when one changes, change the other in the same PR.

## 1. Account and release path (checked in Play Console 2026-12-20)

- Developer account: **Organization**, "Innovatex IT" (Innovatex IT Solutions LLC), account id 6350958282834213357, Trader.
- Open before an app can be created: **Verify your identity** (organization registration document, uploaded by the account
  owner) and then **Verify your phone numbers**. "Create app" stays disabled until both are approved.
- Organization accounts do **not** need the 12-testers-for-14-days closed test
  (https://support.google.com/googleplay/android-developer/answer/14151465): that rule is for personal accounts made after
  2023-11-13. Path: internal testing (Andy) -> production review.
- Target API: Play needs `targetSdk` 36 for new apps and updates from 2026-08-31
  (https://developer.android.com/google/play/requirements/target-sdk). Flutter 3.47.7 on the build Mac defaults compile
  and target SDK to 36; `minSdk` is Flutter's default (Android 7.0, API 24).
- Signing: **Play App Signing** (default for new apps; Play holds the app signing key). We sign uploads with the upload key
  on the build Mac (`docs/DEVELOPMENT.md` "Android release"). Build: `scripts/build_android_release.sh` ->
  `build/app/outputs/bundle/release/app-release.aab`. versionCode = the pubspec build number, so it always rises with the
  iOS build number.

## 2. Create app

- App name: **MeshSonar**
- Default language: English (United States) - en-US
- App or game: **App**
- Free or paid: **Free** (cannot be changed to paid later)
- Declarations: Developer Program Policies, US export laws: tick both (account owner).

## 3. Main store listing

- **App name (30):** MeshSonar
- **Short description (80):** See which MeshCore repeaters hear you, chat over the mesh, plan new sites. (74)
- **Full description (4000):** the App Store description (`/mnt/project-files/store-listing/ios-description.txt`, App Store Connect) word for word, minus its ON THE ROAD section (CarPlay, Apple Watch and Siri are iPhone-only). 1784 characters:

  MeshSonar shows where the MeshCore mesh can hear you, and it is a full companion app for your radio.

  Pair a MeshCore companion radio over Bluetooth or Wi-Fi and start a drive. MeshSonar sends short pings on the #wardriving channel, records which repeaters answer and how strongly, and puts each result on your region's coverage map. Pings are saved on the phone first and upload when you have signal again.

  COVERAGE
  • Live coverage map for your region, in hexagons about 160 ft across, shaded by signal
  • Tap a hexagon or a repeater to see which repeaters and areas it reaches
  • Pinging that adapts to the map: quick zero-hop checks on roads already mapped, floods to #wardriving only where the map is blank
  • Drive reports with signal, repeaters heard and range

  COMPANION
  • Channels, direct messages and rooms, with delivery status and Try again
  • Contacts, adverts, trace path and nearby discovery
  • Repeater admin: log in, read status and change settings
  • My repeaters: health and neighbours for the repeaters you own, and an alert when one goes quiet

  TOOLS
  • Planner: check a link between two points, see a radio's likely coverage, and find sites for a new repeater
  • Propagation outlook for where you are
  • Noise floor, RX log, telemetry and regions

  PRIVACY
  • Nothing to sign up for: the app makes a random driver key the first time it opens
  • On the air, a ping carries only "MS:" and a random tag
  • The start and end of every drive are left off public maps, and you can draw privacy zones
  • Each kind of shared data has its own switch, and Settings > Sharing & privacy lets you delete your data and account

  Drives and chat need a MeshCore companion radio. Without one you can still browse the coverage map, the planner and the propagation outlook.

  Free and open source.

- **App icon:** 512 x 512 PNG, `store/play/icon-512.png` (from `assets/icon/icon.png`).
- **Feature graphic:** 1024 x 500, `store/play/feature-graphic.png`.
- **Phone screenshots:** 2 to 8, 9:16, from the Android emulator (Pixel 9 AVD) on a release-like build; see section 10.
- **7-inch / 10-inch tablet screenshots:** from the tablet AVD (MS-Tab); optional but they put the app in front of tablet users.

## 4. Store settings

- App category: **Tools** (the App Store primary category is Utilities, secondary Navigation). Tags: Navigation, Communication.
- Contact email: alamb@innovatexit.com (public on the listing). Website: https://meshsonar.com/app (the App Store marketing URL).
- Phone: leave empty unless Andy wants it public.

## 5. App content (Policy > App content)

| Section | Answer |
|---|---|
| Privacy policy | https://meshsonar.com/privacy |
| App access | **All functionality is available without special access.** No sign-in. Note for reviewers: drives and chat need a MeshCore companion radio (Bluetooth LoRa radio); maps, Plan and Propagation Lab work without one. Paste the App Review notes from `docs/APP_STORE.md` section 7 (Android words: Nearby devices instead of Bluetooth, no "Always" step). |
| Ads | **No**, the app has no ads. |
| Content rating | IARC questionnaire, category **"All other app types"**: violence, fear, sexuality, gambling, language, controlled substances: No. **Users can interact or exchange content: Yes** (mesh chat from other radios, not moderated by us). **Shares the user's physical location with other users: Yes** (radios can share their position in adverts and the Contacts map shows them; MeshTrack sends your position to your group over the radio). Same answers as the App Store age rating. Digital purchases: No. Unrestricted internet: No (the in-app web view only opens meshsonar.com; other links go to the browser). Record the resulting ratings here. |
| Target audience and content | Ages **18 and over** only (amateur radio hardware, driving, unmoderated mesh chat). Not designed for children; not in Designed for Families. "Could unintentionally appeal to children": No. |
| News app | No |
| COVID-19 apps | Not a COVID-19 app |
| Data safety | Section 6 |
| Government apps | No |
| Financial features | None |
| Health | None (the barometer reading is not health data) |
| Foreground service permissions | Section 7 |
| Location permissions | No declaration needed: the manifest has **no** `ACCESS_BACKGROUND_LOCATION`. Location while recording a drive comes from a foreground service the user starts with the app open. |
| Advertising ID | **No**: the app does not use the advertising ID (no `com.google.android.gms.permission.AD_ID`; check the merged manifest of each AAB). |

## 6. Data safety

Collected: **Yes**. Shared with third parties: **No** (an MQTT feed the user adds sends to a site the user picked, which Play counts as a user-initiated transfer, not sharing). Encrypted in transit: **Yes** (HTTPS / WSS; cleartext only to a MeshSonar radio on the local network, `*.local`, which is not MeshSonar's server). Users can request deletion: **Yes**: in the app (Settings > Account > Delete my data and account) and on the web: **https://meshsonar.com/privacy#priv-retention** (use this as the "Delete account URL").

Each type below is collected, not shared, processed ephemerally: No. Required or optional as marked.

| Play category > type | Required? | Purposes | What it is |
|---|---|---|---|
| Location > **Precise location** | Optional (only during a drive the user starts) | App functionality, Analytics | Where each ping of a drive was sent, and the position on packets heard during a drive; never inside privacy zones |
| Location > **Approximate location** | Optional (Share with MeshSonar, or Region only) | App functionality, Analytics | The area (about 3 mi) on packets the radio hears while connected |
| Personal info > **Name** | Optional | App functionality | Typed on "Create my key" (name and callsign) |
| Personal info > **Email address** | Optional | App functionality, Account management | Typed on "Create my key", or added to sign in on the website |
| Personal info > **User IDs** | Required | App functionality, Account management | The driver key the app makes on first launch |
| Messages > **Other in-app messages** | Optional (Share with MeshSonar) | App functionality | Public and # channel messages the radio hears, as part of public packets. Never direct messages or private channels |
| App activity > **Other user-generated content** | Optional | App functionality | Text of a problem report the user chooses to send |
| App info and performance > **Diagnostics** | Optional | App functionality, Analytics | Phone and radio battery, radio uptime and settings |
| Device or other IDs | Not collected | | No advertising ID, no Android ID |
| Other: **Other app performance data** | Optional | Analytics | Phone model, Android version, app version; air pressure during a drive |

Not collected: photos (the app stopped sending photos in 1.0.22), contacts, calendar, files, audio, health, financial, web history, installed apps. The camera is used only to read a QR code; nothing from it is stored or sent.

## 7. Foreground service declarations

Play asks for each foreground service type with a description and a short video (YouTube or Drive link, unlisted):

- **connectedDevice** (`FOREGROUND_SERVICE_CONNECTED_DEVICE`, `lib/platform/background_link_service.dart`): keeps the Bluetooth link to the user's MeshCore radio alive while the app is in the background, so a drive keeps recording and incoming mesh messages arrive. Shows an ongoing "Connected to <radio>" notification. Starts when the user connects a radio; stops when they disconnect. Use case: "Connected device: Bluetooth".
- **location** (`FOREGROUND_SERVICE_LOCATION`, geolocator's service, `lib/platform/geolocator_location.dart`): places each ping of a drive the user started while the screen is off or navigation is in front. Starts with Start drive, stops with Stop drive; a notification shows while it runs. Use case: "Navigation / user-initiated location sharing" for a drive the user started.
- Video (both, one recording is fine): open the app, connect the radio (notification appears), Start drive, lock the phone and show pings still being recorded, unlock, Stop drive (notification goes away). Record on Andy's phone with his radio.

## 8. Release

1. Internal testing track: tester list "Andy" (Andy's Google account). Upload the AAB, release name `1.0.24 (127)`, notes from CHANGELOG.
2. Andy installs from the internal test link and checks his radio (rule D2: Andy tests on his own hardware).
3. Production: same AAB promoted, countries **United States and Canada** (rule D6), then "Send for review". Andy taps the final send.

## 9. Pre-submission checks (done 2026-12-23 on MeshSonar-1.0.25-133.aab)

Upload this bundle: mini `~/MeshSonar/dist-133/MeshSonar-1.0.25-133.aab` (copy with the listing files in `~/INX-Work/play-upload/`), sha256 846147cb...d6f9, the same build as the android-1.0.25-133 APKs. The earlier 127 bundle is out of date. Checked with `bundletool dump manifest`:

- versionCode 133, versionName 1.0.25, minSdk 24, targetSdk 36 (meets the Play target rule for new apps).
- Permissions: ACCESS_COARSE_LOCATION, ACCESS_FINE_LOCATION, ACCESS_NETWORK_STATE, BLUETOOTH and BLUETOOTH_ADMIN (maxSdk 30), BLUETOOTH_CONNECT, BLUETOOTH_SCAN, CAMERA (QR key scan), CHANGE_WIFI_MULTICAST_STATE, FOREGROUND_SERVICE, FOREGROUND_SERVICE_CONNECTED_DEVICE, FOREGROUND_SERVICE_LOCATION, INTERNET, POST_NOTIFICATIONS, USE_BIOMETRIC, USE_FINGERPRINT, VIBRATE, WAKE_LOCK, plus the app-private DYNAMIC_RECEIVER_NOT_EXPORTED_PERMISSION.
- Not present: AD_ID, ACCESS_BACKGROUND_LOCATION, storage or READ_MEDIA_* permissions. So no advertising ID declaration and no background location declaration.
- Foreground service types: connectedDevice and location (section 7 declarations needed).
- Signed with the upload key (certificate SHA-256 starts 5B:D9:08:47:79:BE:6B:03), not the debug key.

## 10. Screenshots

Phone screenshots are in `store/play/screens/` (1080x2160 PNG, 9:16 within Play's 2:1 limit, status bar cropped, graphite side padding). Taken 2026-12-20 on the Pixel 9 emulator from the 127 source, dark theme, Columbus, no radio connected (no simulator tags shown). Upload order:

1. 01-drive-map: drive map with coverage and repeaters
2. 02-map-layers: map styles and coverage layers
3. 03-map-guide: what the colours mean
4. 04-network-explorer: live packets and observers
5. 05-planner: will two radios hear each other
6. 06-propagation-lab: range outlook
7. 07-contacts-map: contacts on the map
8. 08-trace-path: trace a route hop by hop

Icon `store/play/icon-512.png`, feature graphic `store/play/feature-graphic.png`.
