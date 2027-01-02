# MeshSonar data model and storage

The records MeshSonar keeps, how they're stored on the device, and how they reach the server. The wire format is
**MeshSonar Drive Format v1**. CMAT's spec is authoritative:
[`meshcore-insights/docs/MESHSONAR_DRIVE_FORMAT.md`](https://github.com/Innovatex-AI/meshcore-insights/blob/main/docs/MESHSONAR_DRIVE_FORMAT.md)
(validator: `src/lib/drive/validate.ts`). The Dart types are in `lib/core/model.dart` and `lib/core/api.dart`.

Three rules apply everywhere:

- **Unmeasured = `null`.** Values are never guessed or clamped into range. The engine nulls out-of-range readings
  before they're stored.
- **"Heard nothing" is data.** A `tx` ping with `echoes: []` is kept, stored and uploaded.
- **Phone-made UUIDs.** Every session and ping has a UUID v4 made on the phone, so re-sending is harmless (the server
  counts duplicates).

```mermaid
erDiagram
  DriveSession ||--o{ DrivePing : "has (pings.jsonl)"
  DrivePing ||--o{ Echo : "echoes[] (0..64)"
  DrivePing ||--o| Neighbor : "neighbor (optional)"
  DriveSession ||--|| Radio : radio
  DriveSession ||--|| Antenna : antenna
  DriveSession ||--|| Companion : companion
  DriveBatch ||--|| AppInfo : app
  DriveBatch ||--|| DriveSession : session
  DriveBatch ||--o{ DrivePing : "pings (≤5,000 per upload)"
```

## 1. Records

JSON keys are snake_case. The "Server range" column is what CMAT accepts; anything outside it gets the ping rejected
or fails the upload.

### DriveSession (`session`)

| Field | Dart | JSON | Unit / format | Server range | Null when | Set by |
|---|---|---|---|---|---|---|
| id | `String id` | `id` | UUID v4 | required UUID | never | `services.newId()` at Start |
| startedAt | `DateTime` | `started_at` | ISO 8601 UTC | 2015 … now+1 day | never | phone clock at Start |
| endedAt | `DateTime?` | `ended_at` | ISO 8601 UTC | ≥ started_at | while driving (a crashed drive is closed at the next launch) | `endSession` at Stop, or `closeOrphanedSessions` at launch |
| label | `String?` | `label` | text | ≤ 80 chars | until the drive is named | `renameSession` (Rename), or `startDrive(label:)` |
| channel | `String?` | `channel` | e.g. `#wardriving` | ≤ 40 chars | — | settings |
| radio | `Radio` | `radio` | object | see below | fields individually | `SelfInfo` |
| antenna | `Antenna` | `antenna` | object | see below | fields individually | settings |
| companion | `Companion` | `companion` | object | see below | fields individually | `SelfInfo` |

Note: **Rename** calls `DriveStore.renameSession`, which rewrites `session.json` with the new `label` (blank → null)
and writes `resend.txt`, so the next sync sends the session again (an upload with `pings: []` if nothing else is
pending); CMAT upserts the session, so the new name replaces the old one. Exports carry the label. Names typed under
0.2.x lived only in `ui_prefs.json`; they are moved into their drives once at launch (`migrateLegacyLabels`).

### Radio (`session.radio`)

| Field | JSON | Unit | Server range | Source |
|---|---|---|---|---|
| freqMhz | `freq_mhz` | MHz | 100–3000 | SELF_INFO freq (kHz) ÷ 1000; null if 0 |
| bwKhz | `bw_khz` | kHz | 1–1000 | SELF_INFO bw (Hz) ÷ 1000; null if 0 |
| sf | `sf` | integer | 5–12 | SELF_INFO; null if 0 |
| cr | `cr` | integer | 5–8 | SELF_INFO; null if 0 |
| txDbm | `tx_dbm` | dBm | −10…40 | SELF_INFO tx_power_dbm |

### Antenna (`session.antenna`)

| Field | JSON | Unit | Server range | Source |
|---|---|---|---|---|
| type | `type` | `"internal"` or `"external"` | text ≤ 20 | Settings / Drive-screen toggle. Older or unknown values load as `internal`. |
| gainDbi | `gain_dbi` | dBi | −10…20 | Settings (optional) |
| heightM | `height_m` | m above ground | 0…300 | Settings (optional) |

### Companion (`session.companion`)

| Field | JSON | Format | Source |
|---|---|---|---|
| publicKey | `public_key` | lower-case hex (64 chars) | SELF_INFO |
| name | `name` | text ≤ 40 | SELF_INFO node name |
| firmware | `firmware` | text ≤ 40 | DEVICE_INFO `fw_version`, else `"ver <code>"` |

### DrivePing (`pings[]`)

| Field | JSON | Unit | Server range | Null when |
|---|---|---|---|---|
| id | `id` | UUID v4 | required | never |
| ts | `ts` | ISO 8601 UTC (ms) | 2015 … now+1 day | never. For `tx` it's when the send command was issued. |
| lat, lon | `lat`, `lon` | degrees (WGS-84) | ±90 / ±180, not (0,0) | never. The *filtered* fix the ping was sent at. |
| gpsAccuracyM | `gps_accuracy_m` | m (platform's horizontal accuracy) | 0…10,000 | platform didn't report it |
| speedMps | `speed_mps` | m/s | 0…150 | platform didn't measure it. A filtered fix held while parked reports 0. |
| kind | `kind` | `"tx"` / `"rx"` | enum | — The engine only produces `tx`; `rx` exists in the format for overheard packets. |
| noiseFloorDbm | `noise_floor_dbm` | dBm | −160…0 | firmware has no stats, reading was 0 (uncalibrated), or timeout |
| echoes | `echoes` | list of Echo | 0…64 | never null. `[]` = heard nothing. |
| neighbor | `neighbor` | Neighbor | — | no discovery exchange (always today; discovery is off) |
| pktHash *(v1.1)* | `pkt_hash` | MeshCore packet hash, 16 lower-case hex (8 bytes) | 16 hex | non-companion link, or nothing heard and no node name. From a heard repeat when there is one, else rebuilt from the send (see below). |
| txEpochS *(v1.1)* | `tx_epoch_s` | epoch seconds, the timestamp inside the sent packet | integer 2015…2³²−1 | non-companion link. Can be `ts`'s second + 1 (sends keep it strictly increasing). |
| txDbm *(v1.1)* | `tx_dbm` | dBm, radio TX power for this ping | −10…40 | the radio didn't report it |

**Drive Format v1.1 ping fields (0.6.0).** The server joins each ping to observer receptions by `pkt_hash` (meshsonar-infra
`docs/specs/m2-observer-ingest.md` §3). `pkt_hash` = MeshCore `Packet::calculatePacketHash` = SHA-256(payload type ‖
payload)[0..8] (TRACE also hashes `path_len`); route bits, transport codes and the path are not hashed, so every repeat
has the same hash. A channel send gets only `RESP_CODE_OK` back (no hash), but the companion's GRP_TXT is
deterministic: `[channel hash][MAC x2][AES-128-ECB(ts u32 LE ‖ 0x00 ‖ "<node name>: <text>")]`
(`buildGroupTextPayload`, `lib/radio/packet.dart`). Verified against the Oct 17 observer capture: 456/456 hashes, 301/301
MeshSonar copies rebuilt byte for byte (`test/radio/packet_hash_test.dart`). The fields ride on the `meshsonar.drive.v1`
id: live CMAT accepts only that id and ignores fields it doesn't know.

`DrivePing.heardNothing` is `kind == tx && echoes.isEmpty && neighbor == null`.

### Echo (`pings[].echoes[]`)

| Field | JSON | Unit | Server range | Meaning |
|---|---|---|---|---|
| repeater | `repeater` | lower-case hex, whole bytes | 2–64 hex chars | `path[0]`: the repeater that heard the phone directly (a 1–3 byte key prefix) |
| snrDb | `snr_db` | dB | −40…40 | SNR of the copy we heard (the **last** hop's transmission) |
| rssiDbm | `rssi_dbm` | dBm | −160…0 | RSSI of the copy we heard |
| hops | `hops` | integer | 0…64 | number of path entries. **1 = heard the repeater directly**; only those measure the phone↔repeater link. |
| path | `path` | list of hex | ≤ 64 entries | every hop's hash, first hop first |
| delayMs | `delay_ms` | ms | 0…600,000 | arrival minus send (phone clock) |

One echo per repeater per ping. The copy with the fewest hops wins, then the best SNR (see
[PROTOCOL.md §5.3](PROTOCOL.md#53-from-matches-to-echos-defaultwardriveengine_buildechoes)).

### Neighbor (`pings[].neighbor`)

| Field | JSON | Unit | Meaning |
|---|---|---|---|
| repeater | `repeater` | hex (full 32-byte key) | repeater that answered NODE_DISCOVER |
| localSnrDb | `local_snr_db` | dB (−40…40) | how we heard its answer |
| localRssiDbm | `local_rssi_dbm` | dBm (−160…0) | RSSI of its answer |
| remoteSnrDb | `remote_snr_db` | dB (−40…40) | how it heard our request |

### AppInfo (`app`)

`{name: "MeshSonar", version, platform}`. `version` is `pubspec.yaml`'s `X.Y.Z`, read at run time with
`package_info_plus` (`lib/platform/app_version.dart`); null if the platform can't report it. See
[DEVELOPMENT.md §6](DEVELOPMENT.md#6-bumping-the-version).
`platform` is `defaultTargetPlatform.name` (`android`, `iOS`, `macOS`, `linux`, `windows`) or `web`.

### RepeaterRef

`{key: full hex public key (lower-cased on read), name, lat, lon}`. It comes from CMAT's `drive-repeaters` endpoint
(cached in `repeaters.json`) or from the public node directory (cached in `node_directory.json`). It's used for names,
positions and distances only. It never changes recorded data.

### Settings (`settings.json`)

| Field | JSON | Default | Range (clamped on load) | Notes |
|---|---|---|---|---|
| serverUrl | `server_url` | `https://meshsonar.com` | http(s) URL | trailing `/` removed when edited; a saved `cmh-meshcore.lovable.app` URL is rewritten to the default at launch (0.5.0, key kept) |
| driverKey | `driver_key` | null | — | shown by the server once; the UI shows only `••••` + last 4 |
| keyStatus | `key_status` | `none` | `none`, `pending`, `approved`, `rejected`, `revoked`, `unknown` | `unknown` = server said 401 |
| display | `display` | null | — | public handle from the server |
| channel | `channel` | `#wardriving` | — | the UI always prefixes `#` |
| intervalSec | `interval_sec` | 30 | **10…120** | auto-ping interval. An old `0` ("manual only") loads as 10. |
| minDistanceM | `min_distance_m` | 100 | **15…500** | auto-ping distance |
| antenna | `antenna` | `{type: internal}` | type ∈ internal/external | gain/height optional |
| autoSync | `auto_sync` | true | — | "Upload at end of drive" |
| syncDuringDrive | `sync_during_drive` | true | — | "Upload during the drive" (needs autoSync) |
| syncEveryMin | `sync_every_min` | 5 | **1…30** | in-drive upload period |
| heardHoldPings | `heard_hold_pings` | 3 | **1…20** (slider 1…10) | heard-box hold |

## 2. On-device storage layout

Root: `getApplicationSupportDirectory()/meshsonar/` (falls back to the Documents directory). On Linux that's
`$XDG_DATA_HOME/com.meshsonar.app/meshsonar/`, usually `~/.local/share/…`. path_provider uses the legacy
`~/.local/share/meshsonar/` folder instead if that one already exists.

```
<root>/
├── settings.json              Settings (atomic: settings.json.tmp → rename)
├── repeaters.json             [RepeaterRef] from CMAT drive-repeaters (atomic)
├── node_directory.json        DirectorySnapshot from map.meshcore.io (atomic)
├── ui_prefs.json              {"onboarding_seen": bool, "labels": {}, "recent_regions": [code, ...]} (atomic; labels only from 0.2.x, migrated away; recent_regions = the last 3 regions switched to by hand, most recent first)
├── privacy_zones.json         PrivacyZoneState: {zones: [{lat, lon, radiusM, label}], trimM, pending, scope, syncedAt} (atomic). At most 10 zones, lat/lon already rounded to 4 decimals, radius 50-5000 m. `pending` = a change not yet sent to the server (no driver key yet, offline); while it is true the phone's list wins over the server's.
├── alert_prefs.json           AlertPrefs: notification choices, `iosWakeKeeper`, `autoConnect` ("always" default | "launch" | "off") (atomic)
├── saved_radios.json          Saved radios (atomic, format below)
├── last_radio.json            0.27 and older: {id, name, key} of the one remembered radio. Read once to create saved_radios.json, then left untouched
└── sessions/
    └── <session id>/          id must match ^[A-Za-z0-9_-]{1,100}$ (path-like ids refused)
        ├── session.json       DriveSession JSON; rewritten atomically at start, rename and end
        ├── pings.jsonl        one DrivePing JSON per line; appended + flushed per ping
        ├── synced.txt         append-only ping ids the server confirmed (stored or duplicate)
        ├── rejected.txt       append-only ping ids the server rejected (kept locally, never re-sent)
        ├── end_sent.txt       the ended_at the server has been told about (ISO 8601)
        └── resend.txt         present after a rename until an upload carries the new session; holds a token so a
                               rename made during an upload stays marked
<temp dir>/meshsonar_export/   export files and report .txt files written before sharing
```

`node_directory.json` holds `{v: 1, source, fetched_at, center: {lat, lon}, radius_km, total_nodes, repeaters[]}`.

`saved_radios.json` (`lib/alerts/saved_radios_store.dart`; rules in FEATURES.md "Saved radios"):

```json
{
  "version": 1,
  "radios": [
    {"id": "4C2A…-UUID", "name": "MeshCore-1a2b", "key": "abcdef…", "nickname": "Truck", "model": "Heltec V3",
     "last_connected": "2026-11-07T17:02:11.000Z"}
  ],
  "starred": "4C2A…-UUID",
  "star_pinned": false,
  "auto_connect_held": false
}
```

| Field | Meaning |
|---|---|
| `radios[].id` | Bluetooth id (iOS peripheral UUID, Android MAC); what a connect uses. Required. |
| `radios[].name` | The name the radio reports (SELF_INFO). |
| `radios[].key` | Public key, lower-case hex, when known. Matching uses it first. Optional. |
| `radios[].nickname` | The person's name for it. Optional; absent = the radio's name. |
| `radios[].model` | DEVICE_INFO manufacturer string (the board model). Optional. |
| `radios[].last_connected` | UTC ISO 8601 of the last connect. Optional (absent only in a hand-edited file). |
| `starred` | `id` of the auto-connect radio. Missing or unknown = the most recently connected radio. |
| `star_pinned` | true = the person chose the star; false = it follows the most recent connect. |
| `auto_connect_held` | true after a deliberate disconnect or hand-over: no automatic connect until the next connect. |

Unknown fields are ignored; a damaged file loads as an empty list (it is rewritten on the next connect) and is not re-migrated.

### Derived per-drive numbers (`SessionSummary`)

`pingCount` = readable unique pings. `heardCount` = tx pings with an echo or a neighbour. `syncedCount` = pings
whose id is in `synced.txt`. `rejectedCount` = pings in `rejected.txt` (and not in `synced.txt`).
`unsyncedCount = pingCount − syncedCount − rejectedCount` (never below 0): rejected pings are never re-sent, so they
aren't "waiting". `sessionResendPending` = `resend.txt` exists. `hasSomethingToSync = unsyncedCount > 0 ||
sessionResendPending` drives the Sync buttons. The list is sorted newest `started_at` first.

### Crash recovery rules

| Situation | Behaviour |
|---|---|
| Crash during an append leaves a last line without `\n` | Readers skip unparseable lines. The first append to that session in a new process truncates back to the last `\n` (`_repairTail`), so the next ping starts on a fresh line. |
| Garbage line in the middle of `pings.jsonl` | Skipped; the rest is kept. |
| The same ping id appears twice | The first copy is kept. |
| Crash between writing `session.json.tmp` and the rename | `session.json.tmp` is read as a fallback. |
| `settings.json` missing or corrupt | Defaults are used. A one-line notice appears if the read threw. Numbers are read num-tolerantly (`30.0` loads as 30), and a field with the wrong type falls back to its own default without resetting the others. |
| `repeaters.json`, `node_directory.json` or `ui_prefs.json` damaged | Treated as empty or first run; this only costs names or the intro. |
| App killed mid-drive | Pings already appended are safe. At the next launch `closeOrphanedSessions` (`lib/core/drive_store.dart`, called from `AppState.init`) sets `ended_at` to the latest ping time, or `started_at` with no pings. With auto-upload on and an approved key the drive is then synced quietly, so the server learns its end. |
| `engine.start` fails | A drive with no pings is deleted (no empty drive left behind); one with pings is closed and kept. |
| A write throws during a drive | The ping stays in memory and is retried before the next ping and at Stop. See [ARCHITECTURE.md §5](ARCHITECTURE.md#5-error-handling-and-the-save-first-rule). |

## 3. Export file = Drive Format v1

**Export & share** (drive card, drive detail) writes exactly one upload body for the whole drive and opens the share
sheet:

```jsonc
{
  "format": "meshsonar.drive.v1",
  "app": {"name": "MeshSonar", "version": "0.1.0", "platform": "iOS"},
  "session": { …DriveSession… },
  "pings": [ …every readable ping, file order… ]     // not split at 5,000
}
```

- File name: `meshsonar-<started_at UTC yyyyMMdd-HHmm>-<first 8 chars of session id>.json`.
- It includes every ping, including synced and rejected ones. Because the file isn't chunked, a drive with more than
  5,000 pings must be split before it can be POSTed to `drive-upload` as one request.
- `test/core/drive_store_test.dart` checks the file against a Dart mirror of the validator's shape rules
  (`test/core/helpers.dart`).

## 4. Server endpoints used

`HttpCmatClient` (`<base>/api/cmh/<name>`, JSON, `accept: application/json`):

| Endpoint | Request | Success | Timeout |
|---|---|---|---|
| `driver-request` | `POST {name, callsign?, email?, key?, test?}` (`test`: `simulator`, `test-lab` or `dev-build`, only from a test device; a real phone never sends it) | 200/201 `{driverId, key, status, display}` | 30 s |
| `driver-status` | `GET`, header `x-driver-key` | `{status, display}` | 30 s |
| `drive-upload` | `POST` Drive Format v1 body, header `x-driver-key` | `{sessionId, stored, duplicate, rejected, rejections[≤20]: {index, id, reason}}` | 120 s |
| `drive-repeaters` | `GET`, header `x-driver-key` | `{repeaters: [{key, name, lat, lon}], at}` | 30 s |

Errors arrive as `{error}` (a 403 also carries `status`) and are thrown as `CmatException(message, status: http
code)`. Network failures and timeouts become `CmatException` with `status: null`.

## 5. Sync rules

Implemented in `DefaultSyncService` (`lib/core/sync_service.dart`):

1. **Needs an approved key.** No key → "no driver key". A key that isn't approved → "key not approved". In both cases
   nothing is sent.
2. **What's pending** = `unsyncedPings` (not in `synced.txt` or `rejected.txt`), in file order.
3. **Chunks of ≤ 5,000 pings.** Each request carries the full session object.
4. **Marked synced only after a 200.** Stored and duplicate both count as synced. A lost 200 is safe: the re-send
   comes back as duplicates.
5. **Rejections.** Pings the server names (by `index`, else by `id`) go into `rejected.txt` and are never re-sent.
   They stay in the store and in exports. The server lists at most 20 rejections. If it rejected more than it named,
   the rest of the chunk is re-sent (already-stored pings come back as duplicates) until every rejected ping is
   identified. This takes at most one round per ping. If the server rejects pings without naming any, nothing is
   marked and the error says it will retry.
6. **End time and session changes.** If the session has `ended_at`, a chunk upload carries it and `end_sent.txt` is
   written. If nothing was pending and the server hasn't confirmed this exact `ended_at`, **or** the drive was renamed
   (`resend.txt`), one upload with `pings: []` is sent. Any successful upload clears the rename mark (only if no newer
   rename happened meanwhile). An open drive renamed with nothing pending gets one session-only upload with
   `ended_at: null`.
7. **Errors.** 403 → "key not approved", 401 → "driver key not recognised by the server". Both are fatal for
   `syncAll`, which stops at the first session. Any other error stops that session and keeps everything.
8. **One at a time.** Calls are serialised, so overlapping syncs never send the same pings twice.
9. **`syncAll`** goes through sessions oldest first, so a backlog drains in drive order.
10. **When it runs.** In-drive timer, Stop, Sync on a card or in drive detail, and Sync all. See
    [FEATURES.md §Uploads](FEATURES.md#uploads).
11. **Drive context (Drive Format v1.2).** Only when the upload server's site-config lists `meshsonar.drive.v1.2`
    (unknown = no) and there is something to send, a request is v1.2: `session.device`, the radio extras merged into
    `session.companion`, `session.enrich.weather`, per-ping `ctx` and up to 2,000 `samples`
    (`lib/core/drive_context_wire.dart`; the server rejects unknown keys, so `ble_rssi` and any value its validator
    refuses never leave). Delivered context is recorded beside the drive: `ctx_sent.txt` (ping ids), `samples_sent.txt`
    (`src|ts` keys), `context_sent.txt` (fingerprint of the device / radio part), each written only after a 200. Context
    recorded after its ping was confirmed, or for a drive uploaded before v1.2, goes through `POST drive-context`
    (ping context) and a ping-less v1.2 upload (samples, device, radio extras). A v1.2 body answered 400 as a whole is
    sent again as the plain drive (that session, this run); a ping whose `ctx` is refused is sent again without it. A
    category that is off is never in a body.
12. **Ping-by-ping comparison (Drive Format v1.3).** When the server's site-config `driveFormats` lists
    `meshsonar.drive.v1.3`, every drive-upload body is v1.3 (v1.2 plus per-ping fields; an enrich-only context carries
    `session.enrich.weather` when there is no other context, because v1.3 defaults weather to on). Each tx ping then
    carries `outcome` (`echo` when it has at least one echo, else `no_reply`; derived at send time from the saved echo
    list so it always agrees with what the server checks) and `window_ms` (the listen window the engine actually used,
    saved on the ping as `window_ms` in pings.jsonl; sent only when 1000..60000, else omitted). rx pings carry neither.
    Older servers get the older body byte for byte: `DriveBatch` strips `window_ms` unless `v13`.

On a store that doesn't implement `SyncLedger` (test fakes), rejected ids and end markers are tracked in memory for
the life of the sync service, and renames are not re-sent on their own.

## 6. What CMAT does with it (for orientation)

Not part of the app, but useful when reading coverage numbers. CMAT's community view (`src/lib/drive/drive-read.ts`)
sums **tx** pings into ~220 m cells (0.002° lat × 0.0025° lon). A cell counts as heard when the ping has
`echoes.length > 0`. Best SNR and the cell's repeaters use only direct echoes (`hops` 1 or null). Public views trim
500 m at each end of a drive. The app's drive report uses the same cell grid ([FEATURES.md §Report](FEATURES.md#drive-report)).

## 7. Chat database (on-device only)

Chat is **app only**: nothing in this section is ever uploaded, and chat never touches the driver key, the account or the
drive store (HANDOFF §71, D5). Code: `lib/chat/` (pure Dart), opened by `lib/platform/chat_database.dart`
(`<application support>/chat/chat.db`, WAL). Design: `meshsonar-infra/docs/planning/meshsonar-one-app-one-radio-design-2026-10-31.md` §2.

**Storage choice: SQLite through `package:sqlite3` directly (not drift).** Reasons, measured: sqlite3 3.x bundles SQLite 3.54
with FTS5 through a build hook on iOS, Android, macOS, Linux and Windows (checked: `ENABLE_FTS5` is on in `flutter test`), so
there is no `sqlite3_flutter_libs` (end-of-life) and no pod. drift would add `drift_dev` + `build_runner` and a generated
file for no gain here: `ChatService` already emits its own change events and the SQL is small and hand-checked, and FTS5
virtual tables and triggers are plainer in SQL than in drift's table DSL. The repositories take an open `Database`, so tests
use `sqlite3.openInMemory()`.

**Secrets are never in SQLite.** A channel row has `secret_ref` (a key in the `SecretStore`) and `hash_byte` (SHA-256(secret)[0],
the one byte that is on every packet anyway). `lib/platform/secure_storage.dart` is the Keychain/Keystore implementation
(`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`, no iCloud sync). A test greps the database file for the secret bytes.

### Tables (schema v5, `lib/chat/db/migrations.dart`; v2, v3 and v4 columns/tables are listed under "Migrations" below the table)

| Table | Key | What |
|---|---|---|
| `contacts` | `(radio_id, pubkey)` | type 1..4, name, custom_name, lat/lon, last_advert_ts, lastmod, out_path + out_path_len (-1 = flood), favourite, blocked, notes, source. The phone is the master copy; the radio's table is a cache |
| `channels` | `id`, unique `(radio_id, slot)` | slot (null = phone only), name, `kind` public / hashtag / private / system, secret_ref, hash_byte, region_scope, sort_order |
| `messages` | `seq` (autoincrement), `id` unique, unique `(radio_id, dedupe_key)` | conversation, direction, sender, `ts_sender` (sender clock, s), `ts_local_ms` (orders the conversation), text, snr, path_len, route, state, attempt, expected_ack, ack_ms, repeats_heard, fail_reason, read, txt_type |
| `conversations` | `conv_key` | denormalised: last message, preview, unread count, notify_mode, muted_until, retention_days, pinned. Updated in the same transaction as every message write; `rebuildAllConversations()` repairs drift |
| `delivery_attempts` | `id` | one row per send attempt with its expected ack code (an ACK for an earlier attempt still matches) |
| `outbox` | `message_id` | due time, attempts allowed, busy retries; survives restarts |
| `drafts` | `conv_key` | one per conversation |
| `adverts_seen` | `(radio_id, pubkey)` | Discover list: first/last time, count, path_len, snr |
| `system_stats` | `channel_id` | wardrive channel counters: pings sent, heard from others |
| `settings` | `key` | `retention_default_days` |
| `fts_messages` | rowid = `messages.seq` | FTS5 external-content index over text and sender, **trigram** tokenizer with `remove_diacritics 1`; triggers keep it in step |

**Migrations (append-only, one transaction each, `PRAGMA user_version`).**

| Version | What |
|---|---|
| v1 | initial schema |
| v2 | contacts: `on_radio`, `radio_flags`, `last_heard_ms`, `force_flood`; adverts_seen: `advert_ts`, `ignored` |
| v3 (chat redesign) | `messages`: `rssi`, `path_hashes` (hex of hop hashes, incoming where known), `hash_size`, `air_ms` (WP4 writes rssi, path_hashes and hash_size for incoming messages: the radio's 0x88 rx log is correlated with the message by SNR, hop count and time, best effort, null otherwise; `air_ms` is the received packet's time on air, written for incoming messages from WP14 on). `contacts`: `path_mode` (`auto` / `fixed` / `flood`, NOT NULL default `auto`, backfilled `flood` where `force_flood = 1`), `pinned_path` (hex hops for fixed), `pinned_hash_size`, `path_learned_ms`, `last_ping_ms`, `last_ping_rtt_ms`, `last_ping_ok`, `fw_level` (remote firmware level from login), `last_login_role`. `conversations`: `marked_unread` (manual Mark unread; counts as 1 in the badge, cleared by `markConversationRead`), `last_state` (own last message delivery state), `draft_preview` (denormalised from `drafts`). New tables `path_history` (last 20 per contact, trimmed by the writer), `ping_results` (50 per contact), `remote_stats_history` (7 days or 2,000 rows per repeater). Indexes `conversations_last`, `path_history_contact`, `ping_results_contact`, `remote_stats_contact`. |
| v4 (chat + radio round, CR3) | New table `message_repeats`: one row per DISTINCT copy of a channel message heard on the air (`message_id`, `heard_ms` unix ms, `path_hashes` hex hop hashes first hop first, `hash_size` 1-3, `hops`, `snr`, `rssi`; UNIQUE (`message_id`, `path_hashes`), so the same path heard twice is one row; index `message_repeats_msg`; trigger `message_repeats_gc` deletes them with their message). For a message we SENT a row is a repeat (first hop = the repeater that heard us and relayed it, last hop = the one our radio heard it from; our own transmission with no path is never a row); for one we RECEIVED it is one of the paths it arrived by. `messages.repeats_heard` is now the count of these rows (sent: repeats; received: arrivals). `messages`: `sent_path` + `sent_hash_size` = for a DM sent direct, the route the radio held at that moment (empty string = direct neighbour; null = flood or sent before v4). Not in chat backups (like the v3 radio facts). |
| v5 (chat + radio round, CR2) | `outbox.force_flood` INTEGER NOT NULL DEFAULT 0: the person chose to send this one direct message to everyone nearby (long-press Send). Since build 77 that is one reset path, then the normal send. |
| v6 (build 77, delivery rebuilt to the official MeshCore flow) | `delivery_attempts` + `wire_attempt`, `round`, `ts_sender`, `outcome`, `route_known`, `ack2`, `reset_before`, `trip_ms`; `outbox` + `direct_tries`, `did_reset`, `round`; `contacts.confirmed_ms` (first confirmation from them: drives the "They need to add you" note); new table `message_log (id, ts_ms, src, msg_id, line)`. Route modes and pins are cleared and no longer written (`path_mode` is always `auto`/none); `likelyDelivered` rows become `failed` / `noAck`. Details: docs/PROTOCOL.md 16.7. |
| v12 | New table `people`: nickname, note and block by `(radio_id, key12)`, with the value last agreed with the radio (`base_*`), so they outlive the contact. Filled from the contacts' own fields |

Build 77: route modes are gone (the official flow has none); `path_mode`, `force_flood` and `pinned_*` are no longer written and read as none. Before build 77, WP7 writers: `contacts.path_mode`/`force_flood` are kept in step (`ContactRepository.setPathMode`; `force_flood` is `path_mode = 'flood'`). `pinned_path` is comma separated hex hops (`a1,b2`), written only by Keep this route and cleared by any other mode or Reset route. `path_history.kind`: `learned` (PATH_UPDATED push), `set`, `reset`, `discovered`, `test`; `ping_results.kind`: `discovery`, `trace`, `zerohop`, `fail_reason` is the `PingStatus` name (`noReply`, `refused`, ...). `contacts.last_ping_*` mirror the newest ping.

v3 is idempotent: each column is added only when missing and the `force_flood` backfill runs only when `path_mode` is first
created, so re-running it (a lost `user_version`) fails nothing and never undoes a later route choice. `test/chat/migration_v3_test.dart`
covers a v2 fixture, the backfill, the re-run and a crash mid-migration (rolls back to v2). Quick replies live in `settings`
(JSON key `quick_replies`), not in a table. All v3 columns now have writers: `marked_unread` (Mark unread), message radio facts (WP4, WP14), route modes and path history (WP7), ping
results (WP7), and `remote_stats_history` (WP10: every successful repeater status read; 7 days or 2,000 rows per repeater, trimmed by the writer).

Conversation keys: `d:<12 hex>` (DM, first 6 bytes of the contact key), `r:<12 hex>` (room server), `c:<channel id>` (channel,
by the local id so a slot change does not orphan history). Paging is keyset on `(ts_local_ms, seq)`: cost does not grow with depth.

**Dedupe.** MeshCore has no message id. The key is the first 16 bytes of SHA-256 over `conv_key NUL ts_sender NUL text` (for
channel messages the text includes the `name: ` prefix exactly as delivered). A retried DM (same timestamp and text) and a frame
replayed after a reconnect both land on the existing row. Two identical texts sent in the same second by the user get
different timestamps (`send` bumps by one second), because receivers dedupe the same way.

**Message states.** Outgoing: `queued -> sending -> sent -> acked` (DM, on `SEND_CONFIRMED`) or `-> heard` (channel, once a
repeat of it is heard; `repeats_heard` counts them) or `-> likelyDelivered` (DM: no ack, but the contact sent us a DM after it
went out) or `-> failed` with a `FailReason` (`noAck`, `radioRejected`, `radioBusy`, `notConnected`, `expired`, `textTooLong`,
`unknownContact`, `unknownChannel`, `cancelled`); `retrying` = a previous attempt got no ack and the next one is waiting (radio
busy or disconnected). Incoming: `received`.

**DM acks (fix round Nov 8 2026).** Every try is logged in `delivery_attempts` with its `expected_ack` (RESP_CODE_SENT bytes
2-5; the firmware hashes timestamp + attempt&3 + text + our key, so each try has its own code and a manual Retry reuses the same
codes). `SEND_CONFIRMED` matches ANY try of ANY unconfirmed outgoing message, whatever its state (`queued` after Retry,
`sending`, `sent`, `retrying`, `failed`, `likelyDelivered`): a confirmation always upgrades to `acked`, records the try that
got through in `messages.expected_ack` and the radio's trip time in `ack_ms`. A try being handed to the radio never overwrites
a state an ack/reply/cancel set meanwhile. A DM from the contact within 30 min after our first try turns our unconfirmed DMs
(at least one try out; failed only for `noAck`/`expired`) into `likelyDelivered`: no further tries, excluded from Retry all.
Firmware limits we cannot fix: the radio pushes SEND_CONFIRMED only while an app is connected (dropped otherwise, and when its
BLE frame queue is full) and remembers only the last 8 expected acks; an ack lost on the air never arrives.

**Outbox retry policy** (`RetryPolicy`): DMs 3 attempts by flood, 5 with a known path (direct first, the last attempt floods
and clears the stale path); ack wait per try = radio's `est_timeout` x 2.0 (flood) or x 1.5 (direct) + 1.5 s + jitter, at
least 12 s flood / 6 s direct; after the LAST try at least twice that and 30 s before Not delivered; cap 120 s. A wait that
ends while the phone is not linked to the radio is not counted as "no ack": the message waits for the link and gets one more
try. Busy back-off 2 s doubling to 30 s, 8 tries; not connected = recheck every 10 s without using attempts; give up after
6 h; at least 1 s between sends. Channel messages are sent once (no ACK exists). A restart requeues anything left in
`sending` with its original timestamp.

**The wardrive channel (`kind = system`)** is stored like any channel but is never chat: its inbound traffic is saved read,
counted in `system_stats`, capped at 500 rows, announced only as `ChatEventKind.systemChanged`, excluded from the conversation
list, the unread badge, notifications and search. `ChatService.systemChannels()` gives the System section's rows and
`systemTraffic()` the read-only "View traffic". The user cannot send to it from chat.

**Retention.** Default keep everything (`setDefaultRetentionDays`); per-conversation override; `applyRetention()` deletes older
messages (never pending sends); `deleteHistory(convKey)`; `wipeAll()` clears everything including Keychain secrets.

**Backup (`ChatBackup`).** JSON `{format: "meshsonar-chat-backup", version: 1, ...}`, optionally zipped (`.zip` with one entry),
optionally encrypted: PBKDF2-HMAC-SHA256 (600,000 iterations, random 16-byte salt, stored in the header) -> AES-256-GCM
(random nonce, header bound as AAD). Contains contacts, channel metadata, conversation settings, messages, drafts. **Channel
secrets are excluded unless `includeSecrets` is set.** Import merges: messages by dedupe key (restoring twice adds nothing),
channels matched by name + hash, private channels restored without a key are listed as needing one, public/hashtag secrets are
re-derived, queued messages come back as failed(cancelled) so a restore never resends an old queue. Limits: 256 MB file, 128 MB
JSON, 1,000,000 messages, 100,000 contacts, 5,000 channels; a bad entry is skipped and counted, never trusted.

**Radio backup, plain (`MeshCoreConfigFile`).** The JSON file MeshCore's own app writes from Export config. No version field; every section is
optional: `name`, `public_key` + `private_key` (hex, both or neither), `radio_settings` (`frequency` kHz, `bandwidth` Hz, `spreading_factor`,
`coding_rate` 5-8, `tx_power`), `position_settings` (strings), `other_settings` (`manual_add_contacts` 0/1, `advert_location_policy`),
`auto_add_settings` (booleans, `auto_add_max_hops`), `channels` (`name`, `secret`; the place in the list is the slot) and `contacts`
(`out_path_list` = "a1b2,c3d4", null = no path, "" = direct). The shape was read from open MeshCore apps that import and export the same file and
from a published export. A channel's region and message retention, which newer exports add, are ignored. File name
`<radio>_meshcore_config_YYYY-MM-DD-HHMMSS.json`.

**Radio backup, locked (`RadioBackup`).** The same content and always the identity key when the radio gives it, encrypted with a passphrase
(PBKDF2 + AES-256-GCM). Only this app opens it.
