# MeshSonar architecture

MeshSonar is a Flutter app (Dart 3.13+, Flutter 3.44+; developed on Flutter 3.47.7) with one codebase for iPhone/iPad,
Android, macOS and Linux. A Windows runner is configured too, but it has not been tested with a radio. This document describes how the code is split up, how a drive
flows from the radio to the server, and what each file does. Everything here is checked against the source as of
v0.2.0; the file table and data flow notes were updated for v0.3.0.

Related documents: [PROTOCOL.md](PROTOCOL.md) (radio bytes), [DATA_MODEL.md](DATA_MODEL.md) (records and files),
[FEATURES.md](FEATURES.md) (screens and rules), [PORTING.md](PORTING.md), [CONTRACTS.md](CONTRACTS.md) (the original
build contracts).

## 1. Layers

```mermaid
flowchart TB
  subgraph platform["lib/platform + plugins (Flutter-only)"]
    GEO[GeolocatorLocationSource<br/>geolocator]
    SHARE[shareDriveFile<br/>share_plus]
    BLE[BleRadioScanner / _BleTransport<br/>flutter_reactive_ble — lib/radio/ble_transport.dart]
    FEED[DeviceFeedback<br/>wakelock_plus + haptics — lib/ui/device_feedback.dart]
  end
  subgraph ui["lib/ui (Flutter widgets)"]
    SCREENS[Screens, sheets, map, report]
  end
  subgraph app["lib/app (state + wiring)"]
    STATE[AppState — ChangeNotifier]
    SERVICES[AppServices — dependency container]
    WIRING[wiring.dart — builds the real AppServices]
  end
  subgraph radio["lib/radio (pure Dart except ble_transport)"]
    RAPI[radio_api.dart — contracts]
    SESS[RadioSessionManager / LinkRadioSession<br/>TxArbiter, ScopeGuard]
    LINK[MeshCoreCompanionLink<br/>CommandQueue, MessageSync]
    ENGINE[DefaultWardriveEngine]
    PROTO[protocol / packet / crypto]
    SIM[Simulator]
  end
  subgraph core["lib/core (pure Dart)"]
    MODEL[model.dart + api.dart — contracts]
    STORE[JsonlDriveStore]
    SYNC[DefaultSyncService]
    CLIENT[HttpCmatClient]
    SET[FileSettingsStore]
    FILTER[PositionFilter / FilteredLocationSource]
    HEARD[HeardTracker / RepeaterLookup]
    DIR[RepeaterDirectory]
  end
  SCREENS --> STATE
  STATE --> SERVICES
  WIRING --> SERVICES
  WIRING --> STORE & SYNC & CLIENT & SET & FILTER & DIR & LINK & ENGINE & SIM & BLE & GEO & SHARE
  STATE --> MODEL & RAPI & HEARD
  STATE --> SESS --> LINK
  ENGINE -. ping gate .-> SESS
  ENGINE --> LINK --> PROTO
  LINK --> RAPI
  SIM --> PROTO
  FILTER --> RAPI
  SYNC --> STORE & CLIENT & SET
```

| Layer | Folder | Flutter? | What it owns |
|---|---|---|---|
| **core** | `lib/core/` | No (pure Dart; `dart:io` and `package:http` only) | Data model and wire format, server contract, on-device store, sync, settings, CMAT client, GPS filter, "who did we hear" tracker, public node directory |
| **radio** | `lib/radio/` | No, except `ble_transport.dart` | MeshCore companion protocol codec, over-the-air packet parsing, crypto, companion link, wardrive engine, simulator, BLE transport |
| **chat** | `lib/chat/` | No (pure Dart; `package:sqlite3`, `crypto`, `cryptography`, `archive`) | On-device chat: models, SQLite store, `ChatService`, outbox/retries, backup, `meshcore://` links. App only, never uploaded |
| **app** | `lib/app/` | `foundation` only (ChangeNotifier) | `AppState` (all runtime state), `AppServices` (dependency container), `wiring.dart` (real services), user-facing error text |
| **ui** | `lib/ui/` | Yes | Screens, bottom sheets, map, report, onboarding, theme |
| **platform** | `lib/platform/` (+ `ble_transport.dart`, `device_feedback.dart`) | Yes (plugins) | GPS, share sheet, BLE, wake lock, haptics |

### 1.1 The radio session (Nov 2026, "one app, one radio")

`RadioSession` (`lib/radio/session.dart`) is the single owner of a radio link; design in
`meshsonar-infra/docs/planning/meshsonar-one-app-one-radio-design-2026-10-31.md` section 3. `AppState` no longer holds the
link: it holds a `RadioSessionManager` (`AppState.radioSessions`) and keeps only the drive UX (reconnect banner, resuming the
engine). Everything below is pure Dart.

| Piece | File | Job |
|---|---|---|
| `RadioSessionManager` | `session_manager.dart` | connect, disconnect, hand-over (nothing reconnects until the user connects again), reconnect loop with backoff and a "same radio" key check, the link state stream (`LinkState`), one `TxArbiter` for all its sessions so the airtime ledger survives a reconnect |
| `LinkRadioSession` | `radio_session_impl.dart` | one session over one `CompanionLink`: typed inbound stream, `sendChannelMessage` / `sendContactMessage` (result mapping), contacts and channels, events, `ClaimRadio` (claims run at P1 and are counted in the ledger), `RadioStatsSource` (health sampling reads through the session so a reconnect does not rebuild it) |
| `CommandQueue` | `command_queue.dart` | one command in flight, next one picked by priority (P0 user ... P4 discovery), FIFO inside a class; extracted from `companion_link.dart` |
| `TxArbiter` | `tx_arbiter.dart` | the ping gate and the airtime ledger (below) |
| `MessageSync` | `message_sync.dart` | persist-first, idempotent drain of the radio's offline message queue; poll fallback |
| `ScopeGuard` | `scope_guard.dart` | puts the flood scope on the radio inside the send's queue slot |
| `airtime.dart` | | Semtech LoRa time on air; packet sizes of a channel / direct text |
| `inbound.dart`, `ping_gate.dart` | | the plain types other layers use (`InboundMessage`, `SendResult`, `RadioContact`, `RadioEvent`, `PingGate`) |

**Priorities.** P0 user message, P1 maintenance/ack/login/status/trace/sync, P2 advert, P3 ping and its health reads, P4
discovery. A command nobody marks gets P3 (the wardrive engine does not know about priorities), so an unmarked caller can
never jump ahead of a user message. A running command is never interrupted.

**The ping gate.** `DefaultWardriveEngine.pingGate` (a `PingGate`) is asked before every ping. `AppState` sets it to the
session's `TxArbiter` for the default engine. The arbiter says go, or skip with a reason (`PingSkipReason`): radio outbound
queue not empty (GET_STATS core `queue_len`), a user message in the last 2 s, ping airtime over 2% of the last 10 minutes,
own transmit time over the region cap (unknown region 1%) in the last hour. A skipped ping is never queued for later: the
engine's cadence check asks again after `pingSkipRetry` (2 s) at the then-current position. A manual ping skips with a
`PingSkippedException` and is not held by the two budgets (the driver chose it), only by a busy radio and a just-sent message.
User messages are never refused or delayed by any of this; over the cap the caller is only told.

**"Arbiter idle" = wardrive behaviour of before.** The queue probe and the two budgets run only while `chatActive` is true
(the first user send sets it; the chat layer sets it when chat is in use). With it off, every ping is a go: the cadence tests
are unchanged. The 2 s rule has nothing to act on without user sends.

**Dependency rule added:** `lib/chat` (pure Dart, Wave 1B) and `AppState` talk to the radio only through `RadioSession`;
nothing outside `lib/radio` constructs a `MeshCoreCompanionLink` except `wiring.dart`'s `linkFactory`.

### 1.2 The Tools (Nov 2026, "Radios and tools")

Trace path, Discover nearby, Adverts, Rx log, Noise floor and health, Telemetry and Radio setup. Pure-Dart logic in `lib/radio/tools/`,
thin screens in `lib/ui/tools/` and `lib/ui/radios/radio_setup/`.

| Piece | File | Job |
|---|---|---|
| `ToolsRadio` | `tools/tools_radio.dart` | the small interface every tool codes against: send a command at a named priority, the raw push stream, RX log, control packets, events, stats reads, contacts. `LinkToolsRadio` (`link_tools_radio.dart`) implements it over `MeshCoreCompanionLink` + the session; tests use a scripted fake |
| `RadioTools` | `tools/radio_tools.dart` | one object per `LinkRadioSession` (`session.tools`) holding all tools, sharing the session's `TxArbiter` so every transmission lands in the one airtime ledger |
| `TraceTool` | `trace_tool.dart` | builds and sends `SEND_TRACE_PATH`, waits on the raw push stream for the tag (silence = a normal result), maps hops to names, distance, ambiguity; `TraceStore` / `FileTraceStore` saved traces; `compareTraces` |
| `DiscoverTool` | `discover_tool.dart` | node discovery with a 4-per-120-s `RateWindow` (cooldown, never an error), both SNRs, "Add to contacts" |
| `AdvertTool` | `advert_tool.dart` | send zero-hop / flood adverts with separate cooldowns (30 s / 5 min); the book of every advert heard (RX log + pushes) with scope check |
| `RxLog` | `rx_log.dart` | bounded ring of header-decoded packets, counts, filters, pause, CSV of headers. Channel packets are only labelled for joined channels by checking the 2-byte MAC; nothing is decrypted or kept |
| `NoiseMonitor` | `noise_monitor.dart` | GET_STATS at command class P4 while a screen watches, skipped while a ping is in flight; min/avg/max, spikes, the website's thresholds (`core/rf_thresholds.dart`), own airtime from the ledger |
| `TelemetryTool` | `telemetry_tool.dart`, `lpp.dart` | telemetry for a contact or this radio; Cayenne LPP decode (big endian) |
| `RadioSetupTool` | `radio_setup.dart` | name / position / TX power / behaviour / LoRa parameters: limits first, write, **read back via APP_START**, mismatch reported, one-step undo |
| frames | `tool_frames.dart`, `advert_decode.dart`, `transport_code.dart` | encoders/decoders and the region-scope check (docs/PROTOCOL.md 2.6) |

**Priorities.** Trace, telemetry and settings writes go at P1 (admin), adverts at P2, noise reads and discovery at P4. The command queue
picks by class, so a message the person sends or a ping always goes before any queued tool command (`test/radio/tools/tools_integration_test.dart`
proves it, including 20 queued reads with a message sent in the middle). Nothing in the Tools transmits by itself: every send follows a
button press, and adverts, discovery, traces and telemetry have a visible cooldown.

**UI seam.** Screens read the app through `ToolsHost` (`ui/tools/tools_host.dart`): the connected `RadioTools`, link state, whether a drive is
recording, the viewed region's preset and scope names, joined channels, the phone position, opening a URL. `AppStateToolsHost` backs it with
`AppState`; widget tests put a fake in a `ToolsHostScope` around a real `RadioTools` over the simulated radio.

### 1.3 The Planner (release 0.38, "Master Planner")

Pure-Dart core in `lib/core/plan/`, the screens in `lib/ui/plan/` and `lib/ui/shell/plan_tab.dart`. Server contract: meshcore-insights `docs/PLATFORM_CONTRACT.md` "Planner endpoints".

| Piece | File | Job |
|---|---|---|
| Wire contract | `core/plan_contract.dart` (exported from `core/api.dart`) | typed `PlanLinkRequest/Result`, `PlanVerifyRequest/Result`, `PlanSuggestRequest/Result`, `PlanRadio`, `PlanClutter`, direction, mount, verdict, `PlanProvenance` (`model`, `terrain`, `asOf`, `confidence`). No `region` field anywhere (the region is the Host). The wizard point is rounded to 2 decimals inside `toJson`. |
| Client | `CmatClient.planLink / planVerify / planSuggest / planReach / mqttPresets` (`core/api.dart`, `core/cmat_client.dart`) | `POST /api/cmh/plan-link|plan-verify|plan-suggest|plan-reach` (public, driver key sent when present for its own rate bucket, timeouts 45/60/30/35 s); `GET /api/cmh/mqtt-presets` with `If-None-Match`. A 501 `not_built` comes back as `CmatException(status: 501)`. |
| Plan model | `plan_model.dart` | Plan JSON v1 (see docs/FEATURES.md "Plan tab"), tolerant decode (bad nodes dropped, values clamped, duplicate ids made unique; a non-v1 document throws), effective height/power/gain defaults, `resolveMine`, `mineNodes`. |
| Controller | `plan_controller.dart` | `PlanController`: add (30 cap, `PlanFullException`; an `existingKey` is never added twice), move (a drag is one undo step), edit, delete, rename, radio, clutter, goal, receiver, undo/redo (50), autosave 600 ms after quiet and on dispose, cached link matrix, node classes, relays, snap. |
| Store | `plan_repository.dart`, `saved_plans.dart`, `plan_store.dart` | `PlanRepository` = one `<id>.plan.json` per plan; `SavedPlans` (list newest first, damaged files skipped, save, delete, import with a fresh id); `PlanStore` = the offline copy of server answers. |
| API with fallback | `plan_api.dart` | `PlanApi` wraps the client behind `planClientCall`: a good answer is stored (key = FNV-1a 64 of the request JSON); network failure, timeout, 5xx or 501 serves the stored copy flagged `offlineAsOf`; 4xx and 429 return the server's sentence and never fall back; plan-link also falls back to the on-device model (`PlanResult.onDevice`); `verifyMany` runs the top 5 one after another; `reach` (round 6, My spot) asks once more after 1.5 s when a live answer lists `pending` repeaters. |
| Link maths | `link_model.dart` | the radio is a parameter (`lambdaFor`, `snrFloorForSf`, `fsplDb`, ...); `analyseLink`, 10 dB fade margin, `linkGeometry`, `localPlanLink` = the same maths as the server's `linkAnswer` (goldens generated from the website's `link.ts`, 3 radios x 3 profiles, in `test/fixtures/plan_native/`). |
| Analysis | `plan_analysis.dart` | link matrix (<= 10 nodes), `nodesSeeing`, relay finder, snap to high ground (8 radial profiles), node classes, `calibrationConfidence`, `compareVerifyWithMeasured`. |
| Codec / export | `plan_codec.dart`, `plan_export.dart` | share fragment (zlib deflate + base64url, rounding of `mine`/`installed`, decode limits), KML, GeoJSON, MeshCore setup lines, contacts / map.meshcore.io import. |
| Shell | `ui/shell/plan_tab.dart`, `ui/plan/planner_screen.dart`, `planner_sheet.dart`, `plan_modes.dart` | the Plan tab root is the Planner; `plan_tab` takes the shell's pending `PlanRequest` (open link, open saved, plan from, add node, link to, point) and hands it to `PlannerScreenState.handle`. `PlanMode` registry (`planModes`); a mode builds its sheet from `PlanModeContext` (controller, api, hooks, intent, switchMode, picker). Modes: `modes/link_mode.dart`, `coverage_mode.dart`, `find_sites_mode.dart` (+ `wizard.dart`), `WhereToDriveMode`. |
| Map seams | `ui/map/layers/plan_overlay.dart`, `plan_layer.dart`, `plan_node_sheet.dart`; `CoverageMap` params | `PlanOverlayController` (plan, targets, focus requests), the `plan` layer drawn last, `MapHitKind.planNode` and `LongPressHit`, `extraLayers` (the coverage footprint), `onPlanNodeDrag`. Additive: with no host hooks the Drive map is unchanged; `MainMapFocus.overlay` carries targets to the Drive tab; the `plan` layer is never persisted. `MapPrefs` page ids `plan` and `detail`. |
| Node object | `ui/nodes/node_ref.dart`, `node_actions.dart` | `NodeRef` and `nodeActions` (docs/FEATURES.md "One node object"); `ShellController.openPlan(PlanRequest.*)`. |
| Deep links | `app/plan_inbox.dart`, `ios/Runner/Info.plist` | `meshsonar://plan#<code>` through `app_links` into the shell's plan inbox. No Associated Domains entitlement in 0.38. |
| Geocoder | `ui/plan/modes/wizard.dart`, `ios/Runner/GeocoderChannel.swift` | method channel `app.meshsonar/geocoder` (`geocode {query}` -> `{lat, lon, label}` or null); CLGeocoder; no location permission; the query never goes to MeshSonar. |

**Rules.** New planner UI uses only the design kit (`design/app_surfaces.dart` sheets on `sheet_detents.dart`, `state_views.dart`, `settings_kit` `SliderTile`/`InfoTile`, `AppSymbols`, `AppHaptics`, `Hit`, `Motion`); the Drive panel files are not edited. Estimates are labelled Estimate in the UI.

### 1.4 The observer and MQTT engine (release 0.38)

| Piece | File | Job |
|---|---|---|
| Observer wiring | `app/observer_wiring.dart` | collects the AppState observer pieces: mode = `drive` while driving, else `background`; the heartbeat follows `observerSharing && connected`; `observerStatusService`; feeds `observerEngine` with each public packet the privacy filter kept (`_feedObserverEngine`), never an echo of our own ping (public or not) or a drive-channel packet, and never (third gate, MeshTrack plan section 15) a group packet whose MAC verifies under any private channel key the phone holds (`_onPrivateChannel`; keys from `chat/private_channel_keys.dart` via `AppState.privateChannelKeys`, by on-air hash first, fail closed while a key is read; the same check also keeps it out of the upload). `ObserverEngineFactory` seam in `app/services.dart`; the default is `NoObserverEngine`. |
| Observer status | `core/observer_status.dart` | heartbeat + `GET observer/me` (replaces `home_observer.dart`; the Home observer is gone). |
| Engine | `core/mqtt/mqtt_engine.dart` | `MqttObserverEngine implements ObserverEngine`: up to 10 slots (`maxSlots`), one runner per enabled slot; statuses Off, Waiting for radio, Connecting, Connected, Auth failed, Radio can't sign, Paused in background, Not allowed (host `mqtt.meshsonar.com`), Error; per-install client id (Keychain `meshsonar.mqtt_client_id`); `offline` status on a deliberate stop and as the last will (same topic and retain flag as `online`); per-slot in-memory queue 120 (drop-oldest, never persisted, cleared when the radio drops) and at most 120 publishes a minute; jittered backoff 1, 2, 4, 8, 16, 30 s (reset on success); refused login retries after 5 min with a fresh token, "cannot sign" after 10 min or at once on a new radio session; status message on connect and every 5 min; 24 h sent counter; `test()` publishes one status message. |
| JWT | `core/mqtt/mqtt_jwt.dart` | companion-signed Ed25519 token `{"alg":"Ed25519","typ":"JWT"}` + payload `publicKey` (UPPER hex), `aud`, `iat`, `exp`; base64url without padding; the signature is the radio's `CMD_SIGN_*` over the ASCII `header.payload`, 128 UPPERCASE hex; MQTT username `v1_<KEY>`. `MqttTokenService` caches per (key, aud, ttl), re-signs `ttl/10` clamped 60..300 s before expiry, one signing at a time, 20 s signing timeout. |
| Payload | `core/mqtt/mqtt_payload.dart` | topics and JSON (docs/PROTOCOL.md 14); the **second privacy gate**. |
| Transport | `core/mqtt/mqtt_transport.dart` | `MqttTransport` and `MqttClientTransport` (`mqtt_client`): MQTT 3.1.1 over WebSocket only (`wss`; `ws` only for a slot with TLS off, never plain tcp), subprotocol `mqtt`, keepalive 55 s, 10 s connect timeout, no client auto-reconnect (the engine owns it), CONNACK 4/5 = Auth failed. |
| Presets | `core/mqtt_presets.dart`, `assets/mqtt/mqtt-presets.json` | `MqttPresetStore` (bundled asset, last good server copy + ETag, refresh after 6 h, never throws) and `MqttPresetCatalog`. Keep the asset byte-identical to meshcore-insights `src/data/mqtt-presets.json`. |
| Secrets | `SecretStore` (Keychain) key `mqtt.<slotId>` | feed passwords; never in settings. |
| Settings UI | `ui/settings/observer_section.dart` | docs/FEATURES.md "Observer and MQTT feeds". |

Packets enter the engine only through `onPublicPacket`, only while sharing and a radio is connected, after AppState's filter. No location of any kind is read or sent by the engine.

### 1.5 Power (build 70, battery modes)

`lib/core/power_profile.dart` holds ONE app-wide profile. `PowerSettings` carries every knob; `maxData`, `balanced` (default) and `saver` are presets, and `tweak()` changes one knob and makes the mode `custom`. `PowerProfile.chosen` is what the person picked (Settings > Battery, `ui/settings/battery_section.dart`; saved to `power_profile.json`, loaded in `app/wiring.dart`); `PowerProfile.current` is what components obey: `saver` while iPhone Low Power Mode is on and `followLowPower` is set (`lowPowerOverride`, fed by `setLowPowerMode` from the native channel). Components read `current` when they act and may listen with `addListener` to re-apply. Pure Dart, so `lib/core` and `lib/radio` read it directly.

| Knob (`PowerSettings`) | Max data | Balanced | Saver | Read by |
|---|---|---|---|---|
| `screenOn` | always | driveTabOnly | never | wakelock, `ui/drive_screen.dart` |
| `mapFps` | 120 | 60 | 30 | puck/camera loop, `ui/map/live_puck.dart` |
| `gps` | best | high | standard | drive GPS, `platform/geolocator_location.dart` |
| `pauseGpsParkedMin` | 0 | 3 | 1 | drive GPS, `platform/geolocator_location.dart` |
| `endDriveParkedMin` / `endDriveNoRadioMin` | 0 / 0 | 30 / 15 | 15 / 5 | drive auto-end (app state) |
| `compass` | always | auto | off | `platform/compass_sensors_plus.dart` |
| `radioPollFrontS` / `radioPollBackS` | 5 / 5 | 30 / 120 | 120 / 0 (push only) | backup BLE message check, `radio/message_sync.dart` |
| `observerUploadBackS` | 60 | 300 | 900 | `core/telemetry_uploader.dart` |
| `uploadDuringDrive` | true | true | false | drive sync during a drive (with `syncDuringDrive`) |
| `statsEveryS` | 60 | 60 | 300 | radio + phone stats sampling for the drive report |

`PowerCounters` (same file) counts GPS seconds by accuracy, screen-on and compass seconds, map frames, BLE commands and polls, HTTP requests and timer wakes; Settings > Diagnostics shows them with per-hour rates since `PowerCounters.since`, and tests assert them. The drive report's battery line (`core/drive_report_battery.dart`) is computed from the `phone_battery` samples; the mode at drive start is written by `app/drive_context_hook.dart` to `sessions/<id>/power_mode.txt` beside the drive (local only, not part of the wire format).

### Dependency rules (as implemented)

1. **`lib/core` and `lib/radio` (except `ble_transport.dart`) never import Flutter.** They run under plain `dart test`
   and can be lifted into any Dart program (CLI, server, another UI). Checked: the only `package:flutter` import in
   these two folders is in `ble_transport.dart`.
1a. **`lib/chat` never imports Flutter** and imports `lib/radio` in one file (`session_adapter.dart`) plus two pure value imports: `ContactPolicy` (`contact_port.dart`) and the advert packet parser (`contact_manager.dart`). Chat state lives in its own SQLite file; it shares nothing with the drive store and never reaches the network.
2. **Contracts live in three files:** `lib/core/model.dart` (records, Drive Format v1), `lib/core/api.dart` (store,
   client, sync, settings interfaces) and `lib/radio/radio_api.dart` (transport, scanner, link, location, engine
   interfaces). Implementations depend on contracts, not on each other where avoidable.
3. **core ↔ radio contract cross-references are allowed, and they go both ways.** `radio_api.dart` imports
   `core/model.dart` (`Radio`, `DrivePing`). `core/position_filter.dart` imports `radio/radio_api.dart` (`GeoFix`,
   `LocationSource`). `radio/wardrive_engine.dart` imports `core/api.dart` for the `Settings` range constants. Both
   folders are pure Dart, so this doesn't break rule 1. A port should still treat them as one "domain" package.
4. **The UI talks to `AppState` (through `AppScope`) and to contract types.** The UI never builds a store, a client or a
   radio. `wiring.dart` is the only file that names the concrete store, sync, client, link, engine, BLE and GPS
   classes. Known exceptions: `AppServices`/`AppState` reference the concrete `RepeaterDirectory` class, and
   `ui/drive/drive_map_model.dart` imports `defaultSimulatedRepeaters()` from the simulator so it can draw the
   simulator's made-up repeaters.
5. **Tests build `AppServices` from fakes** (`test/ui/fakes.dart`, `Harness`), so every screen can be tested without
   plugins, network or hardware.

## 2. A drive, end to end

```mermaid
sequenceDiagram
  autonumber
  participant UI as Drive screen
  participant AS as AppState
  participant EN as DefaultWardriveEngine
  participant LK as MeshCoreCompanionLink
  participant TR as ByteTransport (BLE / simulator)
  participant GPS as FilteredLocationSource
  participant ST as JsonlDriveStore
  participant SY as DefaultSyncService
  participant CM as CMAT (HttpCmatClient)

  UI->>AS: startDrive()
  AS->>GPS: ensurePermission()
  AS->>ST: startSession(DriveSession)  (session.json)
  AS->>EN: engineFactory(link, location).start(WardriveConfig)
  EN->>LK: ensureChannel("#wardriving")
  LK->>TR: GET_CHANNEL i… / SET_CHANNEL (if missing)
  loop every GPS fix and every 1 s tick
    EN->>EN: interval passed AND moved ≥ min distance?
  end
  EN->>LK: noiseFloor()  (GET_STATS radio)
  EN->>EN: best fix of the last 8 s (FixWindow); current() only if the window is empty
  EN->>LK: sendChannelText(idx, "MS:<random tag>")  // no position on a public channel
  TR-->>LK: PUSH LOG_RX_DATA (raw packets) for 7 s
  LK-->>EN: rxPackets
  EN->>EN: matchEcho() per packet → best echo per repeater
  EN-->>AS: pings stream: DrivePing (echoes may be [])
  AS->>AS: counters, HeardTracker.addPing, notifyListeners
  AS->>ST: appendPing (queued, flushed before the next one)
  opt Upload during the drive (every N min, key approved)
    AS->>SY: syncSession(id)
    SY->>ST: unsyncedPings
    SY->>CM: POST drive-upload (≤5,000 pings)
    CM-->>SY: {stored, duplicate, rejected, rejections[]}
    SY->>ST: markSynced / markRejected
  end
  UI->>AS: stopDrive()
  AS->>EN: stop()  (waits for the ping on the air)
  AS->>ST: flush pending writes, endSession(ended_at)
  AS->>SY: syncSession(id)  (if "Upload at end of drive" and key approved)
  SY->>CM: remaining pings + ended_at (or one empty upload to report ended_at)
```

**GPS path during a drive (Nov 2026).** `GeolocatorStreamHub` (`lib/platform/geolocator_stream_hub.dart`) is the only caller of the plugin's position stream, because the plugin memoises it and ignores later settings: a drive always runs the `bestForNavigation` / `automotiveNavigation` / distance-filter-0 stream, the idle region watcher the cheap one, restarted on change. `FilteredLocationSource` refuses cached fixes and smooths; `GpsMonitor` (`lib/app/gps_monitor.dart`) holds the stream open for the whole drive, publishes every fix on `AppState.rawFixes` and a change-only `AppState.gpsHealth`; the engine keeps its own `FixWindow` (`lib/core/fix_window.dart`: 8 s window, 100 m gate, first-ping rule, derived speed/course) and runs the cadence on a monotonic due-time grid. Nothing on the send path awaits the UI.

Step by step:

1. **Connect.** `AppState.connect()` asks the chosen `RadioScanner` for a `ByteTransport`, wraps it in
   `services.linkFactory` (a `MeshCoreCompanionLink`), and calls `link.start()`: DEVICE_QUERY (protocol version 3) → APP_START →
   SET_DEVICE_TIME (build 77, the official order; a refused clock set is read and logged). Each reply is matched to its
   command by reply code; a late or stray frame is discarded (docs/PROTOCOL.md section 16). That returns `SelfInfo` (public key, name, radio params, firmware). The connect timeout is 25 s
   and the start timeout is 20 s.
2. **Start drive.** `AppState.startDrive()` checks location permission, then builds a `DriveSession`. The session gets
   a new UUID, `started_at` in UTC, the channel and antenna from settings, and radio and companion details from
   `SelfInfo`. The session is written to the store before the engine starts. The engine is then started with
   `WardriveConfig(channel, intervalSec, minDistanceM, txPowerW)`, where `txPowerW` is computed from the radio's
   `tx_dbm`.
3. **Engine cadence.** The engine pings once **both** of these are true: the interval has passed since the last ping
   (and never sooner than one listen window), and the phone has moved `minDistanceM` from where that ping was sent.
   The first ping goes out as soon as the drive starts. See [FEATURES.md §Cadence](FEATURES.md#auto-ping-cadence).
4. **One ping.** The engine reads the noise floor and takes a GPS fix. It sends the MeshMapper-format text on the
   channel, then collects every `RxPacket` for the listen window (7 s). Packets that are repeats of *this* ping
   (matching channel hash, MAC, decrypted text and timestamp) become `Echo`s. The engine keeps one echo per repeater.
   It then emits a finished `DrivePing`. A ping that heard nothing is emitted too, with `echoes: []`.
5. **Save first.** `AppState._onPing` updates counters and the heard tracker, then queues `store.appendPing`. Writes
   are serialised on one future chain. If a write fails, the ping stays in memory (`_unsaved`) and is retried before
   the next ping and again at Stop. See §5.
6. **Upload during the drive** (optional; on by default). A periodic timer runs `syncSession` for the current drive
   every `syncEveryMin` minutes. It only runs while the key is approved and both upload toggles are on. Each upload
   waits for pending writes first, so only pings that are already on disk are sent.
7. **Stop.** `stopDrive()` cancels the upload timer and stops the engine (a ping on the air finishes its listen
   window). It flushes writes, writes `ended_at`, waits for any in-flight upload, and then (if "Upload at end of
   drive" is on and the key is approved) runs a final `syncSession`. That sync sends what's left plus `ended_at`.
8. **Sync rules.** See [DATA_MODEL.md §Sync](DATA_MODEL.md#5-sync-rules): chunks of ≤ 5,000 pings, pings marked synced
   only after a 200, rejected pings recorded and never re-sent, and one empty upload to report `ended_at` if nothing
   else carried it.
9. **CMAT** validates with `src/lib/drive/validate.ts` and stores pings by UUID, so a re-send counts as a duplicate.
   The format is specified in `meshcore-insights/docs/MESHSONAR_DRIVE_FORMAT.md`.

## 3. State management

There are no state-management packages. All of it is plain Flutter:

- **`AppState`** (`lib/app/app_state.dart`) is a single `ChangeNotifier` that holds settings, the radio connection,
  the running drive and its live stats, the saved-drive list, sync status, the driver key, repeater names and the
  public directory. It exposes read-only getters and async commands (`connect`, `startDrive`, `pingNow`,
  `stopDrive`, `syncSession`, `syncAll`, `exportAndShare`, `deleteSession`, `updateSettings`, `requestKey`, …).
- **`AppScope`** (`lib/ui/app.dart`) is an `InheritedNotifier<AppState>`. `AppScope.of(context)` subscribes, and
  `AppScope.read(context)` reads without subscribing (for callbacks).
- **Notices.** `AppState` keeps one pending plain-language message (`_say`). `HomeShell` listens and shows it as a
  SnackBar via `takeNotice()`.
- **`DriveMapModel`** (`lib/ui/drive/drive_map_model.dart`) is a second `ChangeNotifier`, owned by the Drive screen and
  shared with the full-screen map. It holds the ping list, a frozen heard snapshot (`HeardView`s), the selected
  repeater, the layer toggles and the live GPS position. It recomputes only when a ping finishes or the lookup changes.
- **`DriveLiveStats`** (`lib/ui/drive/drive_live_stats.dart`) is a third `ChangeNotifier`, owned by the Drive screen,
  behind the mid-drive-only second stats strip's new-vs-repeat grid-cell tally. On a new drive it reads every earlier
  local drive's tx-ping cells once (async, from the phone's store), then classifies each new tx ping
  against that set incrementally — same `cellIndexOf` cell identity as the after-drive report, just kept running
  instead of recomputed once at the end.
- **`UiPrefs`** (`lib/ui/onboarding/ui_prefs.dart`) is a `ChangeNotifier` for UI-only preferences (intro seen, plus
  drive names typed under 0.2.x until they're migrated into the drives). It hangs off `AppState` through an `Expando`. `DriveStatsCache` in `sessions_screen.dart` works the
  same way.
- Widgets keep their own small state (`StatefulWidget`): the heard box collapse, the ping log filters, slider drag
  positions.

## 4. Concurrency, timers and streams

Dart is single-threaded per isolate; MeshSonar uses **no isolates**. Ordering is enforced with future chains and
flags:

| Mechanism | Where | Purpose |
|---|---|---|
| Command queue (`_queue`) + one pending `Completer` | `MeshCoreCompanionLink._command` | One companion command at a time; reply or 5 s timeout. Late replies are dropped. |
| Ping chain (`_pingChain`, `_busy`, `_evaluating`) | `DefaultWardriveEngine._serial` | Pings never overlap: the radio is half-duplex and echoes are matched per ping. A manual ping queues behind an auto ping. |
| Cadence timer (`Timer.periodic(tick = 1 s)`) + GPS fix subscription | `DefaultWardriveEngine._startAuto` | Re-checks "interval AND distance" on every fix and every second. |
| Listen window (`Timer(window)`) + 250 ms disconnect poll | `DefaultWardriveEngine._listen` | Collects echoes; ends early if the radio goes away. |
| 5 s retry back-off (`_retryAfter`) | engine | After a failed auto ping, the engine waits before trying again. |
| Reconnect loop (`_reconnectRadio`) + `WardriveEngine.resumeOnLink` | `AppState` / engine | A radio that drops mid-drive is reconnected with growing waits; the engine rejoins the channel on the new link and keeps `_lastPingTime`, so the cadence and the drive session are unchanged. Ends when the drive stops. |
| Sync back-off (`_syncBackoffUntil`) + pending-upload retry (`_retryPendingUploads`) | `AppState` | A 429 / 503 pauses automatic uploads for `Retry-After` (default 60 s); finished drives that never uploaded are retried at launch and on resume, at most every 2 minutes. |
| Summary cache (`_summaries`, keyed by file sizes and times) | `JsonlDriveStore.sessions` | A 5,000+ ping drive is parsed once, not on every list refresh. |
| Per-session lock map (`_locks`) | `JsonlDriveStore._locked` | Writes and reads of one session never interleave. |
| Save chain (`_writeChain`) | `AppState._enqueueWrite` | Pings are appended in order; earlier failures are retried first. |
| Sync serialiser (`_last`) | `DefaultSyncService._serial` | Overlapping sync calls run one after another, so the same pings are never uploaded twice. |
| Save serialiser | `FileSettingsStore.save` | Two quick saves can't race on the temp file. |
| In-drive upload timer (`Timer.periodic(syncEveryMin)`) | `AppState._scheduleDriveSync` | Skips a tick while the previous upload is still running (`_driveSyncInFlight`). |
| One shared download (`_inFlight`) | `RepeaterDirectory.refresh` | Concurrent refreshes share one HTTP download. |
| Countdown tick (1 s) | `NextPingIndicator` | Only runs while a countdown is on screen. |
| Scan guard (15 s) | `ConnectScreen` | Stops showing "Scanning" if a platform never closes the scan stream. |

Broadcast streams: `CompanionLink.rxPackets`, `MeshCoreCompanionLink.controlPackets` / `channelMessages`,
`WardriveEngine.pings` / `status`, `FilteredLocationSource.fixes` (one shared filter for every listener).

## 5. Error handling and the save-first rule

**Save first.** A ping is written to the device the moment the engine finishes it, and before anything else happens
to it (uploading, for example). Concretely:

- `AppState._onPing` de-duplicates by ping id (the stream and the `pingNow()` return value both deliver the same ping),
  updates the UI, then calls `_enqueueWrite`.
- `JsonlDriveStore.appendPing` appends one JSON line and flushes it before its future completes.
- If a write throws, the ping (and every ping after it in that batch) goes into `_unsaved`. The user sees "Couldn't
  save a ping to this device; will retry". The next ping's write retries the backlog first, and `stopDrive` flushes
  again. If pings are still unsaved at Stop, the user is told to export before closing the app. The Drive screen shows
  a banner while `unsavedCount > 0`.
- In-drive uploads `await _writeChain` first, so they never send a ping that isn't on disk yet.

**Never invent data.** Unmeasured values are `null`. The engine runs every measured number through range checks
(`_inRange`: SNR −40…40, RSSI −160…0, noise −160…0, accuracy 0…10,000, speed 0…150) and drops values outside them.
These are the server's limits, so nothing the app sends gets rejected for being out of range. A noise floor of `0`
from the radio means "not calibrated yet" and is stored as `null`. A listen window cut short by a disconnect is *not*
recorded as "heard nothing": the ping is discarded unless something was already heard.

**Errors in plain language.** `lib/app/messages.dart` maps exceptions to one-line messages (`friendlyError`,
`friendlySyncError`). Stack traces are never shown. Sync failures never touch stored pings. On a 403 or 401 the app
re-checks the key status quietly.

**Crash safety.** See [DATA_MODEL.md §Crash recovery](DATA_MODEL.md#crash-recovery-rules): atomic temp-file-and-rename
for every JSON document, truncated lines in the ping log are skipped and then repaired, and damaged caches only cost
names.

**Startup failure.** If `buildRealServices()` throws (for example, storage can't be opened), `main.dart` shows
`StartupErrorApp` instead of the app.

### The live dot (`lib/ui/map/live_puck.dart`)

GPS -> `FilteredLocationSource` (parked hold, accuracy gate; this is the fix pings use) -> `DriveMapModel._onFix` -> `PuckController.onFix`
-> `PuckMotion` (display-only gate, push-ahead, ease). The model calls `notifyListeners` only when the phone moved 20 m or 2 s
passed; the map is rebuilt by that, not by each fix. `PuckLayer` ticks at 30 fps while something moves and sleeps otherwise; its
`onMoved` lets `CoverageMap` move the camera while following. Engine state `pinging` -> `pingSent` (rings); a saved ping ->
`pingResolved(heard)` (answer ring, lines from `heard`). Under `flutter test` a live drive keeps a frame scheduled, so tests
use `settleLive` instead of `pumpAndSettle` on a drive screen.

### App shell (`lib/ui/shell/`)

`HomeShell` owns a `ShellController` (selected `AppTab`, pending Tools and Settings rows, `contactsNodesRequest`), exposed by
`ShellScope`. Build 83: the bar shows `AppTab.barTabs` (Chats, Contacts, Map, Tools, Settings); `AppTab.network` and
`AppTab.plan` are full-screen pages opened from Tools whose `barTab` is Tools. Tabs are kept alive in an `IndexedStack` (Map
always, others built on first visit) under one `GlobalKey`d content column so rotating between bar and rail keeps every tab's
state. The Tools and Settings tabs each have their own `Navigator` (`tools_tab.dart`, `more_tab.dart`). `openMore(item)` routes a
`MoreItem` to where it lives now: `toolsItems` to Tools, radio and repeaters to Contacts > Nodes, the rest to Settings.
`MiniDriveBar` reads `AppState` (status, pingCount, heardCount, recentPings, `pingsPaused`) and nothing else. Chat plugs in
through `ChatTabHost.provider` (a `ChatTabProvider`); the shell never imports `lib/chat`. `chat_tab.dart` builds both the Chats
tab (Chats | Channels) and the Contacts tab (People | Nodes) from `ChatTabKind`; two columns from 900 pt on Chats.
`AppFlags` keeps only `driveRedesign` and `routeWriteVerified`.

#### Chat redesign structure (Nov 2026)

- `lib/ui/design/` is the shared foundation: tokens, `AppType` (SF Pro only), the popup helpers (`showAppSheet`, `showAppAlert`,
  `showAppActionSheet`, `showAppToast`, with the drive guard), `AppSymbols` (the one icon manifest), `AppHaptics`, state views, `TipCard`,
  `ChatStatusBanner`, sparkline and hop-chain painters. `test/lint/widget_ban_test.dart` bans `AlertDialog`, `showDialog`, `PopupMenuButton`,
  `showSnackBar`, `showModalBottomSheet` and Material widgets in Chat folders against `widget_ban_allowlist.txt`, which only shrinks.
- `lib/radio/remote_request_queue.dart`: every request to another node (login, status, telemetry, neighbours, access list, CLI, anonymous) goes
  through one queue per radio: one in flight, user requests ahead of background ones (auto-refresh is dropped when busy), silence ends as `noReply`,
  a login is never auto-retried, the Rx log is paused while a request is out. `lib/radio/caps.dart` (`RadioCaps`, `RemoteCaps`) gates features by
  firmware and permission; `rx_facts.dart` correlates the 0x88 rx log with incoming messages (RSSI, hop hashes, time on air); `path_tools.dart` and
  `login_outcome.dart` hold route and login results.
- Database v3 (see DATA_MODEL): path modes, ping and stats history, message radio facts, manual unread.
- Routes: `ui/contacts/path_manager_screen.dart` is the Route screen, `route_edit_screen.dart` is Set route
  (pick repeaters by name; `ContactManager.setRoute` writes it, PROTOCOL 16.4), `route_find_sheet.dart` is Find route (repeaters in range, then the
  website's `GET /v1/nodes/{key}/route`, then one flood request on a tap). Ping and Stats sheets are `profile_sheets.dart` and `user_stats_sheet.dart`.

### What a hop is called (`lib/core/hop_words.dart`)

Every screen that shows a path uses `hopWords` (or `eitherOf`), never a short ID: "Scooter", "Likely Scooter", "Scooter or Ridge",
"Scooter, Ridge or 3 more", "Unknown repeater". `ui/chat/hop_names.dart` resolves the IDs from the radio's contacts and the node list. The short ID
stays only beside a repeater nobody can name, in the ID tools (prefix lookup, ID conflicts) and in Copy route, which copies the official app's
format. The website has the same words in `meshcore-insights/src/lib/meshcore/hop-words.ts`: change both together.

### Status checks (`lib/app/repeater_checks.dart`)

My repeaters > Check all and Check once a day, for claimed repeaters only. One status request each and, when it answers, one telemetry request for
the temperature (the status has none; not repeated, and silence there does not fail the check). One repeater at a time, through the shared
`RemoteRequestQueue`; a sign-in only when the repeater does not know this radio and the phone holds the password. The daily check (off by default)
runs with the app open, the radio connected and no drive running, uses saved routes at any distance, never floods, skips a repeater read in the last
24 hours, and stops for one that was silent three days. By hand, a repeater with no route or no answer gets one flood request; if nothing was
learned the old route goes back. Answers are uploaded as battery and temperature readings.

### Alerts (`lib/alerts/`, `lib/platform/local_notifications*.dart`, wave 2C)

`AlertsHost.runtime` holds one `AlertsRuntime` (an inert memory-only one until `main.dart` swaps in the real one). It owns:
`AlertCoordinator` (listens to `ChatService.events`; `messageAdded` + `notify` + incoming becomes an OS notification via the
`LocalNotifications` interface, an in-app banner while in front, or nothing; rules and order in the file header), `AlertPrefs` (JSON
file), `RadioQueueWatch` (fed by `MessageSync.onDrained` through `LinkRadioSession.onQueueDrained`), `SavedRadiosStore` (saved radios, the auto-connect star and
the deliberate-release hold; `saved_radios.json`) + `LaunchReconnect` (retry loop through `AppState.connect`, gated by
`AlertPrefs.autoConnect`: Always / At launch only / Off), `BleLifecycleLog` (file-backed, survives a kill), and optional
`IosWakeKeeper` / `BackgroundLinkService`. `AppState` has two plain callbacks (`onRadioConnected`, `onRadioReleased`); `lib/alerts`
imports `AppState`, never the other way. Persist-first is unchanged and is what makes a short background wake safe: `MessageSync`
awaits the persister (`RadioSessionChatAdapter.bind` installs `ChatService.handleInbound`, which commits to SQLite) before the next
`SYNC_NEXT_MESSAGE`, and `ChatService` emits only after the commit, so a notification is always built from a stored row.
Messages that waited on the radio come in one batch: the first one sounds, the others update their notification silently, and each
conversation raises one banner in the app. On iOS the limits of a connect try count only while the app is in front
(`core/front_timeout.dart`): a connect request made in the background stays open and iOS wakes the app when the radio is back.
Chat wiring (the code that builds `ChatService`) calls `AlertsHost.runtime.value?.bindChat(chatService)`; the Chat UI consumes taps with
`coordinator.takePendingOpen()` and reports the open conversation with `setVisibleConversation`. `HomeShell` switches to the Chat tab on a
tap and hosts `InAppBannerHost` and `AlertsStatusStrip`. Native: `ios/Runner/BleWakeKeeper.swift` (experiment), badge + settings channel
`app.meshsonar/alerts`. BLE engine: `SwitchableRadioScanner` (wiring) picks `flutter_reactive_ble` or the experimental `universal_ble`
scanner at each connect (`BleEngineChoice`, file `ble_engine.txt`).
### Repeater administration (`lib/radio/repeater_*.dart`, `lib/ui/radios/`)

`RepeaterAdminSession` (`repeater_admin.dart`) administers one repeater or room over a `RepeaterAdminRadio` (`repeater_radio.dart`), which
`MeshCoreCompanionLink` implements and `LinkRadioSession` forwards at priority P1 with the airtime ledger counting each call. Pure Dart. It owns:
one request at a time through the radio's shared `RemoteRequestQueue` (`RadioSessionManager.remoteQueue`; `queueAhead` counts only requests ahead of this login, via `aheadOf`); per-call timeouts from the SENT frame; up to three tries for a read, two for a login, one for a change; no read after login (the clock comes from the LOGIN_SUCCESS server time, `RemoteLogin.serverEpoch`); `readSettings` that reports each value as it arrives and gives up after the caller's number of silent reads in a row; the rate limits; a redacted log. Writes are
built only from `SettingDef`s (`repeater_settings.dart`: type, range, unit, danger, takes effect, read-back, typed phrase) after
`classifyCommand` (`repeater_cli.dart`: exact strings only, secrets, redaction, reply parsing) accepted them. Binary requests and parsers
are in `repeater_wire.dart`, the health check in `repeater_health.dart`, rooms in `lib/app/room_sessions.dart`, remembered passwords in
`admin_password_vault.dart` (memory, plus the Keychain only on opt-in).

The UI copies the official MeshCore app, page by page (its layout, order and behavior; our skin). One `RepeaterAdminController` (a `ChangeNotifier`
holding the session and what was last read) is behind `RepeaterDashboardScreen`: `repeater_login_view.dart` until the login, then bottom tabs Status
(`admin_status_view.dart`), Command line (`admin_commands_view.dart`) and Settings (`admin_settings_view.dart`); a guest has Status and Guest tools.
Each tool is a page: `admin_tool_pages.dart` (owner info, advert intervals, position, passwords, network, repeat, telemetry, paths, more settings),
`admin_access_view.dart`, `admin_regions_view.dart`, `admin_neighbours_view.dart`, `admin_identity_page.dart`. Their shared parts are in
`admin_common.dart` (`AdminPage`, `ToolHeader`, `AdminField`, `ToolRow`). `login_sheet.dart` is for rooms' conversations only.
**Reads.** Nothing is read at login or when a tab opens. A `ToolHeader` has the refresh icon and the check mark of one setting: `loadSetting(def)` reads it,
`save(def, raw)` sends it. Neighbors, telemetry, access and regions are read when their page opens, as that app does. `_pull(id, read, store)` runs one
at a time in the order tapped (`isPending(id)`, `notices[id]`); a login that ends drops what waits. A setting with no place of its own (`_placed`) shows
under More settings by itself.
**Guests.** A blank password is the guest login of a repeater. Only a room server has the factory guest password "hello".
**Entry.** Administer on a repeater's contact page, or Log in on its swiped row, opens the login. The neighbor and paths maps are on the contact page and open from
the login page, without a login.
**Silence.** MeshCore keeps two paths, ours to the repeater and the repeater's back to us. It answers a command along its own stored one, and only a
login by flood makes it forget that. So a read tries the saved path, then logs in by flood (`_findPath`), then reads again, the last time by flood.
A login tries the saved path, then flood; Direct and Flood (long press on Log in) try once. `currentTry` / `onTry` feed the line on the page ("Try 2 of 3, finding a new path"), `cancelRequest()` ends the wait. A change is
sent once. The password stays in memory while logged in, for that second login.
**Commands.** `repeater_commands.dart` is the one table (what each does, its values, reads, warnings), the same list and words as the MeshSonar radio
firmware's `MSCliCore.cpp`: change both. `session.console` sends as typed; `ConsoleAsk` means ask first.
**Never a chat.** `ChatService.isRepeaterConversation` keeps texts with a repeater out of rows, counts, search and alerts; what is stored stays and shows
above the log on Command line. Sensors and rooms stay chats.
**Maps** (`lib/ui/repeaters/`): neighbors, paths through, my repeaters, the location picker.
**Changes** go out when the check mark is tapped, without a question, as in that app. Only a reboot, a new identity key, removing all neighbors and
restarting a clock that is ahead ask first, and under More settings a value with a warning. `setIdentity` sends the 64-byte expanded private key.
`admin_launcher.dart` builds the controller from `AppState.radioSession`; screens never touch the radio.
Tests run the whole stack against `test/support/repeater_admin_fake.dart` (a fake companion and repeater that reproduce the measured
behaviour: silence, the replay rule, loss, caps, prefix matching, the blank-password re-admit, rate limits).

**Paths on a map** (packet, repeater, message, Live): one model and one drawing for all of them, the same rules as the website's
`src/lib/analyzer/path-model.ts`. `core/path_model.dart` = numbers, colors, links, filters and facts; `ui/map/still/paths_layer.dart` =
`PathsController` (all paths or one) and the drawing; `paths_view.dart` = the buttons, map, key, list and filters. A path keeps its number and color;
six have a color at once; from four paths on one link it is a single gray line with the count. Colors and sizes: `symbols.path.multi` of the map
definition. The website's cases are in `test/fixtures/path-model.fixture.json`: change both together.

### MeshSonar radio (`lib/core/msradio/`, `lib/ui/msradio/`, build 78)
- Layers: detection in `lib/radio/meshsonar_fw.dart` and `RadioCaps.meshSonar`; pure-Dart API client (`ms_api.dart`, serial queue, typed errors), models, discovery, pairing state machine, token store and `MsRadioController` in `lib/core/msradio/`; Bonjour browsing (`bonsoir`) and file picking (`file_picker`) behind seams in `lib/platform/ms_service_browser.dart` and `lib/platform/file_pick.dart`; screens in `lib/ui/msradio/`.
- `MsRadioController.forCaps` returns null on a stock radio, so nothing below it can run.
- Tokens live in the Keychain / Keystore via `flutter_secure_storage`, one per radio key; the last good address per key is cached for discovery.
- The Wi-Fi side never touches the Bluetooth companion link except for the one CMD_SIGN_* exchange during signed pairing, guarded by `signablePairText` (only an app-issued nonce younger than 2 minutes, used once).
- iOS: `NSLocalNetworkUsageDescription`, `NSBonjourServices` `_meshsonar._tcp`, `NSAllowsLocalNetworking`. Android: cleartext allowed only for `*.local` in `network_security_config.xml`.

## 6. Every file in `lib/`

| File | Layer | Role |
|---|---|---|
| `main.dart` | app | Entry point: builds real services, runs `MeshSonarApp`, then `AppState.init()`; shows `StartupErrorApp` if storage can't open. |
| `app/app_state.dart` | app | `AppState`: settings, radio connection, drive lifecycle, save-first queue, live counters, heard tracker, in-drive/end uploads, sync, export/delete, driver key, repeater names, public directory. |
| `app/drive_context_hook.dart` | app | Builds a drive's `DriveContextSession` from the services and the link; `collectionDisclosureVersion` (2) and the ui-prefs flag reader; `contextLedgerOf`. |
| `app/services.dart` | app | `AppServices` dependency container (incl. `openUrl` for web pages and `appInfo`); `RepeaterCache` + `FileRepeaterCache` / `MemoryRepeaterCache`. |
| `app/wiring.dart` | app | `buildRealServices()`: data root, concrete store/client/sync/settings, BLE + simulator scanners, filtered GPS, engine factory, export dir, share, browser, directory (7-day TTL); app version via `loadAppInfo` (package_info_plus). |
| `app/messages.dart` | app | `friendlyError` / `friendlySyncError`: exceptions → short plain-language messages. |
| `app/chat_controller.dart` | app | `ChatController`: what chat screens talk to. Owns the `ChatService` for the open store, follows the radio session (bind on connect, unbind on drop, outbox keeps waiting), `SwitchableSink`, `ChannelAdmin`, `send()` with plain-language errors, `incoming` stream for banners, `refreshFromRadio()`. No widgets, no network. |
| `app/chat_wiring.dart` | app | `ChatWiring.attach(AppState)` (called from `main.dart`): opens the chat store, builds service + controller, applies retention, follows `radioSessions.sessions`, counts own pings on the System row (`AppState.onTxPing`), sets `ChatTabHost.provider`. |
| `chat/channel_admin.dart` | chat | Join Public / # / private / link, create, rename, delete, share link, `syncFromRadio` (slot conflicts, wardrive channel -> System). Radio first, phone second; every failure a plain sentence. `ChannelRadio` seam, `SessionChannelRadio` in `session_adapter.dart`. |
| `ui/chat/conversation_screen.dart` | ui | `ConversationScreen` for channels, DMs and rooms (paged list, day headers, unread marker, delivery chips, search, long-press actions); Parts: `composer.dart`, `message_bubble.dart`, `message_sheets.dart`, `message_format.dart`, `photo_widgets.dart` (photo thumbnail, viewer, report/delete/save/share flows). |
| `core/photo_api.dart`, `core/photo_cache.dart`, `core/jpeg_meta.dart`, `chat/photo_prefs.dart`, `app/photo_controller.dart`, `platform/photo_picker.dart` | core / chat / app / platform | Photo messages (contract v1 in meshsonar-infra `docs/planning/photo-messages-2026-11-10.md`): endpoint types and error mapping (`HttpCmatClient` implements `PhotoTransport`), the on-disk thumbnail/full cache with 410 markers, the JPEG metadata stripper, the chat-settings keys (auto-load, own ids, cached config), the controller published in `PhotoWiring.controller` by `ChatWiring`, and the picker/compressor/save/share seam. Private (E2E) photos, spec `docs/planning/photo-e2e-private-2026-11-12.md`: `core/private_photo.dart` (AES-128-GCM blobs, link format, AAD roles, upload body; golden vector in `test/fixtures/photos/photo-e2e-golden-vector.json`), `chat/photo_kind.dart` (plain vs private per conversation), `PhotoTransport.uploadPrivatePhoto`, `PhotoController.uploadPrivate`/`buttonFor`, and `HttpPhotoCache` decrypting `/e/<id>/thumb|full` for `e_<id>` entries. |
| `ui/chat/channel_detail_screen.dart`, `channel_flows.dart`, `qr_widgets.dart` | ui | Channel info (QR, link, notify, pin, region, rename, delete), add-channel flows, QR show (`package:qr`) and scan (`mobile_scanner`, camera only on that screen). |
| `ui/chat/chat_tab_provider.dart`, `chats_list_view.dart`, `sender_sheet.dart`, `new_chat_sheet.dart`, `chat_search_screen.dart`, `chat_banner_host.dart` | ui | The Chat tab provider (Chats, Contacts and Heard for the shell), the Chats list, the sheet of a received channel message (who wrote it), the New chat sheet, global search, in-app banners, shared list row. |
| `chat/models.dart` | chat (pure Dart) | `Contact`, `Channel` (`ChannelKind` public/hashtag/private/system), `ChatMessage` + `MessageState` + `FailReason`, `ConversationSummary`, `ConvKey`, `dedupeKeyFor`, hex helpers. |
| `chat/chat_service.dart` | chat | `ChatService`: the one API the UI uses. Inbound (persist, then notify; idempotent), send, unread/mute/pin/drafts, search, retention, delete, system-channel stats, link import. |
| `chat/outbox.dart` | chat | `Outbox` + `RetryPolicy`: queued sends, DM retries (flood/direct), ACK matching, give-up reasons, restart recovery. No timers inside; `ChatService` pumps it. |
| `chat/radio_bridge.dart` | chat | `InboundMessageSource` / `OutboundMessageSink` and the event + failure types chat codes against. |
| `chat/session_adapter.dart` | chat | The small adapter from `RadioSession` (lib/radio) to the bridge and to `ContactRadioPort`; the chat file that talks to lib/radio. |
| `chat/radio_history_book.dart` | chat | `ChatHistoryBook`: puts the radio's history into the chat store (matching, times, own messages typed on the radio, read marks) and keeps the place in it. Rules in PROTOCOL.md section 19. |
| `chat/contact_manager.dart`, `chat/contact_port.dart` | chat | `ContactManager` (`ChatService.contacts`): the phone-is-master contact book, incremental resumable sync, New nodes nearby, table-full handling, `ensureOnRadio` before a DM, add by link / key / nearby, removal that survives an absent radio, the ask-before-adding policy. `ContactRadioPort` is the radio as it needs it. |
| `chat/delivery_text.dart` | chat | The words for a DM's delivery state, failure reason and route. |
| `chat/people.dart`, `chat/sender_resolver.dart`, `app/people_radio.dart`, `app/nicknames.dart` | chat, app | `PeopleStore`: nickname, note and block by key, merged with a radio that keeps them (`PeopleRadio`, over Bluetooth or Wi-Fi). `SenderResolver`: from the name in a channel message to the key. `nicknames`: the same nicknames for the map and the drive lists, which do not know the chat store; `nameForRadio` keeps a nickname from being written to a radio. |
| `ui/contacts/*` | ui | `ContactsController` (lists, filters, search, sort), `ContactsView`, `HeardView`, `ContactProfileScreen`, `contact_sheets` (nickname, note, telemetry permissions), `CleanupScreen`, `BlockListScreen`, `auto_add_sheet`, `AddContactScreen`, `FindPersonScreen`, `found_person` (somebody who is not a contact yet), `contact_remove` (delete with Undo), `contact_export`, `QrScanScreen` (the one camera screen, channels use it too), `MessageDetails`. |
| `chat/store.dart`, `chat/db/*` | chat | `ChatStore` and the repositories over `package:sqlite3`; `migrations.dart` is the versioned schema. |
| `chat/backup.dart`, `chat/backup_crypto.dart` | chat | `ChatBackup` export/import (JSON, zip, passphrase-encrypted) of the user's own chat data. |
| `chat/mesh_links.dart`, `chat/channel_secret.dart` | chat | `meshcore://` channel/contact/advert links; Public and hashtag channel keys. |
| `chat/private_channel_keys.dart` | chat | `PrivateChannelKeys`: the private (and private-keyed System) channel keys from the SecretStore, cached by reference, looked up by on-air hash; null while a key is read (the observer's third gate fails closed). Never part of the shareable set. |
| `chat/secret_store.dart` | chat | `SecretStore` contract + `InMemorySecretStore` (tests). Secrets never go to SQLite. |
| `chat/fixtures/demo_seed.dart` | chat (dev) | `seedDemoChat`: deterministic, idempotent realistic conversations for UI work; unused in release (tree-shaken). |
| `platform/secure_storage.dart` | platform | `KeychainSecretStore` (flutter_secure_storage). |
| `platform/local_notifications.dart` | platform | `LocalNotifications` interface, `AlertNotification`, `NotificationPermission`, `notificationIdFor`, `UnavailableLocalNotifications`. |
| `platform/local_notifications_plugin.dart` | platform | `flutter_local_notifications` implementation (no prompt at init; threads; badge via the `app.meshsonar/alerts` channel). |
| `platform/background_link_service.dart` | platform | Android foreground service for the radio link (not compiled here); no-op elsewhere. |
| `platform/ios_wake_keeper.dart` | platform | Dart side of the iOS wake-keeper experiment (S1). |
| `alerts/*` | alerts | Coordinator, prefs, queue watch, launch reconnect, last radio store, BLE lifecycle log, runtime. |
| `radio/ble_transport_universal.dart` | radio | Experimental `universal_ble` engine + `SwitchableRadioScanner` + `BleEngineChoice`. |
| `platform/chat_database.dart` | platform | Opens `chat.db` under Application Support (WAL) as a `ChatStore`. |
| `core/model.dart` | core (contract) | Drive Format v1 records: `AppInfo`, `Radio`, `Antenna`, `Companion`, `DriveSession`, `Echo`, `Neighbor`, `DrivePing`, `DriveBatch`, `RepeaterRef`. |
| `core/api.dart` | core (contract) | `DriveStore`, `CmatClient`, `SyncService`, `SettingsStore` interfaces; `Settings`, `SessionSummary`, `DriverKeyStatus`, `UploadResult`, `SyncReport`, `CmatException`, `RegionInfo`, `RadioPreset`, `SiteConfig`, `CoverageCell`, `CoverageGrid`, `PublicCoverage`. |
| `core/drive_store.dart` | core | `JsonlDriveStore` (one folder per drive, JSONL pings, sync ledgers, rename + re-send mark, and the drive-context files `samples.jsonl` / `ctx.jsonl` / `context.json` via `DriveContextLedger`), the `SyncLedger` extension interface, and `closeOrphanedSessions` (closes crashed drives at launch). |
| `core/drive_context.dart` | core | Drive context stored beside a drive, never in its upload: `PingContext` (per ping), `DriveSample` (time series, no coordinates), `SessionContext` (`DeviceDetails`, `CompanionDetails`); range checks (out of range = null); per-category `without()`; the `DriveContextLedger` interface and `stripContextCategories`; the `ContextSyncLedger` interface (what the server already has) and `stripUnsentContextCategories`. |
| `core/drive_context_wire.dart` | core | Drive Format v1.2 wire shapes: `ContextUpload` (the context part of a drive-upload request), `DriveContextBatch` (`POST drive-context`), the strict-server sanitisers (`wireDevice`, `wireCompanionExt`, `wireCtx`, `wireSample`: no `ble_rssi`, only keys and values the server accepts), `sampleKey`. `DriveBatch.context == null` keeps the v1 bytes. |
| `app/context_upload_hook.dart` | app | Erase outcomes in words (`ContextEraseOutcome`, `serverCannotEraseText`), `contextReportParts` (the context part of the upload line). |
| `ui/settings/delete_my_data.dart` | ui | "Delete my collected data": server delete (context `all` + packet headers) and, separately, the local context delete. |
| `core/drive_context_recorder.dart` | core | `DriveContextRecorder`: one per drive; matches fixes to pings, writes samples/ping context/session snapshot, reads the category switches at every write. Started per drive by `DriveContextSession`. |
| `core/drive_context_session.dart` | core | `DriveContextSession`: one drive's collectors (recorder, radio health poller, barometer subscription, minute phone sample, battery changes, session snapshot), each running only while its category is on; `refresh()` re-reads the switches. |
| `core/phone_sensors.dart` | core | Seams `BarometerSource`, `PhoneBatterySource`, `DeviceDetailsSource`, `SensorStatus`, `phoneTemperatureNote`, `medianOf`. |
| `core/data_categories.dart` | core | `dataCategories`: every collected category (id, title, exact disclosure text, stored field keys, default on, destination, availability, permission) for the Settings registry and the disclosure sheet; `fieldCategory` key map. |
| `core/cmat_client.dart` | core | `HttpCmatClient` for `driver-request`, `driver-status`, `drive-upload`, `drive-repeaters`, `site-config`, `public-coverage` (both public, no driver key); `DetailedUploadResult`, `PingRejection`. |
| `core/network_coverage.dart` | core | `buildNetworkCells`/`levelFor`: turns a `PublicCoverage` answer into drawable `NetworkCell`s (square bbox or H3 hexagon boundary) bucketed by `CoverageColorBy` — the Drive map's network-wide background layer. |
| `core/sync_service.dart` | core | `DefaultSyncService`: chunked, serialised, retry-safe uploads; rejection discovery; end-time reporting. For a server that accepts Drive Format v1.2 (injected `capabilities` provider and `categoryOn` gate, both wired by AppState from the upload server's own site-config) it adds the drive context to the upload, the late-context path (`POST drive-context`), the one-time plain-drive fallback on a 400 and `syncContextOnly`. |
| `core/settings_store.dart` | core | `FileSettingsStore`: atomic JSON settings; missing/corrupt → defaults. |
| `core/puck_motion.dart` | core | `PuckMotion`: display-only motion of the live dot (outlier/teleport gate, push-ahead along course, ease). Never feeds a recorded ping. |
| `core/position_filter.dart` | core | `PositionFilter` (accuracy gate, Kalman smoothing, stationary hold) and `FilteredLocationSource` wrapper. |
| `core/heard.dart` | core | `haversineM`, `bearingDeg`, `compass`; `RepeaterLookup` (prefix → repeater, CMAT first); `HeardTracker` (live/stale per repeater). |
| `core/units.dart` | core | The only place numbers get units: `Units` (Auto/Metric/Imperial resolved, plus `UnitOverrides` per quantity: distance, speed, height, temperature, pressure hPa/inHg/mmHg), all distance/speed/height/temperature/pressure formatting and parsing; `description` for report labels. `test/core/no_raw_units_test.dart` forbids unit literals and conversions elsewhere. |
| `core/startup_location.dart` | core | Stream 4: `PhoneFix` (live vs last-known, stale > 72 h: labelled, never moves the region), `fixWithin` (bounded launch fix), `LocationAccess` / `LocationNote` / `LocationAccessProbe` (permission states and actions), `mapStartFor` (phone > viewed region > hub > world; a stale phone fix loses to a picked/remembered region elsewhere). |
| `core/network_repeaters.dart` | core | Global network list (`/api/cmh/network-repeaters`): `NetworkRepeater`, tolerant envelope + strict row parser, `nearby` (150 km). |
| `core/repeater_sync.dart` | core | Stream 3: `RepeaterSync` (roster + network list on open/resume/switch, ETag, rate limits, back-off, capability check) and `RepeaterSyncStore` (versioned, atomic, bounded); `RepeaterSet` for the map layer. |
| `core/repeater_directory.dart` | core | `RepeaterDirectory`: streams map.meshcore.io's node list, keeps nearby repeaters, caches to disk; `JsonArraySplitter`. |
| `core/cluster_index.dart` | core | `ClusterIndex`: grid clustering of big point layers, precomputed for zooms 0..14 (one integer sort on Morton cell codes, one scan per level; 64 px cells), stable cluster ids, O(visible) viewport `query` (antimeridian copies), `hitTest` (nearest point/cluster within N px, co-located stacks), `build` runs in `Isolate.run` from 2,000 points; Web Mercator helpers. Not wired into a screen yet (stream-1-maps.md WP-M2/M3). |
| `core/map_view_state.dart` | core | `MapViewState`: the map view as a URL, parse/serialise compatible with the website's `/coverage` params (`show, color, since, src, res, lat, lon, label, from`) plus app `z`/`until`; `https://<region>.meshsonar.com/coverage` and `meshsonar://map` forms; every bad parameter dropped alone. The URL scheme is not registered yet (WP-M4). |
| `core/repeater_points.dart` | core | `MapRepeaterRow` (neutral row the repeater layers take), `RepeaterPoints` (typed lists: position check, newest-wins key dedupe, skip keys, name fallback), website advert-age bands and `advertText`. |
| `radio/radio_api.dart` | radio (contract) | `ByteTransport`, `RadioScanner`, `RadioDevice`, `SelfInfo`, `RxPacket`, `CompanionLink`, `GeoFix`, `LocationSource`, `WardriveConfig`, `EngineState`, `PingWait`, `EngineStatus`, `WardriveEngine`. |
| `radio/protocol.dart` | radio | Companion protocol codes, command encoders, frame decoders, plus the radio-side encoders the simulator uses. |
| `radio/packet.dart` | radio | Over-the-air packet parser/serialiser, path-hash decoding, GRP_TXT build/decrypt, `matchEcho`. |
| `radio/crypto.dart` | radio | Pure-Dart SHA-256, HMAC-SHA256, AES-128; channel secrets and hash; MeshCore encrypt-then-MAC. |
| `radio/companion_link.dart` | radio | `MeshCoreCompanionLink`: commands through the `CommandQueue`, push handling (unsolicited pushes to the session), message sync, contacts (`getContacts`), DM and scoped channel sends, `ensureChannel`, `sendChannelText`, `noiseFloor`, radio health reads (`coreStats`, `radioStats`, `packetStats`, `batteryAndStorage`; unsupported asked once), discovery request, offline-queue drain. |
| `radio/session.dart` | radio (contract) | `RadioSession` interface the chat layer codes against, `LinkState`. |
| `radio/session_manager.dart` | radio | `RadioSessionManager`: connect, hand-over, reconnect, link state, the shared `TxArbiter`. |
| `radio/radio_session_impl.dart` | radio | `LinkRadioSession`: a `RadioSession` over a `CompanionLink`; result mapping, events, claims at P1, health reads. |
| `radio/command_queue.dart` | radio | `CommandQueue` (one in flight, priorities), `CommandPriority`. |
| `radio/tx_arbiter.dart` | radio | `TxArbiter` (ping gate + airtime ledger), `TxPolicy`, `TxPriority`, `RadioAirParams`. |
| `radio/message_sync.dart` | radio | `MessageSync`: persist-first idempotent drain of the offline queue, polling fallback. |
| `radio/radio_history.dart` | radio | Codec of the radio's message history (MeshSonar Firmware 2.4.0+) and `RadioHistorySync`: reads it after the first drain of each link, tolerates lost frames and drops, sends read marks. |
| `radio/scope_guard.dart` | radio | `ScopeGuard`, `encodeSetFloodScope`. |
| `radio/radio_leftovers.dart` | radio | `RadioLeftovers`: what the app added to a radio for itself, written down until it is off again. |
| `radio/airtime.dart` | radio | `loraAirtimeMs`, `groupTextPacketBytes`, `directTextPacketBytes`. |
| `radio/inbound.dart` | radio | `InboundMessage`, `SendResult`, `FloodScope`, `RadioContact`, `ContactListing`, `RadioChannel`, `DeviceLimits`, `RadioEvent` subclasses. |
| `radio/ping_gate.dart` | radio | `PingGate`, `PingDecision`, `PingSkipReason`, `PingSkippedException`, `AlwaysGoPingGate`. |
| `radio/claim_radio.dart` | radio | `ClaimRadio` (what a claim needs from a radio: sign, ensureContact, login, runCli, status), `ClaimRadioException`, `RemoteLogin`. |
| `radio/repeater_radio.dart` | radio (contract) | `RepeaterAdminRadio`: binary and anonymous requests, remote telemetry, raw status, tagged CLI. |
| `radio/repeater_wire.dart` | radio | Binary request encoders and parsers: `RepeaterStats` (56 bytes), LPP telemetry, neighbour pages, access list, owner, anonymous clock and regions. |
| `radio/repeater_cli.dart` | radio | `classifyCommand` (exact strings only), redaction of passwords, reply parsing. |
| `radio/repeater_settings.dart` | radio | `SettingDef` registry (type, range, unit, danger, effect, typed phrase), `Confirmation`, `BoardLimits`. |
| `radio/repeater_admin.dart` | radio | `RepeaterAdminSession`: login, reads, plan/apply/verify/undo, regions, access list, console, rate limits. |
| `radio/repeater_health.dart` | radio | `evaluateHealth` (findings with severity and a suggested fix), `ObserverStatus` parser. |
| `radio/admin_password_vault.dart` | radio | Passwords in memory; in the secure store only on opt-in. |
| `ui/radios/*` | ui | Repeaters list, launcher, `repeater_admin/*` screens, `rooms/*` (room screen, join header). |
| `core/node_claim.dart` | core | `NodeClaim`, `ClaimChallenge`, `ClaimStatus`, public-key helpers; the claim wire contract. |
| `core/claim_flow.dart` | core | `OwnRadioClaimFlow` (sign) and `RepeaterClaimFlow` (an admin login, nothing changed on the repeater: the login the admin page made in the last hour with the same radio and password (`AdminSessions.freshAdmin`), else one through the radio's request queue along the saved path and once more by flood; Try again keeps an unused challenge, the server gives five an hour; `runRestoreOnly` puts back a name an old version changed), `composeClaimName`, `ClaimRestoreStore` (pending name restores on disk, never a password). |
| `ui/network/nodes/node_ui.dart` | ui | `UpdatedLine`: the one refresh control of the Network pages ("Updated 2 min ago", the time between two reads, the button). It reads again when the chosen time (`Settings.refreshMinutes`, 1 to 60, plus up to 5 s so phones do not ask together) is over, only on the visible page of an app in front; the button rests 10 s. A web page opened inside the app gets the choice as `?refresh=` |
| `app/account_sync.dart` | app | `AccountSync`: stars, muted repeaters, units, clock, refresh time and alert quiet time, the same on every device of the person (server `account-sync`, capability `accountSync`). The phone keeps its own copy and the changes not sent yet; the newest change wins. `AppState.refreshAccount` reads it and the claimed radios again on coming back to the app, on opening My repeaters and on a pull; `accountLinked` after a phone was linked. |
| `ui/other_drives.dart` | ui | The account's drives that are not stored on this device: the line on the Drives page and the list behind it, from `driver-summary` (the answer Your progress uses, kept 5 minutes). The week on the Drives page adds them to the device's own; without an answer it says it counts this device only. |
| `app/claims.dart` | app | `ClaimController`: Claimed radios list (server claims), the running flow, pending restores; `AppState.claims`. |
| `ui/claims/*.dart` | ui | Claimed radios (`my_radios_screen.dart`), Claim my radio, Claim a repeater screens; "Claim this repeater" / "Owned by you" widgets. |
| `radio/radio_health.dart` | radio | `RadioStatsSource`, `radioSampleFrom` (frames to a `DriveSample`, unmeasured = null), `RadioHealthPoller` (every 60 s, never while a ping is in flight; injectable clock + timer). |
| `radio/wardrive_engine.dart` | radio | `DefaultWardriveEngine`: cadence, one ping at a time, listen window, echo building, optional neighbour discovery; `formatPingText`. |
| `radio/simulator.dart` | radio | `SimulatedLocationSource` (Westerville loop), `SimulatedTransport` (speaks real frames and real encrypted packets), `SimulatedRadioScanner`, simulated repeaters. |
| `radio/tools/*.dart` | radio | The Tools (section 1.2): `tools_radio`, `link_tools_radio`, `radio_tools`, `tool_frames`, `trace_tool`, `discover_tool`, `advert_tool`, `advert_decode`, `transport_code`, `rx_log`, `noise_monitor`, `telemetry_tool`, `lpp`, `radio_setup`, `tool_state`. |
| `ui/tools/*.dart` | ui | `tool_kit` (page gate, cooldown button, notes, small map, formatters), `tools_host` (the app seam), and the screens: trace, discover, adverts, rx log, noise, telemetry. |
| `ui/radios/radio_setup/radio_setup_screen.dart` | ui | Radio setup with guard rails: limits, the loud confirm for LoRa parameters, drive guard, read-back, undo. |
| `radio/ble_transport.dart` | platform | `BleRadioScanner` / `_BleTransport` over flutter_reactive_ble (Nordic-UART-style service). |
| `platform/phone_sensors_plus.dart` | platform | `SensorsPlusBarometer` (sensors_plus), `BatteryPlusSource` (battery_plus), `DeviceInfoPlusDetails` (device_info_plus; hardware model id, never the device name). |
| `platform/geolocator_location.dart` | platform | `GeolocatorLocationSource`: per-OS location settings (Android foreground notification, iOS background updates), permission. |
| `platform/location_access.dart` | platform | `GeolocatorLocationAccess`: reads permission without prompting (not asked / denied / forever / restricted / approximate / services off), asks only on tap, opens Settings. |
| `platform/share.dart` | platform | `shareDriveFile`: share sheet for exports (JSON) and reports (text). |
| `platform/app_version.dart` | platform | `loadAppInfo`: name, version (from the build via package_info_plus) and platform. |
| `platform/open_url.dart` | platform | `openExternalUrl`: opens the server's web pages in the browser (url_launcher). |
| `platform/network_monitor.dart` | platform | `ConnectivityNetworkMonitor` (connectivity_plus) → `NetworkKind` (`core/network_kind.dart`): the map closes its tile gate while the phone has no connection. |
| `core/removed_map_packs.dart`, `app/removed_map_packs.dart` | core / app | 0.46.0 removed the downloadable region map packs; at launch the folder older builds kept them in (`meshsonar/offline_packs`) is deleted. Delete only: nothing reads a pack. |
| `ui/app.dart` | ui | `MeshSonarApp`, `AppScope`, `HomeShell` (Drive / Drives / Settings tabs, SnackBar notices), `StartupErrorApp`. |
| `ui/theme.dart` | ui | Design system: `Gap`, `Corners`, palettes, `MeshSonarColors` (SNR scale, beacon, map tile matrix), `numberStyle`, theme mode. |
| `ui/widgets.dart` | ui | Shared formatters (`formatTime`, `formatDateTime`, `formatSnr`, `bestSnr`, `repeatersHeard`) and small widgets (`StatTile`, `StatStrip`, `EmptyState`, `ErrorBanner`, `SectionLabel`, `SignalBars`, `ResultDot`, `PingTile`). |
| `ui/device_feedback.dart` | platform | `DeviceFeedback` (wake lock + haptics) with a no-op under `flutter test`. |
| `ui/location_status.dart` | ui | `LocationNoteBanner` (location state + action + Choose region) and `PhoneFixNoteChip` ("Last known location, 3 d ago"). |
| `ui/drive_screen.dart` | ui | Drive tab: map + heard box + controls; keeps the screen awake while driving; `ConnectionChip`. |
| `ui/drive/drive_controls.dart` | ui | Stats strip, live stats strip, status row, next-ping indicator, antenna toggle, Log button, report card, Start/Stop + Ping now, map hint, ping flash, map icon button. |
| `ui/drive/drive_map_model.dart` | ui | `DriveMapModel` shared by the Drive screen and full-screen map: pings, heard, selection, `layerState` (registry ids; `layers` is the old bool view), the `RepeaterMapSource` over `AppStateRepeaterFeed`, observers fetch, `statusOf`/`retry` per layer, coverage query/timeline. |
| `ui/drive/drive_live_stats.dart` | ui | `DriveLiveStats`: live new-vs-repeat grid-cell tally for the mid-drive stats strip. |
| `ui/drive/heard_box.dart` | ui | `HeardBox`: live / holding / stale repeaters over the map. |
| `ui/map/live_puck.dart` | ui | `PuckController` (owned by `DriveMapModel`, fed every GPS fix and ping event), `PuckLayer` (dot, accuracy disc, heading cone, ping rings; owns the 30 fps ticker, which sleeps when settled; calls back so the camera follows) and `PuckLinksLayer` (lines from the moving dot to the heard repeaters). They repaint on their own, so a GPS fix never rebuilds `CoverageMap`. |
| `ui/drive/ping_settings_sheet.dart` | ui | The Drive tab's "Ping 30 s / 100 m" chip and quick sheet (the same cadence sliders as Settings > Wardriving). |
| `core/coverage_v2.dart` | core | Coverage v2 (plan `coverage-redesign-plan-2026-11-08.md`): `CoverageMeta` (legend, tile rules, version), `CoverageCellInfo` (inspector), `coverageBandOf` (= SQL `ms_coverage_band`), MVT decoding into flat arrays (`decodeCoverageTile`, package vector_tile), `CoverageV2Client` (`/api/coverage/{meta,cell,tiles}`), `CoverageTileStore` (LRU, dedup, 6 in flight, offline detection). |
| `ui/map/coverage_bands.dart` | ui | The v2 band colours per palette and brightness (copied exactly from `coverage-v2-colours.md`) and the measured / predicted `CellStyle` tables. |
| `ui/map/coverage_tiles_layer.dart` | ui | `CoverageTilesLayer`: the visible tiles of one layer (floor zoom, max 16, nearest loaded ancestor as stand-in) handed to `CellRasterLayer`; `coverageTileHit`. Why not vector_map_tiles' renderer: no circle / fill-pattern layer types. |
| `ui/map/sheets/coverage_cell_sheet.dart` | ui | The v2 cell inspector body, `coverageCellSummary`, `CoverageBandSwatch` (legend / inspector swatches). |
| `core/basemap.dart` | core | The online basemap (M2): `OurBasemap` (tile URL, archive, bounds), `OpenFreeMapBasemap`, `BasemapSource`, `basemapStyle` (generated styles, `basemap_styles.g.dart`), `viewInsideOurBasemap`, `BasemapHealth` (probe once a minute, 4 tile errors = fallback). |
| `ui/map/basemap_layer.dart` | ui | `BasemapLayer` (vector_map_tiles raster mode over `NetworkBasemapTileProvider` = `MeshTileProvider`), `BasemapCredit` (= `MiniMapCredit`), `BasemapSourceBuilder`, `basemapSourceAt`. Every map draws its basemap through this. |
| `ui/map/coverage_map.dart` | ui | `CoverageMap` (flutter_map): grid, our vector basemap (Road / Light / Dark / Topo palette; Satellite imagery from the definition via `satellite_layers.dart`), coverage v2 layers (`CoverageV2Inputs`: Measured / Predicted tiles, This drive res-11 cells, cell inspector), links, the clustered `network` / `repeaters` layers (from a host `RepeaterMapSource`, or its own built from `regionRepeaters`), observers, the M3 layers (`layers/m3_layers.dart`: estimated repeaters, Redundancy cells, Links by SNR; data from `core/m3_data.dart` + `core/region_m3_api.dart`), heard repeaters, ping dots, position, compass, recenter, attribution (+ the network layer's legend and credit); taps routed through `showMapHitSheet`; `SimulatedTag`. |
| `ui/map/core/*` | ui | Map engine pieces: `MapViewController` (one `MapController` + `CameraFollow` per app session, owned by `DriveMapModel`), `MapHitResolver` (one tap, one decision), `MapInsets` (published once per settled layout). |
| `ui/map/overlays/*` | ui | `MapOverlayHost` (fixed overlay slots, clipped, no lower-left slot), `AttributionLine` (the always-visible credit, bottom right, with its (i)), `CreditsSheet`. |
| `ui/map/parts/*` | ui | The map's small private widgets (markers, chips, grid, compass, source chip), moved out of `coverage_map.dart`. |
| `ui/map/repeater_page_link.dart` | ui | `openRepeaterPageFromMap`: "Open repeater page" from a map repeater sheet. |
| `ui/map/region_repeater_layer.dart` | ui | `regionRepeaterColor` (roster status colours; the layer itself is the clustered painter). |
| `ui/map/map_layers.dart` | ui | `MapLayers`, `PingColorMode`, `HeardView` / `HeardPhase`, `heardSnapshot`, `formatDistance` (map style), `formatSnrShort`. |
| `ui/map/layers/map_layer.dart` | ui | Layer vocabulary: `MapLayerSpec`, `LayerGroup`, `LayerAvailability` + `LayerStatus` (switch enabled + reason text), `MapLayerState` (on set + modes, `toShow`/`fromShow` with the website's `?show=` keys), `MapHit` (`CellHit`, `RepeaterHit`, `ClusterHit`, `ObserverHit`). |
| `ui/map/layers/registry.dart` | ui | `kMapLayers` in paint order (measured, hexes, network, repeaters, observers, links, neighbours, heard, pings, rings), defaults, `layerStateForLink`, `layerStatus` for every layer from `MapLayerInputs`. |
| `ui/map/layers/map_layers_adapter.dart` | ui | `MapLayers` <-> `MapLayerState` bridge for the migration (heard = old `repeaters`, repeaters = old `regionRepeaters`, measured = old `networkCoverage`). |
| `ui/map/layers/repeater_map_source.dart` | ui | `RepeaterMapFeed` (what the owner of the repeater lists implements; `StaticRepeaterMapFeed`), `RepeaterMapSource` (points + cluster index per list, rebuilt on rows identity or `fetchedAt` change, both steps in one `Isolate.run` from 2,000 rows, `refreshAges`, roster keys left out of the global layer, status texts), `RepeaterPoint`, `rosterRows`. |
| `ui/map/layers/app_repeater_feed.dart` | ui | `AppStateRepeaterFeed`: the app's `RepeaterMapFeed` over AppState (`globalRepeaterSet` scoped by `scopeRegion` to the known region's bbox + `kRegionRepeaterMarginKm` (40), else the whole list; the sync's stored roster of the viewed region, host fallback roster); roster detail by key map; forwards only real changes. |
| `ui/map/layers/layers_sheet.dart` | ui | The layers sheet generated from the registry (sections, switches with status/Retry, controls, legends), `layerSwitchKey` (legacy keys), `NetworkAgeLegend`, `RosterStatusLegend`. |
| `ui/map/layers/observer_layer.dart` | ui | `ObserverLayer` (triangles for observers with a public position, tap -> `ObserverHit`), `positionedObservers`. |
| `ui/map/sheets/observer_sheet.dart` | ui | Observer detail sheet (online, last seen, noise floor, packets/h, nodes 24 h, radio, battery mV, distance via Units, source). |
| `ui/map/layers/clustered_points_layer.dart` | ui | `ClusteredPointsLayer`: one `CustomPainter` flutter_map child (viewport query, LOD below zoom 5, drawPoints per colour, cached count labels on opaque bubbles with contrast-picked ink (`clusterLabelInk`, `clusterFontSize`, `clusterBubbleRadius`), a semantics node per visible cluster (`clusterSemanticsLabel`), own hit test; misses fall through to the map); `clusterTapAt`, `cameraFitForCluster`. |
| `ui/map/layers/repeater_cluster_layer.dart` | ui | `RepeaterClusterLayer` for `network` (advert-age colours, website tokens) and `repeaters` (roster status colours); `repeaterHitFor`. |
| `ui/map/sheets/repeater_sheet.dart` | ui | Repeater detail sheet (name, role, copyable key, last advert/heard, distance via Units, roster figures, source line, "Open repeater page") and the co-located list sheet. |
| `ui/map/sheets/map_hit_sheet.dart` | ui | `showMapHitSheet`: cell -> cell sheet, repeater -> repeater sheet, observer -> observer sheet, stack -> list, cluster -> camera fit. |
| `ui/connect_screen.dart` | ui | Saved radios above the scan, scan for radios, connect/disconnect, Simulator entry. |
| `ui/saved_radios_screen.dart` | ui | Saved radios list (tap to connect, swipe to forget, nickname, auto-connect star), shared by the connect screen and Settings > Radio > Saved radios. |
| `ui/ping_log_screen.dart` | ui | Ping log (live or saved): summary, filters, pings / repeaters tabs; `aggregateRepeaters`. |
| `ui/ping_detail_sheet.dart` | ui | One ping: facts, echoes, neighbour, ambiguous-prefix candidates, "Copy as text" (`pingAsText`). |
| `ui/repeater_detail_sheet.dart` | ui | One repeater on a drive: key, position, distance, times heard, SNR sparkline; `hearingsOf`. |
| `ui/repeater_widgets.dart` | ui | `EchoTile`, `HeardRepeaterTile`, `RepeaterIdChip`, `SnrPill`, `SourceBadge`, label helpers. |
| `ui/sessions_screen.dart` | ui | Drives tab: overview + Sync all, drive cards, sync badge, heard strip, rename/delete/export/report actions; `DriveStatsCache`. |
| `ui/drive_detail_screen.dart` | ui | One saved drive: map, stats grid, heard strip, repeaters, pings, Sync/Export/Ping log/Report/Rename/Delete. |
| `ui/drive_detail_map.dart` | ui | `CoverageMap` framed on a whole saved drive. |
| `ui/drive_stats.dart` | ui (pure Dart) | `DriveStats.of` (distance, duration, heard %, best/median SNR, repeaters, multi-hop, timeline); `formatDistance`, `formatMiles`, `formatDuration`. |
| `ui/settings_screen.dart` | ui | Settings shell: search, phone list of collapsible section cards, app bar Search and Sections (jump sheet), wide (>= 840 dp) two-pane layout; re-exports `DriverKeyScreen`, `SliderTile` and the stop lists. |
| `ui/settings/settings_index.dart` | ui | Section order and the searchable index of every row (`SettingsEntry`: id, section, title, explanation, keywords, availability, `info` for read-only rows); `searchSettings`. |
| `ui/settings/settings_kit.dart` | ui | `SettingsSection` (collapsible card), `SettingsAnchors`/`SettingsAnchor` (jump + tint targets), `confirmSettingsChange`, `SliderTile` + stops (with `disabledReason`), `SettingsWhyNot` (why a control is unavailable and how to enable it), `editSettingText`. |
| `ui/settings/data_sharing.dart` | ui | The one source of disclosure text: `DataCategory` registry (`dataCategories`, today only `telemetryCategory`), other data flows, location explainer points, `privacySectionTitle`. |
| `ui/settings_screen.dart` | ui | Settings shell: search, phone list of collapsible section cards, wide (>= 840 dp) two-pane layout; re-exports `DriverKeyScreen`, `SliderTile` and the stop lists. |
| `ui/settings/settings_index.dart` | ui | Section order and the searchable index of every row (`SettingsEntry`: id, section, title, explanation, keywords, availability); `searchSettings`. |
| `ui/settings/settings_kit.dart` | ui | `SettingsSection` (collapsible card), `SettingsAnchors`/`SettingsAnchor` (jump + tint targets), `confirmSettingsChange`, `SliderTile` + stops, `editSettingText`. |
| `ui/settings/data_sharing.dart` | ui | The one source of disclosure text: `DataCategory` registry (`dataCategories` = `telemetryCategory` + `driveContextCategories` from `core/data_categories.dart`), other data flows, location explainer points, `privacySectionTitle`. |
| `ui/settings/account_section.dart` | ui | Driver key (request, paste, reveal, remove), Server URL, `DriverKeyScreen`, `KeyStatusBadge`, `confirmServerChange`, `AccountLinks`. |
| `ui/settings/region_section.dart` | ui | Region pick, Connected to, region radio preset comparison (read-only). |
| `ui/settings/display_section.dart` | ui | Units (with `unitsExplanation`), the per-quantity unit rows and picker (`unitQuantities`, `UnitOverrideTile`, `pickUnit`), heard list hold. |
| `ui/settings/maps_section.dart` | ui | Map: heading-up and zoom-at-speed switches. |
| `ui/settings/privacy_section.dart` | ui | Category switches, on-confirm / off-erase flow, erase now, `WhatIsSharedScreen`, location and privacy-zone links. |
| `ui/settings/radio_section.dart` | ui | Radio tab link, channel, discovery, auto-ping sliders, per-radio antenna rows. |
| `ui/settings/drives_section.dart` | ui | Upload toggles, upload interval, `LastUpload`. |
| `ui/settings/storage_section.dart` | ui | Data & storage: sizes and per-item clear actions (uploaded drives only, region cache, repeater names, node map, unsent report). |
| `ui/settings/diagnostics_section.dart` | ui | Diagnostic log screen (redacted view, copy, clear), `diagnosticsExport`, Power counters card (`powerCounterLines`), Report a problem link. |
| `ui/settings/battery_section.dart` | ui | Settings > Battery: mode picker, Low Power Mode follow, every `PowerSettings` knob (`PowerKnob`, `pickKnob`), `WhatsRunningScreen` (1.5). |
| `ui/settings/about_section.dart` | ui | About and welcome tour rows. |
| `core/storage_usage.dart` | core | `StorageSized`, `bytesOnDisk`, `driveSafeToRemove` / `splitDrives` (which drives may leave the phone), `formatStorageBytes`. |
| `core/drive_stats.dart` | core | `DriveStats.of` (distance, duration, heard %, best/median SNR, repeaters, multi-hop, timeline); `formatDuration`. `ui/drive_stats.dart` is a re-export shim. |
| `core/report_csv.dart` | core | `csvCell`/`toCsv` byte-compatible with the website's report CSVs, `ReportTable`, `combinedCsv`, `fileSlug`. |
| `core/rf_thresholds.dart` | core | The website's noise-floor thresholds (-100 interference, -110 elevated, -120 baseline) and verdict text. |
| `core/region_dataset_fetch.dart` | core | `fetchRegionDataset`: `<region host>/api/cmh/<name>` through the ETag client; `RegionFetch` (data, body, 404, error, offline as-of). |
| `core/region_report_export.dart` | core | `region-report` as the website's tables (ids, heads, cells), text summary, pretty JSON, file names. |
| `core/personal_progress.dart` | core | `PersonalProgress.compute`: every drive on the phone rolled up: ISO weeks (Monday, phone local), new grid cells / repeaters per drive and week, records, noise floor per drive and by local hour, TX power per drive. |
| `core/repeater_history.dart` | core | `RepeaterHistory.compute`: one repeater across local drives (prefix match both ways, ids the lookup gives another repeater excluded, shared short ids counted apart): hearings, direct, best SNR, first/last, farthest, grid cells, drives. |
| `core/report_pdf.dart` | core | PDF document model (heading, text, facts, table, bars, line) and `renderReportPdf` on the `pdf` package: vector charts, Barlow embedded when given, missing glyphs as "?". |
| `core/drive_analysis.dart` | core | `DriveAnalysis`: what a drive's pings say about signal, replies, distance, speed and each repeater. Twin of the website's `drive-analysis.ts`. |
| `core/report/*` | core | The drive report: `report_source` (phone and server), `report_model` (every figure), `report_words`, `report_charts` and `report_scenes` (shapes and maps), `report_picture`, `report_pdf_pages` + `report_pdf_writer`, `report_spreadsheet`, `report_choices`. |
| `app/drive_report_loader.dart` | app | `loadDriveReport`: the drive from the phone, the server or both. |
| `ui/report/drive_report_screen.dart`, `report_*.dart`, `drive_share.dart` | ui | The report, its pages, Customize and the Share sheet. `report_maps.dart` makes the live maps and the still ones. |
| `core/region_report_pdf.dart` | core | `regionReportPdf`: the `region-report` body as a `ReportDoc` (UTC, every row, server status notes). |
| `core/plan/plan_model.dart`, `plan_controller.dart`, `plan_codec.dart`, `plan_export.dart`, `plan_api.dart`, `plan_analysis.dart`, `link_model.dart`, `saved_plans.dart`, `plan_repository.dart`, `plan_store.dart` | core | The Planner's pure-Dart core (section 1.3). |
| `core/plan_contract.dart`, `core/mqtt_contract.dart` | core | Planner wire types and MQTT slot / preset types (exported from `core/api.dart`). |
| `core/mqtt/*`, `core/mqtt_presets.dart` | core | The MQTT observer engine and preset catalogue (section 1.4). |
| `core/observer_status.dart`, `app/observer_wiring.dart` | core / app | Observer heartbeat and status (replaces `home_observer.dart`), observer wiring in AppState. |
| `ui/plan/*`, `ui/plan/modes/*`, `ui/shell/plan_tab.dart` | ui | The Planner screens (section 1.3). |
| `ui/nodes/node_ref.dart`, `node_actions.dart` | ui | `NodeRef` and the one node action set. |
| `ui/settings/observer_section.dart` | ui | Settings > Observer: master switch, status, MQTT feeds, preset picker, feed sheet. |
| `ui/map/layers/plan_overlay.dart`, `plan_layer.dart`, `plan_node_sheet.dart` | ui | Plan overlay controller, plan layer and default plan-node sheet on the map. |
| `ui/charts/chart_frame.dart` | ui | `ChartFrame` (title, Chart/Table switch, one semantics node "title. summary", caption), `ChartTable`, `chartPalette`. |
| `ui/charts/time_line_chart.dart` | ui | `TimeLineChart`: series over time with gap breaks, reference line, floor marks, fill, dots. |
| `ui/charts/bar_chart.dart` | ui | `BarChart`: bars or grouped bars on a baseline, reference line, per-bar colour. |
| `ui/charts/sparkline.dart` | ui | `Sparkline` (+ `SparkStyle.plain` / `.snr` / `.counts` presets of the former copies, optional fill and baseline) with a semantics summary; `sparkSummary`. |
| `ui/charts/heard_strip.dart` | ui | `HeardStrip` (heard / not per ping, moved from the Drives list; re-exported by `sessions_screen.dart`), optional semantics label. |
| `ui/charts/chart_scale.dart` | ui | `niceTicks`, `tickLabel`, dashed lines, canvas text. |
| `ui/report/progress_screen.dart` | ui | "Your progress" screen (totals, weekly charts, records, your radio) and the Drives tab's `ProgressCard`. |
| `ui/report/local_drives.dart` | ui | `loadLocalDrives`: every drive in the store with its pings (damaged ones skipped and counted). |
| `ui/report/pdf_export.dart` | ui | Loads Barlow from the bundled fonts, renders a `ReportDoc` and shares the `.pdf` through `exportDir` / `shareFile`. |
| `ui/your_drives_section.dart` | ui | Repeater "Your drives" section (repeater detail screen and drive repeater sheet): facts, cell map, drives list. |
| `ui/region/rf_panel.dart` | ui | Region RF tab. |
| `ui/region/growth_panel.dart` | ui | Region Growth tab. |
| `ui/region/region_dataset_view.dart` | ui | Shared shell of the RF/Growth tabs (states, status, offline label); `DatasetCard`, `FigureStrip`. |
| `ui/region/region_report_export_sheet.dart` | ui | Export region report sheet (text, PDF, JSON, all tables, one table). |
| `core/region_geometry.dart` | core | `PreparedBoundary`: a GeoJSON outline on `Float64List`s with a box per ring (point-in-polygon with holes, edge distance, area), built once per boundary object; `distanceToBoundaryM`. |
| `core/region_search.dart` | core | `foldForSearch` (accents, dashes), `countryCodeOf` / `countryLabel`, `RegionSearchIndex` (ranked, per list), `groupByCountry`. |
| `core/region_pick.dart` | core | `regionsContaining` / `regionContaining` (most specific first, optional seam tolerance), `regionHolds`, `nearestRegion` (true edge distance), `regionsForSwitcher`. |
| `core/region_lookup.dart` | core | `RegionIndexEntry`, `parseRegionsIndexBody` (+ off-isolate), `regionsFingerprint`, `RegionIndexService` (cache, back-off, due, refine), the index cache. |
| `ui/region/region_switcher.dart` | ui | The picker sheet: lazily built, search, Near you, countries; the Region chip. |
| `ui/region/regions_screen.dart` | ui | All regions: grouped list with figures read for rows on screen (three lanes, 429 pause), collapsed comparison card. |
| `ui/region/preset_info.dart` | ui | Radio preset provenance text and the honest "no preset on file" note. |
| `ui/settings_screen.dart` | ui | Settings sections, driver key request/status, sliders (`SliderTile`, stop lists), upload status, About/intro links. |
| `ui/about_screen.dart` | ui | About: version, GPL notice, short third-party notices, licence page. |
| `ui/onboarding/first_run_gate.dart` | ui | Shows the intro once, then routes to Connect / Simulator / Settings. |
| `ui/onboarding/onboarding_screen.dart` | ui | Four-page intro (no privacy page since build 83). |
| `ui/onboarding/illustrations.dart` | ui | Code-drawn intro art; `Brand` colours. |
| `ui/onboarding/ui_prefs.dart` | ui | `UiPrefs` / `FileUiPrefs` (intro seen; 0.2.x drive names until migrated); `driveLabel`, `migrateLegacyLabels`. |

Other files: `tool/make_icon.py` draws the icon (Pillow), and `flutter_launcher_icons.yaml` generates the
platform icons from it. `assets/fonts/` holds Barlow (SIL OFL). `test/fixtures/cmat_server.ts` runs CMAT's real
handlers under bun. See [TESTING.md](TESTING.md).
