# Third-party notices

MeshSonar is licensed under GPL-3.0-or-later with an added permission to ship through app stores (see LICENSE; versions up
to 0.50.x were MIT, see LICENSE-MIT-PRIOR). It contains code ported or adapted from the projects below (MIT unless a section
names another licence) and credits the data, fonts, algorithms and message formats it uses. The full MIT License text is in the section
"MIT License" below; other licences are linked in their own sections.

## Radio (lib/radio/)

### MeshCore firmware
Copyright (c) 2025 Scott Powell / rippleradios.com — https://github.com/meshcore-dev/MeshCore

Companion-protocol command/response/push codes and byte layouts (examples/companion_radio/MyMesh.cpp), the
over-the-air packet format (src/Packet.h, src/Packet.cpp), path-append rule (src/Mesh.cpp), group-text encryption
(src/Utils.cpp, src/Mesh.cpp, src/helpers/BaseChatMesh.cpp) and the node-discovery control payloads
(examples/simple_repeater/MyMesh.cpp) were re-implemented in Dart from this source.
Used in: lib/radio/protocol.dart, lib/radio/packet.dart, lib/radio/crypto.dart, lib/radio/companion_link.dart,
lib/radio/simulator.dart.

### MeshMapper web client
Copyright (c) 2025 MrAlders0n — MeshMapper wardriving client (content/wardrive.js, content/mc/)

Wardriving behaviour adapted: #wardriving channel join/creation and key derivation, the "@[MapperBot] lat, lon [power]"
ping text, echo recognition (channel hash + decrypt + text match + first path hop, best SNR per repeater), listen
window, distance rule and noise-floor read via radio stats.
Used in: lib/radio/wardrive_engine.dart, lib/radio/packet.dart, lib/radio/companion_link.dart.

### MeshCore Open
Copyright (c) 2025 zjs81 — https://github.com/zjs81/meshcore-open

BLE service/characteristic UUIDs and connection sequence (scan filtered on service UUID, MTU 185 where supported,
notify on TX, write-without-response to RX), path_len hash-size decoding and frame-builder conventions.
Used in: lib/radio/ble_transport.dart, lib/radio/packet.dart, lib/radio/protocol.dart.

### Dependency note: flutter_reactive_ble (BSD-3-Clause)
lib/radio/ble_transport.dart uses the `flutter_reactive_ble` package (5.4.x, © Philips Hue / Signify, BSD-3-Clause,
free for commercial use). It replaced `flutter_blue_plus` (FlutterBluePlus License, paid for for-profit use) in
0.21.0. No flutter_reactive_ble code is copied into MeshSonar; it is a pub dependency.

## Chat (lib/chat/)

Link and QR formats (`meshcore://channel/add`, `meshcore://contact/add`, legacy advert hex) follow MeshCore `docs/qr_codes.md` and
MeshCore Open `lib/utils/contact_qr.dart` (both MIT, see above); re-implemented, no code copied. Used in: lib/chat/mesh_links.dart.

The order of the 184 reaction emoji and the short reaction hash (`r:{hash}:{index}`) are from MeshCore Open `lib/widgets/emoji_picker.dart` and
`lib/helpers/reaction_helper.dart` (MIT, see above). Read only. Used in: lib/chat/reactions.dart.

### MeshCore One
https://github.com/MeshCore-One/MeshCoreOne (GPL-3.0)

The chat flow follows MeshCore One's behaviour (messaging plan r2): the conversation list and its filter, the thread's runs,
times and status icons, the sender-clock rule (5 minutes ahead / 6 months behind), the direct-message retry budget (4 on the
path, one reset, 4 by flood), the 150-byte and 139-byte text limits, room login states and the room keep-alive, the
reaction wire format (read only) and the link-preview safety rules. Re-implemented from a description of the behaviour; no
code, strings, icons or other assets were copied. Used in: lib/chat/, lib/ui/chat/, lib/app/room_sessions.dart,
lib/core/link_preview_fetch.dart.

### Dependency note: chat packages
`sqlite3` (MIT, Simon Binder; bundles SQLite, public domain), `flutter_secure_storage` (BSD-3-Clause, Julian Steenbakker),
`archive` (MIT), `cryptography` (Apache-2.0, Gohilla; pure Dart AES-GCM and PBKDF2). All are pub dependencies; no code is copied.

### MIT License (applies to each of the above)

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit
persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the
Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

## Map and fonts (lib/ui/)

### Barlow typeface
Copyright 2017 The Barlow Project Authors (https://github.com/jpt/barlow). Licensed under the SIL Open Font License 1.1;
the full licence is bundled at assets/fonts/Barlow-OFL.txt. Used as the app typeface (Barlow, Barlow Semi Condensed).

### Base map (OpenStreetMap data, Protomaps, OpenFreeMap)
Map data © OpenStreetMap contributors, available under the Open Database License (https://www.openstreetmap.org/copyright).
The road and dark maps are MeshSonar's own vector tiles built by Protomaps (https://protomaps.com) from OpenStreetMap data,
drawn with styles generated from @protomaps/basemaps (BSD-3-Clause). The fallback is OpenFreeMap (https://openfreemap.org,
OpenMapTiles styles: BSD-3-Clause code, CC-BY 4.0 design). Topo is the same Protomaps map in a topographic palette. Satellite is Esri World Imagery (through MeshSonar's proxy, "Powered by Esri. Source: Esri, Maxar, Earthstar Geographics, and the GIS User Community") and USGS National Map imagery (NAIP). The app shows the credit of
the source drawn on every map. Map rendering uses flutter_map, vector_map_tiles and vector_tile_renderer (BSD-3-Clause).

## Data (shown in the drive report)

### Open-Meteo
Weather data by Open-Meteo.com (CC BY 4.0) — https://open-meteo.com

The weather block of the drive report shows hourly weather (temperature, humidity, dew point, wind, precipitation, cloud
cover, station pressure) that the MeshSonar server looked up from Open-Meteo for a cell of about 5 km around a drive. The
phone never contacts Open-Meteo and sends no position to it. The data is licensed under Creative Commons Attribution 4.0
(https://creativecommons.org/licenses/by/4.0/); the credit line above is shown directly under any weather values. Open-Meteo's
free API is for non-commercial use only: check its terms (or use its paid or self-hosted service) before any commercial use.
Used in: lib/core/drive_env_cache.dart, lib/ui/report/drive_weather_section.dart.

## MeshTrack (lib/core/meshtrack/)

### Open Location Code
Copyright 2014 Google Inc. — https://github.com/google/open-location-code — Apache License 2.0
(https://www.apache.org/licenses/LICENSE-2.0)

MeshTrack writes and reads positions as Plus Codes (Open Location Code). The encoder and decoder were written in Dart from
the published specification (docs/specification.md) and follow the reference implementation's algorithm; they run on the
phone and call no Google service. The upstream test vectors (test_data/encoding.csv, decoding.csv, shortCodeTests.csv,
validityTests.csv) are copied unchanged under test/fixtures/olc/ with their licence header and the full licence text
(test/fixtures/olc/LICENSE).
Used in: lib/core/meshtrack/plus_code.dart, lib/core/meshtrack/mt_wire.dart, lib/core/meshtrack/interop.dart.

### MeshCore-TEAM
Copyright tmacinc — https://github.com/tmacinc/MeshCore-TEAM — Creative Commons BY-NC-SA 4.0
(https://creativecommons.org/licenses/by-nc-sa/4.0/)

So that MeshCore-TEAM users show on a MeshTrack map, MeshSonar reads that app's `#TEL:` position messages (base64 of 11
bytes: latitude and longitude as big-endian int32 x 1e7, then battery and forwarding bytes) and hides its `#CAP:`
messages. The message format was read from its source (lib/models/telemetry_message.dart, capability_message.dart) for
interoperability only. No MeshCore-TEAM code is copied or adapted; the receive-only parser was written from the format.
Used in: lib/core/meshtrack/interop.dart.

## MeshSonar radio over Wi-Fi (lib/core/msradio/, lib/platform/)

### Dependency note: MeshSonar radio packages
`bonsoir` 7.x with `bonsoir_platform_interface`, `bonsoir_android`, `bonsoir_darwin`, `bonsoir_linux`, `bonsoir_windows`
(MIT, Copyright (c) 2019 Hugo Delaunay "Skyost", https://github.com/Skyost/Bonsoir): DNS-SD browse for `_meshsonar._tcp`
on Bonjour and Android NSD. Used in: lib/platform/ms_service_browser.dart.
`file_picker` 13.x with `file_picker_platform_interface`, `android_file_picker`, `file_picker_darwin`, `file_picker_linux`,
`file_picker_web`, `windows_file_picker` (MIT, Copyright (c) 2018 Miguel Ruivo, https://github.com/miguelpruivo/flutter_file_picker):
picking a map pack or firmware file to send to the radio. Used in: lib/platform/file_pick.dart.
Both are pub dependencies; no code is copied. The radio's local app API itself (meshsonar-firmware
docs/APP-INTEGRATION.md) is MeshSonar's own and was implemented from that document.
