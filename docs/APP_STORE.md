# App Store submission: MeshSonar (com.meshsonar.app)

Everything App Store Connect asks for, matched to what the app really does (audited against the App Review Guidelines on
2026-10-30). The privacy answers below mirror `ios/Runner/PrivacyInfo.xcprivacy` exactly; `test/ui/app_store_readiness_test.dart`
pins the plist, manifest and icon facts this document relies on.

## 1. Audit result (what was checked, what was fixed)

| Area | State |
|---|---|
| Privacy policy URL | `https://meshsonar.com/privacy` is live (HTTP 200). Linked in the app from Settings > Privacy & data sharing > Privacy policy, About, and the driver-key request form. **Content gap: see section 9, item 1.** |
| Account / data deletion (5.1.1(v)) | Settings > Privacy & data sharing > **Delete my data and account**: delete context and observer packets on the server, delete saved context on the phone, **Delete my account** (opens the website page that deletes account, drives, pings and revokes keys), delete all drives on this phone, remove the driver key from this phone. The account itself is a website account (emailed sign-in link); the deletion page is `/me/privacy` > "Delete my account". The server has no driver-key-authenticated account delete, so the in-app button hands off to that page. |
| Background location | Reality: "While Using" first, then the one-time "Always" upgrade after an in-app explainer (`always_location_screen.dart`). During a drive: `allowBackgroundLocationUpdates`, blue indicator, no auto-pause. Between drives: nothing in the background. The old low-power background region stream (idle watcher with "Always") was **removed** in this audit so background location is for recording a drive only, matching the permission string. |
| `bluetooth-central` | Real: the BLE link to the companion radio must survive a locked screen during a drive. App never advertises (peripheral string removed). |
| Info.plist | Added `ITSAppUsesNonExemptEncryption=false`, `UIRequiredDeviceCapabilities` (arm64, bluetooth-le, location-services). Removed unused `NSBluetoothPeripheralUsageDescription`. Location strings rewritten to match behaviour. No `LSApplicationQueriesSchemes` needed (only `launchUrl`, never `canLaunchUrl` on a custom scheme). No camera, mic, contacts, photos, tracking, local network keys: none are used. |
| PrivacyInfo.xcprivacy | Tracking false, no tracking domains, 10 collected types (section 5; photos and coarse location added in build 62), required-reason API: file timestamps `C617.1` (own cache files: region cache, repeater reach, drive env cache). No other required-reason API in app code (no UserDefaults, disk space, boot time, active keyboard). Verified in the release build: 9 plugin bundles (share_plus, sensors_plus, device_info_plus, connectivity_plus, url_launcher_ios, wakelock_plus, geolocator_apple, battery_plus, package_info_plus) and Flutter.framework ship their own manifests (all tracking false, no tracking domains); flutter_blue_plus, path_provider and h3 ship none and use no required-reason API. Re-check in the Xcode Privacy Report on the archive (section 9). |
| Icons / launch | All sizes in `AppIcon.appiconset` present, every file opaque RGB (no alpha, 1024 marketing icon included). Launch storyboard is a branded dark teal with the logo, no placeholder. |
| Licences | Bluetooth is `flutter_reactive_ble` (BSD-3-Clause, free for commercial use); it replaced the paid-for-profit `flutter_blue_plus`. The in-app About list and THIRD_PARTY_NOTICES.md say so. "All package licences" opens Flutter's full licence page. |
| Simulator | REMOVED from release builds (Oct 30, `lib/app/build_flags.dart`, verified by `scripts/verify_release_no_sim.sh`); debug builds keep it for tests and screenshots. Was: clearly labelled everywhere ("SIMULATED GPS & RADIO" chip/map tag). Fixed: simulated drives are **never uploaded** and the simulator's packets are never shared (previously a keyed phone would have sent made-up Westerville drives to the community map). It is not a reviewer path: section 7 says a real radio is needed and points to the demo video. |
| Permission denial | Location denied or off: the drive does not start and says how to fix it; Bluetooth denied/off: scan says so with a Settings pointer and explains what to do; Motion denied: reported, never nagged. Nothing crashes (existing tests `drive_flow_test`, `connect` flows). |
| iPad / Dynamic Type / dark mode / VoiceOver | All screens use `SafeArea`/lists, portrait and landscape on iPad (all four orientations enabled), dark theme (system), IconButtons all carry tooltips, map repeater and observer markers now carry VoiceOver labels (they had none). New test lays out the delete screen at 2x text on 1024x1366, 1366x1024, 507x1024 and 375x667 windows. Real-device VoiceOver/multitasking pass is still to do on the iPad (section 9). |
| Placeholder / debug UI | None found: no debug banners, no lorem text, no TODO screens reachable. |

## 2. Listing text

Goes in with the next App Store version (the name, subtitle, keywords and description can change only with a new version).
Google Play uses the same words: `docs/PLAY_STORE.md` section 3. Words already in the name or subtitle are left out of the keywords.

- **Name (max 30):** MeshSonar: MeshCore Wardriving
- **Subtitle (max 30):** Coverage maps, chat, planner
- **Category:** Primary **Utilities**, secondary **Navigation**
- **Price:** Free
- **Promotional text (max 170):** Drive with your MeshCore radio and see which repeaters hear you. Chat over the mesh, look after your repeaters and plan new sites, all in one app.
- **Description (max 4000):**

  MeshSonar is a free, open-source MeshCore wardriving and companion app. Pair your radio, drive, and see where the mesh can hear you.

  It works with any MeshCore companion radio, over Bluetooth or Wi-Fi. On a drive, MeshSonar sends short pings on the #wardriving channel, records which repeaters answer and how strongly, and puts each result on your region's coverage map. Pings are saved on the phone first and upload when you have signal again.

  COVERAGE
  • Live coverage map for your region, in hexagons from about 160 ft across, colored by signal
  • Tap a hexagon or a repeater to see which repeaters and areas it reaches
  • Pinging that adapts to the map: quick zero-hop checks on roads already mapped, floods to #wardriving only where the map is blank

  DRIVE REPORTS
  • Your route colored by signal, replies, noise or speed
  • Signal, noise floor and speed charted along the drive
  • A map for each repeater you heard
  • Share it as a picture, a PDF or a spreadsheet

  COMPANION
  • Channels, direct messages and rooms, with delivery status and Try again
  • Contacts, adverts, trace path and nearby discovery
  • Repeater admin: log in, read status and change settings

  YOUR REPEATERS
  • Battery, last heard, traffic and neighbors, charted day by day
  • An alert when one goes quiet
  • New and quiet repeaters on the map: first heard, or gone silent, in the last 24 hours, 72 hours or 7 days
  • Claim a repeater you run to rename it, hide it or take it off the map

  NETWORK AND PLANNING
  • Live packets, and the path each one took
  • Find a node in any region, and see the links between neighboring regions
  • Planner: check a link over real terrain, see a radio's likely coverage, and find sites for a new repeater
  • Propagation Lab: how far radio should reach now and over the next two days
  • Noise floor, RX log, telemetry and regions

  ON THE ROAD
  • CarPlay: nearest repeaters on a map, places that need coverage, drive controls, propagation and My repeaters
  • Siri reads new mesh messages aloud and sends the replies you speak

  PRIVACY
  • Nothing to sign up for: the app makes a random driver key the first time it opens
  • If you want one, an account keeps your radios and settings the same on all your devices
  • On the air, a ping carries only "MS:" and a random tag
  • By default the start and end of every drive are left off public maps, and you can draw privacy zones
  • The app shares the public packets your radio hears with the live map, never direct messages or private channels, and one switch turns it off
  • Each kind of shared data has its own switch in Settings > Sharing & privacy, and Settings > Account lets you delete your data and account

  Drives and chat need a MeshCore companion radio. Without one you can still browse the coverage map, the planner and Propagation Lab.

  User guide with pictures: https://meshsonar.com/guide
  The app's source code is on GitHub (GPL).

- **Keywords (max 100, comma separated, no spaces):** `lora,mesh,repeater,radio,off-grid,ham,signal,rf,companion,heltec,node,antenna,propagation,carplay` (97)
- **Support URL:** `https://meshsonar.com/support`
- **Marketing URL:** `https://meshsonar.com/app`
- **Privacy Policy URL:** `https://meshsonar.com/privacy`
- **Copyright:** 2026 MeshSonar contributors

## 3. Age rating questionnaire

Answer "None" / "No" for: cartoon or fantasy violence, realistic violence, sexual content or nudity, profanity or crude humour authored by us, horror, alcohol/tobacco/drugs, medical/treatment info, gambling, contests, loot boxes, unrestricted web access (the app only opens meshsonar.com pages and a map-pack download from our own host).
**User-generated content: answer YES (changed from the first draft).** Since the chat redesign and photo messages (builds 59-61) the app shows text other people send over the MeshCore mesh (direct messages, rooms, public and `#hashtag` channels; this comes from radios, not from our server, and MeshSonar cannot moderate it) and photos a user chooses to send (stored on our server). Set the age rating from Apple's questionnaire with UGC = yes and unmoderated mesh text; do not claim 4+. Record the resulting rating here after App Store Connect computes it.
**Guideline 1.2 (UGC) controls, as built:** report a photo (`Report this photo`, with a choice whether moderators may see it; viewer and message menu; `docs/runbooks/photo-takedown.md` in meshcore-insights), delete your own photo, **Block contact** (Contact edit sheet: a blocked contact's messages are marked read and the contact is hidden from lists; Undo), a Terms of service page (`/terms`, linked from Settings > Privacy & data sharing and the website) (use of MeshSonar, photos and chat, reports); confirm before submitting that it states what is not allowed and gives a contact address (checklist item 1). Private (end-to-end encrypted) photos cannot be scanned by the server by design; reports, the 30-day expiry and `/terms` cover them. The planner adds no UGC: shared plan links carry only a plan the sender made and are decoded on the phone.

## 4. Export compliance

Answer: **the app uses encryption, all of it standard.** HTTPS and the Bluetooth link's pairing come from the system. The app also carries its own AES-GCM (the `cryptography` package): an encrypted backup (`lib/chat/backup_crypto.dart`) and private photos (`lib/core/private_photo.dart`). It reads MeshCore channel packets with the standard algorithms MeshCore uses (`lib/radio/crypto.dart`). Nothing is proprietary.

`ITSAppUsesNonExemptEncryption = false` is set in Info.plist, so App Store Connect does not ask on each build. Apple's table ([export compliance documentation](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/), read Dec 26 2026) asks for nothing more in the US, Canada or Australia for standard algorithms. **For France it asks for a French encryption declaration**, uploaded in App Store Connect, because the algorithm is not the system's own. So: leave France out, or upload the declaration first. China mainland has its own list (company name in Chinese, a security assessment for end-to-end encrypted messages): leave it out.

## 5. App Privacy questionnaire ("Data collection")

"Do you or your third-party partners collect data from this app?" **Yes.** Tracking: **No** (no data is used to track; no ATT prompt; `NSPrivacyTracking` false). All of it is **Linked to the user's identity** (it travels with the driver key) and **not used for tracking**. These match `PrivacyInfo.xcprivacy` one for one:

| Apple category > type | Linked | Tracking | Purposes | What it is |
|---|---|---|---|---|
| Location > **Precise Location** | Yes | No | App Functionality, Analytics | Where each ping of a drive you start was sent; altitude and direction of travel (stored on the phone; uploaded only when the server accepts it) |
| Location > **Coarse Location** | Yes | No | App Functionality, Analytics | The roughly 2.4 km area (H3 res-7 cell) a phone was in, on the radio packets it uploads in the background when Share with MeshSonar is on (none with Region only) |
| User Content > **Photos or Videos** | Yes | No | App Functionality | A photo the person sends in a chat: uploaded to the server (plain for public channels; encrypted on the phone first for private chats, so the server stores ciphertext only); location and camera details are removed on the phone before upload |
| Identifiers > **User ID** | Yes | No | App Functionality | The driver key |
| Contact Info > **Name** | Yes | No | App Functionality | Typed when requesting a driver key; only the server admin sees it |
| Contact Info > **Email Address** | Yes | No | App Functionality | Optional, same request |
| Other Data > **Other Data Types** | Yes | No | App Functionality, Analytics | Headers of radio packets the radio hears (type, relay path, signal, time, region; no message content, no location); phone air-pressure readings |
| Diagnostics > **Performance Data** | Yes | No | App Functionality, Analytics | Phone battery level and charging state during a drive |
| Diagnostics > **Other Diagnostic Data** | Yes | No | App Functionality, Analytics | System version, phone model code, app build; the companion radio's battery, uptime, counters and settings; problem reports |
| User Content > **Other User Content** | Yes | No | App Functionality | The text of a problem report the person chooses to send |

Observer and MQTT feeds (0.38): the observer data (public packet bytes, signal, time, the roughly 2.4 km cell, a random per-install observer id) is already covered by the Other Data, Coarse Location and User ID rows. An MQTT feed the user adds sends public packets and the radio's public key to a third-party site chosen by the user; nothing is sent until they add and turn one on (presets ship off), so no extra Apple data type is needed, but the privacy policy names it (`/privacy`, MQTT section) and the app says it before a feed is turned on. The Find sites wizard's ZIP or address is looked up on the phone by Apple's geocoder and is not sent to MeshSonar; the point sent is rounded to about 1 km.

Notes for the form: nothing is collected for advertising, third-party advertising, product personalization or marketing. Health & Fitness is not declared (barometer is not HealthKit). No data from a Simulator drive is collected. Some types (altitude/direction, barometer, battery, device, radio health) are recorded on the phone and uploaded only to a server that says it accepts them; they are declared anyway so the label never has to change. Users can turn each category off in Settings > Privacy & data sharing and erase it from the server in Settings > Delete my data and account.

## 6. Permission strings as shipped

- Bluetooth: "MeshSonar connects to your MeshCore companion radio over Bluetooth to send wardriving pings, hear repeater echoes and carry your chat messages. While it is connected and the app is running, your phone is an observer: it shares the public packets your radio hears with MeshSonar (turn this off in Settings with Share with MeshSonar). A drive keeps recording in the background while the screen is locked."
- Camera: "Take a photo to share in a chat. The photo is uploaded to MeshSonar's server so the chat link can show it (encrypted on this phone first in private chats; its location and camera details are removed). MeshSonar also uses the camera when you tap Scan QR code, to read a MeshCore channel or contact code; nothing from a scan is recorded."
- Photo library: "Pick a photo to share in a chat. The photo is uploaded to MeshSonar's server so the chat link can show it (encrypted on this phone first in private chats; its location and camera details are removed)." Add-only: "Save a photo from a chat to your Photos."
- Location (When In Use): "MeshSonar records where each ping was sent so your drive can be mapped, shows you on the coverage map and works out which MeshSonar region you are in."
- Location (Always and When In Use): "While you record a drive, MeshSonar keeps placing each ping on the map when the screen is off or another app (like navigation) is in front. iOS shows a blue indicator while it does. Your position is not used in the background when you are not recording a drive, and is never put in the on-air ping. If Share with MeshSonar is on, packets your radio hears in the background are sent to the server tagged only with the roughly 1.5 mile (2.4 km) area MeshSonar last knew (or nothing, if you chose Region only)."
- Motion & Fitness: "MeshSonar reads air pressure from your phone's barometer during a drive, to explain changes in radio range. It is saved with your drive. You can turn it off in Settings > Privacy & data sharing."

The app works fully on "While Using" (drives need the screen on or the app visible) and degrades honestly: it explains the Always request first and never asks twice.

## 7. App Review notes (paste into "Notes")

> MeshSonar is a companion app for MeshCore LoRa mesh radios (a small battery-powered radio the user pairs over Bluetooth). It records radio coverage while driving. Recording a drive needs that radio, so a **demo video** of a full drive with a real radio is attached under App Review Information (record one before submitting: connect, antenna sheet, Start drive, pings and echoes on the map, Stop, report). Everything that does not need the radio can be reviewed in the app without one: the Region tab (live community data), Drives, Settings, the privacy disclosure and the account and data deletion flow. There is no demo mode in the shipped app.
>
> Without hardware, reviewers can open every screen except an active drive:
> 1. Launch the app and swipe through the intro (the third page says the driver key is created automatically).
> 2. If a privacy disclosure sheet appears, tap **Continue**.
> 3. (Needs a radio; shown in the demo video.) A "How is this radio's antenna set up?" sheet appears. Type any gain (for example 3) and height (for example 1.5), tap **Save antenna**.
> 4. (Needs a radio; shown in the demo video.) On the Drive tab tap **Start drive**. Allow location "While Using". An explanation screen about "Always" location appears once; **Continue** (asks iOS for Always) or **Not now** both work. Pings, repeater echoes and the live map update as the radio hears them. Tap **Stop drive**; open the Drives tab for the report. A release build has no simulated drive: a drive needs a connected radio, so please use the demo video for this step.
> 5. Settings > Privacy & data sharing shows every data switch, the privacy policy link, and **Delete my data and account** (account deletion and data erasure).
>
> Accounts: none are required. A "driver key" (optional) is requested in Settings > Account & driver key to upload real drives to meshsonar.com; reviewers do not need one. Account deletion is in Settings > Privacy & data sharing > Delete my data and account; "Delete my account" opens meshsonar.com/me/privacy where the signed-in user deletes the account.
>
> Background modes: **location** is used only while a drive is recording, so pings keep their position when the screen is off or navigation is in front (the blue location indicator is shown). **bluetooth-central** keeps the link to the paired radio alive during that drive; a drive records with the screen locked. Delivery of incoming chat messages while the app is in the background is not claimed. Observer: while the radio is connected and the app is running, the phone shares the PUBLIC packets its radio hears with MeshSonar (Settings > Observer > Share with MeshSonar, on by default, one switch to turn it off and clear the queue; disclosed on first launch in a sheet). **Nothing uses location in the background when no drive is recording**; the observer sends only a roughly 2.4 km area (or nothing with Region only), and the app makes no claim of background service beyond what iOS keeps running (the `bluetooth-central` link). **MQTT feeds (Settings > Observer):** optional, all off until the user adds one; each sends only public packets and the radio's public key to a site the user chose (never position, name or private messages), with the password in the Keychain. **Plan tab:** the Planner needs no account or radio; try Plan > Link or Find sites (it uses the network; coordinates and settings leave the phone, never a name). Plan links open the app through `meshsonar://plan#...` and, from Messages or Mail, through the universal link `https://meshsonar.com/share/plan#...` (Associated Domains `applinks:meshsonar.com`; the site serves the apple-app-site-association file).
>
> Nothing is sent on the air that identifies the user: the ping text is "MS:" plus 10 random characters.

Demo account: none needed. Contact: Andy (KE4BFI), alamb@innovatexit.com, phone number in App Store Connect.

## 8. Screenshots

`store/ios/iphone-6.9/` (7, 1320x2868) and `store/ios/ipad-13/` (6, 2064x2752), upload order = file name. Made 2026-12-28 from the code of
the 1.0.37 branch (fa9b1461 and e4d04333, the iPad live picture 3d9e4b80), dark look, made-up people and repeaters. How to make them again: `tool/store_shots/README.md`. They can change only with a new
version, so a new set goes in with the build it shows. The pictures and the description are checked at every release:
`docs/keep-current.md` in meshsonar-infra.

## 9. Pre-submission checklist

Do in this order. Items 1 and 2 block review or legality and are recorded in `meshsonar-infra/docs/HANDOFF.md`.

1. **Website privacy policy content.** `https://meshsonar.com/privacy` explains what is public but does not yet list what the *app* collects, retention, or a contact address. Guideline 5.1.1(i) requires that. Add to meshcore-insights `src/routes` privacy page: the table in section 5 (what, why, linked to driver key), "Bluetooth, location and motion permissions: what for", retention, how to delete (in app and `/me/privacy`), contact `alamb@innovatexit.com`, and that the Simulator shares nothing. Make `https://meshsonar.com` also show a Support contact (support URL).
2. ~~FlutterBluePlus commercial licence~~ Resolved: the BLE package was replaced by flutter_reactive_ble (BSD-3-Clause). A real-radio test of connect, notify and write on iPhone and iPad is required before the first TestFlight upload.
3. App Store Connect: create the app record with bundle id `com.meshsonar.app`, fill sections 2 to 5.
4. Signing: in Xcode set the Team, let it manage signing; `flutter build ipa --release` then upload with Transporter (or Xcode Organizer). Do **not** use `flutter install` on the phone.
5. Open the archive's **Privacy Report** (Xcode Organizer > Generate Privacy Report) and confirm the aggregated manifest shows only the types in section 5 and no plugin declares an extra tracking domain.
6. TestFlight internal group (iPhone 16 Pro Max, iPad Pro): test on device: Bluetooth permission prompt, Location "While Using" then "Always" upgrade, locked-screen drive with navigation in front (ROADMAP P1), blue indicator, Motion prompt, VoiceOver on Drive/Connect/Settings, iPad portrait + landscape + Split View/Slide Over, largest Dynamic Type (Accessibility sizes), dark mode, deny each permission in turn and confirm the app explains and does not crash.
7. Bump `pubspec.yaml` version/build and `test/app/app_version_test.dart` together (lead does this once).
8. Run the gate: `flutter analyze`, `flutter test`, `flutter build ios --release --no-codesign`.
9. Fill App Review notes (section 7), screenshots (section 8), age rating (section 3), export compliance (section 4).
10. Submit for review.
