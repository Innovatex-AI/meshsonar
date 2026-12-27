<div align="center">

<img src="docs/images/icon.png" alt="MeshSonar" width="112" height="112">

# MeshSonar

**Drive. Ping. See who hears you.**<br>
A free, open-source [MeshCore](https://meshcore.co.uk) wardriving and companion app for iPhone, iPad and Android.

[![Website](https://img.shields.io/badge/website-meshsonar.com-0f766e?style=flat-square)](https://meshsonar.com)
[![iOS](https://img.shields.io/badge/iOS%20%7C%20iPadOS-App%20Store-0f766e?style=flat-square)](https://apps.apple.com/us/app/meshsonar/id6829266096)
[![Android](https://img.shields.io/badge/Android-APK-0f766e?style=flat-square)](https://github.com/Innovatex-AI/meshsonar/releases/latest)
[![Flutter](https://img.shields.io/badge/built%20with-Flutter-0f766e?style=flat-square)](https://flutter.dev)
[![License: GPL v3+](https://img.shields.io/badge/license-GPL--3.0--or--later-0f766e?style=flat-square)](LICENSE)

</div>

MeshSonar turns your MeshCore companion radio into a coverage survey tool. While you drive, it sends a short ping
through your radio, listens for every repeater that echoes it, and records where the ping went and how strong the
signal was (SNR). The drive lands on a live map, in a drive report, and on the shared community map at
**[meshsonar.com](https://meshsonar.com)**, so everyone can see where the mesh actually reaches and where it does not.

No account. No sign-up. Open the app and it creates its own driver key.

It works with any MeshCore companion radio over Bluetooth, or over Wi-Fi if the radio has it, and it is a full companion
app too: chats, channels, contacts, rooms and repeater administration.

**Get it:** [App Store](https://apps.apple.com/us/app/meshsonar/id6829266096) (iPhone and iPad, iOS 18 or newer) ·
[Android APK](https://github.com/Innovatex-AI/meshsonar/releases/latest) (Android 7.0 or newer) ·
[Heltec V4 firmware](https://meshsonar.com/firmware/) ([source](https://github.com/Innovatex-AI/meshsonar-firmware)) ·
[set-up steps](https://meshsonar.com/app)

<table>
<tr>
<td width="33%"><img src="docs/images/drive.jpg" alt="Live drive: heard box, hexagon coverage, repeaters"></td>
<td width="33%"><img src="docs/images/link-lines.jpg" alt="Tap a repeater: lines to every cell it was heard in, in a collapsed panel"></td>
<td width="33%"><img src="docs/images/layers.jpg" alt="Map layers: hex coverage, links, repeaters, pings, network coverage"></td>
</tr>
<tr>
<td align="center"><sub><b>Drive</b><br>who hears you, live</sub></td>
<td align="center"><sub><b>Link lines</b><br>tap a repeater or a cell</sub></td>
<td align="center"><sub><b>Layers</b><br>your drive and the network</sub></td>
</tr>
</table>

<sub>Screenshots are from a debug build with the built-in simulator (no radio, simulated GPS); release builds always use your real radio and GPS.</sub>

## What you get

**Survey**
- **Pings through your own radio.** Connect a MeshCore companion radio over Bluetooth. The app pings on the interval and distance you choose and listens for echoes for 10 seconds (the default listen window). A ping carries no location and nothing about you on the air: just `MS:` and 10 random characters.
- **Every echo recorded.** Which repeater, SNR, RSSI, hops and path, for every ping, including the pings nobody heard. "Heard nothing" is data too.
- **Save first.** Every ping is on disk the moment it finishes. Drives upload when you are online, retry safely, and can be exported as files.
- **Built for the road.** A drive keeps recording with the screen locked (iOS can still end a background app, so check the report), reconnects a dropped radio, handles bad GPS and clock drift, and keeps recording with no signal (pings are saved on the phone first and uploaded later).

**See**
- **A map that tells the truth.** Hexagons on the same grid as the website (H3, finer as you zoom in). Green and the other strength colours mean measured signal; **grey means mapped but nothing heard**; purple means heard but no signal reading.
- **Link lines.** Tap a repeater: orange lines run to every cell it was heard in. Tap a cell or a ping: lines run to every repeater that heard it. Each line carries its SNR. A small collapsed panel keeps the map in front, and expands for the numbers.
- **Heard box and drive report.** Who is in range right now with distance and SNR, then after the drive: signal, noise, speed and elevation over the route, a map and a page for each repeater, how far your pings travelled, and a picture, PDF or spreadsheet to share.

**Own your radios**
- **Claim your radio or repeater.** Prove you control it by signing a challenge with your radio's key, or by logging in to your repeater over the mesh. Claiming only lets you manage a radio (name, position visibility); it never decides whether its data counts. Your repeater's admin password never leaves your phone.

**Open and private by design**
- Anyone with a key contributes; nothing is held back for approval. By default the start and end of each drive are trimmed before anything is shown (you can change the distance), and pings inside your own privacy zones never show. You can delete all your data and your key from inside the app.
- The wire format is open: the [MeshSonar Drive Format](https://meshsonar.com/docs/drive-format) is documented so other apps can feed the same map.

## How it works

```mermaid
flowchart LR
    P["📱 MeshSonar app<br/>GPS + drive logic"] <-- Bluetooth --> R["📻 Your MeshCore radio"]
    R -. "ping (LoRa)" .-> T["📡 Repeaters"]
    T -. "echo + SNR" .-> R
    P -- "drives, retry-safe" --> S["☁️ meshsonar.com<br/>community map"]
    O["👁 Observers"] -. "adverts, packets" .-> S
```

1. The app sends a ping on a channel (default `#wardriving`) through your radio.
2. Repeaters that hear it relay it; your radio hears the relays and reports who and how well.
3. The app saves the ping with GPS, and uploads the drive to [meshsonar.com](https://meshsonar.com).
4. The site rolls every driver's pings up onto hexagons, so the map shows real, measured coverage.

## Get the app

Everything is also on **[meshsonar.com/app](https://meshsonar.com/app)**.

- **iPhone and iPad:** **[on the App Store](https://apps.apple.com/us/app/meshsonar/id6829266096)**, iOS 18 or newer.
- **Android:** direct download. Get `MeshSonar-…-arm64.apk` from the **[latest Android release](https://github.com/Innovatex-AI/meshsonar/releases/latest)** on the phone, open it, allow your browser to install apps, and tap Install (if Play Protect warns, tap More details, then Install anyway). Step-by-step: [meshsonar.com/app#android](https://meshsonar.com/app#android). Android 7.0 or newer.
- **Build it yourself:** see below. The code is GPL-3.0-or-later; macOS and Linux builds exist too.

You also need a **MeshCore companion radio** (Bluetooth) and, to cover ground, a car.

## Build and test

```sh
flutter pub get
flutter analyze
flutter test                       # unit, widget, contract and end-to-end tests
flutter build ios --release        # needs your own Apple team: see docs/DEVELOPMENT.md
```

Your Apple team ID goes in the untracked `ios/Flutter/Signing.xcconfig`; nothing secret is committed. Use
`xcrun devicectl device install app` to put a build on a phone (never `flutter install`: it wipes on-device drives).
Some contract tests run the real website endpoint code when a checkout of the website repo is available, and skip
otherwise. Full details are in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Documentation

| Document | What is in it |
|---|---|
| [ARCHITECTURE](docs/ARCHITECTURE.md) | Layers and dependency rules, a drive end to end, state, timers, the save-first rule |
| [PROTOCOL](docs/PROTOCOL.md) | The MeshCore companion protocol as implemented: BLE, frames, channel crypto, ping text, echo recognition, claims |
| [DATA_MODEL](docs/DATA_MODEL.md) | Every record field with units, on-device storage, crash recovery, export format, sync rules |
| [FEATURES](docs/FEATURES.md) | Every screen and behaviour rule |
| [DEVELOPMENT](docs/DEVELOPMENT.md) | Mac set-up, signing, installing on a phone, running every kind of test, release checklist |
| [TESTING](docs/TESTING.md) | What each test file covers and how to run subsets |
| [APP_STORE](docs/APP_STORE.md) | App Store and TestFlight answers: privacy, review notes, encryption |
| [PORTING](docs/PORTING.md) | Reusable code, platform seams, and a rewrite guide for other platforms |
| [REGIONS_AT_SCALE](docs/REGIONS_AT_SCALE.md) | How the app copes with hundreds of regions |
| [CHANGELOG](docs/CHANGELOG.md) · [ROADMAP](docs/ROADMAP.md) | What changed, and what is next |

Code lives in `lib/core` (model, store, server client, sync; pure Dart), `lib/radio` (MeshCore protocol, wardrive
engine, Bluetooth), `lib/app` (state and wiring) and `lib/ui` (screens, map, report). Contributors and coding agents:
start with [AGENTS.md](AGENTS.md).

## Community and credits

MeshSonar is built for the MeshCore community and shares the idea of crowd-sourced coverage with
[MeshMapper](https://meshmapper.net); the two projects are independent. Map data © [OpenStreetMap](https://www.openstreetmap.org/copyright)
contributors; repeater positions from [MeshCore Map](https://map.meshcore.io); weather from [Open-Meteo](https://open-meteo.com).
Ported and adapted code from the MeshCore firmware, the MeshMapper web client and MeshCore Open is credited in
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

## License

[GPL-3.0-or-later](LICENSE), with an added permission (GPL section 7) to ship through the App Store and Google Play. Versions up to 0.50.x were MIT ([LICENSE-MIT-PRIOR](LICENSE-MIT-PRIOR)). Bluetooth uses `flutter_reactive_ble` (BSD-3-Clause), so there is no paid licence to carry.
