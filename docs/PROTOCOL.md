# MeshCore protocol, as MeshSonar implements it

This is the subset of the MeshCore companion protocol and over-the-air format that MeshSonar uses, written so a
reimplementation (another language, another BLE stack) can reproduce it byte for byte. All integers are
**little-endian**. Source files: `lib/radio/protocol.dart`, `lib/radio/packet.dart`, `lib/radio/crypto.dart`,
`lib/radio/companion_link.dart`, `lib/radio/wardrive_engine.dart`, `lib/radio/ble_transport.dart`.

**Sources of truth** (MIT, credited in `THIRD_PARTY_NOTICES.md`). When they disagree, the firmware wins:

| Source | Files used |
|---|---|
| MeshCore firmware (© 2025 Scott Powell / rippleradios.com) | `examples/companion_radio/MyMesh.cpp` (codes lines 9–140, `handleCmdFrame()` ~1055+, `logRxRaw()` ~291, `onControlDataRecv()` ~810), `docs/companion_protocol.md`, `src/Packet.h`, `src/Packet.cpp`, `src/Mesh.cpp` (`routeRecvPacket()` ~344, `createGroupDatagram()` ~540), `src/Utils.cpp`, `src/helpers/BaseChatMesh.cpp` (`sendGroupMessage()` ~518, `setChannel()` ~939), `examples/simple_repeater/MyMesh.cpp` (discovery ~786–857) |
| MeshMapper web client (© 2025 MrAlders0n) | `content/wardrive.js` (`buildPayload`, `deriveChannelKey`, `ensureChannel`, `handleTxLogging`, `decryptGroupTextPayload`), `content/mc/connection/connection.js` |
| MeshCore Open (© 2025 zjs81) | `lib/connector/meshcore_protocol.dart`, `meshcore_connector.dart`, `meshcore_uuids.dart`, `models/channel.dart` |

The line numbers are the ones cited in the code comments. They refer to the firmware checkout used during development
(`/home/claude/meshcore-dev/meshcore`).

## 1. Transport: Bluetooth LE

| Item | Value |
|---|---|
| Service UUID | `6e400001-b5a3-f393-e0a9-e50e24dcca9e` (Nordic-UART style) |
| RX characteristic (app → radio, write) | `6e400002-b5a3-f393-e0a9-e50e24dcca9e` |
| TX characteristic (radio → app, notify) | `6e400003-b5a3-f393-e0a9-e50e24dcca9e` |
| Framing | **One BLE write = one companion frame; one notification = one frame.** No length prefix. |
| Scan | Filtered on the service UUID; 8 s timeout (`RadioScanner.scan`). Name = advertised name, else platform name, else device id. |
| Connect | 15 s connection timeout. Then `requestMtu(185)`: on Android it negotiates (a write carries MTU - 3 bytes); on iOS, which negotiates by itself, the plugin only reports the largest write it allows. Failures ignored (size unknown). Then service discovery, subscribe to TX notifications. |
| Writes | **Confirmed** (`withResponse: true`) whenever the RX characteristic allows a write with response; without response only when the radio offers nothing else (`planBleWrite`, `radio_api.dart`). Build 76 and earlier wrote without response whenever they could. A frame longer than the link carries in one write is refused with `FrameTooLongForLink` instead of being written and lost (the largest DM frame is 173 bytes; the radio offers MTU 176). |
| Disconnect | Detected from `connectionState == disconnected`; the incoming stream closes, so the link fails its pending command and closes. |

Any other byte pipe works as long as it keeps frame boundaries: `ByteTransport` in `radio_api.dart` is just
`incoming: Stream<Uint8List>`, `send(Uint8List)`, `disconnect()`, `isConnected`. The simulator is one such pipe.

## 2. Companion frames

### 2.1 Codes used

| Kind | Name | Code | Used for |
|---|---|---|---|
| Command | `CMD_APP_START` | 1 | Session start → `SELF_INFO` |
| Command | `CMD_SEND_CHANNEL_TXT_MSG` | 3 | Sending the ping |
| Command | `CMD_GET_DEVICE_TIME` / `CMD_SET_DEVICE_TIME` | 5 / 6 | Set clock at start |
| Command | `CMD_SYNC_NEXT_MESSAGE` | 10 | Drain the radio's offline queue |
| Command | `CMD_DEVICE_QUERY` | 22 (0x16) | Firmware version, channel count |
| Command | `CMD_GET_CHANNEL` / `CMD_SET_CHANNEL` | 31 / 32 | Find / install the wardriving channel |
| Command | `CMD_SEND_CONTROL_DATA` | 55 (v8+) | Neighbour discovery request (optional) |
| Command | `CMD_GET_BATT_AND_STORAGE` | 20 | Radio health: battery mV, storage (stream 7) |
| Command | `CMD_GET_STATS` | 56 (v8+) | Noise floor (type 1, per ping); radio health (types 0, 1, 2, every 60 s during a drive) |
| Reply | `RESP_CODE_OK` / `ERR` | 0 / 1 | `ERR` byte 1 = error code (1 unsupported, 2 not found, 3 table full, 4 bad state, 5 file I/O, 6 illegal arg) |
| Reply | `SELF_INFO` | 5 | |
| Reply | `SENT` | 6 | Accepted as a send reply (see §7) |
| Reply | `CONTACT_MSG_RECV` / `_V3` | 7 / 16 | Recognised, ignored |
| Reply | `CHANNEL_MSG_RECV` / `_V3` | 8 / 17 | Drained, ignored by the engine |
| Reply | `CURR_TIME` | 9 | Decoded only |
| Reply | `NO_MORE_MESSAGES` | 10 | End of drain |
| Reply | `BATT_AND_STORAGE` | 12 | |
| Reply | `DEVICE_INFO` | 13 | |
| Reply | `DISABLED` | 15 | Decoded only |
| Reply | `CHANNEL_INFO` | 18 | |
| Reply | `STATS` | 24 | |
| Push | `PUSH_CODE_MSG_WAITING` | 0x83 | Triggers a drain |
| Push | `PUSH_CODE_LOG_RX_DATA` | 0x88 | **Every packet the radio hears**: the echo source |
| Push | `PUSH_CODE_CONTROL_DATA` | 0x8E (v8+) | Discovery responses |

Codes ≥ 0x80 are unsolicited pushes. Anything below is the reply to the one outstanding command.

### 2.2 Command sequencing

There is one command in flight at a time. The link waits up to **5 s** for the reply. Malformed frames are ignored without
killing the link.

**Each reply is matched to its command by reply code** (build 77). `expectedReplyCodes` (`protocol.dart`, from
`handleCmdFrame`, companion v1.18.0) lists what may answer each command: `SEND_TXT_MSG` only `SENT`, `RESET_PATH` only `OK`,
`GET_CONTACT_BY_KEY` only `CONTACT` (and only for the key that was asked), `SYNC_NEXT_MESSAGE` only a message frame or
`NO_MORE_MESSAGES`, and so on; `ERR` may answer anything; a command the table does not know takes any reply. A frame that
arrives with no command waiting, or whose code cannot answer the command that is waiting, is a **stray** (the late reply to a
command that already timed out): it is discarded and counted (`MeshCoreCompanionLink.strayFrames`), never handed to the next
command. A `SENT` is also recognised as stray by its confirmation code when it belongs to a direct message whose command
already timed out. Before build 77 the next frame was taken as the reply to whatever was waiting, so after one timeout every
reply shifted by one: a message the radio did send was marked failed and its `SENT` was swallowed by the next command.

The start sequence is the official clients' (meshcore.js `onConnected`, meshcore_py): `DEVICE_QUERY` declaring protocol
version 3 first, then `APP_START`, then the clock. If the radio refuses the clock (`ERR ILLEGAL_ARG`: it would go backwards,
so the radio is ahead of the phone) the link reads the radio's time once with `GET_DEVICE_TIME`, keeps the difference
(`radioClockAheadSecs`) and writes it to the message log; build 76 ignored that error.

```mermaid
sequenceDiagram
  participant App as MeshCoreCompanionLink
  participant R as Companion radio
  App->>R: 16 03                              (DEVICE_QUERY, app_target_ver 3)
  R-->>App: 0D … (DEVICE_INFO)  [ERR tolerated: very old firmware]
  App->>R: 01 01 00×6 "MeshSonar"            (APP_START)
  R-->>App: 05 … (SELF_INFO)
  App->>R: 06 <epoch u32>                     (SET_DEVICE_TIME)
  R-->>App: 00 OK  or 01 06 (ERR illegal arg = the radio's clock is ahead)
  App->>R: 05                                 (GET_DEVICE_TIME, only after that ERR)
  R-->>App: 09 <epoch u32>
  App->>R: 0A (SYNC_NEXT_MESSAGE) … until 0A NO_MORE_MESSAGES (≤256)
  Note over App,R: ensureChannel at Start drive
  App->>R: 1F 00, 1F 01, …                    (GET_CHANNEL until ERR not-found or max_channels)
  R-->>App: 12 idx name×32 secret×16
  App->>R: 20 idx name×32 secret×16           (SET_CHANNEL into first empty slot, only if missing)
  R-->>App: 00 OK
  Note over App,R: each ping
  App->>R: 38 01                              (GET_STATS radio)
  R-->>App: 18 01 noise… / 01 01 (unsupported → never asked again)
  App->>R: 03 00 idx <ts u32> "MS:<tag>" (SEND_CHANNEL_TXT_MSG)
  R-->>App: 00 OK
  R-->>App: 88 snr rssi <raw packet> …        (LOG_RX_DATA pushes, for 7 s)
```

### 2.3 Byte layouts (app → radio)

| Command | Bytes |
|---|---|
| APP_START | `[0x01][app_ver=1][0×6][app_name UTF-8, ≤64 bytes]`. Firmware needs length ≥ 8 and ignores bytes 1–7. |
| DEVICE_QUERY | `[0x16][app_target_ver=3]`. ≥ 3 selects the `_V3` message formats. MeshCore Open sends 4. |
| SET_DEVICE_TIME | `[0x06][epoch_secs u32]` |
| GET_CHANNEL | `[0x1F][idx]` |
| SET_CHANNEL | `[0x20][idx][name ×32, NUL-padded, ≤31 bytes][secret ×16]` = **50 bytes**. The 66-byte 32-byte-secret variant is rejected by the firmware. |
| SEND_CHANNEL_TXT_MSG | `[0x03][txt_type=0 plain][channel_idx][timestamp u32][text UTF-8 to end of frame, no NUL]` |
| SYNC_NEXT_MESSAGE | `[0x0A]` |
| GET_BATT_AND_STORAGE | `[0x14]` |
| GET_STATS | `[0x38][stats_type]` (0 core, 1 radio, 2 packets; unknown type = `ERR illegal arg`) |
| SEND_CONTROL_DATA | `[0x37][payload…]`, `payload[0] & 0x80` must be set; sent zero-hop |

### 2.4 Byte layouts (radio → app)

| Frame | Offset: field |
|---|---|
| SELF_INFO (≥ 58 B) | 0 `0x05` · 1 adv_type · 2 tx_power_dbm i8 · 3 max_tx_power i8 · 4–35 public key ×32 · 36 adv_lat i32 (×1e-6) · 40 adv_lon i32 · 44 multi_acks · 45 advert_loc_policy · 46 telemetry_modes · 47 manual_add · 48 **freq u32 in kHz** · 52 **bw u32 in Hz** · 56 sf · 57 cr · 58… name (to NUL/end) |
| DEVICE_INFO | 0 `0x0D` · 1 fw_ver_code · 2 max_contacts/2 · 3 max_channels · 4 ble_pin u32 · 8 build_date ×12 · 20 manufacturer ×40 · 60 fw_version ×20 · 80 repeat (v9+) · 81 path_hash_mode (v10+). Shorter frames: missing fields are null. |
| CHANNEL_INFO (≥ 50 B) | 0 `0x12` · 1 idx · 2–33 name ×32 (C string) · 34–49 secret ×16. Empty slot = empty name and all-zero secret. |
| STATS / radio (≥ 14 B) | 0 `0x18` · 1 `0x01` · 2 noise_floor i16 dBm · 4 last_rssi i8 · 5 last_snr i8 (÷4) · 6 tx_air_secs u32 · 10 rx_air_secs u32 |
| STATS / core (11 B) | 0 `0x18` · 1 `0x00` · 2 battery_mv u16 · 4 uptime_secs u32 · 8 err_flags u16 (**bitmask**: bit 0 queue full, bit 1 CAD timeout, bit 2 start-RX timeout; sticky) · 10 queue_len u8 |
| STATS / packets (30 B; 26 B accepted) | 0 `0x18` · 1 `0x02` · then u32: 2 recv · 6 sent · 10 flood_tx · 14 direct_tx · 18 flood_rx · 22 direct_rx · 26 recv_errors (absent in the 26 B form) |
| BATT_AND_STORAGE (11 B; 3 B accepted) | 0 `0x0C` · 1 battery_mv u16 · 3 used_kb u32 · 7 total_kb u32 (absent in the 3 B legacy form) |
| CHANNEL_MSG_RECV_V3 | 0 `0x11` · 1 snr i8 (÷4) · 2–3 reserved · 4 ch_idx · 5 path_len (0xFF = direct) · 6 txt_type · 7 ts u32 · 11… text |
| CHANNEL_MSG_RECV (legacy) | 0 `0x08` · 1 ch_idx · 2 path_len · 3 txt_type · 4 ts u32 · 8… text |
| LOG_RX_DATA push | 0 `0x88` · 1 snr i8 (= SNR×4) · 2 rssi i8 dBm · 3… **raw over-the-air packet** (§3) |
| CONTROL_DATA push | 0 `0x8E` · 1 snr i8 (×4) · 2 rssi i8 · 3 path_len · 4… control payload |

`MeshCoreCompanionLink.start()` maps SELF_INFO to `SelfInfo`: `public_key` as lower-case hex. Radio fields that read
0 become `null`. `freq_mhz = freq/1000`, `bw_khz = bw/1000`, `tx_dbm = tx_power_dbm`. `firmware` is the DEVICE_INFO
`fw_version` string, else `"ver <code>"`.

### 2.5 Claim frames: login, CLI, status, sign (0.24, unreleased)

Used only by "Claim my radio" and "Claim a repeater" (`lib/radio/claim_radio.dart`, implemented by
`MeshCoreCompanionLink`; flows in `lib/core/claim_flow.dart`). **Verified Oct 31 2026 against the MeshCore firmware
source on `main`** (`examples/companion_radio/MyMesh.cpp` FIRMWARE_VER_CODE 14, `examples/simple_repeater/MyMesh.cpp`,
`src/helpers/CommonCLI.cpp`, `BaseChatMesh.cpp`, `AdvertDataHelpers.cpp`, `TxtDataHelpers.h`). **Exercised against a physical radio on Oct 31 2026** (companion Seeed Wio Tracker L1, `v1.17.1`, FIRMWARE_VER_CODE 13, to a Heltec V4.3 observer repeater `v1.17.1.5-observer-7403067`); see the verified notes after the table. The fake radio in `test/support/claim_fakes.dart` speaks these exact layouts.

App to radio:

| Command | Bytes | Reply |
|---|---|---|
| GET_CONTACT_BY_KEY (30) | `[30][pub_key ×32]` | `CONTACT` (3) or `ERR(NOT_FOUND)` |
| ADD_UPDATE_CONTACT (9) | `[9][pub_key ×32][type][flags][out_path_len=0xFF][out_path ×64][name ×32][last_advert u32][lat i32][lon i32]` (144 B); type 2 = repeater | `OK`, or `ERR(TABLE_FULL)` |
| SEND_LOGIN (26) | `[26][pub_key ×32][password UTF-8, NUL]`; the radio keeps at most **15 bytes** of password (`sendLogin`) | `SENT` (6): `[6][is_flood][tag u32][est_timeout_ms u32]`; `ERR(NOT_FOUND)` if the repeater is not a contact |
| SEND_TXT_MSG (2) as CLI | `[2][txt_type=1 CLI_DATA][attempt][timestamp u32][pub_key_prefix ×6][text]`; no ack. **Verified on a real radio (Oct 31 2026): type 3 (CLI_COMMAND) is refused at once with `ERR 1`; type 1 works** | `SENT` (6), then `PUSH_MSG_WAITING` ~1 s later and a queued `CONTACT_MSG_RECV_V3` with the reply |
| SEND_STATUS_REQ (27) | `[27][pub_key ×32]` | `SENT`, later push `0x87` |
| LOGOUT (29) | `[29][pub_key ×32]` | `OK` (local only, nothing goes over the air) |
| SIGN_START (33) | `[33]` | `SIGN_START` (19): `[19][reserved][max_len u32 = 8192]` |
| SIGN_DATA (34) | `[34][chunk…]` (we send 120-byte chunks) | `OK`; `ERR(BAD_STATE)` without a start; `ERR(TABLE_FULL)` past 8 KB |
| SIGN_FINISH (35) | `[35]` | `SIGNATURE` (20): `[20][Ed25519 signature ×64]` by the radio's own identity key |
| EXPORT_CONTACT (17) | `[17]` (no key = the radio's own advert) | `EXPORT_CONTACT` (11): `[11][advert packet…]` |

Radio to app (pushes arrive at any time, not as the reply to a command):

| Frame | Layout |
|---|---|
| LOGIN_SUCCESS push `0x85` | `[0x85][is_admin][pub_key_prefix ×6][server time u32][acl permissions][firmware level]` (14 B). The pre-v7 form is `[0x85][0][prefix ×6]` (8 B) and always reads as **not admin**. A **guest** password also succeeds, with `is_admin` 0. |
| LOGIN_FAIL push `0x86` | `[0x86][reserved][pub_key_prefix ×6]` |
| STATUS_RESPONSE push `0x87` | `[0x87][reserved][prefix ×6]` then the repeater's `RepeaterStats` (little endian, 56 B): batt_mv u16, tx_queue u16, noise_floor i16, last_rssi i16, recv u32, sent u32, air_secs u32, up_secs u32, flood_tx u32, direct_tx u32, flood_rx u32, direct_rx u32, err_events u16, last_snr i16 (÷4), direct_dups u16, flood_dups u16, rx_air_secs u32, recv_errors u32. Older builds send a prefix of it. |
| CONTACT_MSG_RECV_V3 (a repeater's CLI reply) | `[0x10][snr i8 ×4][r][r][prefix ×6][path_len][txt_type=1 CLI_DATA][timestamp u32]([signer prefix ×4] when txt_type = 2)[text]`; legacy `[0x07][prefix ×6][path_len][txt_type][timestamp u32][text]`. Queued in the radio and fetched by SYNC_NEXT_MESSAGE after `MSG_WAITING` (§6.3); the link hands CLI replies to the claim call that is waiting. |

Firmware facts the flows depend on (all read from source):

1. **A wrong repeater password gets no reply at all** (`simple_repeater` `handleLogin` returns 0), so LOGIN_FAIL is
   not what a wrong password looks like. "No answer" means out of range **or** wrong password; the app says both.
2. The repeater runs CLI text only for an **admin** (`client->isAdmin()`); a guest login cannot rename it.
3. The radio must have the repeater as a **contact** before SEND_LOGIN / SEND_TXT_MSG (`lookupContactByPubKey`), so the
   app does GET_CONTACT_BY_KEY and, if missing, ADD_UPDATE_CONTACT first.
4. CLI: `get name` replies `> <name>`; `set name <x>` replies `OK` (or `Error, bad chars`: `[ ] \ : , ? *` are refused);
   `advert` replies `OK - Advert sent` and floods the advert about 1.5 s later.
5. **Name limits.** `node_name` is `char[32]`: at most 31 bytes. An ADVERT carries `MAX_ADVERT_DATA_SIZE` 32 bytes =
   1 flag byte + 8 bytes of position (when the repeater has one) + the name, so the name in an advert is cut to
   **23 bytes**. The claim code goes at the END of the name, so the app cuts the ORIGINAL part to 16 bytes
   (`<original> MSxxxx`, 23 bytes) while the code is on; the full original is restored afterwards.
6. The Ed25519 signature is over exactly the bytes the server sent (the hex in `message` decoded), not over the hex text.

Verified on hardware (Oct 31 2026, `meshsonar-infra/docs/planning/repeater-observer-live-research-2026-11-01.md`):

- Companion code 13 refuses `txt_type 3` and `CMD_RUN_CLI_COMMAND` (66) with `ERR 1`; type 1 works. The companion ignores the app's CLI timestamp (types 1 and 3 use its own clock; a 1970 stamp was accepted). A plain type 0 command uses the app's clock and is silently dropped by the repeater when older than the last accepted one.
- CLI round trip: `SENT` (tag 0), `0x83` about 1.1 s later (median, 0.97 to 3.5 s), about 3% of replies never arrive. A leading `NN|` on the command text is reflected on the reply (use it to match replies).
- Command text of 160 characters passed; 165 was dropped silently by the companion. Replies are capped near 160 characters.
- A **blank** password re-admits a key already in the repeater's ACL as its stored role (`0x85` is_admin 1); a wrong non-blank password from the same key gets no answer. A successful login proves the password only if it was non-blank.
- Responses to requests (`0x87`, `0x8B`, `0x8C`) carry zero padding to a 16-byte block (status struct arrives as 60 bytes: 56 + 4). Telemetry is Cayenne LPP, big endian.
- `0x85` is 14 bytes as documented; `STATS` core 11 B, radio 14 B, packets 30 B and `BATT_AND_STORAGE` 11 B match section 6.1a.

Not supported: claiming a **room server** (its login frame carries an extra `sync_since` field and the radio treats the
contact type differently); the claim button is hidden for rooms.

### 2.6 Tool frames: trace, discovery, adverts, telemetry, radio setup (Nov 2026, unreleased)

Code: `lib/radio/tools/tool_frames.dart` (encoders/decoders), `lpp.dart`, `advert_decode.dart`, `transport_code.dart`. Fixtures are the
real captures in `test/support/tools_fixtures.dart` (from `meshsonar-infra/docs/planning/research-logs`). **Verified** = answered on a real
radio in the Oct 31 - Nov 1 2026 research runs (companion fw code 13, Wio Tracker L1). **Firmware** = read from the MeshCore source at
81dbae5 (v1.18.0, code 14) only, never run on hardware. Where a frame is rebuilt from logged decoded fields (the runs kept decoded
fields, not hex, for 0x89 and 0x8E) the test file says so.

| Frame | Layout | Status |
|---|---|---|
| `SEND_TRACE_PATH` (36) | `[36][tag u32][auth u32][flags][hash bytes]`; `flags & 3` = hash size shift (0: 1 byte, 1: 2 bytes, 2: 4 bytes). Empty path: `ERR 1`. Reply `SENT` with `est_timeout_ms` (2.5-3.8 s measured). A missing hop gives **no push at all** (3 tests, 12 s). | Verified (1- and 2-byte, 0 hops; missing hop) |
| `PUSH_TRACE_DATA` (0x89) | `[0x89][0][path_len bytes][flags][tag u32][auth u32][hashes x path_len][snr i8 x4 per hop][final snr i8 x4]`; hops = `path_len >> (flags & 3)`. Hop SNR = how that repeater heard the packet; final SNR = how this radio heard it come back from the last hop (so the last hop must be heard directly). | Verified |
| `SEND_SELF_ADVERT` (7) | `[7][0 zero-hop \| 1 flood]` -> `OK` (60 ms). Flood goes out under the radio's default scope; the advert carries the stored position only when `advert_loc_policy` allows. | Verified (both; the repeater re-flooded ours and we heard it at hop 1) |
| `SEND_CONTROL_DATA` (55) discovery | request `[0x80\|prefix_only][type filter, bit n = AdvType n][tag u32][since u32]`; answer `PUSH_CONTROL_DATA` (0x8E) `[snr x4][rssi][path_len][0x90\|type][their snr x4][tag u32][key x32, or x8 with prefix_only]` (38 or 14 byte payload). First answer 1.5-2.4 s; 4 of 5 requests answered, one empty. Repeaters answer at most 4 requests per 120 s. | Verified |
| `GET_ADVERT_PATH` (42) | `[42][0][pub_key x32]` -> `[22][recv timestamp u32][path_len][path]` or `ERR 2` (16-entry RAM table, first 7 key bytes compared). | Verified (answered with `path_len` 0x40) |
| `SEND_TELEMETRY_REQ` (39) for a contact | `[39][0 0 0][pub_key x32]` -> `SENT`, later `PUSH_TELEMETRY_RESPONSE` (0x8B) `[0x8B][0][pub6][Cayenne LPP]`. **LPP is big endian**: ch1 voltage 3.86 V, ch1 temperature 45.0 C (read little endian the same bytes give 332 V). `ERR 2` when the radio lacks the contact. The firmware marks it deprecated in favour of `SEND_BINARY_REQ`, but it works on code 13 and 14. | Verified (0.63-0.72 s) |
| `SET_ADVERT_NAME` (8) | `[8][name...]`, firmware keeps 31 bytes -> `OK` | Firmware |
| `SET_ADVERT_LATLON` (14) | `[14][lat i32][lon i32]` (1e-6 deg) -> `OK`, or `ERR 6` outside +-90 / +-180 | Firmware |
| `SET_RADIO_TX_POWER` (12) | `[12][dBm i8]` -> `OK`, or `ERR 6` outside -9 .. `MAX_LORA_TX_POWER` (SELF_INFO byte 3) | Firmware |
| `SET_RADIO_PARAMS` (11) | `[11][freq kHz u32][bw Hz u32][sf][cr]` -> `OK`, or `ERR 6` outside 150000-2500000 kHz / 7000-500000 Hz / SF 5-12 / CR 5-8. **Retunes at once**, no reboot, saved. Without the optional 10th byte the client-repeat flag is written off. | Firmware |
| `SET_OTHER_PARAMS` (38) | `[38][manual_add][telemetry modes][advert_loc_policy][multi_acks]` -> `OK`. All four bytes are written, so a change sends the others as `SELF_INFO` reported them. | Firmware |
| `SELF_INFO` bytes 44-47 | `multi_acks`, `advert_loc_policy` (0 none, 1 share, 2 prefs), `telemetry modes` (env<<4 \| loc<<2 \| base), `manual_add_contacts`. Re-sending `APP_START` returns the current `SELF_INFO`: that is the read-back after every write. | Verified (read); order matches the firmware |

**Region scope check (transport codes).** A scoped flood is `TRANSPORT_FLOOD` (header 0x10 for an advert) with two transport words
after the header. The first is `HMAC-SHA256(key = SHA256(region name)[0:16], payload type byte + payload)[0:2]`, stored as the raw
two bytes (little endian word); 0 becomes 1 and 0xFFFF becomes 0xFFFE (`TransportKeyStore::calcTransportCode`). **Verified** on the
repeater's flood advert (bytes `41 7a`, code 0x7a41) against `#cmh`; `cmh` and `#CMH` give other codes. A code cannot be turned back
into a name, so a mismatch only means "not the region asked about". `transport_code.dart` implements the check.

**Silence is the failure signal** (trace to a missing hop, discovery over the limit, telemetry to a node that does not share it): every
tool takes its wait from the `SENT` frame's `est_timeout_ms` (or its own listen window) and reports "no answer" as a normal result.

## 3. Over-the-air packet (inside LOG_RX_DATA)

```
[header u8][transport_code1 u16, transport_code2 u16 — only for TRANSPORT_* routes][path_len u8][path …][payload …]
```

| Field | Meaning |
|---|---|
| header bits 0–1 | route: 0 TRANSPORT_FLOOD, 1 FLOOD, 2 DIRECT, 3 TRANSPORT_DIRECT |
| header bits 2–5 | payload type: 0x05 = **GRP_TXT** (others listed in `PayloadType`) |
| header bits 6–7 | payload version |
| path_len bits 0–5 | **hop count** = number of path entries |
| path_len bits 6–7 | **hash size − 1** → 1, 2 or 3 bytes per entry; 4 is reserved and invalid |
| path | `hop_count × hash_size` bytes, ≤ 64 (MAX_PATH_SIZE) |
| payload | Must be non-empty |

Each repeater **appends** its own hash (a prefix of its public key) before it re-floods (`Mesh.cpp
routeRecvPacket`). So `path[0]` is the repeater that heard the phone directly, and the number of entries is the
number of repeats. `MeshPacket.tryParse` returns null for anything `Packet::readFrom` would reject.

### 3.1 Heard adverts in drive mode (APP-6, Nov 12 2026)

Every ADVERT (payload type 4) the radio hears arrives as a `0x88` LOG_RX_DATA push (the firmware logs before any filtering), so the
car radio hands the phone every repeater advert on the road. `MeshCoreCompanionLink.observerRxPackets` carries it (never paused),
`TelemetryRecord.fromRx` keeps it with its full raw bytes (the signature is inside), and the uploader sends it in the normal
observer batch (`meshsonar-telemetry/2`, mode `drive` during a drive). The phone adds only what any drive-mode packet carries (the
§8.7 `pos`, held pending by the server, or no position under Region only); an advert never carries anything of its own about the phone
(no name, no radio key: the connected radio's own advert is dropped). An advert with a payload under 101 bytes is dropped on the phone.
The server verifies the Ed25519 signature (`node_advert` sync) and stores name, role and position.
The radio's contact list (`GET_CONTACTS`) holds key, type, name, position and last-advert time but NOT the advert signature, so it
cannot go through the signed-advert path; it is deliberately not uploaded (an unsigned name would be a claim nobody can verify).

## 4. Channels and crypto

### 4.1 Channel secret derivation

| Channel | Secret (16 bytes) |
|---|---|
| `#name` (hashtag) | `SHA-256(lower(trim(name)))[0..16]`, with `#` prepended if missing. Example: `#wardriving` → `e3c26491e9cd321e3a6be50d57d54acf`. |
| `Public` | Fixed key `8b3387e9c5cdea6ac9e5edbaa115cd72` |
| Anything else | Unknown. It must already be on the radio (its secret is read back with GET_CHANNEL). |

The firmware docs hash the name exactly as typed (`sha256("#test")` → `9cd8fcf22a47333b591d96a2b848b73f`).
MeshSonar lower-cases first, like MeshMapper, so `#Wardriving` and `#wardriving` are the same community channel.

**`ensureChannel(name)`** reads slots `0…max_channels−1` (64 if unknown) until `ERR not-found`. It picks the first slot
whose secret equals the derived secret, otherwise a non-empty slot whose name matches (case-insensitive). If neither
exists, it writes `(name, derived secret)` into the first empty slot. It throws if the key is unknown or no slot is
free. Every secret it reads is cached per index and later used to decrypt echoes.

### 4.2 Channel hash and GRP_TXT payload

- **Channel hash** (1 byte) = `SHA-256(secret16)[0]`. For `#wardriving` that's `0x81`, and for Public `0x11`.
- **GRP_TXT payload** = `[channel_hash][MAC ×2][AES-128-ECB(ciphertext)]`
- **Plaintext** = `[timestamp u32][flags u8 = 0][ "<sender name>: <text>" UTF-8 ]`, zero-padded to 16-byte blocks.
- **AES key** = the 16-byte secret; ECB, one block at a time.
- **MAC** = first 2 bytes of `HMAC-SHA256(key = secret padded with zeros to 32 bytes, data = ciphertext)`.
- Decrypt (`meshMacThenDecrypt`) checks the MAC first, needs a whole number of blocks, then strips trailing zero
  padding from the text.

`crypto.dart` contains textbook SHA-256 (FIPS 180-4), HMAC (RFC 2104) and AES-128 (FIPS 197) so the app needs no
crypto package.

## 5. The ping and its echoes

### 5.1 Ping text (MeshMapper-compatible)

```
MS:<10 random chars 0-9a-z>
e.g.  MS:m3jnr7dan5
(no position, no power, nothing about the driver: the channel is public. 0.7.1 and 0.7.2 sent "@[MeshSonar] [power]"; 0.7.0 and earlier sent "@[MapperBot] lat, lon [power]".)
```

- Prefix `MS:` and a random tag (stored as `wire_tag`). Unlike MeshMapper's `buildPayload()` (`@[MapperBot] lat, lon`), MeshSonar puts NO position on the
  channel: it is public. The site joins observer receptions by packet hash instead (v1.1 `pkt_hash`).
- The power suffix is appended when the radio's TX power is known: `W = 10^(tx_dbm/10) / 1000`, formatted with one
  decimal (two below 0.1 W) plus `w`. MeshMapper offers fixed choices (`0.3w`, `0.6w`, `1.0w`, `2.0w`). MeshSonar
  derives the value from SELF_INFO, so a 22 dBm radio sends `0.2w` (see §7).
- The timestamp in SEND_CHANNEL_TXT_MSG is the phone's UTC epoch second, forced **strictly increasing** per link
  (`ts = max(now, last + 1)`). It ends up inside the encrypted payload, so each send has its own fingerprint.

### 5.2 Echo recognition (`matchEcho` in `packet.dart`)

A heard packet counts as an echo of *this* ping only if **all** of these hold:

1. It parses (§3), its payload type is **GRP_TXT**, and its route is **FLOOD or TRANSPORT_FLOOD**.
2. Its path is **not empty**. An empty path is our own transmission or a direct copy, not a repeat.
3. `payload[0]` equals our **channel hash**, and the **MAC** verifies with our secret.
4. The decrypted **timestamp** equals the one we put in the send command. This check runs when the link is a
   `MeshCoreCompanionLink`, so an earlier ping with the same text can't claim this ping's echoes.
5. The decrypted **text** equals the ping text or ends with `": " + ping text` (the firmware prefixes the sender name).

Result: `repeater = path[0]` as lower-case hex (1–3 bytes), `hops = hop count`, `path = every entry as hex`.

### 5.3 From matches to `Echo`s (`DefaultWardriveEngine._buildEchoes`)

- `snr_db` and `rssi_dbm` come from the LOG_RX_DATA push, range-checked (SNR −40…40, RSSI −160…0, else null).
  **They describe the last hop (the transmitter we actually heard), not `path[0]`**, unless `hops == 1`. That is
  why `hops: 1` is the only echo that measures the phone↔repeater link.
- `delay_ms` = arrival time by the phone's clock minus the time just before the send command, floored at 0. It
  includes BLE and queueing latency.
- **One echo per repeater** (`path[0]`). When several copies arrive, the copy with the **fewest hops** wins, and among
  equal hops the best SNR wins. Echoes keep first-heard order.

**Hash sizes and duplicates (checked Nov 2026, no change needed).** The repeater id is the first path hop at the mesh's hash
size (1, 2 or 3 bytes, `path_len` bits 6-7). With 1-byte hashes two repeaters can share an id; the radio cannot tell them
apart, and neither can we, so the echo is keyed by the id and the app's repeater lookup refuses to name an ambiguous prefix
(`RepeaterLookup.ambiguousPrefixes`). Two copies of one ping from the same first hop (a direct one and one that came round
another way) are one echo: fewest hops wins, then best SNR; the trace shows the second as `echo-repeat`. SNR and RSSI are
always recorded when the radio reports them; for `hops > 1` they describe the last hop, not `path[0]`.

### 5.4 Listen window, adaptive extension and cut-short pings

The engine listens for **10 s** (`WardriveConfig.listenWindow`, was 7 s; MeshMapper listens 10 s, so the two apps' `heard` compare like for like). The window is capped at the interval less 1 s (7 s minimum), so a 10 s interval still pings every 10 s. It polls every 250 ms and stops early if the radio
disconnects or the drive stops. A ping whose window was cut short **and** that heard nothing is discarded rather than
recorded as "heard nothing".

**Adaptive extension (Nov 2026).** After the base window, while a repeat of THIS ping arrived less than 4 s ago, the listen carries
on in 500 ms steps, up to 15 s and never past `interval - 1 s` (so the next ping is not delayed). A quiet mesh closes at the base window
exactly. The status line shows "Heard N repeaters so far" from the first echo on, not only when the window closes. A
repeat after the window is not added to the saved ping (it is already on disk and may be uploaded); it is noted in the trace.

**Order of commands.** The send goes out first; the noise floor is read while the window runs (one radio round trip sooner).
Pings are queued at P3 behind P0/P1 commands (message sync, claims); a measured 2 h drive on a channel with a wardriver every
2 s and 120 ms BLE latency kept the 15 s cadence to within 0.1 s.

**Window on the wire.** The window actually used (`window_ms` in the trace) is saved on the ping and uploaded as `window_ms` with `outcome` in Drive Format v1.3, so a MeshSonar ping and a MeshMapper ping (10 s window, `outcome`) compare field by field.

**Fix on request.** A ping asks the platform for the current position with a 4 s timeout (an iPhone's call can sit 15 s while the position stream runs; Oct 31 field drive: pings 78-128 s apart at speed). On a timeout or no fix, the stream's newest fix stands in if it is at most 5 s old; otherwise the status says "No GPS fix". Waiting for a fix is recorded in the trace as `{no_fix: true}`. The interval is counted from when the cadence check began, so a slow fix never stretches it, and the listen window shrinks by the time the fix took.

**Cadence.** Auto pings are scheduled with a one-shot timer at the due time, so the interval is the interval (it was the
interval rounded up to the next 1 s tick: 16 s for 15 s).

### 5.5 Which pings the arbiter may hold back

Only a **chatting** driver is throttled: the radio-queue probe and the 2% / 10 min ping budget apply for 10 minutes after a
message the person sent (`TxPolicy.chatWindow`). Binding the chat layer to the radio is not chatting. The hourly transmit
cap holds pings back only where the region's cap is known (`RadioSessionManager.setRegionCap`); an unknown region has no cap
(1% is only the warning level for a user message). Before this change the 1% default held back a third of a 15 s drive.

### 5.6 The per-ping trace (`trace.jsonl`)

Beside every drive's `pings.jsonl` the app writes `trace.jsonl` (local only, never uploaded, 8 MB cap). One JSON line per
ping: `{v:1, ping, tag, at, tx_epoch_s, ack_ms (send command queued + written + the radio's OK), pkt_hash, manual, base_ms, window_ms, echoes, frames:[{t, v, snr, rssi, type, route,
rep, hops, path}]}`. `t` = ms after the send; `v` is the verdict: `echo`, `echo-repeat` (same repeater again), `own-tx-no-repeater`
(our transmission heard with an empty path), `other-timestamp` / `other-text` (someone else's message on the channel, or our
earlier ping), `other-channel`, `not-group-text`, `unparsed`, `omitted` (count of chatter beyond 80 frames). Skipped pings:
`{skipped: <reason>}`. Failed: `{failed}`. Late tail (frames after the window until the next ping): `{late_for: <ping id>,
frames}`. Share it from the drive (Drives > the drive's menu > Share ping trace) when a drive looks wrong.

Fix policy and schedule fields on every ping line (lib/core/fix_window.dart): `fix_age_ms` (how old the chosen fix was when the ping went out, at most 8000), `acc` (its accuracy, metres), `low_acc` (true above 50 m; the number itself travels as the ping's `gps_accuracy_m`, there is no upload flag), `fix_rule` (`first` | `newest` | `best_in_window`), `cands` / `refused_poor` (fixes weighed / refused by the 100 m gate), `speed_src` (`os` | `derived` | `none`), `late_ms` (send time minus due time), `mono_ms` (monotonic send time). `{no_fix, why: first_fix|gate|no_fix, since_ms, acc}` says why a ping was held. Health records (`lib/core/drive_health_sink.dart`): `{v:1, health: gps|fix_drop|timing|frame|..., at, ...}`; `timing` is the end-of-drive summary (`sent, expected, gap_p50_s, gap_p95_s, gap_max_s, late_*_s, first_ping_s, skipped{}, fixes_refused, low_accuracy_pings`).

## 6. Other measurements

### 6.1 Noise floor (GET_STATS)

Before each ping the engine calls `noiseFloor()`: `[0x38][0x01]` → `STATS/radio`. `noise_floor i16` is used as
dBm. **0 means "not calibrated yet"** (RadioLib starts at 0) and becomes `null`. `ERR unsupported` sets a per-link flag
so the app never asks again. Timeouts and errors give `null`. The value is range-checked to −160…0.

### 6.1a Radio health (stream 7)

`MeshCoreCompanionLink.coreStats()`, `radioStats()`, `packetStats()`, `batteryAndStorage()` read the frames above
through the same one-at-a-time command queue. `ERR unsupported` for GET_STATS (firmware < v8) turns off every
GET_STATS read for the link, `ERR illegal arg` turns off that sub-type, `ERR unsupported` for GET_BATT_AND_STORAGE
turns that off; each is asked once per link. Timeouts/errors give null for that call. Unmeasured is null, never 0:
battery 0 mV (board without battery sense), noise floor 0, last RSSI 0 (nothing heard yet; its SNR is then dropped
too), storage total 0. `RadioHealthPoller` (`lib/radio/radio_health.dart`) asks radio, core, packets every 60 s
(battery+storage every 15 min, or every poll when core stats are missing), and checks before **each** command that
no ping is in flight (engine state `pinging`, which spans the noise-floor read, the send and the listen window); it
waits up to half the interval, then skips. The layouts were re-read from MeshCore `main` b204f9a (FIRMWARE_VER_CODE 14). Wired into drives by
`lib/app/drive_context_hook.dart` / `lib/core/drive_context_session.dart` (every 60 s while a drive runs and the
`radio_health` category is on).

**Verification status (no real-radio capture of any of these frames exists yet; every test vector is built from the
documented byte layout, `test/radio/protocol_test.dart`):**

| Frame | Layout | Source | Verified on hardware |
|---|---|---|---|
| STATS radio `[18][01]` 14 B | noise i16, rssi i8, snr i8/4, tx/rx air u32 | firmware `MyMesh.cpp` memcpy order | No (noise floor read by GET_STATS is older code, used since 0.5) |
| STATS core `[18][00]` 11 B | battery u16, uptime u32, err_flags u16, queue u8 | firmware `MyMesh.cpp` | No |
| STATS packets `[18][02]` 30 B | 7 x u32 | firmware `MyMesh.cpp` | No |
| STATS packets 26 B form (no recv_errors) | 6 x u32 | radio plan doc only, no firmware source | No, and unconfirmed to exist |
| BATT_AND_STORAGE `[0C]` 11 B | mv u16, used_kb u32, total_kb u32 | firmware `MyMesh.cpp` | No |
| BATT_AND_STORAGE 3 B form | mv u16 only | firmware comment only | No |

To close the gap, capture the raw frames from a real companion radio (diagnostics log) and add them to the test file as
literal byte vectors. Until then, a layout mismatch would show as nonsense health values, not a crash: decoders throw
`ProtocolException` on short frames and the poller records null for that read.

### 6.2 Neighbour discovery (off by default)

`DefaultWardriveEngine.discoverNeighbors` defaults to **false**, and nothing in the app turns it on today. When it is
true, the link is a `MeshCoreCompanionLink`, and `firmware_ver_code ≥ 8`, then after each ping the engine:

1. Sends `SEND_CONTROL_DATA` with a **NODE_DISCOVER_REQ** payload:
   `[0x80 | prefix_only(0)][type_filter = 1<<2 (repeaters)][tag u32, random 1…2³¹][since u32 = 0]`.
2. During the listen window, collects `CONTROL_DATA` pushes with `path_len == 0` whose payload is a
   **NODE_DISCOVER_RESP**: `[0x90 | node_type][snr_in i8 (×4) — how the repeater heard us][tag u32][pub_key ×32 (or ×8)]`.
   The tag must match and node_type must be 2 (repeater).
3. Records the response with the best local SNR as `neighbor = {repeater: key hex, local_snr_db, local_rssi_dbm,
   remote_snr_db}`.

It's off because it adds airtime on every ping and repeaters rate-limit discovery (4 per 2 minutes,
`simple_repeater/MyMesh.cpp discover_limiter`).

### 6.3 Offline queue drain

Now `MessageSync` (`lib/radio/message_sync.dart`). After `start()`, on every `PUSH_CODE_MSG_WAITING`, and (once something listens
to the session's `inbound` stream) on a backup poll whose interval comes from the battery mode, the link sends
`SYNC_NEXT_MESSAGE` until `NO_MORE_MESSAGES`, an error or an unexpected frame (cap 512 per drain; the radio holds 16 or 256).
Build 77: **no drain is started after a send** any more (the official flow reads on the push and on connect), and the backup
poll holds off while a direct message waits for its confirmation (`MessageSync.holdPoll`, the radio's estimate x 1.2 after
`SENT`): the confirmation is a push through the same 4-frame queue. Why the poll: `MSG_WAITING` is a one-byte push through
the radio's BLE queue, which is 4 frames deep on ESP32 and DROPS frames when full (`SerialBLEInterface`), so it can be lost.
Why persist-first: `SYNC_NEXT_MESSAGE` is destructive; each frame goes through the persister (awaited) before the next
command and before the typed message is emitted. Channel and contact text frames become `InboundMessage`s; CLI replies
(txt_type 1) go only to the claim call waiting for them; `CHANNEL_DATA_RECV` (27) datagrams share the queue and are stepped
over. A message with the same conversation, sender timestamp and text as one already seen is dropped (the radio gives no
message id; a retried DM arrives again as a new frame). A `MSG_WAITING` that arrives while a drain is finishing starts one
more round.

**Time and order of messages that waited (2026-12-24, any MeshCore radio).** The queue is in arrival order and has no receive
time. Everything handed over before the first `NO_MORE_MESSAGES` of a link waited on the radio (`InboundMessage.backlog`) and is
filed by `ChatService.receivedAtMs`: at the sender's time; when that clock is clearly wrong (`message_time.dart`), right after the
message before it in the queue, or at link-up when it is the first; a sender time still in the future goes to link-up. A message
that arrives after that is filed at the phone's time whatever the sender's clock says, except old posts a room sends after a
login, which keep their post time. On a phone that has not read this radio's channels yet, the queue is left alone until the
channel list is here. A radio that serves its history replaces these times with its own (section 19).

**Queue depth and alerts (wave 2C).** The radio does not report how many messages wait (no command, no field), so depth is only
known after the fact: `MessageSync.onDrained(n)` / `lastDrainFrames` count the message frames one drain took (messages, contact
text, undecodable contact messages, channel datagrams). `RadioQueueWatch` warns from 12 of 16 (75%) and says "may have been dropped"
from 16, because eviction (oldest channel message, or the new DM) is silent. `DeviceLimits.assumedOfflineQueue` is the capacity used (16) until one drain takes more than 24: then the radio has MeshCore's other size, 256.
`PUSH_MSG_WAITING` is one byte through the lossy BLE queue, so a background wake can be missed; the next drain (connect, return to the
front, 5 s poll while connected) is the recovery. What iOS does with the BLE link in the background is spike S1, not protocol:
`docs/BACKGROUND_BLE_SPIKE.md`.

**Deleting messages (1.0.10).** The companion protocol has no command to list, count or delete messages stored on the radio
(checked against docs.meshcore.io/companion_protocol and the firmware: only `SYNC_NEXT_MESSAGE`; MeshSonar Firmware 2.4.0 adds a read-only list, section 19). Stock firmware removes each
message from its RAM queue as it hands it out; MeshSonar firmware 2.1.2 (`MSInbox`) removes it when the same link asks for the
next one, and hands it out again after a drop. Either way a message is on the radio only until the app has stored it, so a
delete in the app is a phone-side delete. The repeat paths (inbox re-send, a sender's DM retry with the same timestamp, a late
channel copy) are why the app remembers deleted (radio, dedupe key) pairs for 30 days (`MessageRepository.insertInbound`). One
radio, one collector: a message collected by one app is not offered to another app later; only the history of section 19 has it.

### 6.4 Chat frames (Nov 2026)

Layouts below are from MeshCore `examples/companion_radio/MyMesh.cpp` at 81dbae5 (MIT), re-read line by line; byte fixtures
are in `test/radio/chat_frames_test.dart` (written from the firmware, not through our encoders).

| Frame | Layout | Firmware |
|---|---|---|
| `GET_CONTACTS` (4) | `[4]` or `[4][since u32]` | 1238-1258. Only contacts with `lastmod > since`. A second one while it runs gets ERR(BAD_STATE=4): the session serialises them |
| `CONTACTS_START` (2) | `[2][total u32]`, the TOTAL on the radio, not the filtered count | 1252-1256 |
| `CONTACT` (3) | `[3][pub x32][type][flags][out_path_len][out_path x64][name x32][last_advert u32][lat i32 1e-6][lon i32 1e-6][lastmod u32]` = 148 B | `writeContactRespFrame` 171-193 |
| `END_OF_CONTACTS` (4) | `[4][most recent lastmod u32]`, the next `since` | 2404-2408 |
| `ADD_UPDATE_CONTACT` (9) | the CONTACT layout; the firmware reads lat/lon only if len >= 144 and lastmod only if len >= 148 | `updateContactFromFrame` 195-217 |
| `SEND_TXT_MSG` (2) | `[2][txt_type][attempt][ts u32][pub prefix x6][text]` -> `SENT` `[6][flood][expected_ack u32][est_timeout u32]`; unknown recipient ERR(NOT_FOUND), bad type ERR(UNSUPPORTED), no pool or text too long ERR(TABLE_FULL); plain text expects an ACK, CLI types do not (`expected_ack` 0). `attempt` is the try number **0..7, sent untouched** (section 16): the radio puts `attempt & 3` in the packet and, above 3, appends the whole byte ("to make packethash unique"), which costs 2 bytes of text | 1132-1177, BaseChatMesh 451-490 |
| `SEND_CONFIRMED` (0x82) | `[0x82][ack u32][trip ms u32]` | `processAck` 417-436. The ack table holds 8; the entry is cleared after the first match |
| `PATH_UPDATED` (0x81), `ADVERT` (0x80) | `[code][pub x32]` | 409-415, 358-407 |
| `NEW_ADVERT` (0x8A) | a full contact frame under code 0x8A | 358-407 |
| `CONTACT_DELETED` (0x8F), `CONTACTS_FULL` (0x90) | `[0x8F][pub x32]`, `[0x90]` | |
| `CONTACT_MSG_RECV_V3` (16) | `[16][snr i8 x4][0][0][sender prefix x6][path_len][txt_type][ts u32]([signer x4] if txt_type 2)[text]` | `queueMessage` 441-469 |
| `CHANNEL_MSG_RECV_V3` (17) | `[17][snr i8 x4][0][0][ch][path_len][txt_type][ts u32][text]`; the text is `"sender name: body"` (no sender key) | 558-585 |
| `CHANNEL_DATA_RECV` (27) | `[27][snr][0][0][ch][path_len][data_type u16][len u8][data]` | `onChannelDataRecv` |
| `DEVICE_INFO` (13) | byte 2 = MAX_CONTACTS / 2 (doubled by us), byte 3 = MAX_GROUP_CHANNELS | 1056-1075 |
| `SET_FLOOD_SCOPE_KEY` (54) | `[54][0][key x16]` per-connection override, `[54][0]` clear, `[54][1]` unscoped (ver 12+) | 1978-1992 |

`path_len` (also a contact's `out_path_len`): low 6 bits = hop count, top 2 bits = hash size - 1 (`src/Packet.h` 79-83), so a path is
`hops x hash size` bytes (`pathByteLength`); 0xFF in a message frame means it came over a direct route, in a contact it
means the path is unknown (OUT_PATH_UNKNOWN: the next DM floods and the radio learns the path).

Sending (priority P0, `LinkRadioSession`): channel text is cut off at `160 - len("name: ")` bytes, a DM at 160 (158 from the
fifth try on, `maxDmTextBytesFor`). A channel send answers only OK, never an ack. ERR(NOT_FOUND) is the firmware's answer both for a bad slot and for a full packet pool
(1190-1195): for a slot that exists the session retries once after 300 ms, then reports `noSuchChannel`. A command that gets no
answer within 5 s is reported as `queued` ("may still send"), never as failed. The flood scope (`ScopeGuard`) is set inside the
same queue slot, right before the send; a ping that follows a scoped chat message first clears the override, so a scope can
not leak into the wardrive channel (the override is global radio state, 491-525). The override outlives the link (RAM only, not
reset by APP_START), so `[54][0]` also goes out on every connect to firmware code 8 or later, at drive stop and before a planned
disconnect.

A channel post is tied to the channel's key, not its slot number: `GET_CHANNEL` runs in the same queue slot right before the send,
the channel's new slot is used when it moved, and nothing is sent when it is gone. A post without an answer may be on the air; it
is shown as sent and never sent again by itself, because every send carries a new timestamp and would be a second post.

**What the app adds for itself comes off again** (`radio_leftovers.dart`, file `radio_leftovers.json`, written before the radio is
changed). The wardrive channel a drive added is removed at drive stop, after the waiting messages were read; a repeater check on
firmware code 12 or older adds a nameless contact and removes it (code 13+ needs none, a full list is never touched). What a crash
left is removed at the next connect to that radio. A channel that was renamed, or that the person joined, stays.

`CHANNEL_DATA_RECV` (27) shares the message queue. The queue has no peek and no way to put a packet back, so it is read past to
reach the messages behind it; its type and size are logged, its content is not used.

## 7. Known discrepancies and choices

| # | Topic | What MeshSonar does |
|---|---|---|
| 1 | SEND_CHANNEL_TXT_MSG reply | Firmware sends `RESP_CODE_OK` (`writeOKFrame`); `docs/companion_protocol.md` says `RESP_CODE_SENT`. Both are accepted. |
| 2 | Flood route | MeshMapper accepts only header `0x15` (FLOOD + GRP_TXT, version bits 0 — the firmware's "payload version 1"). Firmware uses TRANSPORT_FLOOD (`0x14`, 4 transport-code bytes) when a flood scope/region is set. Both are accepted. |
| 3 | Path hash size | MeshMapper treats each path byte as one hop. Firmware ≥ 1.12 supports 2- and 3-byte hashes (`path_len` bits 6–7). MeshSonar decodes the size, so hops and prefixes stay right. |
| 4 | Extra checks | MeshSonar also verifies the MAC and the 4-byte timestamp. MeshMapper matches on text only. |
| 5 | SELF_INFO units | Firmware sends freq in kHz and bw in Hz. MeshCore Open calls them `freqHz`/`bwHz`, but its maths treats freq as kHz. |
| 6 | DEVICE_QUERY version | MeshSonar sends 3, MeshCore Open sends 4. The firmware only branches on ≥ 3. |
| 7 | Hashtag secret case | Firmware docs hash the name as typed. MeshSonar and MeshMapper lower-case it first. A slot created case-sensitively by another app is still found by name, and its own secret is used. |
| 8 | Power suffix | MeshMapper uses fixed labels (`0.3w`/`0.6w`/`1.0w`/`2.0w`). MeshSonar computes the value from `tx_dbm`, so it can send values outside that set (22 dBm → `0.2w`). Tools that parse only MeshMapper's set may not recognise it. |
| 9 | "Heard" with a neighbour | In the app, a ping with no echoes but a `neighbor` counts as heard (`DrivePing.heardNothing`). CMAT's `drive-read` counts heard as `echoes.length > 0`. This only matters if discovery is turned on. |
| 10 | Echo SNR on multi-hop | SNR/RSSI belong to the last transmitter, but are stored on the echo keyed by `path[0]`. Consumers should use `hops == 1` echoes for link quality (CMAT does: `hops` 1 or null). |
| 11 | Echo timestamp check | Only applies with `MeshCoreCompanionLink` (it exposes `lastSentTimestamp`). Other `CompanionLink`s match on text only. |
| 12 | Repeater login failure | `PUSH_CODE_LOGIN_FAIL` exists but a repeater never sends it for a wrong password; the app treats silence as "out of range or wrong password" (§2.5). |
| 13 | Companion CLI vs remote CLI | `CMD_RUN_CLI_COMMAND` (66, v14+) runs a CLI command on the COMPANION itself. Claims need the REMOTE repeater's CLI, which is `SEND_TXT_MSG` with txt_type 1 (CLI_DATA) after a login. |

| 14 | Message dedupe | The radio gives messages no id. The key is conversation + sender timestamp + delivered text (`InboundMessage.contentKey`), so a retried DM is one message. Two different messages with identical text in the same second from the same sender merge. |
| 15 | Ping airtime | Estimated with the Semtech formula from SELF_INFO's SF/BW/CR (`airtime.dart`; uses MeshCore's `preambleLengthForSF`: 32 symbols at SF8 and below, 16 above; a 37-byte ping is 386 ms at SF8/BW62.5 and 213 ms at SF7/BW62.5). Unknown radio settings: 500 ms. |

## 8. Test vectors

| What | Where |
|---|---|
| SHA-256 (FIPS 180-4), HMAC-SHA256 (RFC 4231 case 2), AES-128 (FIPS 197 C.1), hashtag secret (`#test` from firmware docs, `#wardriving`), channel hash, encrypt-then-MAC round trip | `test/radio/crypto_test.dart` |
| Every command encoder and frame decoder, with byte arrays and firmware line references (SELF_INFO, DEVICE_INFO, CHANNEL_INFO, STATS, LOG_RX_DATA, CONTROL_DATA + DISCOVER_RESP, CHANNEL_MSG_RECV v3/legacy) | `test/radio/protocol_test.dart` |
| Full over-the-air packets built independently in Python (hashlib/hmac/cryptography): FLOOD `0x15` with 1-byte path `df 4e`, TRANSPORT_FLOOD `0x14` with 2-byte hash `df01`, sender "Car" on `#wardriving`; decrypt, rebuild byte-for-byte, `matchEcho` accept/reject cases | `test/radio/packet_test.dart` (`pktFlood`, `pktTransport`) |
| Link behaviour over real frames (start sequence, channel install, increasing timestamps, stats, timeout, disconnect) | `test/radio/companion_link_test.dart` |
| Ping text format | `test/radio/wardrive_engine_test.dart` ("ping text matches MeshMapper buildPayload") |

The simulator (`lib/radio/simulator.dart`) is a second, executable reference. It answers every command above with
firmware-shaped frames and emits real encrypted GRP_TXT floods (1- and 2-hop, any `pathHashSize`), plus background
Public-channel traffic that must *not* match.

## 9. `meshcore://` links and QR payloads (chat)

Used to share a channel or a contact (a QR code carries exactly the link text). Source: MeshCore `docs/qr_codes.md` and MeshCore
Open `lib/utils/contact_qr.dart` (both MIT), re-implemented in `lib/chat/mesh_links.dart`; verified against the documented
examples in `test/chat/links_test.dart`.

| Link | Parameters |
|---|---|
| `meshcore://channel/add?name=<name>&secret=<32 hex>[&region_scope=<scope>]` | `secret` is the 16-byte channel key (the Public channel is `8b3387e9c5cdea6ac9e5edbaa115cd72`, base64 `izOH6cXN6mrJ5e26oRXNcg==`); `region_scope` needs MeshCore app 1.47+ |
| `meshcore://contact/add?name=<name>&public_key=<64 hex>&type=<1..4>` | type 1 companion, 2 repeater, 3 room server, 4 sensor |
| `meshcore://<hex>` (legacy) | a raw advert packet, 98..171 bytes, imported with `CMD_IMPORT_CONTACT` |

Names are URL-encoded (`+` or `%20` for a space on input; we emit `+`). Input is untrusted (camera, clipboard), so the parser
never throws and rejects with a reason: more than 2,048 characters; a name that is empty, over 31 UTF-8 bytes, or contains a
control, bidi-override or zero-width-no-break character; a secret or key that is not exactly 32 / 64 hex characters; an advert
outside 98..171 bytes. An out-of-range `type` is tolerated as unknown (like MeshCore Open). Hashtag channel secrets are the first 16 bytes of SHA-256
of the lower-cased name including `#` (§4); importing a link whose secret equals that derivation marks the channel `hashtag`,
one equal to the Public key marks it `public`, anything else `private`.

## 10. Chat on the radio link (what `lib/chat` expects from the radio layer)

Chat is decoupled from frames by two interfaces in `lib/chat/radio_bridge.dart`; `lib/chat/session_adapter.dart` adapts
`RadioSession` (lib/radio/session.dart) to them. Inbound texts arrive through `RadioSession.setInboundPersister`, so a message is
in SQLite before the radio's destructive queue is asked for the next one. `SEND_CONFIRMED` becomes a match on any try of any
DM that is not delivered yet. DM frames of text type 1 (CLI data) are not chat and are ignored. **How a direct message is
delivered (tries, reset path, waits, confirmations) is section 16**; the adapter's `sendDirect` is `SEND_TXT_MSG` and nothing
else.

### 10.1 Heard copies of channel messages (CR3, Nov 2026)
`lib/chat/channel_copy_listener.dart` listens to every packet the radio logs (PUSH_CODE_LOG_RX_DATA 0x88, `RadioSession.rxPackets`). A flood GRP_TXT whose channel hash byte matches one of our chat channels (not the System/wardrive channel) is decrypted with that channel's key (`decryptGroupText`, the same check as the wardrive echo matcher in section 5.2), giving the sender timestamp and the on-air text `<name>: <body>`. It becomes `InboundRepeatHeard` with the path (hex, first hop first), hash size, hops, SNR, RSSI and the time heard. `ChatService` attaches it to the channel message with that timestamp and text (`findChannelCopyTarget`): for a sent message a copy with no path is our own transmission and ignored, any other path is a repeat and moves Sent to Heard; for a received message it is an arrival path. The radio logs a packet just BEFORE it hands the message over, and a sent message is re-stamped with the radio's timestamp after the send, so a copy that matches nothing yet is held for 60 s (max 64) and retried whenever a message is added or updated. Stored in `message_repeats` (DATA_MODEL section 7, v4). Direct messages are not covered: their TXT_MSG copies cannot be decrypted by the phone (the shared secret stays on the radio).

### Region scope per channel (chat UI)

A channel's `region_scope` (from a `meshcore://channel/add?...&region_scope=` link or the Region row of channel info) is sent
with every flood of that channel through `ScopeGuard` (`SET_FLOOD_SCOPE_KEY` right before the send, cleared before the next ping).
The 16-byte key is derived from the region name like a hashtag key: `sha256("#" + name)[0..16]`, with the name exactly as typed (firmware `getAutoKeyFor`). **Assumption, not yet
verified on a real radio against a region configured on a repeater**; no scope is set by default (whole mesh).

## 11. Contacts: management frames, auto-add and the phone-is-master sync (M2, Nov 2026)

Layouts are from MeshCore `examples/companion_radio/MyMesh.cpp` and `src/helpers/BaseChatMesh.cpp` at 81dbae5 (MIT). Byte
fixtures written from the firmware, not through our encoders: `test/radio/contact_frames_test.dart`. "Hardware" is what has been
exercised on a real radio; everything else is **firmware-only** until Andy runs the checklist at the end of this section.

| Frame | Layout and behaviour | Firmware | Hardware |
|---|---|---|---|
| `GET_CONTACT_BY_KEY` (30) | `[30][pub x32]` -> `CONTACT` or ERR(NOT_FOUND) | MyMesh 1371 | verified (claims, Oct 31) |
| `ADD_UPDATE_CONTACT` (9) | adds if absent (ERR(TABLE_FULL) when the table is full), else updates; the radio re-stamps `lastmod` itself | 1328-1348 | verified for a new contact (claims); update / TABLE_FULL firmware-only |
| `EXPORT_CONTACT` (17) no key | the radio's own advert packet | 1379-1393 | verified (claims) |
| `EXPORT_CONTACT` (17) + key | `[17][pub x32]` -> `[11][advert packet]` or ERR(NOT_FOUND). The packet exists only if the RADIO heard that advert itself (`putBlobByKey`, BaseChatMesh 189-190): a contact written by `ADD_UPDATE_CONTACT` has none | 1394-1408 | firmware-only |
| `REMOVE_CONTACT` (15) | `[15][pub x32]` -> OK / ERR(NOT_FOUND); frees the slot | 1349-1358 | firmware-only |
| `RESET_PATH` (13) | `[13][pub x32]` -> OK / ERR(NOT_FOUND); `out_path_len` becomes 0xFF so the next message floods | 1317-1327 | firmware-only |
| `SHARE_CONTACT` (16) | `[16][pub x32]` -> OK after a zero-hop send of the stored advert packet, ERR(TABLE_FULL) when there is none | 1359-1370, BaseChatMesh 570-582 | firmware-only |
| `IMPORT_CONTACT` (18) | `[18][advert packet]` (> 98 bytes) -> OK, ERR(ILLEGAL_ARG) when it is not an advert. The packet is looped back **as if heard**: signature checked, the auto-add rules below apply | 1409-1415, BaseChatMesh 588-601 | firmware-only |
| `SET_OTHER_PARAMS` (38) | `[38][manual_add][telemetry][advert_loc_policy][multi_acks]`; **overwrites all of them**, so the app sends back what `SELF_INFO` reported for the three it does not change | 1488-1503 | firmware-only |
| `SELF_INFO` bytes 44-47 | `multi_acks, advert_loc_policy, telemetry_modes, manual_add` (before freq/bw); `manual_add` bit 0 = "ask before adding" | 1100-1104 | position verified (freq and bandwidth after them parse correctly on a real radio); the four values themselves firmware-only |
| `SET_AUTOADD_CONFIG` (58) | `[58][config][max_hops optional]` -> OK; max_hops clamps to 64 | 2023-2029 | firmware-only |
| `GET_AUTOADD_CONFIG` (59) | `[59]` -> `[25][config][max_hops]`; an older firmware answers ERR(UNSUPPORTED_CMD) and the app hides the per-type switches | 2030-2036 | firmware-only |

**Auto-add rules** (BaseChatMesh.cpp 156-186, MyMesh.cpp 304-340). A node heard advertising that the radio does not have:

- `manual_add` bit 0 **clear** (factory): the radio adds it to its table, whatever the type or hop count, and pushes plain `ADVERT` (0x80) with the
  key only (`is_new` is false once it is added), so the phone must read the contact back with `GET_CONTACT_BY_KEY`.
- `manual_add` bit 0 **set** ("ask before adding"): the radio adds it only if `autoadd_config` has the bit for its type
  (`0x02` chat, `0x04` repeater, `0x08` room, `0x10` sensor; default 0 = none) and the hop limit allows; otherwise it pushes
  `NEW_ADVERT` (0x8A, a full contact frame) and adds nothing. This is what "New nodes nearby" shows.
- The table is full: `NEW_ADVERT` then `CONTACTS_FULL` (0x90), unless `autoadd_config` bit 0 (overwrite oldest) is set, in which
  case the oldest **non-favourite** contact (`flags` bit 0) is replaced and `CONTACT_DELETED` (0x8F) tells the phone.
- Pushes only reach the phone while it is connected: adverts heard while the app was away are not remembered by the radio.
- A contact's `last_advert` must be the advert's **own** timestamp: the radio ignores an advert whose time is not newer than the
  stored one (replay check, BaseChatMesh 133). The app therefore stores the advert time with each node it offers and never
  writes the phone's clock there.

**Sync** (`lib/chat/contact_manager.dart`): the radio is the master of the contact list (DEVICE_INFO says how big); the phone shows and
changes it, and keeps a copy so the names and messages of somebody no longer on the radio stay. The **route** to a contact belongs to the radio: the
phone's copy is a mirror for display and is never written back (build 77, section 16.4).

1. `GET_CONTACTS since <cursor - 1>`; a contact is merged into SQLite as its frame arrives (batches of 25), so a link that drops half way keeps what came. The cursor
   (`END_OF_CONTACTS` value) is stored only when a list ends properly; the `- 1` covers a contact that changed again in the same
   second as the cursor (the radio filters with `lastmod > since`).
2. `CONTACTS_START` carries the **total** on the radio. If it differs from the number the phone believes are on the radio, the
   phone reads everything (`since 0`) and marks the rest "not on radio" (never deletes them).
3. Then: removals the user made while the radio was away, and the edits the user made while it was away (a contact added by
   hand, a favourite changed), each written as section 16.4 says. **Nothing else is written on connect** (build 76 pushed
   the favourite flag for every favourite and filled the table with the phone's copies of contacts, routes included).
4. A DM to a contact the radio does not hold: the radio answers `ERR NOT_FOUND` to the send; the contact is then written once
   as a NEW contact (route unknown) and the same try is made again. A full table ends the message with "Your radio's contact
   list is full"; nothing is taken off the radio to make room (decision D1; build 76 evicted a little-used contact).
5. `PATH_UPDATED` reads that one contact back (`GET_CONTACT_BY_KEY`). The policy read at the end of a sync uses the
   `SELF_INFO` the link already holds (no second `APP_START`).
6. The download blocks the radio's command queue for its whole length (about 16 frames a second on BLE, so 350 contacts take about
   22 s). While a drive is running the automatic sync is held back (`ContactManager.shouldDefer`); a button press is not.

**Hardware checklist for Andy** (each step names what it proves; nothing here can hurt the radio's identity or keys):

1. Connect, open Chat > Contacts. The count under the search box ("On your radio: N of M") must match the official app's contact list. Note how long the
   first list takes (GET_CONTACTS pace). Proves GET_CONTACTS, DEVICE_INFO limits.
2. Pull down to refresh: it must finish at once with no change (incremental `since`).
3. Contacts, menu, Who gets added > Ask me. Proves SET_OTHER_PARAMS keeps your other radio settings: check radio name, position policy, telemetry in the official app are unchanged.
4. Make a node the radio does not know advertise (a second radio, or `advert` on a repeater you manage). It must appear under Heard
   with the right name and type, and the radio's count must not grow. Proves NEW_ADVERT and the manual-add rule.
5. Add it: the count grows by one and you can message it. Ignore another: it disappears and does not come back.
6. Who gets added > Chosen kinds, Repeaters on, then advertise another repeater: it is added by the radio. Proves SET_AUTOADD_CONFIG
   (older firmware answers UNSUPPORTED_CMD; then only Everyone and Ask me can be chosen).
7. Message a person: the first message shows "flood", then "Delivered in N s"; open their details: a route with hops appears. The second message goes "direct". Proves
   SEND_TXT_MSG, SEND_CONFIRMED, PATH_UPDATED.
8. Switch the other radio off and send: the tries of section 16 (4 direct, a reset, 4 flood by default), then "Not delivered" with the reason in words.
9. Contact details > Reset route, then send: it floods again. Proves RESET_PATH.
10. Delete a contact you added and wait ten seconds: it must also be gone from the official app's list. Proves REMOVE_CONTACT.
11. Contact details > Send to radios nearby, with a second radio in range: it should offer the contact. Proves SHARE_CONTACT (needs a contact this radio heard itself).
12. Scan a contact QR from the official app, and show yours to it. Proves the `meshcore://contact/add` round trip.

## 12. Repeater and room administration (M4 part 1, Nov 2026)

Everything here was measured on a real repeater on Oct 31 2026 (INNO-OB-2, observer firmware v1.17.1.5, over a companion with firmware code
13) unless it says "firmware source". Full evidence, timings and logs: `meshsonar-infra/docs/planning/repeater-observer-live-research-2026-11-01.md`
and `research-logs/`. The parsers are pinned by `test/radio/repeater_wire_test.dart` with the captured hex.

**Requests (app to radio).** `CMD_SEND_BINARY_REQ 50 [pub_key x32][request]`, `CMD_SEND_ANON_REQ 57 [pub_key x32][request]`,
`CMD_SEND_TELEMETRY_REQ 39 [0 0 0][pub_key x32]` (the 4-byte form is the radio's own), `CMD_SEND_STATUS_REQ 27`. All answer `RESP_SENT [6][flood][tag u32][est_timeout u32]`; the answer is a later push. One request of each kind at a time (the companion keeps one pending slot per kind).

| Request | Bytes after the key | Answer |
|---|---|---|
| Neighbours (binary) | `[6][0][count][offset u16][order][prefix len][random x4]` (order 0 newest, 1 oldest, 2 strongest, 3 weakest) | `0x8C [0][tag u32][total u16][returned u16][per entry: prefix, seconds ago u32, snr i8 / 4]` |
| Access list (admin only) | `[5][0][0]` | `0x8C` data: 7-byte entries `[pub6][perm]`; perm 0 and all-zero entries are padding |
| Owner info | `[7]` | `0x8C` data: `version\nname\nowner` |
| Anonymous clock | `[3][0]` | `0x8C` data: `[clock u32][features u8]` (0x80 repeat disabled) |
| Anonymous regions | `[1][0]` | `0x8C` data: `[clock u32]["*,cmh"]` |
| Anonymous owner | `[2][0]` | `0x8C` data: `[clock u32]["name\nowner"]` |
| Status | (command 27) | `0x87 [0][pub6][RepeaterStats 56 bytes + 4 zero]` |
| Telemetry | (command 39) | `0x8B [0][pub6][Cayenne LPP, big endian, zero padded]`: `01 74 01 82` = 3.86 V, `01 67 01 C2` = 45.0 C |

The binary push `0x8C` carries the tag of the matching SENT frame (firmware source, `pending_req`); the app matches on it. Every answer is
zero padded to 16-byte blocks: trust the counts, not the length. Anonymous requests need no login, go direct only, and the repeater answers
4 per 180 s to everybody together (the 5th is silence). `RepeaterStats` (little endian, MyMesh.h): battery mV u16 @0, queue u16 @2, noise
floor i16 @4, last RSSI i16 @6, received u32 @8, sent u32 @12, air seconds u32 @16, uptime u32 @20, sent flood @24, sent direct @28, received
flood @32, received direct @36, error events u16 @40, last SNR x4 i16 @42, direct dups u16 @44, flood dups u16 @46, rx air seconds u32 @48,
receive errors u32 @52.

**CLI.** `SEND_TXT_MSG` type 1 (`CLI_DATA`) after an admin login; the reply is a queued contact message (type 1). The app prefixes every
command with a two-digit tag and a bar (`07|get radio`): the repeater reflects the tag (only when the command is longer than 4 characters),
so a late reply to an earlier command is never taken for the answer. Replies are cut near 160 characters (the tag counts); a command over
160 characters is dropped silently by the companion, the app caps at 150. About 3% of replies never arrive: reads are retried twice, writes
never (the value is read back instead). The repeater runs a CLI command only if its timestamp is newer than the last one it accepted; the
companion stamps CLI data with its own clock, and the app's counter only ever increases.

**Firmware quirks the app respects** (source: `CommonCLI.cpp`, `CommonRadioPrefs.cpp`, `simple_repeater/MyMesh.cpp`, `simple_room_server/MyMesh.cpp`
at MeshCore main, Oct 2026): commands match by PREFIX (`advertXYZ`, `rebootXYZ`, `verXYZ`, `clockXYZ`), so the app sends only exact strings it
has classified (`lib/radio/repeater_cli.dart`); `set repeat` treats anything but `off` as on; `setperm <key>` without a permission answers
`Err - bad params` (remove with `setperm <key> 0`, a partial key works only for removal, never the key you are logged in with);
`region load` swallows every following line and is never sent; `region default <name>` CREATES the region when the name is unknown, and
`region get/allowf/denyf/home` match by prefix, so the app only passes names it has just read; `password <new>` echoes the new password and
`get guest.password` prints it in clear: both are masked and never logged; a blank password re-admits any key already in the access list; a
password change does not remove admins; `set tx`, `set lat`, `set lon` have no range check (the app imposes one; a Heltec V4 reads `tx` 28);
`advert.interval` is stored halved and values under 60 turn it off; `set radio` is saved and used after a reboot (`OK - reboot to apply`);
`clock sync` only moves a clock forward.

**Rooms.** Login is the same `SEND_LOGIN`; the companion adds the 4-byte `sync_since` for a contact of type room (3). The room PUSHES each post
to every logged-in client as a normal text with `txt_type 2` (signed plain): `[timestamp][2 << 2 | attempt][author key prefix x4][text]`; the
companion queues it as `CONTACT_MSG_RECV_V3` with the 4-byte signer prefix. A post is a plain direct message (`txt_type 0`) to the room; the
room acknowledges it and echoes it to everyone. The room password gives read and write, the admin password admin, and with `allow.read.only`
on anyone logs in as a read-only guest who gets neither an ack nor the right to post. `RemoteLogin.aclPermissions` carries the stored role
(login push byte 12).

## 13. Chat redesign frames (Nov 2026)

Firmware-derived, with spikes S1 to S14 recorded in `docs/protocol/chat-spikes-2026-11.md` (captures still pending for those marked so).

- **Path discovery (CMD 52, push 0x8D).** `CMD 52 [0][pubkey 32]` sends a flood telemetry request; reply `RESP_CODE_SENT [flood][tag][est_timeout]`;
  result push `0x8D [0][pubkey prefix 6][out_path_len][out_path][in_path_len][in_path]`, each length byte packed (hash size in the top two bits).
  It only matches the pending tag and there is no timeout push, so "no answer" is the app's own timer. Used by Ping on a person and by Find a route now.
- **Trace ping.** A repeater, room or sensor is pinged by a trace along the saved route; the result carries SNR per hop.
- **Device settings.** Encoders and decoders for commands 19, 23, 24, 37, 51, 61 and 66 and replies 14 and 29 (auto-add by type, max hops, telemetry
  permissions, advert location, path hash size, PIN, backup export and import, companion CLI). Every write is read back.
- **Remote requests.** Login, status, telemetry, neighbours, access list, CLI and anonymous requests share the per-radio `RemoteRequestQueue`
  (see ARCHITECTURE). A wrong password answers 0x86; a repeater that stays silent is `noReply`, shown as "No reply after N s".
- **Set path.** Back on 2026-12-24 as Set route and Find route, only on a tap (section 16.4). The route modes stay removed (section 16.3).

## 14. MQTT feeds from the phone (release 0.38, `lib/core/mqtt/`)

The phone can publish what its radio hears to outside MeshCore MQTT sites (Settings > Observer). Byte formats are the observer firmware's
(docs/protocol/observer-firmware-notes.md sections 3-5); this section lists what the app does with them. Spec: meshsonar-infra
`docs/planning/observer-everywhere-mqtt-plan-2026-11-15.md` (D1-D10). Engine description: docs/ARCHITECTURE.md 1.4.

**Transport.** MQTT 3.1.1 over WebSocket only: `wss://host[:port]/path` (a slot with TLS switched off uses `ws://`; plain tcp is never used), subprotocol `mqtt`, keepalive 55 s, connect timeout 10 s,
no client auto-reconnect (the engine reconnects with jittered backoff 1, 2, 4, 8, 16, 30 s x 0.5..1, floor 1 s, reset on success). CONNACK 4 or 5 = "Auth failed" (retry after 5 min with a fresh token).
The engine keeps at most 10 slots, each its own connection and client id: `ms` + the key's first 8 hex + 6 hex of the slot id + 4 hex random per install (kept in the Keychain as `meshsonar.mqtt_client_id`, the same across launches; Test adds `t`), at most 21 characters. A slot whose host is `mqtt.meshsonar.com` (any case, port, scheme or trailing dot) never connects (state Not allowed): MeshSonar's own HTTPS feed already carries those packets.

**Login (JWT slots).** Username `v1_<PUBLIC KEY, 64 uppercase hex>`; password = the token `base64url(header).base64url(payload).HEX(signature)`:
header `{"alg":"Ed25519","typ":"JWT"}`, payload in firmware order `publicKey` (uppercase hex), `aud`, `iat`, `exp` (no `owner`, `email` or `client` claims), base64url without padding.
The signature is made **by the radio**: the companion `CMD_SIGN_*` flow (docs/PROTOCOL.md 2.5) over the ASCII text `header.payload`, rendered as **128 uppercase hex**. The phone holds no private key.
Tokens are cached per (key, aud, ttl) and re-signed `ttl/10` clamped to 60..300 s before they expire, then the connection is cleanly renewed (the queue is kept). One signing runs at a time and a signing request
times out after 20 s. A radio that cannot sign (old firmware, busy) gives the slot the state "Radio can't sign" and is retried every 10 minutes or at once on a new radio session. Password slots send the Keychain password
(`mqtt.<slotId>`) with their username; "None" sends no credentials. Golden vectors: `test/core/mqtt/mqtt_jwt_test.dart` (RFC 8032 test 1 signing vector, an exact golden token).

**Topics.** `meshcore/{IATA}/{KEY}/packets` and `meshcore/{IATA}/{KEY}/status` (`{KEY}` = the radio's key in uppercase hex; `{IATA}` = three letters or digits, upper-cased). The IATA is the slot's own code; else the phone's region code if it is 3 letters (`CMH`);
otherwise the slot shows "No airport code for the topic" and publishes nothing (several brokers drop placeholder codes silently). No `raw` or `neighbors` topics.

**`packets` message** (one JSON per public packet, QoS 0, not retained): `origin` = `MeshSonar <first 8 hex of the key>` (never the radio's own name or the person's), `origin_id` (key, uppercase), `timestamp` (ISO 8601 UTC with microseconds and `+00:00`),
`type` `PACKET`, `direction` `rx`, `len`, `packet_type`, `payload_len`, `route` `F` or `D`, `raw` (uppercase hex of the packet), `SNR`, `RSSI` (when known), `hash`, `time`, `date` (`DD/MM/YYYY`), and `path` for direct routes only. All numbers are JSON strings, as the firmware sends them. There is no `score`.
**`status` message** (QoS 1; retained only for a preset slot that asks for it, never for a custom slot): `status` `online`, `timestamp`, `origin`, `origin_id`, `model` and `firmware_version` when known, `client_version` `meshsonar-app/1`. Sent on connect, every 5 minutes, and once from Settings > Test (which publishes nothing else). The same message with `status` `offline` is published when a live feed stops on purpose and is set as the connection's **last will** (QoS 1), so the broker publishes it when the link is lost; online, offline and will share one topic and one retain flag (`retainStatus && presetId != null`). Test sets no will. No position, no stats.
Golden payloads: `test/core/mqtt/mqtt_payload_test.dart`.

**What may leave the phone (two independent gates).** Packets reach the engine only through `onPublicPacket`, after AppState's observer filter (`TelemetryRecord.fromRx`), and only while "Share with MeshSonar" is on and a radio is connected. Echoes of this phone's own pings (public or not) and packets on the drive channel never reach it (`observer_wiring.dart`, property test `test/app/observer_own_traffic_property_test.dart`). The engine then re-parses the bytes and publishes **only** ADVERT, PATH and TRACE packets
and group packets (GRP_TXT, GRP_DATA) the filter proved belong to the Public channel or a `#name` channel (MAC checked), and only when the record's `raw` equals the bytes. Requests, responses, direct messages, anonymous requests, acks, multipart, control and custom packets are never published;
neither are the person's name, position, cell, drive state or the contents of a private channel. A property test runs every payload type 0..15 x 4 routes x path x sizes x channel verdicts through the real filter (`test/core/mqtt/mqtt_privacy_property_test.dart`).

**Limits.** Per slot: in-memory queue of 120 messages (drop-oldest, never written to disk, cleared when the radio drops) and at most 120 publishes a minute. A live connection keeps publishing while the process runs; a connection lost in the background is not retried until the app is in the foreground.

## 15. MeshTrack v1 (build 67, `lib/core/meshtrack/`)

MeshTrack shows friends on the map: each phone sends its position as ordinary MeshCore channel text on a **group**, which is
one private channel (name + random 16-byte key). The channel's own encryption (AES-128 with the channel key, MAC checked) is
the only protection; there is no other crypto, no server and nothing new on the air but channel text. The wardrive ping is
never touched (it stays `MS:` + 10 random characters, section 5.1). Spec: meshsonar-infra
`docs/planning/meshtrack-plan-2026-11-16.md`; core API: `lib/core/meshtrack/API.md`; app wiring: `lib/app/meshtrack_wiring.dart`.

**Wire format** (`mt_wire.dart`). The body after the firmware's `name: ` prefix; ASCII, tokens separated by one space, prefix `MT1`.

| Message | Body | Meaning |
|---|---|---|
| Position | `MT1 @<code>[ s<kmh>][ c<deg>]` | where I am; `s` = speed in km/h, integer 0-300 (clamped when sent); `c` = course 0-359, sent only at 5 km/h or more and when known |
| Parked | `MT1 @<code> s0` | last position before going quiet (stopped 90 s); nothing more until I move over 50 m |
| Request (all) | `MT1 ?` | "Where are you?" to everyone sharing in the group |
| Request (one) | `MT1 ? <name>` | to one radio name (rest of the line, trimmed, at most 31 bytes; matched case-insensitively) |
| Meet-up point | `MT1 !<code>[ <label>]` | label at most 24 UTF-8 bytes, control characters removed, shown as plain text only |
| Clear meet-up | `MT1 !x` | |
| Stopped | `MT1 x` | I stopped sharing (friends grey me out at once) |

Example: `KE4BFI: MT1 @87G8Q2X5+7F2 s34 c270` (34 text bytes, a 53-byte GRP_TXT packet). The worst case (32-byte name, meet-up
label) is about 85 bytes, under the 160-byte radio limit; `ChatService.maxTextBytes` is still checked before every send
(too long = skipped with a diagnostics line).

**Plus Codes** (`plus_code.dart`). Full (global) Open Location Code written in Dart from the published specification
(github.com/google/open-location-code, Apache-2.0), tested against the upstream vectors in `test/fixtures/olc/`; computed on
the phone, nothing calls Google. Alphabet `23456789CFGHJMPQRVWX`, 8 pair digits, `+`, grid digits. Sent: **11 digits** by
default (`87G8Q2X5+7F2`, about 3 x 3.5 m; Settings > MeshTrack > Position friends see: Exact) or **8 digits** (`87G8Q2X5+`, about
275 m; Approximate). Received: any valid full code (2 to 15 digits, `0`-padded codes included); short codes are never valid in
an `MT1` message (there is no reference place). The centre of the code area is the position; half its height is the shown
uncertainty. A code that decodes outside lat +/-90 or lon +/-180 drops the message.

**Parse tolerance.** `parseMeshTrack(body)` never throws. It trims, collapses runs of spaces and tabs, takes `MT1`
case-insensitively and upper-cases the code letters. Unknown trailing tokens are ignored (forward compatible). A bad optional
token (`s999`, `c400`, `sx`) drops only that field; the first `s` and the first `c` token count. A bad code drops the message.
Bodies over 160 UTF-8 bytes or with a line break are not MeshTrack. Anything that does not parse (`MT2 ...`, `MT1 hi`, plain
chat) is **not consumed**: it stays an ordinary chat message.

**What the receiver does** (`meshtrack_service.dart`, `track_group.dart`). Only text on a channel that is a MeshTrack group on
this phone is looked at. A parsed `MT1` message is consumed by the chat inbound tap (`ChatService.addChannelTextTap`,
`lib/chat/channel_text_tap.dart`) before it is stored: no bubble, no notification, no unread count, not in chat backup, export or
search, whatever "Show position messages" says (that switch only lists them, from memory, under channel detail > Position
messages; the map updates either way). MeshTrack sends go to the radio's command queue at ping priority, behind typed messages. Messages from my
own radio name and messages with no sender name are consumed and ignored. Friend identity = the sender's name within the group
(channel frames carry no sender key, so anyone with the key can use any name). Rules: one position per name per 5 s (extras
dropped); at most 32 names per group (the oldest heard is dropped); duplicate receipts (same name, sender time, body) dropped
with a 256-entry memory; a move that implies more than 300 km/h is shown as the new position with no trail segment and the
row says "Position jumped". Time heard = receive time, or for backlog from the radio's offline queue the sender's time when it
is plausible (not more than 30 s in the future, within 24 h). Staleness: full colour under 5 min, faded 5-15 min, grey 15 min to
2 h, list only ("Not on the map") 2-24 h, then dropped; `MT1 x` greys a friend at once. Trails: last 30 min, at most 20 points,
memory only. Last-known positions are kept in `meshtrack_last.json` (app support folder, 24 h) and cleared by Leave and by
Delete my data.

**Other apps' positions (interop forms accepted, receive only, MeshTrack groups only; `interop.dart`).**
| Form | Example | Result |
|---|---|---|
| Plus Code typed in a message | `87G8Q2X5+7F2`, or `parked at 87G8Q2X5+7F2` | pin marked **typed**; the message **stays chat**. A short code (`Q2X5+7F`, 4+ characters before `+`, 2+ after) is recovered near my own last fix, and ignored when I have none. Two codes in one message = ignored |
| `lat, lon` as the whole message | `39.96121, -82.99881` (optional parentheses) | pin marked **typed**, stays chat; both numbers need a decimal point; uncertainty from the fewest decimals typed (3 -> about 111 m, 5 -> about 1 m) |
| `geo:` URI anywhere in the text | `geo:39.96121,-82.99881`, `geo:0,0?q=39.9,-82.9(Label)`, `;u=` uncertainty | pin marked **typed**, stays chat |
| MeshCore-TEAM `#TEL:` | `#TEL:` + base64 (padding optional) of exactly 11 bytes: lat int32 BE x 1e7, lon int32 BE x 1e7, companion battery, phone battery, forwarding status | pin from **MeshCore-TEAM**; **consumed** (machine text). Only the position is used |
| MeshCore-TEAM `#CAP:` | capability advert | consumed, no pin |
`0, 0` and out-of-range coordinates are dropped. MeshCore-TEAM (CC BY-NC-SA 4.0) is credited in About; its format was read for
interop and no code was used. MeshSonar never sends TEAM's format. A stock MeshCore app on the same channel simply reads our
`MT1 ...` text, and its user can paste the code into a map app.

**When a position is sent (rate rules, `smart_beacon.dart`).** Per GPS fix (the drive's location stream while driving; the
phone's location while the app is in front when a group shares for "1 hour" or "Until I stop" without a drive):
- First send at the first good fix after Share turns on (or a drive starts).
- Moving: at 80 km/h or more every 60 s, at 10 km/h or less every 300 s, between `60 s x 80 / v` (40 km/h -> 120 s).
- Turns: at 10 km/h or more, early when the course changed by more than `25 + 300 / v` degrees since the last send, at least 15 s after it.
- Parked: under 3 km/h for 90 s -> one `MT1 @<code> s0`, then nothing until moved more than 50 m. No heartbeat.
- Floor: never two sends closer than `max(20 s, 100 x the airtime of one position)` at the radio's LoRa preset.
- Several groups (Share on for up to 3): one beacon = one send per sharing group, 3 s apart (each group has its own key);
  every interval and the floor are multiplied by the number of sharing groups. Low traffic doubles every interval.
- Requests: `MT1 ?` (or `? <my name>`) is answered only while sharing with that group, after a random 2-10 s, at most once per
  30 s per group, and only when Answer "Where are you?" is on. Asking is allowed once per 60 s per group ("Asked"). A request
  while not sharing shows "Sam asked where you are" with Send my position (at most one toast per 30 s per group).
- Transmit budget (`lib/radio/tx_arbiter.dart`, `TxPriority.track`, queued like a ping, own ledger rows): MeshTrack airtime at
  or under 1% of the rolling 10 minutes; the region's hour cap when known; no track send within 2 s of a user message or a
  ping (and pings get the same 2 s gap after a track send). A refused send is skipped, never queued ("Sharing slower: airtime
  limit" for 2 min); the next fix tries again. Queued MeshTrack messages older than 60 s are dropped (stop messages are not).
- Never inside a ping's listen window: a due send waits while the engine is pinging or counting echoes, and while the next
  ping is due within 3 s; it goes 1 s after the window closes.
- Sent silently through `ChatService.sendChannelTextSilently` on the group's slot, with the channel's region scope when it has
  one (the same as chat on that channel). Logs say only `meshtrack: sent position, N bytes` / `skipped: zone` and similar;
  never a code, a coordinate or a name.

**Privacy gates.**
- **Zones:** no position (automatic, Send my position, answers) and no meet-up point is sent inside a privacy zone or within
  **200 m plus the fix's accuracy** outside any zone edge (`PrivacyZones`, haversine). While the zones are not loaded, nothing
  is sent (fail closed). The drive start/end trim does not apply.
- **GPS:** accuracy must be 100 m or better and the fix at most 30 s old ("Waiting for GPS").
- **Sharing ends** with its duration (This drive: the drive stops; 1 hour; Until I stop) and after 5 min without the radio, each
  time with `MT1 x` once per group that got a position in that session (sent on reconnect if the radio was gone). Share switches
  are forced off at app start and never turn back on by themselves, except a group's "Share on every drive" at drive start
  (default off). Start fresh waits until the old group's `MT1 x` is on the air (`MeshTrackService.whenIdle`) before the channel
  gets its new key.
- **Eligible channels:** private channels only (`MeshTrackGroup.eligible`): never Public, never a `#` channel (its key comes from
  its name), never the wardrive/system channel; joining such a link as a group is refused.
- **Nothing reaches MeshSonar's server or MQTT feeds:** a MeshTrack packet is a GRP_TXT on a private channel, so
  `TelemetryRecord.fromRx` makes no record of it; `mqttPacketJson` re-checks; MeshTrack keys are never added to the shareable
  channel set; and the observer's third gate (`ObserverWiring`, section 14) drops any group packet whose MAC verifies under any
  private key the phone holds, including our own beacon heard back.
- **Keys:** every group's name and key is kept in the Keychain (`meshtrack.groups.v1`, next to the channel secrets), the per-group
  switches in `settings.json` (`meshtrack.groups`). On connect, a group missing from the radio is written to a free channel
  without asking (new radio, reinstall); a full radio leaves it "Not on this radio" (See and Share off) with Make room.

**Ask for location (MT-13, one person, any MeshCore app).** Not channel text: MeshCore's own telemetry request to one contact,
`[39][0 0 0][public key x32]` -> `RESP_CODE_SENT` -> later `PUSH_CODE_TELEMETRY_RESPONSE 0x8B [0x8B][0][key prefix x6][CayenneLPP]`;
the position is the LPP GPS record (type 136, signed 24-bit big endian, 0.0001 degree, altitude 0.01 m). The person's radio
answers only when its owner allows base telemetry (else silence), and sends a position only when location is allowed and its
GPS is on (the GPS fix, or the saved advert position before the first fix; 0, 0 is treated as none). People only (repeaters and
rooms answer location only to a logged-in admin). User priority through the remote-request queue, airtime recorded as a user
send, at most once per 30 s per person; wait at least 30 s direct / 45 s flooded (`askLocationWait`). The answer is kept in
memory only (an "Asked" pin on the Friends layer, 2 h), never uploaded, saved or logged with coordinates. Our own radio's
telemetry permissions are not changed. Firmware reading with source links (**not verified on hardware**):
`docs/protocol/telemetry-location-request.md`. Code: `lib/core/meshtrack/ask_location.dart`, `lib/radio/tools/ask_location.dart`,
`lib/ui/meshtrack/ask_location_card.dart`.

## Hardware checklist: chat redesign

Fourteen steps for a real radio (each says the expected result). Run in subsets at each wave gate; all of them before release.

1. Chats list shows the existing DMs and channels; unread counts match the official app; the tab badge counts messages.
2. Send a channel message: Queued, Sent, Heard (when a repeater echoes it). Delivered is never shown for a channel.
3. DM to a contact: first a search, then Delivered; the header says "Via N repeaters" (or "Direct") after the reply.
4. Message details show repeaters, SNR and RSSI (RSSI on incoming) and Time on air, matching the Rx log entry.
5. Ping a repeater (trace): a result card with per-repeater signal. With the repeater off or out of range: "Not heard" after the wait, never a raw code. Long-press Ping: Direct only and 2/3 byte IDs run.
6. Ping a person (route search): route out and back shown.
7. Contact, Route, Set route: pick two repeaters by name, Save, then send: the message goes along them and the official app shows the same path. Reset route then send: it floods and the radio learns a route again. For a repeater, Find route offers a route by name or asks everyone nearby.
8. (Removed in build 77: route modes and the "This route may be broken" card. Delivery is checked with the list in section 16.8.) Back-swipe works from a conversation; photograph AX2 text on the Chats list and a conversation.
9. Repeater login with the factory password: the warning appears; a wrong password says "not accepted" (or "No reply" on firmware that stays silent); a powered-down repeater says "No reply" after the wait.
10. Guest login: only Overview, Neighbours, Telemetry. Admin: Settings, Access, Console as well.
11. Overview numbers match the `get`-style CLI output (battery, uptime, airtime); sparklines grow after three refreshes; Neighbours match the official app.
12. Person Stats shows battery and withholds location per their telemetry settings.
13. Radio settings: change the PIN (reconnect with the new one), path hash size 1 to 2 to 1 warns about old repeaters, backup export and import round trip on a spare radio, reboot works, factory reset typed confirm (spare radio only).
14. Background: a notification arrives with the app suspended (known unproven, HANDOFF section 81.3; record the result, do not claim it).

## 16. Direct-message delivery (build 77): the official MeshCore flow

Andy's ruling, 2026-11-27: message routing "needs to match meshcore official app nothing extra, nothing less". This section is
what the app does. Reference: firmware companion-v1.18.0 (`examples/companion_radio/MyMesh.cpp`, `src/helpers/BaseChatMesh.cpp`),
meshcore.js, meshcore_py 2.3.19 (`send_msg_with_retry`), MeshCore One (`MessageService+DMRetry.swift`, `DMSendBudget.swift`,
`AckCodeBuilder.swift`) and the official app's changelog (through v1.51.1; the official app is closed source). Code:
`lib/chat/outbox.dart`, `lib/chat/session_adapter.dart`, `lib/chat/contact_manager.dart`, `lib/radio/companion_link.dart`.
Tests: `test/chat/delivery_lossy_test.dart`, `test/radio/reply_matching_test.dart`, `test/chat/outbox_test.dart`, against the
scripted lossy radio in `test/radio/lossy_radio.dart`.

### 16.1 The rules (the rebuild checklist, item for item)

| # | Rule | Where |
|---|---|---|
| 1 | On connect: `DEVICE_QUERY` declaring version 3, then `APP_START` | `MeshCoreCompanionLink.start` |
| 2 | One command at a time; each reply matched to its command by reply code; a late or stray frame is discarded; timeout 5 s | section 2.2 |
| 3 | Confirmed Bluetooth writes; frame size checked against the link | section 1 |
| 4 | Send: `SEND_TXT_MSG` with the try number passed through untouched (0..7), the same timestamp on every try, the 6-byte contact prefix, the text. Text limit 160 bytes, 158 from the fifth try on | `encodeSendTxt`, `Outbox._process` |
| 5 | Read the radio's answer: direct or flood, the confirmation code, the estimated wait. `ERR NOT_FOUND` = not a contact; `ERR TABLE_FULL` = busy or too long | `RadioSessionChatAdapter.sendDirect` |
| 6 | Wait for the confirmation for the radio's estimate x 1.2. No fixed minimums of our own | `RetryPolicy.ackWaitMs` |
| 7 | On timeout, send again with the next try number | `Outbox._process` |
| 8 | A confirmation for ANY try of a message means delivered, also one that arrives after the message was marked failed | `Outbox.onAck`, `OutboxRepository.findByAck` |
| 9 | Tries: 4 direct, then one `RESET_PATH`, then 4 flood. With no route every try is a flood because the radio decides that, and no reset is sent | `Outbox._process` |
| 10 | Settings: direct tries 1-4, flood tries 0-4, flood fallback on/off; Cancel on a message still retrying | `DeliverySettings`, `Outbox.cancel` |
| 11 | Direct or flood is read from the radio's answer and shown as such; the app never decides or assumes it | `DeliveryAttempt.route` / `routeKnown` |
| 12 | When the radio says a route changed (`PATH_UPDATED`), the app re-reads that contact | `ContactManager.pathUpdated` |
| 13 | Incoming: on `MSG_WAITING` and on connect, read until the radio says no more. No sync loop after a send | section 6.3 |
| 14 | Incoming duplicates (the other side's retries) are dropped by sender + timestamp + text | `MessageSync`, `messages.dedupe_key` |
| 15 | A contact is written to the radio only when the user adds or edits one; the radio's route is read first and written back unchanged; a new contact is written as "unknown", never "direct" | section 16.4 |
| 16 | The thread shows "They need to add you as a contact before they can receive this" when a contact has never confirmed a message from us | `Contact.everConfirmed`, `ChatService.needsToAddYou` |

### 16.2 One message, try by try

```mermaid
sequenceDiagram
  participant O as Outbox
  participant R as Companion radio
  Note over O: message stored: timestamp T, tries planned from DeliverySettings (4 + 4)
  loop tries 1..4 (try numbers 0..3)
    Note over O: confirmation code computed and stored BEFORE the send
    O->>R: 02 00 <try> <T u32> <prefix x6> <text>
    R-->>O: 06 <flood 0/1> <ack u32> <est u32>
    Note over O: wait est x 1.2 for 82 <ack> <trip>
  end
  alt the radio reported at least one try as direct (or did not say)
    O->>R: 0D <pub x32>          (RESET_PATH, once per message)
    R-->>O: 00 OK
  else every try was reported flood
    Note over O: no reset: the radio has no route and floods already
  end
  loop tries 5..8 (try numbers 4..7)
    O->>R: 02 00 <try> <T u32> <prefix x6> <text>
    R-->>O: 06 01 <ack u32> <est u32>
  end
  Note over O: no confirmation: Not delivered. A confirmation that still comes makes it Delivered.
```

- **The try number.** The radio keeps `attempt & 3` in the packet and, for attempt > 3, appends the attempt byte after the
  text ("to make packethash unique", BaseChatMesh.cpp 465-467). A packet's identity on the mesh is its type plus its contents,
  so each try number is a different packet and nobody drops it as already seen. Builds up to 76 cut the try number to 0-3
  before giving it to the radio: try 5, the rescue flood, was byte for byte try 1 (defect M1). The bytes of tries 1 to 8 are
  asserted and printed by `delivery_lossy_test.dart`.
- **Text limit.** 160 bytes; 158 once the try number is above 3 (the two appended bytes). A text of 159 or 160 bytes is
  therefore planned with at most 4 tries (`OutboxEntry.maxAttempts`); the radio is never given a try it would refuse.
  `ChatService.dmTextBytesForAllTries` (158) is the length that keeps every try.
- **The confirmation code** is `SHA-256(timestamp LE32 | attempt & 3 | text | sender public key)[0..4]`
  (`expectedDmAck`, the firmware's `composeMsgPacket`). The outbox computes it and stores it with the try before the command
  goes out, so a confirmation is matched when it arrives before the radio's `SENT`, when `SENT` was lost, and when it comes
  late. Tries n and n+4 share a code (the hash has `attempt & 3`). If the radio's own code ever differs it is stored as well
  (`delivery_attempts.ack2`) and both match.
- **The wait** is `est_timeout x 1.2`, counted from the radio's answer. Only when the radio gave no estimate at all (its
  reply was lost and no earlier try has one) a fixed 5 s is used.
- **No answer to the send command** (5 s): the packet may have gone out, so the try counts as made
  (`TryOutcome.radioNoAnswer`, route not reported) and the next try uses the next try number. Build 76 called this "busy"
  and resent the same try number up to 8 times.
- **Busy** (`ERR TABLE_FULL`, no free packet): nothing went out; the same try is asked again after 0.5 s, 1 s, 2 s, then
  the message fails with that reason (MeshCore One `withPoolBackoff`).
- **Not a contact** (`ERR NOT_FOUND`): section 11, sync step 4.
- **Not connected**: no try is used; the message waits. While the phone is not linked the wait of a try in flight does not
  end either (the radio drops the confirmation push when no app is connected).
- **Manual retry** ("Try again", "Retry all") is a NEW send, as in the official app: a new timestamp, try numbers from 0,
  today's settings. The tries of the earlier send stay recorded (`delivery_attempts.round`) and a late confirmation for one
  of them still marks the message delivered. Build 76 restarted at try 0 with the old timestamp: every retry was a packet the
  mesh had already seen.
- **Long-press Send, direct or flood for one message** (official v1.21.0). Flood = one `RESET_PATH` before the first try,
  then the normal send (`ChatService.send(forceFlood: true)`); that is the message's one reset. Direct = the normal send.
- **Cancel** stops a message that is queued, between tries or waiting; a confirmation for a try already made still counts.
- **The clock.** Direct messages are stamped with phone time. When the radio's clock is ahead of the phone (it refuses to be
  set back), room posts are stamped from the radio's clock (`ChatService.radioClockAheadSecs`), because a room server only
  takes a post newer than the last thing the radio sent it.

### 16.3 What the app no longer does (the "Removed" list, and decisions D1 to D3)

- Route modes Automatic / Keep this route / Always search, the pinned route and the automatic set-path writes behind
  `AppFlags.routeWriteVerified`. (Setting a route by hand came back on 2026-12-24, section 16.4.) Migration v6 sets every contact to the one behaviour there is.
- `RESET_PATH` before a send the PHONE classed as a flood; the forced flood on the last try; clearing the phone's route.
- Contact write-backs on connect (favourite push, cache fill), which carried the phone's copy of the route, last-advert time
  and position.
- The message sync loop after every send; the arbiter's `GET_STATS` queue probe before a ping; `APP_START` again during the
  contact sync.
- "Try again" restarting at try 0 with the old timestamp.
- D1: taking a little-used contact off the radio to make room. The state says "Your radio's contact list is full"
  (`ContactSyncState.tableFull`, `ChatService.radioContactListFull`, `radioContactListFullText`).
- D2: "Probably delivered (they replied)". A reply proves nothing; only a confirmation delivers. Migration v6 turns stored
  rows into Not delivered / no confirmation (a late confirmation still upgrades them).
- D3: the "This route may be broken" logic (`routeLooksBroken` is always false).

### 16.4 Writing a contact to the radio (rule 15)

`ADD_UPDATE_CONTACT` copies the route from the frame without question (`updateContactFromFrame`, MyMesh.cpp 194-217). The
official app had this bug twice (v1.11.0 "adding contacts manually would set path as direct instead of flood", v1.51.1
"contacts with a 3-byte path would always reset to flood"). So:

- **Edit** (favourite on or off): `GET_CONTACT_BY_KEY` first, then `ADD_UPDATE_CONTACT` with THAT copy and only bit 0 of
  the flags byte changed. Route, last-advert time, position, name, type and the other flag bits go back as the radio holds
  them. If the flag already agrees nothing is written. The radio's flag wins over the phone's, except for a change made here
  that has not been written yet.
- **Add** (by hand, link, scan, "New nodes nearby", "Add to radio", or a send the radio answered "not a contact" to):
  `GET_CONTACT_BY_KEY` first; when the radio has it, its copy is taken and nothing is written; otherwise it is written with
  `out_path_len` 0xFF (unknown), never 0 (direct) and never the phone's copy of a route. `last_advert` is the advert's own
  timestamp (section 11).
- An add or a favourite change made while the radio is away is remembered (settings `contacts.pendingAdds:<radio>`,
  `contacts.pendingFlags:<radio>`) and done at the next sync, the same way.
- Manual **Reset route** on the contact's route screen is kept: `RESET_PATH`.
- **Set route** and **Use this route** (2026-12-24, the official app's Set path; `ContactManager.setRoute`): `GET_CONTACT_BY_KEY`, then
  `ADD_UPDATE_CONTACT` with that copy and only `out_path_len` and `out_path` changed, then `GET_CONTACT_BY_KEY` again: the phone shows what the
  radio kept. Hops are the first bytes of the picked repeaters' keys, in the radio's own path hash size, nearest repeater first, the contact
  itself left out; no repeater picked = length 0, direct. Sending a message never writes a route.
- **Check all** and **Ask everyone nearby** (My repeaters, Find route): `RESET_PATH`, then one login or status request, which floods. With no
  answer and nothing learned, the route the radio held before is written back the same way.

### 16.5 The message log (defect M12)

`lib/chat/message_log.dart` (table `message_log`, the newest 6000 lines) with the link's side in `lib/radio/link_log.dart`.

- One line per command given to the radio (`>`), per reply code (`<`), per timeout (`!`), per stray frame discarded (`~`),
  per delivery push (`*`: SEND_CONFIRMED, PATH_UPDATED, MSG_WAITING, CONTACTS_FULL, CONTACT_DELETED) and per note (`#`: the
  clock, link closed).
- One line per step of a message (`=`): queued with its plan, each try with its number and expected code, what the radio
  said (direct or flood, estimate, wait), the reset path, and every confirmation with its code and whether it matched
  ("matched try 2 (an earlier try)", "NOT matched", "again for an already delivered message").
- **Never in a line:** message text, channel secrets, passwords, PINs, private keys, names, positions. A contact is the first
  4 hex characters of its key; a message the first 8 of its local id. `describeCommandForLog` / `describeReplyForLog` are the
  only places a frame becomes log text (tested with hostile payloads).
- `MessageLog.recent()`, `MessageLog.forMessage(id)` (everything logged while that message was being delivered, the link's
  frames in between included) and `ChatService.exportMessageLog({messageId, formatTime, header})` (plain text to share).
- Times: the export is UTC with milliseconds and says "Times in UTC" (a diagnostics log stays UTC whatever the Time zone
  setting, `lib/core/time_format.dart`); a screen that lists lines uses `MessageLog.lineTime(ms)` (the app's own time).
  The tries in message details use `timeOfDay(seconds: true)` from the same formatter.

Example (a message with settings 1 direct + 1 flood that nobody confirmed):

```
= msg 76e75a48 queued: 2 tries (1 before the reset, fallback on), send 0
= msg 76e75a48 try 1 of 2 (try number 0, ts 1795799492, 13b) expects ack=5d1c0a77
> SEND_TXT_MSG(2) len=26 type=0 try=0 ts=1795799492 to=b0b0 text=13b
< SENT(6) direct ack=5d1c0a77 est=40ms for SEND_TXT_MSG after 1ms
= msg 76e75a48 try 1 sent direct (the radio said so), est 40ms, waiting 48ms
= msg 76e75a48 try 1 of 2: no confirmation within the wait
> RESET_PATH(13) len=33 key=b0b0
< OK(0) len=1 for RESET_PATH after 0ms
= msg 76e75a48 reset path before try 2: OK
= msg 76e75a48 try 2 of 2 (try number 1, ts 1795799492, 13b) expects ack=0e41b2c9
> SEND_TXT_MSG(2) len=26 type=0 try=1 ts=1795799492 to=b0b0 text=13b
< SENT(6) flood ack=0e41b2c9 est=60ms for SEND_TXT_MSG after 0ms
= msg 76e75a48 try 2 sent flood (the radio said so), est 60ms, waiting 72ms
= msg 76e75a48 try 2 of 2: no confirmation within the wait
= msg 76e75a48 not delivered: no confirmation after 2 tries
```

### 16.6 Engine API (what the chat screens and Settings call)

Everything is on `ChatService` (`ChatWiring.controller.value!.service`) unless noted; `ChatController` forwards the ones
marked (C).

| Need | API |
|---|---|
| Delivery settings: direct tries 1-4 (default 4), flood tries 0-4 (default 4), flood fallback on/off (default on); persisted in the chat database (`settings` keys `delivery.direct_tries`, `delivery.flood_tries`, `delivery.flood_fallback`) | `DeliverySettings` (`lib/chat/delivery_settings.dart`; `copyWith`, `totalTries`, `effectiveFloodTries`, the `min*`/`max*` constants); `service.deliverySettings` get/set (C: `controller.deliverySettings`, which also notifies listeners). A message on its way keeps the plan it started with |
| Cancel a message still retrying | `service.cancel(messageId)` -> bool. `DeliveryUi.pending` / `deliveryProgress(id).active` say when to offer it |
| "Try n of m" | `service.deliveryProgress(messageId)` -> `DeliveryProgress { tryNumber, tryCount?, directTries?, tries, earlierTries, active }`; also `store.outbox.get(id)?.maxAttempts` (still works) and `deliveryUi(m, maxAttempts: ...)` / `deliveryLabel(m, maxAttempts: ...)`, which word it "Waiting for confirmation (try 3 of 8)" |
| Per-try state for message details | `service.deliveryTries(messageId)` -> `List<DeliveryAttempt>`: `attempt` (the n, 1-based in its send), `wireAttempt` (0..7), `round` (0 first send, +1 per manual retry), `route` + `routeKnown` (direct / flood as the radio reported; `routeKnown` false = its reply was lost), `outcome` (`TryOutcome`: sending, waiting, confirmed, noConfirmation, radioNoAnswer, cancelled, interrupted; null on rows from before build 77), `estTimeoutMs`, `tripMs`, `resetBefore`, `sentAtMs`, `tsSender`. Wording: `describeAttempt(a, n, m, last:, formatTime:)`, `describeTryRoute(a)`, `describeTryOutcome(a, m, last:)`, `describeFailure(m, tries)` in `lib/chat/delivery_text.dart` |
| "They need to add you as a contact" (rule 16) | `service.needsToAddYou(radioId, convKey)` (C: `controller.needsToAddYou(convKey)`); the flag itself is `Contact.everConfirmed` / `confirmedMs` (column `contacts.confirmed_ms`, set by the first confirmation, backfilled by migration v6); the words are `needsToAddYouText` |
| Contact table full (D1) | `service.radioContactListFull` (C) / `service.contacts.state.tableFull` (stream `contacts.states`); a message that hit it fails with `FailReason.contactListFull`; `ContactManager.ensureOnRadio` and `addByKey` report it (`ContactTableFull`, `AddContactResult.note`); the words are `radioContactListFullText`; `contacts.cleanupSuggestions()` and `contacts.removeFromRadio(keys)` are the "manage" actions (the person chooses) |
| Message log | `service.log.recent(limit:)`, `service.log.forMessage(messageId)` -> `List<MessageLogLine {tsMs, source, messageId?, text}>`; `service.exportMessageLog({messageId, formatTime, header})` (C) -> shareable text; `service.log.clear()` |
| Manual retry | `service.retryFailed(messageId, {forceFlood})`: a new send with a new timestamp |
| Long-press direct or flood | `service.send(..., forceFlood: true)` (C: `controller.send(convKey, text, forceFlood: true)`) = one reset path, then the normal send; `forceFlood: false` = direct = the normal send |
| Manual Reset route | `service.contacts.resetPath(publicKey)` |

Radio layer, for a session that is a `LinkRadioSession`: `DeliveryLink` (`lib/radio/session.dart`) with `onLinkLog`,
`radioClockAheadSecs`, `awaitingConfirmation`, `cachedContactPolicy()`, `strayFrames`. Sinks: `OutboundMessageSink.sendDirect`
(its `forceFlood` argument is ignored) plus the optional `DeliveryRadioControl` (`resetPath`, `addContactToRadio`).

Leftovers kept only so build-76 screens compile, to delete with those screens: `PathMode`, `Contact.pathMode` / `forceFlood` /
`pinnedPath`, `ContactManager.setRouteMode` / `keepCurrentRoute` / `setRoute` / `restorePinnedPath` / `restorePath` /
`setForceFlood` / `routeWriteEnabled` / `notices`, `MessageState.likelyDelivered`, `DeliveryStage.likely`,
`RowDelivery.likely`, `Outbox.onReply`, `lib/chat/route_health.dart`. None of them does anything.

### 16.7 Chat database, migration v6

`delivery_attempts` + `wire_attempt, round, ts_sender, outcome, route_known, ack2, reset_before, trip_ms`; `outbox` +
`direct_tries, did_reset, round`; `contacts.confirmed_ms`; table `message_log (id, ts_ms, src, msg_id, line)`. Route modes and
pins cleared; `likelyDelivered` rows become `failed` / `noAck`.

### 16.8 Real-radio check list for Andy (TestFlight build)

This Mac has no radio and a simulated radio cannot show mesh behaviour, so these are run on a real one. If a step fails:
open the failed message > details > message log > export, and send it.

1. **Direct.** Message a contact whose route the radio already knows (a route shows on their route screen). Expected:
   Delivered; details show "Try 1 · direct".
2. **Flood.** Contact > Reset route, then message them. Expected: Delivered; "Try 1 · flood"; a route appears again
   afterwards (the radio learned it and the app read it back).
3. **Fallback after the direct tries.** With a contact that has a route, switch off the repeater that route uses (or move
   so the route is broken) and send. Expected: tries 1 to 4 direct with no confirmation, "after reset path" on try 5, tries
   5 to 8 flood; Delivered if any flood gets through. The status line counts "try n of 8".
4. **A route change in mid-conversation.** Send, get Delivered, move so that another repeater is the way through, send
   again. Expected: Delivered within the eight tries, and the route screen shows the new route afterwards.
5. **The recipient does not have us as a contact.** Message a radio that has not added yours. Expected: "They need to add
   you as a contact before they can receive this" in the thread, eight tries, Not delivered. After they add you: Delivered,
   and the note is gone for good.
6. **Try again.** On a Not delivered message press Try again. Expected: it is tried again from try 1 (the log shows a new
   timestamp) and can be delivered; with build 76 a retry never arrived.
7. **Cancel.** Send to a radio that is switched off, press Cancel while it says "try 2 of 8". Expected: it stops; the log
   shows no further SEND_TXT_MSG.
8. **Settings.** Set direct tries 2, flood tries 1 and send to a radio that is off: three tries, a reset path before the
   third. Turn flood fallback off: only the direct tries.
9. **The official app afterwards.** Connect the official app to the same radio: the contacts still have their routes and
   favourites (nothing was overwritten by MeshSonar connecting).
10. **Contact list full.** Fill the radio's contact list, add one more in MeshSonar. Expected: "Your radio's contact list
    is full", and no contact has disappeared from the radio.

## 17. MeshSonar radio local API (build 78, `lib/core/msradio/`)

A radio running MeshSonar Firmware is plain MeshCore companion v1.18.0 over Bluetooth; nothing MeshSonar-specific is on the BLE wire. The contract is `meshsonar-firmware/docs/APP-INTEGRATION.md` (it wins on any difference). Summary:

- **Detection:** DEVICE_INFO firmware version `v1.18.0-ms<MeshSonar version>` (regex `^v?(\d+)\.(\d+)(\.\d+)?-ms(\d+\.\d+\.\d+)`, `lib/radio/meshsonar_fw.dart`). `RadioCaps.isMeshSonar` gates every new code path; a stock radio never causes a local-network request. The Simulator's MeshSonar radio reports `v1.18.0-ms0.1.0-sim` so its drives stay marked as simulated.
- **Transport:** `http://<radio>/api/app/v1/...`, port 80, JSON. Every POST carries `X-MS: 1`; authorised calls `Authorization: Bearer <token>`. Errors `{"error","status"}`: 401 pair again, 403, 409, 410, 423 locked, 429, 503 busy (retried once after 1 s). 4 s per call, one request at a time per radio.
- **Discovery:** last good address for the radio key, then `meshsonar-<first 8 hex of key>.local`, then DNS-SD `_meshsonar._tcp` matching TXT `pk`, then an address typed by the person. Every address is confirmed with `GET /info` (`key` must equal the Bluetooth key) before use.
- **Signed pairing:** app nonce -> `POST pair/start` -> verify `radio_sig` (Ed25519 by the Bluetooth key over `meshsonar-app-hello:v1:<key>:<app_nonce>:<nonce>`) -> the app builds `meshsonar-app-pair:v1:<key>:<nonce>:<app_nonce>` itself, the radio signs it over Bluetooth (CMD_SIGN_*) through `signablePairText` -> `POST pair/finish` -> token. Approval fallback: `POST pair/ask` + poll `GET pair/ask?n=`.
- **Tokens:** `flutter_secure_storage`, keyed by radio key, never logged, redacted in diagnostics; a 401 drops the token.
- **Privacy:** nothing from the radio API is sent to MeshSonar servers by the app; the radio uploads its own data. The radio's wardrive log is observed packets, never pings.

### 17.1 The same API over Bluetooth (radio firmware 2.4.6 or newer)

`lib/radio/radio_bt_api.dart` (frames), `lib/core/msradio/ms_bt_client.dart` (an http client over them, so `MsRadioApi` and every screen stay as they are). `MsRadioController.connect` asks `GET /info` this way first and looks on the local network only when the radio answers ERR 1 (older firmware) or not at all.

| Frame | Layout |
|---|---|
| `0xF4` API_REQ, app to radio | id u8, part u8 (from 0), parts u8, bytes. Joined: `GET /status` or `POST /settings`, a newline, the form body (1,024 bytes at most) |
| `0xFC` API_RESP, radio to app | id u8, part u8, parts u8, bytes. Joined: HTTP status u16, the JSON body |

A frame is 172 bytes at most, one request at a time, parts in order. No token: the Bluetooth link is paired with the radio's PIN. Files (map pack, firmware, log) use section 18. Only a radio that runs MeshSonar Firmware is ever asked.

### 17.2 People and heard (`lib/core/msradio/ms_api.dart`, `lib/app/people_radio.dart`)

Under the same base path, over Bluetooth and Wi-Fi. A radio without them answers 404 (our older firmware) or is never asked (any other radio): then
the records stay on the phone, per radio.

| Call | Answer |
|---|---|
| `GET /people?off=0` | `{"v":1,"total":n,"items":[{"key":"<12 hex>","nick":"","note":"","blocked":false}],"next":<off or -1>}` |
| `POST /people` with `key` (12 or 64 hex), `nick`, `note`, `blocked=0\|1` | The item. A field left out stays, an empty one is cleared. nick 31 bytes of UTF-8 at most, note 80 |
| `GET /heard?off=0&name=<exact name, any case>` | `{"v":1,"total":n,"items":[{"key":"<64 hex>","name":"","type":1,"last":<unix>,"hops":n,"lat":0.0,"lon":0.0,"contact":false}],"next":-1}` |

Merge, per field, against the value both sides last agreed on: changed on the radio only, or on both, the radio's value stands; changed on the
phone only, the phone's goes up. Records made on the phone before the radio could keep them go up once. A radio that comes back with no record at all
while the phone knows two or more was wiped: everything goes up again. A note longer than 80 bytes stays whole on the phone.

## 18. MeshSonar radio store and hand off (`lib/radio/radio_backlog.dart`, `lib/core/mqtt/radio_handoff.dart`)

MeshSonar radios only (DEVICE_INFO `...-ms<ver>`). Little-endian. App to radio (written with `MeshCoreCompanionLink.sendNoReply`;
the answers are push frames on `rawPushes`):

| Code | Name | Body |
|---|---|---|
| 0xE0 | BK_INFO | u8 version: the app sends 3 (journal + live records, each with its own region; firmware after 2.4.0). Firmware 0.4 to 2.4 answers 2, 0.3 and older ignore the byte |
| 0xE1 | BK_GET | u32 from_seq, u8 max_records (the app asks for 20) |
| 0xE2 | BK_ACK | u8 n, n x (u32 first_seq, u32 last_seq): inclusive ranges published AND acked by the broker (QoS 1 PUBACK) |
| 0xE3 | WEB_OPEN | u16 minutes (the app sends 10) |

Radio to app:

| Code | Name | Body |
|---|---|---|
| 0xE8 | BK_INFO_RESP | u32 pending_count, u32 oldest_ts, u32 first_seq, u32 last_seq, u8 share_mode, 3 x ASCII region (0.3+), u8 protocol version (0.4+: 2, after 2.4.0: 3). 18, 21 or 22 bytes; shorter = version 1 |
| 0xEE | LIVE_REC | v2 only: BK_REC's layout, pushed once per packet as it is heard; the record stays in the radio's backlog until acked |
| 0xE9 | BK_REC | u32 seq, u32 ts, u16 ms, i32 lat_e6, i32 lon_e6, i8 snr4, i8 rssi, u8 kind, u8 part, u8 parts, u8 raw_len_total, raw part. Version 3 sets bit 7 of kind and puts 3 x ASCII region before the raw part: publish under that region |
| 0xEA | BK_DONE | u32 last_seq_sent, u32 remaining |
| 0xEB | WEB_INFO | u8 on, u32 ipv4 (first octet in the low byte), u16 port, u16 minutes_left |

share_mode as the app reads it: 0 = not sharing; bit 0 = the radio uploads over its own Wi-Fi; bit 1 = hand off to the app.
Any non-zero mode means the radio shares by itself, so the phone-key observer stops (no double count). BK_REC parts are
joined by seq (part index 0..parts-1); a record whose joined length is not raw_len_total is dropped and not acked.
kind 0 = packet, published as MSPayload.cpp `packetBody` (origin = the radio's node name, as the firmware sends it);
kind 1 = GPS point, not published (the firmware has no GPS body) but acked. A missing PUBACK ends the round; only what
was acked is sent in BK_ACK, the rest is asked for again after 30 s. Runs while the app is in front, and behind while a drive records (not in Saver); 60 backlog publishes a minute.

Protocol v2 (apps after 0.49.0+81, with firmware 0.4+, `BkInfo.version` 2): the radio journals every packet and pushes
it as LIVE_REC. While the hand-off runs (above), the app publishes each LIVE_REC at QoS 1 with the radio's time (the same JSON the BK_REC of that
seq would give) and BK_ACKs the seqs after the PUBACK (merged into ranges, sent about every 0.5 s or every 32). Behind,
paused, offline or over the 60-a-minute rate it does nothing, so the record goes out later through BK_GET with the same
timestamp. No duplicates: a seq published by one path is only acked by the other, a seq being published is skipped, and
the server's key (observer, obs_ts, hash, path) drops any second copy. LOG_RX is not published in a v2 session; with a v1
radio (0.3 and older) the app publishes LOG_RX live at QoS 0 as before. Stock MeshCore radios never get BK_INFO.

### File transfer (`lib/radio/radio_fx.dart`, `lib/core/msradio/radio_file_transfer.dart`)

Map packs and firmware from the app to the radio, and the radio's packet log from the radio to the app, over the same
BLE companion link. The phone fetches the files over its own internet (`lib/core/msradio/radio_downloads.dart`). Little-endian.

App to radio (`sendNoReply`; FX_DATA frames are written without a link log line):

| Code | Name | Body |
|---|---|---|
| 0xE4 | FX_BEGIN | u8 kind (1 map pack, 2 firmware, 3 log download), u32 total_size, u8 sha256[32] (zeros for a download), u16 chunk_size |
| 0xE5 | FX_DATA | u32 offset, then the bytes. A frame is at most 170 bytes, so the app sends 165 data bytes (chunk_size 165) |
| 0xE6 | FX_END | u8 flags: bit 0 = restart after firmware |
| 0xE7 | FX_ABORT | none |

Radio to app:

| Code | Name | Body |
|---|---|---|
| 0xEC | FX_STATUS | u8 kind, u8 state (0 idle, 1 ready, 2 receiving, 3 verifying, 4 done, 5 error), u32 offset_acked, u32 total, u8 err_code, then an ASCII message (a NUL ends it if present) |
| 0xED | FX_DATA (download) | u32 offset, then the bytes |

Upload (kinds 1 and 2): FX_BEGIN with the file's size and SHA-256; the radio's FX_STATUS (ready or receiving) gives
offset_acked, where the app starts (0 for a new file; resume: an FX_BEGIN with the same size and SHA-256 continues from
offset_acked). The app keeps at most 8 KB unacked beyond offset_acked and the radio sends FX_STATUS about every 4 KB. If
no FX_STATUS comes for 10 s the app sends FX_BEGIN again and carries on from the offset_acked it gets (5 times in a row,
then it gives up with FX_ABORT). A lost frame shows as offset_acked not moving: the window fills, the status times out
and the FX_BEGIN resume rewinds the app to offset_acked. When offset_acked reaches total_size: FX_END (map pack flags 0, firmware flags 1), then FX_STATUS verifying and
done; error (state 5) shows the radio's message. After FX_END with restart, a verifying status followed by silence (the
radio rebooting) counts as sent.

Download (kind 3): FX_BEGIN with size 0 and SHA-256 zeros; FX_STATUS ready gives the log's size in total, then the radio
streams FX_DATA (0xED) from offset 0. A gap (an offset past what arrived) or 10 s without a frame aborts (FX_ABORT) and
starts again from 0, up to 5 times; frames left from an aborted round are ignored until the new round's ready status. A
log of size 0 is reported as empty. The app shares the file as `meshsonar-radio-log-YYYYMMDD-HHMM.bin`.

Cancel sends FX_ABORT. One transfer at a time; the backlog hand-off (`RadioBacklogPuller.setPaused`) stops its BK_GET
rounds while one runs and starts again after it.

What the app downloads (every file checked against size and SHA-256 before it is sent):

* Map packs: `https://meshsonar.com/firmware/maps/index.txt` (the radio's own list, meshsonar-firmware
  `docs/map-packs.md`), one region a line, `slug|name|lat|lon|west|south|east|north|size|sha256|file`; the pack is
  `/firmware/maps/<file>`. The suggested pack is the region whose box holds the phone (smallest box wins), else the
  nearest; the list is nearest first (A to Z without a position). The radio's current pack is shown when it is paired over
  Wi-Fi (`GET /maps`), otherwise "Unknown".
* Firmware: `https://meshsonar.com/firmware/<slug>/stable.json`, slug = the MeshSonar board id with `-` for `_`
  (`heltec_v4_touch` -> `heltec-v4-touch`, `heltec_v4_r8_touch` -> `heltec-v4-r8-touch`). The board id comes from Wi-Fi
  `/info` when paired, else from DEVICE_INFO's manufacturer (`Heltec V4 R8 TFT` -> R8, other `Heltec V4...` -> V4). The feed
  is checked as MSOta.cpp checks it (version, https url, 64-hex sha256, size) plus `min_version` and `board`.

The radio page shows the two ways side by side: "Over Bluetooth (uses this phone's internet)" (this) and "Over Wi-Fi"
(WEB_OPEN, unchanged).

## 19. Message history of a MeshSonar radio (`lib/radio/radio_history.dart`, `lib/chat/radio_history_book.dart`)

MeshSonar Firmware 2.4.0 and later (`servesHistory`, from DEVICE_INFO `...-ms<ver>`). The frames are described in the firmware
repository, `docs/message-history.md`: `MSG_GET` 0xF0 and `MSG_READ` 0xF1 from the app, `MSG_REC` 0xF8, `MSG_DONE` 0xF9 and
`MSG_CHANGED` 0xFA from the radio. Sent with `sendNoReply`, answered as pushes on `rawPushes`. The normal queue (6.3) is read
first and is unchanged, so every other radio works as before.

`RadioHistorySync`, one per link (`RadioSessionChatAdapter.startHistory`):

- starts when the first drain of the link has finished and the channel slots were read; sends nothing while a drain runs or a
  direct message waits for its confirmation;
- `MSG_GET` from the saved place, 8 records a page, until `more` = 0. `sent` in `MSG_DONE` tells how many records the page had: when
  one was lost the page is asked for again, later in smaller pages. No answer in 6 s: asked again, then after 30 s;
- `MSG_CHANGED`: reads again from that record, 1.2 s later, so several become one request;
- another `store_id`: the radio's history file is new, so it is read from the start;
- `MSG_READ` 1.2 s after a chat was read on the phone, and at connect for chats read while disconnected.

`ChatHistoryBook` puts the records into the chat store. The place (`radio_history:<radio key>` in the chat settings) is saved in the
same transaction as the messages. The place goes back to the oldest direct message typed on the radio that is not delivered or
failed yet.

| Record | What happens |
|---|---|
| Received, already on the phone (same chat, sender time and text) | Moves to the radio's receive time when it waited on the radio, or reached the phone more than a minute later. Not when flag bit 3 (clock not trusted) is set. |
| Received, not on the phone | Added, once. Alerts like any waiting message, unless it was read on the radio or is over a day old. Never added: a message deleted on the phone, #wardriving, MeshTrack's own messages, a channel whose key the phone does not have (`key` holds a hash of it). From a blocked sender: added as read, no alert. |
| Sent by this phone | Matched; its time never changes. A confirmation the phone missed counts. |
| Sent by another app through this radio | Added as your own message. |
| Typed on the radio | Added as your own message (`on_radio`). The radio sends and retries it: it never enters the outbox. |

The first time a radio's history is read (new phone, reinstall) nothing alerts, and only the last 24 hours can be unread. Chat
database v9 adds `messages.history_id`, `filed` (0 phone time, 1 waited on the radio, 2 the radio's time) and `on_radio`.
