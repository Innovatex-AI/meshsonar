# MeshSonar features and behaviour rules

Every screen and every user-visible rule, kept up to date with the code (current: 0.48.0, build 78), with the numbers the code uses. Widget keys are given where
tests rely on them (`Key('…')`), because a port's UI tests can reuse the same names.

```mermaid
flowchart LR
  FIRST[First-run intro] --> SHELL
  subgraph SHELL[Home shell — bottom tabs]
    DRIVE[Drive] --- DRIVES[Drives] --- SETTINGS[Settings]
  end
  DRIVE --> CONNECT[Connect a radio]
  DRIVE --> LOG[Ping log]
  DRIVE --> REPORT[Drive report]
  LOG --> PING[Ping detail sheet]
  LOG --> REP[Repeater detail sheet]
  PING --> REP
  DRIVES --> DETAIL[Drive detail]
  DRIVES --> REPORT
  DETAIL --> LOG
  DETAIL --> REPORT
  SETTINGS --> ABOUT[About]
  SETTINGS --> FIRST
```

## Alerts: notifications, banners, reconnect (M3, wave 2C)

Files: `alerts/*`, `platform/local_notifications*.dart`, `ui/settings/notifications_section.dart`, `ui/alerts/*`. All local: the app
builds an alert from a message its radio handed over; no server, no remote push, nothing leaves the phone.

* **What alerts:** an incoming message that `ChatService` marked `notify` (so: not a blocked contact, not muted, not "mentions only"
  without a mention). The wardrive (system) channel never alerts. Own messages never alert.
* **In front:** a banner at the top of the app (tap opens that conversation), no OS notification, none for the conversation on screen.
  **Not in front:** an OS notification per conversation (one slot per conversation, so a new message replaces the old banner and says
  "3 new messages"; iOS groups by thread). Tapping it opens the Chat tab with that conversation. The app icon badge is the number of
  conversations with unread messages. Reading a conversation removes its notification.
* **Privacy default:** the text is hidden ("New message" under the conversation name) because a lock screen is public; Settings >
  Notifications > Show message text in alerts turns it on.
* **Permission:** never asked at launch. Our own explanation comes first ("Get an alert when a message arrives?"), then the system
  prompt, at the first message sent / first channel joined (the chat UI calls `offerAlertsAfterFirstAction`) or from the Settings switch.
  "Not now" is remembered and not repeated on every send.
* **Settings > Notifications:** master switch, sound, vibrate (Android), message text, quiet hours (alerts keep arriving, silently),
  per-conversation mode (all / only when mentioned / mute 1 h, 8 h, 24 h, until turned back on), a test notification, and honest states:
  not allowed yet, blocked in iOS Settings (with a button there), restricted, "You will not get messages while your radio is not
  connected", and "iOS can pause MeshSonar when it is not in front, so alerts are not guaranteed". Never time-sensitive: Focus and Do Not
  Disturb apply as the person set them.
* **After the app was closed:** the auto-connect radio (the starred one under [Saved radios](#saved-radios)) is reconnected within
  about a second of a start or of coming back to the front, with a strip "Reconnecting to <radio>…" and a Reconnect button if it gave
  up after about two minutes (1, 3, 6, 10, 15, 20, 30, 30 s). **Settings > Radio > Auto-connect** decides when: **Always** (default, at
  launch and on every return to the front), **At launch only** (the launch retries run; a return to the front does nothing) or **Off**
  (never by itself; tap a radio to connect). Switching to Off stops a running try and clears a "Could not reach" line, so the strip
  never nags. The Reconnect button always works (you asked). Disconnecting or handing the radio to another app on purpose holds
  auto-connect (the radio stays saved) until your next connect. **Mid-drive reconnect is not governed by the setting**: while driving,
  a dropped radio is always reconnected (`AppState._reconnectRadio`).
* **Radio queue warning:** the radio keeps about 16 waiting messages. A drain that finds 12 or more shows a warning on every tab; at 16 it
  says some may have been dropped.
* **What is NOT claimed:** delivery while MeshSonar is in the background or closed. Whether iOS keeps the link is the open spike S1
  (`docs/BACKGROUND_BLE_SPIKE.md`); experiments (wake keeper, other Bluetooth engine) sit in Settings > Diagnostics > Background Bluetooth
  test with a log that survives the app being closed.
* **Android:** foreground service of type connectedDevice with a quiet "Connected to <radio>" notification while a radio is connected.
  Written but not compiled (no Android toolchain on the build Mac).

## App shell: five tabs

Files: `ui/shell/*`. Tabs `Chats | Contacts | Map | Tools | Settings` (build 83, laid out like a MeshCore companion app): a
bottom bar on phones, a navigation rail from 700 dp wide (iPad, phones in landscape). The last open tab is remembered
(`ui_prefs.json` `last_tab`, by name, never by position). **A fresh install opens on Chats.** The Map screen is still built at
launch behind it, so the drive engine and map are ready. Tapping the open tab again returns it to its first page. System Back on
Contacts, Map, Tools or Settings goes to Chats; Back on Chats leaves the app (Android).

| Tab | Holds |
|---|---|
| Chats | Chats \| Channels through the `ChatTabHost` seam (see Contacts and direct messages, below). The New button starts a chat. Without a chat store: "Messages arrive here once you connect a radio". Unread badge on the tab icon (the only tab with a count badge). |
| Contacts | People \| Nodes (`ChatTab(kind: ChatTabKind.contacts)`). Nodes is the radio's own network (More > Radio until build 83): the radio card, nodes heard nearby, and the repeaters, rooms and sensors in its contacts with Trace, Discover, Rx log and Adverts. `ShellController.openMore(MoreItem.radio)` opens it. |
| Map | The coverage map and the drive controls (the Drive tab until build 83). Start drive is the big button. The tab runs behind the translucent, blurred tab bar (opaque under Reduce Transparency); `ShellController.immersive` hides the bar, the rail and the mini drive bar while the Drive panel is collapsed to its pill. |
| Tools | One list (`ui/shell/tools_tab.dart`, `tools-list`) in three groups. **Coverage:** Drives (the drive list, reports and progress), Planner (the Master Planner, below), Network explorer (the site in the app, below). **Radio tools:** Trace path, Discover nearby, Adverts, Rx log, Noise floor, Telemetry ("Needs your radio" when none is connected). **Community:** Observers (only when the server offers radio proof), Leaderboard, Set up a repeater observer. Planner and Network explorer are full-screen pages (`AppTab.plan`, `AppTab.network`, not on the bar) with a back button to Tools. Pages open inside the tab (own Navigator), so the bars stay. |
| Settings | The Settings list (section "Settings", below). Help (How it works, Method, Colour legend, Report a problem, My reports) is Settings > About > Help. |

Old tab names: Drive = Map; Network (was Analyze, Region) = Tools > Network explorer; Plan = Tools > Planner; More > Drives = Tools > Drives; More > Radio = Contacts > Nodes (its setup rows are in Settings > Radio); More = Settings. `HomeShell(legacyTab: n)` maps the old indexes 0..4 (`LegacyTab.fromIndex`).

**Mini drive bar** (`ui/shell/mini_drive_bar.dart`): while a drive runs, a 56 dp opaque bar above the tab bar on every tab
except Drive (which is the drive screen) and never while Drive is immersive. Status dot, one hero for the last ping ("2 heard",
"No echo", "No pings yet", or the radio problem), elapsed time (tabular) and **Stop** (44 dp, trailing, same confirm as the
Stop drive button). Tapping the body opens the Drive tab. Pause pings lives in the Drive controls only. The bar's text stops
growing at 1.6x; screen readers get one sentence ("Drive in progress, 2 repeaters heard last ping, 18 minutes") plus the
separate Stop button.

Shared states: `ui/state_widgets.dart` has `LoadingState` (a spinner that gives up after a timeout and becomes an
`ErrorState` with Try again) and `ErrorState`; `EmptyState` is in `ui/widgets.dart`.

## Network tab: the site in the app (build 71)

Files: `ui/shell/network_tab.dart`, `ui/network/network_header.dart`, `network_sections.dart`, `network_search.dart`,
`core/network_request.dart`, and one folder per section under `ui/network/`.

**Header, one 48 pt line:** the region name (tap = region switcher; ellipsized first when the line is tight), the pulse chip
(`GET /v1/pulse`: Normal, Unusual with the top event, No packet feed; hidden while the server has none, on an error or on an
offline copy; on a narrow phone it collapses to its coloured dot before the buttons ever shrink), a search button (nodes, keys,
packets, observers, regions) and one overflow menu: **Share link** (the site's address of the shown section) and **Export region
report**. Every control is a 44 pt target. No second bar at the bottom: the only bottom bar is the app's tab bar.

**Section strip, 44 pt, scrolls sideways:** Live · Packets · Nodes · Channels · Observers · Analytics · Tools. The tab opens on
**Live** (build 72: the Home section was removed; its summary line is gone, the Live panel header shows observers online and the
packet count, and its Findings and Overview are the first two rows of Analytics). The shown section is underlined and scrolled
into view. Only the shown section is built, so a hidden one never polls or holds a live stream.

| Section | What it is | Site twin |
|---|---|---|
| Live | The live packet map with replay. ONE panel on the map (see "Panels on a map"): its header shows status and the packet count; open, it holds the scrubber, speed, filters and the feed. A drawn packet is a second, closable panel. | `/live` (the region home `/`, `/now` and `/pulse` open Live too, `/pulse` with the pulse sheet); one packet: `/map?panel=live&packet=<hash>&t=<time>` |
| Packets | `/v1/packets` grouped by hash with expandable observations, filters and the filter language, saved filters, My radio, Decode a packet; a packet opens its page (decoded fields, path with hop confidence, who heard it, byte inspector). A region with no packet feed says so in a plain card. The old Live list sub-view is gone (Live is its own section). | `/packets`, `/packets/<hash>` |
| Nodes | The node directory, every role, with role / status / last-heard chips, search, My nodes, favourites first. A node opens its page (one look for every node: status, SNR trend and 30-day card under one header, neighbours, heard by, Your drives and drive reach when it has a position). | `/nodes`, `/nodes/<key>` |
| Channels | Native: the channel list (private channels shown but not openable), a reader (newest at the bottom, polls every 20 s only while visible and in front, "N new" pill, older pages), message search (2+ characters) and Report a message. | `/channels`, `/channels/<id>` |
| Observers | The observer list (it was a sub-view of Nodes); an observer opens its page. | `/observers`, `/observers/<id>` |
| Analytics | First two rows, native, for a region (build 72; they were the Home section): **Findings** ("What changed", "What needs attention") and **Region overview**; each opens in place inside the section with a back arrow to the list (app links `/analytics/findings`, `/analytics/region-overview`). Then the site's Analytics tabs as a list; each opens the site page inside the app (below). **Native since build 88** (`insights_pages.dart`, replacing the site row of the same slug): RF / Signal (`/v1/insights/signal`, 24 h or 7 d), RF Health (`/v1/insights/rf-health`), Node counts (`/v1/insights/nodes`), Roles (`/v1/insights/roles`) and Clock Health (`/v1/insights/clocks?limit=50`); phone-first layout (one column, wrapping figures, bars), pull to refresh, offline and not-live states, partial-data reasons shown. They replace the seven old Insights screens (Analysis, RF, Growth, Reports, Stats, Silent repeaters, Wardrive share). | `/analytics/<slug>` |
| Tools | Native: **Path Inspector** (hop prefixes to the routes they most likely stand for), **Trace Viewer** (recent traces, SNR per hop, who heard it; a trace run on your radio opens here too), **Prefix Tool** (is a hash prefix free), Decode a packet. Site pages in the app: Scope Audit, Compare observers, Region definition, Status. Radio tools (Trace path, Discover, Adverts, Rx log, Noise floor, Telemetry), each listed once. | `/tools/*`, `/scope-audit`, `/observers/compare`, `/status`, `/analytics/prefix-tool` |

**Site pages inside the app** (`ui/network/analytics/site_page_view.dart`): a web view on `https://…meshsonar.com` only, opened
with `embed=1` so the site's own bars are hidden; any other link goes to the system browser; a node, packet, observer or channel
link inside the page opens the app's native screen; loading, "Can't reach MeshSonar" with Try again, and Open in browser. No
cookies, tokens or script channel are passed in.

**All regions** (first entry of the region switcher; for the session only): the header says "All regions" and the strip shows
only the sections that need no region: **Regions · Channels · Analytics · Tools**, all on the hub. It opens on Regions (site twin `/regions`), which has the network summary,
a global search field, "Back to <your region>", **Busiest regions, last 10 minutes** (`GET /v1/regions/busy`: name, code,
packets per minute; loads when shown, no polling; says so when offline, on an error with Try again, or when no region had
packets) and Every region (the comparison list). A busiest-regions row opens that region's Live section and makes it the viewed
region, saved like any pick in the switcher. There is no world live map on the phone (battery and data).

**No region yet** (a fresh install opens here before the region list has loaded): never a blank; "Loading regions", "You are
offline" with Try again, "The region list did not load" with Try again, or "No region to show yet" with Choose a region. With a
list and no GPS fix or pick, the nearest or default region shows.

**Links** (`NetworkRequest`, pure Dart): every site route above parses from `https://meshsonar.com/...`,
`https://<region>.meshsonar.com/...` and `meshsonar://network/...`, and serialises back to the same address (Share link). The
retired `/insights?tab=` and `/analysis` open their Analytics twin; `/repeaters/<key>` opens the node. Section names from before
build 71 (`now`, `map`, `insights`) and build 71's `home` still resolve (`NetworkSection.byName`: `now` and `home` are Live).

### Panels on a map (build 71, `ui/design/map_panel.dart`)

One panel kind on every map (Live, Drive, Plan), twin of the site's float panel:

1. Bottom-anchored, directly above the tab bar. Only the person moves it; a connection or data event never does, and neither does the
   car moving (build 76: the speed-driven collapse of the Drive panel, the inspector's "Open when stopped" lock and its 12 s auto-clear were removed).
2. The header is always visible and at least 44 pt: grabber, title, one status or count, chevron. Collapsed = header only.
3. Tap the header or drag it to toggle. Same state names everywhere: Collapsed, Open (at most 60 % of the height), Full only
   for the work panels (Planner, Drive stats).
4. Never modal: nothing dims, the map under it pans and zooms.
5. One open panel per map.
6. Starts collapsed on a phone; the open state is remembered per panel.
7. Connection wording and icon come from one helper (`ui/drive/radio_link_status.dart`) on every surface.
8. Count badges only on the Chat tab; a panel header shows a status or a count of its own content.
9. Forms (filters, settings, pickers) stay modal sheets.

On the Drive map the inspector, **Layers** (with the coverage timeline), the **legend** (a tap on the legend chip), a tapped
observer and stacked repeaters are panels in one slot above the Drive panel: a tap on empty map or the panel's X closes them (a
back gesture does not, they are not pages). "What do the symbols mean?" inside Layers still opens the full legend as a sheet.


## Plan tab: the Master Planner (0.38)

Files: `ui/shell/plan_tab.dart` (root = the Planner), `ui/plan/planner_screen.dart`, `planner_sheet.dart`, `plan_modes.dart`, `node_list.dart`,
`plan_share.dart`, `saved_plans.dart`, `ui/plan/modes/*`; logic in `core/plan/*` (docs/ARCHITECTURE.md 1.3). Spec and build plan:
meshsonar-infra `docs/planning/plan-tab-master-planner-2026-11-15.md` and `build-0.38-final-plan-2026-11-15.md`. The old Link, Painter, Airtime, Presets
and Coverage-check screens are gone (the website keeps airtime and presets).

- **Shape.** One full-screen map (the same `CoverageMap` engine as Drive) with a bottom sheet (`PlannerSheet`, built on `design/sheet_detents.dart`: **Dock / Medium / Full**,
  drag with velocity snap, VoiceOver adjustable, Reduce Motion, 760 dp reading column on iPad; the Drive panel files are untouched) and the mode bar
  **My spot · Link · Coverage · Find sites · Where to drive** (five equal segments; a scrolling chip row at 1.35x text and up). Keys: `planner`, `planner-map`, `planner-sheet`,
  `planner-mode-<reach|link|coverage|findSites|whereToDrive>`. All modes act on one **Plan** (`PlanController`).
- **The Plan** (Plan JSON v1, `core/plan/plan_model.dart`): `v, id, name, region?, radio, clutter, goal, receiverM?, createdAt, updatedAt, nodes[]`, at most **30 nodes**.
  A node is `planned`, `installed` or `existing` (a network repeater, with its `existingKey`) plus a separate `mine` flag (resolved from your claimed radios; an ended
  claim un-marks it), with optional name, `heightM`, `txDbm`, `gainDbi`, `cableLossDb`, `mount` (ground 6 m, tree 15 m, building 10 m), `role` (repeater or handheld) and `approx`.
  The **radio is part of the plan** (frequency, bandwidth, SF, CR from the region's preset, or MeshCore US/Canada 910.525/62.5/SF7/CR5, or EU/UK narrow 869.618/62.5/SF8/CR8);
  nothing is hard-coded to 910.525 / SF7. Canopy and loss per km are labelled **Estimate**. The plan is autosaved on the phone (one `<id>.plan.json` per plan, 600 ms after the last edit)
  and reopens next time; edits have undo/redo (50 steps; a drag is one step).
- **Edit the map.** Long-press drops a pin ("Site N", with an Undo toast); long-press a plan node and drag to move it (one undo step), or "Move on the map" (crosshair + Set here) for VoiceOver;
  the node editor (name, status, role, mine, mount, height / power / gain / cable sliders, position, delete with Undo); the existing-node picker (your claimed radios first, then the region
  roster and network list within 80 km of the map centre, nearest first, search). A phone fix gives one-tap "Coverage from my location". Plan menu: Rename, Radio and clutter, Open a saved plan,
  New plan, Undo, Redo, Share or export, Import.
- **My spot** (job: "can I reach the mesh from here"; Planner round 6, `ui/plan/modes/reach_mode.dart`, `height_chart.dart`; the website's My spot tool). `POST plan-reach` from the phone's position when location is allowed
  and known, else a spot picked by pressing and holding the map (or "Use the middle of the map"); antenna height chips 5 / 15 / 25 / 35 / 60 ft (default 15). Shows the server's headline, the counts (clear / good day / blocked / heard by drivers near here),
  "Try it at N ft", the repeaters best first (distance and compass direction, **Clear / Good day / Blocked** with the margin in dB, "heard here N×, best X dB (SNR)" from drives within 600 m), rays from the spot to each repeater on the map in the verdict colours,
  and for the row picked the **height chart** (margin against antenna height 5-100 ft, green band above 0 dB, amber band 0 to -10 dB; a tap on a height sets it) with **See the terrain between** (adds both, opens Link on the pair) and **Add both to my plan** (with Undo).
  Answers with `pending` repeaters are asked once more after about 1.5 s. The place is sent rounded to about 10 m, with no name or identifier; nothing joins the plan until the person asks.
- **Link** (job: "will A hear B"; `ui/plan/modes/link_mode.dart`, `profile_chart.dart`). When plan-link answers `heights` (round 6), the height chart for the lower end sits under the profile; a tap on a height sets that end's antenna there (Undo). Ends from the plan or the network (tap a node to make it an end, swap A/B). Verdict **Works / Marginal / Unlikely
  (Estimate)** after a **10 dB fade margin**, shown with icon, words and the same colour as the line on the map; direction Down (A to B) / Up / Both; receiver height (the plan's `receiverM`, disabled when both
  ends are fixed); **"Raise X by N m"** on the lower antenna with one-tap apply and Undo (beyond 300 m it says to use a relay); the **blocking ridge** on the chart and as a map target; the profile chart
  (ground with earth curve, line of sight, first Fresnel zone and its 60 % edge, masts) with a **scrubbing crosshair** (readout at the finger, also under the chart at large text, drawn on the map; VoiceOver swipe up/down);
  **measured next to predicted** (packets heard, mean SNR, last date, drive cells near each end), with a flag when the model and the measurements disagree; **calibration confidence** ("Confidence: Measured (heard 41 times ...)" or
  "Estimate. Nothing measured between these two yet"); the **relay finder** (when the link is not Works: top 3, dual line of sight first, drawn R1-R3, one tap adds a planned "Relay N");
  **Move X to the highest ground within 500 m** (planned ends only, with Undo); a 12-term plain-words glossary. Answers come from `POST plan-link`; offline or on a server without it the stored answer is served,
  else score-link plus the on-phone model (`localPlanLink`) says "Worked out on this phone", and with nothing at all the last profile seen for the same two points is re-judged. Never a fake number: the error says so and offers a retry.
- **Coverage** (job: "what would a repeater here cover"; `coverage_mode.dart`, `footprint_field.dart`, `footprint_layer.dart`). Footprint per node from `POST plan-verify` with the plan's radio, clutter, the node's height / power / gain and the receiver (falls back to the live
  `/api/cmh/coverage` painter when the server has no plan-verify). Received power is kept per cell, so **minimum SNR, opacity and a new SF/bandwidth redraw with no new request**; frequency, height, power, gain, mount, clutter or receiver changes make that site stale ("Estimate again").
  Map layer coloured by signal or by "sites that reach it", legend, union of footprints. Per-site stats (area, bands, new area vs today's coverage, people only where census exists and it says so otherwise, longest predicted link, links to live repeaters, confidence, "our drives near it"),
  a whole-plan card (area together, reached by two or more, existing vs added), **"how many repeaters see this spot"** (long-press while checking, or the map centre), the **link matrix** for up to 10 nodes (45 pairs, drawn by verdict, expandable) with **node classes critical / backbone / redundant / marginal**,
  mount presets with real heights (Pole 6 m, Treetop 15 m, Rooftop 10 m) and receiver presets (Handheld 1.5 m, Car roof 1.8 m, Rooftop 6 m). A dragged node re-estimates after 1.5 s (a plan-wide change offers "Estimate again"; at most 10 nodes are run, one after another).
  The **verify loop**: for an installed node the prediction is compared with the measured cells of the region (`compareVerifyWithMeasured`; needs 5 cells, otherwise "not enough data"; a planned node explains how the loop starts).
- **Find sites** (job: "where should I put one"; `find_sites_mode.dart`, `wizard.dart`). Goal chips Coverage / Links / Redundancy / Best overall; `POST plan-suggest` on the visible view returns up to 20 ranked pins, each with a plain reason, mount and height, score, the stage-1 Estimate (new area, people, links with tier),
  redundancy gain and dead-zone drives. **Verify top 5** runs `plan-verify` once per site, one after the other ("Model (Verify): X covered, +Y new ..."); a failure shows its reason with "Verify again" for that site only. Add to plan (or tap the pin; the row then says "In the plan"). **Navigate** (Apple Maps) and **Show on the Drive map** per result and for all.
  "Preparing this region" is shown while the server builds the candidate table for a region (re-checked every 20 s while the mode is open, with the server's progress "Step N of M: ..." and a bar when it sends one). **Guide me** wizard: a Personal - Balanced - Mesh slider, a ZIP or address looked up **on the phone** (`PlatformPlaceFinder`, method channel `app.meshsonar/geocoder`, Apple's CLGeocoder; the address never goes to MeshSonar), or touch-and-hold / "Use my location" on the map;
  the point is **rounded to 2 decimals (about 1 km) the moment it is picked** and the search box is built from the rounded point. Two lists: **For your coverage** (`C1...`) and **To extend the mesh** (`M1...`). Hidden-position repeaters (U+1F6AB, `position_public` false) never become candidates (the server guarantees it; the phone also drops candidates near a marked repeater).
- **Where to drive** (`WhereToDriveMode`) hosts the existing `DriveNextCard` unchanged and adds "Show on the Drive map" (opens the Drive tab with the targets drawn).
- **Save, share, export, import** (`plan_share.dart`, `core/plan/plan_export.dart`, `saved_plans.dart`). *Share:* a link `https://meshsonar.com/share/plan#<code>` (zlib deflate + base64url of Plan JSON v1 in the URL **fragment**, which a browser never sends to a server; code limit 16 KB, inflated limit 64 KB). **`mine` and `installed` positions are rounded to 2 decimals (about 1 km) and marked `approx`**,
  the share sheet says how many, and an **Exact positions** switch turns the rounding off for the link and the files; the sharer's `mine` flag and edit time never travel. *Export:* KML 2.2, GeoJSON (RFC 7946) and MeshCore setup commands per repeater you own or planned (`set name`, `lat`, `lon`, `radio f,bw,sf,cr`, `tx` only when the node has its own power, `txdelay` by height as an estimate, `advert`), each line validated by the repeater-admin `SettingDef`s (the firmware ranges); network repeaters that are not yours are never exported as commands.
  *Import:* a plan link (https or `meshsonar://`), a bare code, a Plan JSON file, a MeshCore contacts JSON (meshcore-cli object keyed by key, or an array), map.meshcore.io nodes or `network-repeaters` rows (no position, (0,0), the U+1F6AB mark and sensors are skipped with counts; contacts become `existing` nodes, `mine` when the key is one of your active claims). A shared plan opens as a new saved plan with a fresh id. *Saved plans:* open, rename, duplicate, delete (the open plan is never deleted from under you).
- **Opening a shared plan (J8): universal links and the custom scheme (build 66).** Tapping `https://meshsonar.com/share/plan#<code>` in Messages or Mail opens the app straight on the Planner (Associated Domains `applinks:meshsonar.com` in `ios/Runner/Runner.entitlements`, enabled on the App ID; the site serves the AASA file for `/share/plan`). `meshsonar://plan#<code>` also works. Both reach the same plan inbox through `app_links` (`FlutterDeepLinkingEnabled` stays false so `app_links` gets every link) from a cold start and a running app, and the web page `/share/plan` still shows the plan with an "Open in MeshSonar" button. Pasting any of the forms above into Import works anywhere. Android has no intent filter yet.
- **States and accessibility (every mode).** Loading, empty, error (refused vs unreachable, with retry), stale, offline ("saved result from ...") and on-phone notes each have an icon and words; headers are semantic headers; targets are 44 pt (`Hit`); haptics only through `AppHaptics`; Dynamic Type to AX3 has no-overflow tests on every new screen; built only from the design kit (`state_views`, `SliderTile`, `InfoTile`, `AppSymbols`, `showAppSheet`). Estimates are always labelled **Estimate**; measured numbers say **Measured**.

### One node object, one action set (0.38)
`ui/nodes/node_ref.dart` (`NodeRef(key, name, kind, lat, lon, source)`) and `node_actions.dart` (`nodeActions` and `NodeActionBar`). Every node surface (the map repeater and observer sheets, the Drive `RepeaterDetailSheet`, the region `RepeaterDetailScreen`, the contact profile; `ContactRef` is a thin adapter) builds its actions from one rule, in this order, only the valid ones per kind:
**Plan from here** (new plan + coverage run) · **Add to plan** · **Link to...** (Link mode with A set) · **Ping** (Trace with the node as the last hop; repeaters and rooms) · **Open page** · **Claim** · **Admin** (dimmed with the reason when the radio cannot do it; "Administer room" for rooms).
People (companions) get Link to... only (a person moves); sensors and observers are sites. A node whose position is hidden (U+1F6AB in the name, an observer without a published position, no usable position) has no `planSeed`, so no plan action can ever carry private coordinates. Keys: `node-actions`, `node-action-<id>`, `node-actions-reason`.

### Cross-feature flows (0.38, tested in `test/flows/`)
J1 a repeater anywhere to Plan from here / Link to... · J2 a contact to Link to... · J3 a chat message containing coordinates (decimal lat,lon with 3+ decimals, or `geo:`; (0,0) and hidden ignored) gets two chips under the bubble, "Open in Planner" and "Open on map" · J4 a Find-sites result or plan node to Navigate and onto the Drive map as targets · J5 the Where-to-drive card lives in Plan mode and opens the Drive map with targets · J6 plan nodes become `mine` from your claimed radios (`my-radios`) · J7 the verify loop after an install (measured vs predicted) · J8 a shared plan opens through the custom scheme or paste import (above). Not built: sharing a whole plan in a chat message (a mesh message cannot carry it) and alerts to map.
The Drive map shows plan nodes and targets as a layer (`plan`, off by default, on only while something is drawn, never remembered); a plan-node tap there opens a small sheet with Navigate and "Remove plan from map".

## Observer and MQTT feeds (Settings > Observer, 0.38)

Files: `ui/settings/observer_section.dart`, `core/mqtt_presets.dart`, `assets/mqtt/mqtt-presets.json`, engine `lib/core/mqtt/*` (docs/ARCHITECTURE.md 1.4, docs/PROTOCOL.md 14). Vocabulary (checked by a test): **Radio** (the connected device), **Observer** (this phone sharing public packets), **Share with MeshSonar** (the master switch), **MQTT feed** (an outside site you feed), **Plan**, **Node**, **Link**, **Estimate**, **Measured**.

- **One observer story.** The phone is an observer whenever a radio is connected and the app is running, ON by default, one opt-out; no Home observer, no Drive observer mode (see Privacy & data sharing, "Observer everywhere"). More has an **Observer** row (status line) that opens Settings > Observer; "Become an observer" is now **Set up a repeater observer** (the guide for making a repeater report to MeshSonar).
- **Settings > Observer.** (1) **Share with MeshSonar** (`observer-share-toggle`): the same setting and confirm/erase flow as the Privacy row (`telemetry-toggle`); it is shown in both places on purpose. (2) **Observer status**: the status line plus what the server reports (packets it got in 24 h, last check-in) and Refresh; with an approved key and a server that cannot report: "Your server does not report observer status yet". (3) **MQTT feeds (n of 10)**: plain wording of what a feed gets (public packets, your key; never your position or name), one row per feed with status icon + words (**Connected, Connecting, Auth failed, Off, Waiting for radio, Radio can't sign, Paused in background, Not allowed, Error**), packets sent in 24 h, the last error, an on/off switch; **Add a feed** (disabled with the reason at 10).
- **Preset picker.** Search (name, host, region), groups Popular / US regional / Outside the US, "Already in your feeds", loading / error (Try again) / empty (Add a custom feed) / offline source line. The list is the bundled `assets/mqtt/mqtt-presets.json` (35 presets, **all OFF**, no credentials, no plain-tcp brokers), refreshed from `GET /api/cmh/mqtt-presets` when the picker opens and the cached copy is older than 6 h (ETag; an empty server list never replaces a good one). Turning a feed on is one tap, with no confirm or caution text; an old preset file that still carries `needsOperatorOk` / `caution` is read and those keys are ignored.
- **Feed sheet.** Name, path, airport code (default = the region's code and follows the region; the field asks for the nearest airport code when the phone has no 3-letter region), and for Custom: host, port, TLS, sign-in **Radio-signed / Password / None**, token audience, username, password. **Passwords live only in the Keychain** (`mqtt.<slotId>`, never in `settings.json`). **Test** connects, publishes ONE status message and disconnects (it uses the form's unsaved values and saves nothing). Save; Delete asks, then removes the feed and its Keychain entry. A password-only change restarts a running feed so it logs in at once.
- **What a feed gets** (also on the "What MeshSonar shares" page): public packets only (ADVERTs, paths, traces, and Public / `#name` channel packets), the same set MeshSonar's own feed gets; the observer name `MeshSonar <first 8 hex of the key>`; **never** your position, your name, private channels, direct messages or any other private packet type. Radio-signed sign-in needs a radio whose firmware can sign; otherwise the feed shows "Radio can't sign" and MeshSonar's own HTTPS feed is unaffected.
- **Never our own traffic (build 67, WS-OUT 4).** Echoes of this phone's own pings (public or not) and every packet on the drive channel (the System channel the pings use, a # channel) never reach a feed; only packets this phone overheard do. A drive on Public is not dropped wholesale; its own echoes still are.
- **Online / offline (build 67, WS-OUT 7).** Status `online` on connect and every 5 minutes; `offline` when a live feed stops on purpose (turned off, sharing off, radio gone, settings changed); the same `offline` is the connection's MQTT last will, so the site hears it when the link is lost. One topic and one retain rule for all three: retained only for a preset that allows it. Test sets no will.
- **Client id (build 67, WS-OUT 8).** `ms` + 8 key hex + 6 slot hex + 4 hex random per install (Keychain `meshsonar.mqtt_client_id`), so a site sees the same client across launches; 20 characters (Test 21).
- **MeshSonar's own server is not a feed (build 67, WS-OUT 9).** A host of `mqtt.meshsonar.com` (any case, port, scheme or trailing dot) is refused under the Host field; a preset naming it is never offered; a slot already saved with it is kept but shows **Not allowed** with the reason and never connects (Share with MeshSonar already sends those packets, so it would count them twice).
- **Background.** A live connection keeps publishing while the process runs; a connection lost in the background is not retried until the app is in the foreground ("Paused in background"). The app never claims or attempts background service it cannot deliver; there is no background location.

## MeshTrack: friends on the map (build 67)

Files: core `lib/core/meshtrack/` (API.md there), wiring `lib/app/meshtrack_wiring.dart`, UI `lib/ui/meshtrack/`, Drive panel row, Dock button and toasts in `ui/drive/panel/panel_meshtrack.dart`, Chats card `ui/meshtrack/meshtrack_entry.dart`, map layer `ui/map/layers/friends_layer.dart`, settings `ui/settings/meshtrack_section.dart`. Wire format, rates and privacy gates: docs/PROTOCOL.md 15. Flag `AppFlags.meshTrack` (`MESHSONAR_MESHTRACK`, on in build 67; off hides the panel row, Dock button, Chats card, layer, settings section and channel-detail rows). Vocabulary (checked by the copy tests): MeshTrack, group, share / sharing, position, last heard, meet-up point, Where are you?; never "APRS", "beacon", "slot", "hops", "flood" or "hash". People flows U1-U7 (plan section 5.0) are tested end to end in `test/flows/meshtrack_people_test.dart`.

- **What it is.** Friends who share one **group** (a private MeshCore channel) see each other on the Drive map. Positions go only over that channel, encrypted with its key; nothing goes to MeshSonar's server or to MQTT feeds. Opt-in per group; receiving costs no airtime.
- **Drive panel** (build 69; replaced the map pill). Medium: the MeshTrack row (`mt-panel-row`) by the Antenna / Ping chips: people icon, "MeshTrack", the state line (`mtPanelLine`): "Share your position with friends" (no group), "Connect your radio to share" (no radio), "Not sharing with Family" / "2 groups, not sharing", "2 friends nearby" (heard in the last 30 min), and while sharing the chip words: "Sharing: Family, Club" with an accent dot (long lists shorten to "Family +1"), "Sharing paused: privacy zone", "Sharing paused: loading zones", "Sharing paused: no radio", "Waiting for GPS" (warning dot). Tap opens the Group sheet; with exactly one group a Share switch (`mt-panel-share`) shares in one tap (intro first, the group's last duration, Undo on stop; disabled with no radio or when the group is not on the radio). A "New" tag (`mt-panel-new`, settings `meshtrack.panel_new`) shows from the first drive after the update until MeshTrack is opened once. Dock: a 56 x 52 MeshTrack button (`mt-dock-hit`) in every dock state, tinted with a dot while sharing. `MeshTrackEvents` around the Drive screen shows the toasts "Sam asked where you are" (Send my position), "Stopped sharing: radio disconnected" (Share again) and "the hour is up". Also: a MeshTrack card at the top of Chat > Channels and in the empty Chats list (`mt-chat-card`), New MeshTrack group in the New chat sheet (`add-meshtrack`), and Settings > MeshTrack right after the driving sections.
- **Group sheet** (`showGroupSheet`; a side panel at iPad width 700 pt and over). Groups page: New group, Join, one row per group (name, "3 heard in the last 30 min", **See** and **Share** switches); turning Share on the first time shows the intro once (Got it / Not now; Not now keeps Share off), then **This drive / 1 hour / Until I stop** inline (default This drive). Up to 3 groups share at once (a 4th switch says "Up to 3 groups"); with 2 or more the sheet says "Sharing with 2 groups: updates about every 2 min at highway speed." Turning Share off says "Stopped sharing with Club" with Undo. Group menu: Invite, Share on every drive (default off), Start fresh, Leave (with Undo). People page (row tap): name, last heard, distance and compass point (`Units`), "direct" / "via N repeaters" + SNR, speed when moving, notes (Parked, Stopped sharing, Position jumped, Typed position, From MeshCore-TEAM, Not on the map); row tap centres the Drive map; Message and Where are you? (shows "Asked" for 60 s); header Send my position (one shot, "In a privacy zone" when blocked), Meet here, Invite friends; footer "Anyone with the group link can see positions shared here. To remove someone, start a new group and invite again."
- **New group / Join / Use existing** (`group_setup.dart`). New group: one field prefilled "<radio name>'s crew" (channel-name rules, no leading `#`) -> Create -> **Invite** (large QR, Share link, Done). Join: Scan QR code, or paste the `meshcore://channel/add` link -> "Joined Saturday crew. They show on your map when they share." (See on, Share off). Use a private channel you have: eligible private channels only. Public, `#` and the wardrive channel are refused with plain copy. A full radio says "Not on this radio: it has no room for another channel" with **Make room** (the radio's channel list, where one is removed). The same link opens the official MeshCore app, so stock-app friends join the same way.
- **Start fresh** (cut someone off). A new key under the same name in the same place on the radio; the old group stops (its `MT1 x` goes out under the old key first) and its channel stays on the phone with its history, off the radio; the Invite screen opens with "This is a new group link..." and an Undo. People who are not re-invited are no longer heard or shown.
- **Sharing without a drive.** 1 hour or Until I stop works with no drive: positions come from the phone's location while the app is in front (no background location). When the hour ends, `MT1 x` goes once and Share turns off. This drive ends with the drive.
- **Friends layer** (`friends`, label Friends, group Network, app-only, default on): a pin per friend with initials and a course arrow while moving, a fading trail (30 min / 20 points, no line across a jump), each group's meet-up flag with its label, and my own last sent position as a hollow ring while sharing. Full colour under 5 min, faded 5-15 min, grey 15 min to 2 h, then list only. Long-press on the Drive map: Meet here.
- **Chat stays chat.** Position, request, meet-up and stop messages never become chat (no bubble, notification or unread; not in backup, export or search). The channel detail's **Show position messages** adds a **Position messages** row: a display-only list of the group's MeshTrack updates of the last 24 hours, kept in memory only. Typed positions from people (Plus Code, "lat, lon", `geo:`) stay chat and also make a "typed" pin. Channel detail of a private channel has **Use for MeshTrack** and, for a group, a **MeshTrack group** row that opens the sheet.
- **Settings > MeshTrack** (`meshtrack-groups`, `meshtrack-position`, `meshtrack-rate`, `meshtrack-answer`): Groups; Position friends see: Exact (about 3 m) / Approximate (about 275 m); Update rate: Smart / Low traffic (half as often); Answer "Where are you?" while sharing (on).
- **Ask for location** (contact screen of a person, MT-13; `ask_location_card.dart`, keys `ask-location*`). Asks one person's radio where it is with MeshCore's own telemetry request, so it works with people on any MeshCore app, no group needed. Footer: "Asks Sam's radio where it is. It answers only if they allow it." While asking: "Asking Sam Lee…" with a spinner and **Cancel**. A position: "2.4 km NE of you" (`Units`), "Answered just now", **Open on map** (Drive tab, Friends layer on, the person's pin marked **Asked**; with MeshTrack off in the build a one-off target instead) and Ask again. No position: "Sam Lee did not share a location. They can allow it in their MeshCore app's telemetry settings." No answer in 30 s (45 s when the radio has no route): "No answer from Sam Lee." + "They may be out of range, or their radio may not answer location requests." + **Try again**. Not on the radio, radio busy or no radio are said plainly (no radio: the row is dimmed, "Connect your radio to ask."). Once per 30 s per person ("Ask again in 25 s"); asking a second person right after the first (or after Stats) just goes a few seconds later. The position stays in memory only and is never uploaded or logged: after 2 h the pin and the answer (with Open on map) are gone, and Delete my data forgets it on the map, on the contact screen and in the Telemetry tool / Stats answers. Repeaters and rooms do not get it. Firmware reading, not yet verified on hardware: `docs/protocol/telemetry-location-request.md`. Simulator: Bob answers with a position, Cara without one, Ann never answers.
- **Telemetry history** (Tools > Telemetry, build 87; `lib/radio/tools/telemetry_history.dart`, `telemetry_history_card.dart`, keys `telemetry-history*`). Every good answer (your radio under `self`, contacts by key) keeps battery volts, temperature, humidity and pressure in `telemetry_history.json` beside the UI prefs: 200 points per node, 100 nodes (least recently read dropped), 90 days. Never a position. From the second answer the screen shows a History card: one row per reading kind with the latest value, the range and a sparkline, "N answers since Dec 3", and Clear history. Delete my data clears the file.
- **Radio switch and reinstall.** Group names and keys live in the Keychain, so a second radio or a reinstall gets every group back on connect without asking; a radio without room shows the group as Not on this radio until room is made.
- **Delete my data** clears last-known positions (`meshtrack_last.json`, 24 h), every meet-up point and the group list (the channels stay as chat channels).

## Battery (Settings > Battery, build 70)

Files: profile `lib/core/power_profile.dart` (`PowerSettings`, `PowerProfile`, `PowerCounters`), UI `lib/ui/settings/battery_section.dart`, counters card in `lib/ui/settings/diagnostics_section.dart`, report line `lib/core/drive_report_battery.dart`. Plan: meshsonar-infra `docs/planning/battery-efficiency-plan-2026-11-16.md` §3. Phone-only: the website has no counterpart beyond a Battery paragraph in its help/FAQ.

- **Where.** Settings > Battery, after MeshTrack (search: battery, power, screen on, GPS, compass, low power, ...). One app-wide profile saved in `power_profile.json`; every change saves at once.
- **What's running now** (`battery-running`, top row) opens a live list in plain words, rebuilt on every profile or app change: Drive (Running / Not running, "uploads at the end" when Drive data upload is off), GPS (precision and the parked pause while driving, else "Idle: no drive running"), Screen kept on, Compass, Map drawing (frames per second cap), Radio checks (app open / locked rates, "Off: no radio connected"), Observer uploads (locked interval and the queue), MQTT feeds (n open: connected or connecting), MeshTrack sharing (group names, only in builds with MeshTrack). The header says the mode in force and when Low Power Mode is overriding. A line with a setting opens that setting's choices.
- **Battery mode** (`battery-mode`): Max data / **Balanced** (default) / Saver, as radio rows. Picking one sets every knob to its preset. Changing any knob shows **Custom** ("You changed a setting below. Pick a mode above to set them all again."). The "Now: ..." line names the current mode.
- **Follow Low Power Mode** (`battery-low-power`, default on; iPhone and iPad only: Android has no Low Power Mode to follow, so the row and its search entry are not shown there). While Low Power Mode is on and this is on, the components obey Saver and the mode row says "iPhone Low Power Mode is on, so MeshSonar is using Saver for now." This switch does not make the mode Custom.
- **Knobs** (each row shows its value; tap opens a sheet of choices; a change makes the mode Custom):

| Knob | Key | Max data | Balanced | Saver | Choices |
|---|---|---|---|---|---|
| Keep screen on during a drive | `battery-screen-on` | Always | Drive tab only | Never | Always / Drive tab only / Never |
| Map smoothness | `battery-map-fps` | 120 Hz | 60 Hz | 30 Hz | 120 / 60 / 30 Hz |
| Drive GPS precision | `battery-gps` | Best | High | Standard | Best / High / Standard (less precise drive track) |
| Pause GPS when parked | `battery-gps-pause` | Never | 3 min | 1 min | Never / 1 / 3 / 5 min |
| End a drive left open: Parked | `battery-end-drive-parked` | Never | 30 min | 15 min | Never / 15 / 30 / 60 min |
| End a drive left open: No radio | `battery-end-drive-no-radio` | Never | 15 min | 5 min | Never / 5 / 15 / 30 min |
| Compass on the map | `battery-compass` | Always | Auto | Off | Always / Auto (Drive tab, slow or stopped) / Off (GPS course) |
| Check radio for messages: App open | `battery-radio-checks-app-open` | 5 s | 30 s | 2 min | 5 s / 30 s / 2 min |
| Check radio for messages: Phone locked | `battery-radio-checks-phone-locked` | 5 s | 2 min | Radio alert only | 5 s / 2 min / Radio alert only |
| Observer uploads when locked | `battery-observer-uploads` | 60 s | 5 min | 15 min | 60 s / 5 / 15 min |
| Drive data upload: Upload during a drive | `battery-drive-upload` | on | on | off | switch; works with Drives & uploads > Upload during the drive (both must be on) |
| Radio and phone stats | `battery-stats` | 60 s | 60 s | 5 min | 60 s / 5 min |

- **Rules.** The observer is never switched off by a mode, only how often it uploads; the radio's own message alert stays instant in every mode; a drive ended by "End a drive left open" is saved, never deleted.
- **Diagnostics > Power counters** (`diagnostics-power-counters`, information row with Refresh): since the app started, GPS minutes by accuracy, screen-on, compass, map frames, radio commands, radio message checks, internet requests and timer wake-ups, each with a per-hour rate (no rate under one minute). Stays on the phone.
- **Drive report battery line** (`report-battery-line`, under the hero): "Battery: 82% → 61% (−21% in 1 h 40 min, −12.6%/h), mode Balanced" from the Phone battery samples (first to last); no per-hour rate under 10 minutes; hidden with fewer than 2 samples (category off or a very short drive). The mode is the one in force at drive start (Saver while Low Power Mode overrode), recorded locally in `sessions/<id>/power_mode.txt` (never uploaded or exported; drives before build 70 have no mode). The same line is in the text and PDF exports when it has loaded.

## Chat (Chat tab, unreleased)

Files: `ui/chat/*`, `ui/contacts/*`, `ui/shell/chat_tab*.dart`, `app/chat_controller.dart`, `app/chat_wiring.dart`, `chat/*`. Chat uses only the
radio and the on-phone database: no key, no server, no website counterpart (app-only by design; the only website chat content is the
`/channels` how-to and the airtime policy page). Secrets stay in the Keychain. The redesigned Chat (Chat redesign WP0 to WP15) is the only
Chat UI: the `chatRedesign` switch in More > Developer and the old Contacts | Channels tab are gone. Plan: `meshsonar-infra/docs/planning/chat-redesign-plan-2026-11-02.md`.

- **Shell.** Large "Chat" title with a New button (Cmd-N), a pinned **Chats | Contacts | Channels | Network** control (Cmd-1/2/3/4; a cold launch starts
  on Chats, the choice is remembered for the session only; the labels stay on one line, shrunk to fit on small phones) and a collapsing search field. One status banner replaces every per-tab offline note.
  The tab badge counts unread messages (muted and System excluded; see **Unread count**, below). From 900 pt of tab width (iPad, Split View) it is two columns: the lists in a
  380 pt sidebar and the open conversation beside them; Cmd-K is a quick switcher there. Two one-time tips (swipe a conversation, Network).
- **Chats inbox and Channels (chat + radio round CR1).** Chats is the inbox in labelled sections: **Direct messages**, **Channels**,
  **Rooms**, **System** (an empty section has no header), each pinned first then newest, with the same swipe and long-press actions.
  **Channels** lists every channel, also one with no messages yet: Public first, then the others by **Recent** activity or **A–Z** (a
  sort control above the list, remembered for the session), the System channel last, a count of channels, search by name, and "No
  channels yet" with Join Public when there are none. New channels come from the compose button (join Public, # channel, link, create).
- **Chats.** One list of direct messages, channels and rooms, pinned first then newest, the wardrive channel in a System group at the bottom
  (never unread, never notifies; View traffic is read-only). Row: 52 pt avatar with a type badge, delivery glyph before your own last message,
  "Draft:" prefix, pin and mute marks, unread pill. Swipe right Pin / Mark unread, left Mute (1 h / 8 h / 24 h / until I unmute / mentions only)
  and Delete (a DM is cleared with Undo, a channel asks first); long-press previews the last two messages. Pull down reads the radio again.
- **New chat sheet.** To: field filtering people, recent and favourite people, New message, Join a hashtag channel, Join Public, Create a private
  channel (QR, link and secret when done), Scan a QR code, Paste a link or key, Add a contact. Failures are one plain sentence inside the form.
- **Conversation.** Grouped bubbles, five delivery states with a glyph and a word (Waiting, Sent, Heard by N repeaters, Delivered, Not
  delivered; channels never say Delivered), tap a bubble for how it travelled (route, SNR, RSSI, time on air), long-press for the info card and Copy / Open link /
  Route on map / Full details / Try Again / Select / Delete (see "Message info" below), Retry all, jump-to-latest capsule.
  **Deleting (1.0.10):** Delete is on every message (one still being sent stops, then goes; official app v1.44) with Undo; **Select**
  (long-press or ⋯ > Select messages) ticks several: Select all, Copy, Delete (N) asks first, Undo restores all, Back leaves select mode.
  Deletes are from this phone only (MeshCore has no recall). A deleted or cleared message is remembered 30 days
  (`deleted_messages`, chat DB v7) so a sender's retry, the radio inbox re-sending after a dropped link, or a late channel copy does
  not bring it back; Undo and backup restore do. Title is one target to the profile or Channel info with Direct / Via N
  repeaters / Searching / No route yet; ellipsis menu Search, Route, Mute, Info. Composer: pill, byte ring, quick-reply chips (More > Chat),
  @mention strip, "Trimmed to fit", offline hint with Connect, Cmd-Return. (The "This route may be broken" card is removed in build 77.)
- **Message info (chat + radio round CR4).** Long-press any message, sent or received: the bubble lifts with an **info card** under it:
  the route as a chain (You › Ridge › Hill › Maya, or the sender › hops › you), hops, SNR and RSSI, time on air, for a sent channel
  message "Heard by N repeaters" and "Relayed by Ridge, Hill +1", for a received one "Arrived by N routes", and the times (sent,
  delivered with the round trip; received and the sender's clock). Actions under it: Copy, Route on map (when a hop has a known position),
  Full details, Try Again, Cancel, Delete; an action runs once the menu has closed. **Hop names**: the repeaters and rooms on your radio
  first, then the network roster (MeshSonar plus the public MeshCore map); a prefix two known repeaters share shows in the warning colour
  with "2 possible" and the candidates; an unknown one shows as ?a1. A sent DM shows the route it actually used (recorded at send; older
  messages show the saved route, marked "(saved)"). **Full details** adds the chain, Route on map, and REPEATS (each: who relayed it, the
  full path, signal, seconds after sending) or ARRIVALS for a received channel message. **Route on map**: the hops with a known position in
  order, joined by a line for one route; the repeaters of a sent channel message are separate points (each relayed it on its own); hops
  without a position are listed under the map.
- **Delivery clarity and sending choices (chat + radio round CR2).** A channel message no repeater relayed within 30 s says **No
  repeater heard it** (warning colour, shown on any bubble) with a **Resend** button beside the status and in the long-press menu; Resend
  sends the same text again (refused once a repeater has relayed it). The conversation redraws by itself at the moment a status changes
  by time alone ("Mesh is slow" after 20 s, "No repeater heard it" after 30 s), so a quiet conversation never shows a stale word.
  **Long-press Send** on a direct message (person or room): **Send** (the saved route, searching on the last try) or **Send and search
  for a new route** (every try searches; like the official app's long-press Send). Channels have no such choice (they always reach
  everyone nearby).
- **Never locked (build 76, Andy Nov 25 2026).** The composer is always available: a running drive or the car's speed never disables typing or
  sending, and there is no notice or switch about who is holding the phone.
- **No chat in the Drive tab (build 62, Andy Nov 12 2026).** The Drive tab is for the coverage map and the drive. The old Messages
  row / button and the Chat-in-Drive sheet (`chat_drive_sheet.dart`) are gone; messaging lives only in the Chat tab (its own System /
  wardrive items are unchanged). Incoming-message banners and the Chat tab badge still work while driving.
- **Unread count (one rule, build 62).** `ChatController.unreadMessages` is THE number: unread incoming messages in the conversations of
  the radio on screen that are **not muted (while muted), not system, not from a blocked contact**; direct messages, rooms and channels
  all count; reactions are not messages and do not count; a conversation marked unread with nothing unread counts one. Everything that
  shows a count derives from it: the Chat tab badge, the Chats "Mark all as read" control (shown only when it is above zero), the
  app-icon badge (`ChatService.unreadBadge` = `unreadMessages`), and the pill on each non-muted row (their sum equals the badge; a muted row
  still shows its own grey pill but is not in the total). All print it with `unreadCountLabel`: the number up to 99, then "99+". They clear
  together (open the conversation, or Mark all as read). Test: `test/ui/chat/unread_agreement_test.dart`.
- **Contacts.** People only, Favourites first then A-Z under sticky letter headers; one collapsed "New nodes nearby" row; "Manage contacts" and
  "N of M on your radio" at the foot; swipe right Message / Favourite, left Ping / Remove (Undo). Add contact is the top-right button. Details in
  "Contacts and direct messages" below.
- **Contact profile.** One inset-grouped screen: avatar, "Person · Via 2 repeaters", "Heard 2 min ago", Share and Edit in the nav bar, tiles per kind
  (Person: Message, Ping, Route, Stats. Repeater: Dashboard, Ping, Route. Room: Open room, Ping, Route. Sensor: Telemetry, Ping, Route), cards for
  Route, Last delivery, Public key, Location, Notes, Mute and Share. Edit sheet holds name, notes, favourite, keep-on-radio, Block, Remove.
- **Route and Ping.** Route screen: diagram, Find a route now (path discovery), Test this route, Reset route (asks first), Advanced (hash size,
  recent deliveries, route history, Trace and Discover pre-filled). Build 77: the route modes (Automatic / Keep this route / Always search) and
  "Choose repeaters yourself" are removed; the radio alone decides direct or flood, as in the official MeshCore app. Ping: a person by route discovery, a repeater, room or sensor by a trace with signal per hop; "Not heard" is its own
  state; long-press Ping for Direct only and 2 or 3 byte IDs; results are kept in the contact's ping history.
- **Stats.** The Stats tile (person) and Telemetry tile (sensor) open a sheet fed through the remote request queue; says what the other radio
  withheld; sensors get a refresh switch and sparklines.
- **Network.** A radio card (name, battery, firmware, frequency, Announce myself, Tools: Trace, Discover, Rx log, Adverts), Heard nearby with Add /
  Ignore, then Repeaters, Rooms and Sensors (five each, Show all). Repeaters and rooms swipe to Log in / Ping. More > Radios and tools has one row
  that leads here; the old Repeaters list, Trace, Discover, Adverts and Rx log rows are gone from More.
- **Channels.** Rows show last message, time, unread, pin, mute, and "Not on your radio right now" for a channel another app removed (Channel info
  offers "Put it back on the radio"). Channel info is an inset-grouped page: QR + `meshcore://channel/add` link + copy, secret on request (private
  only), notifications, pin, **Region** (limits how far messages are repeated), rename (private only), clear, delete; the radio slot sits under
  Details. Errors say what to do: radio away, no free slot, firmware without channels, bad link or secret, duplicate name.
- **Device settings** (top of the Radio screen when connected): battery and storage, firmware, auto-add by type, max hops, telemetry permissions,
  share location in adverts, path hash size, Console, Bluetooth PIN, encrypted backup and restore, Reboot, Factory reset (type RESET). Every write is
  read back and offers Undo; a row the firmware cannot do is hidden and listed with its reason.
- **Accessibility and design.** SF Pro only, shared popup helpers (`showAppSheet` / `showAppAlert` / `showAppActionSheet` / `showAppToast`), a
  widget-ban lint for Chat folders, Dynamic Type through AX5, 44 pt targets, Increase Contrast and Reduce Transparency honoured, VoiceOver actions
  on every swipe action. Haptics switch in Settings; More > Chat holds Quick replies, Return sends, Load photos automatically and Haptics.
- **Photo messages** (unreleased; plan meshsonar-infra `docs/planning/photo-messages-2026-11-10.md`, API contract v1). A camera button in the
  composer (shown only when the server's `photo-config` says photos are on; without an approved driver key it explains instead) offers Take Photo
  or Choose from Library. The phone shrinks the picture to the server's `maxEdgePx` long edge, JPEG q80; above 450 KB it re-encodes at q70, then
  q60, then 20 % smaller edges (never below 800 px). It removes every metadata segment (EXIF, GPS, XMP, comments); a picture whose metadata cannot
  be proven gone is not sent. It uploads with real progress (bytes the socket took; "Processing…" once the body is out), Cancel and Retry
  (resends the prepared bytes). It gives up only on a stall: no byte out for 45 s, no answer 60 s after the last byte, or 10 min in all, and then
  says "Upload stalled — your connection is too slow right now"; an unreachable server says "Could not reach". Then it puts the 32-byte link
  `https://meshsonar.com/p/<id>` at the end of the text, counted by the byte meter. If the text plus link would not fit, nothing is trimmed: the
  composer says how many bytes to cut and adds the link as soon as they are. Every server refusal (401, 403, 413, 415, 429 with the wait, 503) has
  its own sentence. Received photo links draw as a rounded thumbnail with the rest of the text ("Photo, loads when online" offline, "Photo
  removed" after deletion); tap for the full-screen viewer (pinch zoom, Save to Photos, Share, Report with a reason, Delete photo for your own
  uploads, which the phone remembers); the long-press menu has the same entries. More > Chat > **Load photos automatically** (on): off, bubbles
  show "Tap to load photo", since loading contacts the MeshSonar server. Other clients see a plain link that opens the web page. The radio
  only ever carries the link text.
- **Private (end-to-end encrypted) photos** (unreleased; spec meshsonar-infra `docs/planning/photo-e2e-private-2026-11-12.md`). The app decides from the
  conversation, with no toggle: a direct message, a room and a channel whose secret is not derivable from its name (a private channel) send a
  **private** photo; Public and `#hashtag` channels (readable by anyone who knows the name) keep the plain link. A private photo is never sent as
  a plain link: if the server's `photo-config` lacks `e2e: true`, the photo button is hidden in private conversations. The phone makes a 480 px
  q70 thumb and the full image (same shrink and 450 KB budget), proves neither has EXIF/GPS, encrypts both with AES-128-GCM under a fresh random
  key and uploads only ciphertext (`photo-upload-enc`). The message carries `https://meshsonar.com/e/<id>#<key>` (55 bytes, so a DM has 104 bytes
  left for text); the key is the URL fragment, which browsers never send. Receiving: the bubble fetches and decrypts the thumb (the decrypted
  copy stays in the on-phone photo cache), tap opens the full photo; "Photo expired" after the server's 30-day deletion; a key that does not open
  it shows the quiet placeholder. Share sends the link text, Report asks "Let moderators see this photo?" and sends the key only on yes;
  notifications show "[Private photo]" instead of the link. A link without a valid 22-character key stays an ordinary link.
- **Parity.** Chat, contacts, path management, ping, repeater login and the repeater dashboard are app-only by design (HANDOFF section 71 D5).

## Repeater administration and rooms (unreleased)

Free, for the owner of the repeater. Files: `lib/ui/radios/` (`repeaters_screen.dart`, `admin_launcher.dart`, `repeater_admin/*`,
`rooms/*`), logic in `lib/radio/repeater_*.dart` and `lib/radio/room_session.dart`.

**Where.** More > Radio > Repeaters and Rooms (every repeater and room your radio knows, plus the ones you claimed), or the Dashboard tile on a
repeater's profile; "Administer this repeater" on a repeater's sheet (map and Network); a room contact in Chat opens its conversation with a join bar.
Needs a connected radio that can do it (the built-in Simulator cannot: it has no repeaters, and the screen says so).

**Login.** One sheet over the node: a single password field and "Log in as guest" (the node's reply decides the role), a warning for the factory
passwords "password" and "hello", and different inline failures: "That password was not accepted." versus "No reply after N s ..." with Search for it /
Try again. The admin password (or the guest or room password). It goes from the phone to your own radio and over the air to the
repeater; it is never sent to MeshSonar. It lives in memory for the app run. "Remember passwords on this phone" is a switch,
off by default, shown only where a secure store exists (iOS Keychain, this device only); turning it off deletes every saved password.
A blank password is never sent (a blank one re-admits keys already on the list and proves nothing), and passwords over 15 bytes are
refused (the radio would cut them). A wrong password and a repeater out of reach both get no answer; the screen says so in those words.

The repeater opens as one scrolling page laid out like the official MeshCore app: four glance cards (Battery, Uptime, Noise, Airtime) with 7-day
sparklines, "Updated N s ago", pull down to refresh, then a **Status** list (airtime sending / listening, last signal, packets, flood, direct,
duplicates, waiting to send, errors, repeater clock: Right or N s ahead / behind), then the **Repeater** rows for the sections below, then
**Actions** (admin only): Announce nearby, Announce to the mesh, Sync clock (only moves a clock forward) and Reboot repeater, each confirmed
first. Guests see no admin rows and no Actions. The ... menu has Refresh, Auto-refresh (off by default, every 2 minutes), Stay logged in and
Log out; leaving logs out unless Stay logged in is on.

**What is read, and when.** After login the page asks for one status reply and, for an admin, the firmware (`ver`, once per session). The
clock comes from the login reply itself (the repeater's time is in it), so it costs nothing on the air. Telemetry, board and the full read run
once when you open the page if they are missing, on pull-to-refresh, and on Health check. Settings fill in row by row as answers arrive and only
the visible ones are read; after 3 silent reads in a row it stops and says "The repeater stopped answering. Pull down to read the settings again."
All repeater requests share the radio's one remote-request queue, so "Waiting for the radio" only shows when another request really is ahead. Each section:

| Section | What it does |
|---|---|
| Telemetry | Battery, chip temperature and the sensors the repeater reports. |
| Settings | Grouped: Identity (name with a 23/31 byte counter, latitude and longitude, owner note, advert intervals), Radio (parameters compared with the region preset, TX power), Routing (repeat, flood hop limits, path hash size 1/2/3 bytes (not an expert setting), loop detection, extra ACKs), Observer uplink (read only), Advanced (expert settings, **Reboot** behind a typed word). Each row opens one editor. |
| Neighbours | The binary neighbour list: name from your contacts, key prefix, SNR with a colour and a word, how long ago. Newest or strongest first. "Look for neighbours" (confirmed). |
| Regions | The flood-scope tree, default region, allow or stop flooding per region (confirmed, saved, read back). Denying `*` needs the typed words DENY ALL. Without admin: the allowed list from an anonymous request. |
| Passwords and access | The access list (admin only) with roles; remove or change a role (your own radio is protected); guest password; admin password; **Test a password**. Says plainly that changing the admin password does not remove admins already on the list. |
| Command line | Read-only commands run at once; a write becomes the same review sheet as the form; actions are confirmed; everything unknown or dangerous is refused with the reason and never sent; replies are shown without secrets. |

**Every change** (the editor sheet): edit, then **Review** (current to new, what it does in words, how risky, whether it needs a reboot, a typed
phrase when it can cut the repeater off or lock you out: RADIO, REPEAT OFF, LOW LIMIT, CHANGE PASSWORD, GRANT ADMIN, DENY ALL, REBOOT), then
**Apply**: the command is sent once, the value is read back, and the result is one of **Verified**, **Could not verify** (tap Check again; the
screen never leaves it unknown), **Not applied** (the repeater still has the old value; nothing was resent), **The repeater refused**, or
**Saved, but different**. **Put back <old value>** undoes it through the same review. Passwords have no undo (the old one is never shown).

**Health check** (its own row; the page also shows name, role, firmware, board, key and Claim this repeater, and runs the full read). Plain-language findings with a severity and a "What to do": clock skew (warn over 60 s, fail over 600 s), radio against the
region preset (a different frequency fails; bandwidth, SF or CR warns), TX power against the board, advert interval, flood hop limit, repeat
off, neighbour count, battery (warn under 3.6 V, fail under 3.4 V), restarts (uptime dropped since the last check), noise floor, receive
errors (over 40%), and on an observer build the uplink slots, drops, queue and time check. Suggestions are never applied for you.

**Airtime.** Everything goes through the radio session at priority P1 and is counted in the airtime ledger. Reads are tried twice at most (one retry); writes are never resent. A **Using airtime** chip shows
while a request is on the air. Limits per repeater: 45 commands per minute, 3 anonymous requests per 3 minutes (a repeater answers 4 to
everyone together), writes 2 s apart.

**Rooms.** In Chat a room contact shows a thin join bar (Log in to post, then Joined / Joined as admin / Joined, read only): a room only pushes its posts to radios that logged in. With the room password you read
and post; with the admin password you can also manage it (the same admin screens, identity and access only). A read-only guest (the room allows
guests) reads and sees why the composer is off. Rooms open as ordinary conversations from More > Radio > Rooms.


## First-run intro (onboarding)

Files: `ui/onboarding/*`. The intro has four pages and is shown once. `ui_prefs.json` `onboarding_seen` is set when
it's finished or skipped. Settings > About > Help > How it works replays it (no connect buttons).

| Page | Content | Buttons |
|---|---|---|
| 1 "Your MeshCore radio, in one app" | Map, plan and check your mesh with one radio | Next |
| 2 "Find your way around" | The five tabs (Chats, Contacts, Map, Tools, Settings) in one line each | Next |
| 3 "Connect your radio" | BLE pairing; Simulator (debug builds) | **Connect radio** → Connect screen; **Try the Simulator** → connects the simulator |
| 4 "Nothing to sign up for" | No account, no password. Drives upload to the shared coverage map with their GPS track and the radio helps the live map; one line says both can be turned off in Settings > Sharing & privacy (build 83: there is no separate privacy page or disclosure sheet) | **Get started** → Chats |

**Skip** is always available. Settings → "Show the welcome tour" reopens the intro. When there's no prefs file (tests),
the intro counts as already seen.

## Drive screen (Map tab)

File: `ui/drive_screen.dart` + `ui/drive/*`. It's built for one hand in a moving car. In landscape (width > height
and ≥ 640 px) the map sits on the left and the controls on the right.

- **App bar** (legacy layout, `driveRedesign` off): MeshSonar title. The **connection chip** (`connection-chip`) shows "Not connected",
  "Connecting…", "Reconnecting…", the radio name, or "Simulator" with a *SIMULATED GPS & RADIO* tag. Tap it to open Connect. In the
  redesigned screen the map's status capsule does this job.
- **Radio link: one look on every surface (build 62).** `lib/ui/drive/radio_link_status.dart` (`RadioLinkStatus`) is the ONE mapping from
  the radio link to icon, words and colour. The Dock, the collapsed pill, the mini drive bar, the map capsule and the legacy app-bar chip
  all read it; none keeps its own. Test: `test/ui/drive/radio_link_status_test.dart`.

  | State | Icon | Action label (Dock button, collapsed pill) | Status label (Dock title, chip, mini bar) | Colour |
  |---|---|---|---|---|
  | Not connected | bluetooth off | Connect radio | Not connected (capsule: "No radio") | muted |
  | Connecting | spinner | Connecting… | Connecting… | warning |
  | Reconnecting (mid-drive, or the automatic reconnect after launch) | spinner | Reconnecting… | Reconnecting… | warning |
  | Connected | bluetooth connected (Start drive uses a play glyph) | Start drive | the radio name (capsule: "Radio") | ok |
  | Simulator (debug) | flask | Start drive | Simulator | warning |

  The collapsed pill is a labelled capsule (the same glyph and words as the Dock button), never a lone Bluetooth icon.
- **The panel never moves because of the radio (build 62).** The Drive panel always opens at the Dock detent (the last detent is no longer
  restored: a panel left at Medium used to reopen mid-screen on launch and cover the map). A connect attempt, a reconnect or a failed
  connect shows in the Dock ("Connecting…" / "Reconnecting…" with Cancel) and never changes the detent; the map is usable with no radio.
  Only the person's own drag or tap moves the panel (build 76: the driving auto-collapse is removed; an open panel stays open at any speed).
  Test: `test/ui/drive/panel_connect_dock_test.dart`.
- **One message, one action, on the tab bar (build 76, iPhone bug report "the floating panel").** In every link state the Dock is the one
  place at the bottom of the Drive tab that says where the radio stands, with one action, and its bottom edge is the top of the tab bar:

  | State | Dock title | Second line | Action |
  |---|---|---|---|
  | No radio | Not connected | none | Connect radio |
  | Manual connect | Connecting… | the radio's name | Cancel |
  | Automatic reconnect after launch (waiting or trying) | Reconnecting… | the radio's name | Cancel |
  | Automatic reconnect gave up | Not connected | Could not reach (radio name) | Connect radio |
  | Mid-drive reconnect | the driving Dock (Ping, Stop) | the 28 pt strip: "Radio lost - reconnecting" | Stop stays where it is |

  The shell's alerts strip (`lib/ui/alerts/alerts_status_strip.dart`) does not show its radio row on the Drive tab (it does on every other
  tab, with Reconnect). Its waiting-message warning still shows on the Drive tab; `AlertsStripSeat` then ends the Drive page at the top
  of the strip so the panel rests on it. The panel has the same size in all of these states; the location strip no longer hides during a
  connect try. Test: `test/ui/drive/panel_link_states_test.dart` (iPhone SE 375x667, 393x852, 430x932, bottom inset 0 and 34, text x1 to x3.1).
- **One layout (build 70, item 70-2).** The map is full bleed and never resized: the panel slides over it between Dock, Medium
  (pulled further it rubber-bands, "Full", and rests on Medium) and the collapsed pill, by drag or fling. The old footer layout
  (map in a box, the full-screen button `map-fullscreen`, the heard box, the "No pings yet" map hint, the ping result flash, the
  report card and the footer stat strips) was deleted with its More > Developer switch. The panel's own "No pings yet" row and
  the mini bar text stay. Test: `test/ui/drive/panel_detents_test.dart`, `test/ui/drive/drive_panel_test.dart`.
- **Battery (build 70, battery plan A1/A3/A5/A11/A14).** The screen stays awake per the battery mode's Screen on knob (`PowerProfile.current.screenOn`): always while
  driving (Max data), only while the Drive tab is in front (Balanced), or never (Saver). The drive UI 1 s clocks (Dock hero,
  Ping circle, mini bar) run only while a drive runs, the widget is visible and the app is in front; hidden tabs
  get a disabled TickerMode. The puck/camera loop is capped to the profile's fps (30 fps while only the heading turns, and it
  sleeps when parked with under 2° of heading change). Map health is recorded only while Diagnostics > Map and GPS health
  overlay is on. Zoom by speed aims at three zoom bands. Starting a drive never changes or drops the basemap (the
  "Simple basemap while driving" knob of builds 70 to 75 is gone). Tests: `test/ui/drive/battery_ui_test.dart`,
  `test/ui/drive/drive_keeps_basemap_test.dart`.
- **Live coverage map** (see [Map](#coverage-map)) with the region chip and up to two state chips top left, the status capsule
  top right and the Layers button (`drive-map-layers`).
- **Unsaved banner** while pings are waiting to be written to the device.
- **Antenna chip** (`antenna-chip`): the connected radio's antenna, e.g. "Roof mag-mount · 5.8 dBi · 1.8 m". Tap it
  to change it before a drive. While driving it's **locked** and shows what the drive records ("External · 5.8 dBi ·
  1.8 m"). A radio that hasn't been set up shows "Set up this radio's antenna" instead (`antenna-setup`), and Start drive
  is disabled until it is.
- **Antenna setup, once per radio** (`antenna-sheet`): when a radio without a saved antenna connects, "How is this
  radio's antenna set up?" opens: mount (`mount-handheld`, `mount-insideCar`, `mount-roofMagMount`,
  `mount-fixedMast`), gain −10 to 20 dBi or "Don't know" (`antenna-gain-unknown`), height 0 to 300 m. Saved per
  companion public key; handheld and inside car upload as `internal`, the others as `external`. After an upgrade
  from 0.3.x (an old setting other than the untouched default), gain and height are prefilled, "Don't know" is on
  when the old gain was empty, and the matching mounts are offered first. Save stays disabled, with "Pick a mount,
  enter the height, and a gain or Don't know" under it, until all three are valid. The simulator follows the same
  rule.
- **Log** button (`open-log`): "Log · N". Opens the live ping log.
- **Start drive / Stop drive** (`start-stop`). Stop asks first ("Stop this drive?", `stop-drive-dialog`: Keep driving is the default, Stop drive ends it) so a bump in the car cannot end a drive. While the radio drops and reconnects mid-drive the connection chip says "Reconnecting…" with a spinner. It reads "Connect radio" when nothing is connected. Next to it is **Ping
  now** (`ping-now`), enabled only while driving and not already pinging.
- **Failed start:** if the engine can't start (e.g. the channel can't be joined), "Couldn't start the drive. …" is
  shown. A drive that recorded no pings is deleted, so no empty 0-ping drive is left in the list; one that already
  has pings is closed and kept.
- **Crash or app kill mid-drive:** at the next launch any drive still open (`ended_at` null) is closed at its last
  ping's time (or its start time if it has no pings). With *Upload at end of drive* on and an approved key, those
  drives are then uploaded quietly in the background, so the server learns their end.
- **Keep awake:** the screen wake lock is on while driving (`wakelock_plus`).
- **Haptics:** a light tap when a ping is heard, a medium tap when it heard nothing.

### Auto-ping cadence

(`DefaultWardriveEngine`, settings *Auto-ping*, *Minimum distance* and *Listen window*; Settings > Wardriving, or the Drive tab's "Ping ..." chip)

- An automatic ping is due when **both** of these are true:
  1. **Time:** at least `intervalSec` (30–120 s; default 30) since the last ping, auto or manual. The gap is never
     shorter than one listen window (4–20 s, default 10, setting *Listen window*; extended while repeats still arrive, see PROTOCOL 5.4).
  2. **Distance:** the current filtered GPS fix is at least `minDistanceM` (15–500 m; default 15) from where the last
     ping was sent (haversine, R = 6,371 km).
- **What a due ping sends** (build 123, Andy 2026-12-18; `DefaultWardriveEngine.mappedHere`, `floodMinGap`, `alternateChecks`):
  - **Flood** (`MS:` + 10 random characters on the wardrive channel, nothing else) only where neither the network map nor this
    drive has a ping a repeater heard in the last 14 days (`core/smart_ping.dart`), dead spots included, and at most **once a
    minute**. There the automatic pings **alternate**: a check, then a flood, then a check, so two automatic floods never go out
    back to back (a check that is held back, e.g. waiting for new ground, does not block the flood). Ping now counts against the minute.
  - Otherwise a **zero-hop discovery request** (firmware ver code 8+): only repeaters in direct range answer, nothing is
    repeated, at most one every 30 s (repeaters answer 4 per 2 minutes, shared by everyone). An answer is a heard ping with
    a one-hop echo per answering repeater. **No answer** is uploaded as outcome "no_answer" (server capability `noAnswer`);
    the map paints it as a gap only after misses on two drives with nothing heard there.
  - A flood nobody repeats is a ping nobody heard (outcome `no_reply`): a gap on the map, as in 1.0.18.
  - A radio that cannot discover floods once a minute on unmapped roads and listens on mapped ones ("Mapped here: listening, no flood needed").
  - No notes, no end-of-drive ping: the 1.0.x ping notes and their scheduler are gone.
- **Modes and region rules** (build 122, `core/wardrive_api.dart`, Settings > Driving): Listen only / Standard / Survey; the rules of
  the region the phone is in (GET wardrive-rules): flood budget per hour for each driver (default 60, at most 60; build 123), scope, freshness (default 14 days,
  `RecentCoverage.build(maxAge:)`), forced quiet mode, path hash size. POST wardrive-checkin every 2 minutes sets the engine's
  `floodMinGap` (the per-driver budget, never under a minute, the same without an answer; null = floods off) and
  `nearbyDrivers` (zero-hop checks spread by up to 4x). A region scope goes on every flood (`floodScope`, key = SHA-256("#name")[0:16]).
- **Level 0 listening** (build 122): every drive records repeaters heard repeating any flood traffic (rx pings) and other drivers' discovery
  answers (full key); an overheard answer holds our own check for 30 s. Checks wait for 250 m of new ground after an answer; a miss
  does not slow them down (build 123; 122 doubled the gap per miss, up to x8). A miss is a `noAnswer` DrivePing: never in local lists or maps (`DriveStore.pings` leaves it out), uploaded as
  outcome "no_answer" only to a server with capability `noAnswer`.
- **Repeater health** (build 122, `radio/repeater_probe.dart`): anonymous "regions" and "basic" requests, zero hop only, to repeaters that
  just answered a check, only when POST repeater-checks-due says they are due (3 days); results to POST repeater-checks.
- **Flood scope** (Settings > Driving > Ping details, and the Drive panel's Floods row): the radio's saved default scope
  (CMD_GET_DEFAULT_FLOOD_SCOPE, firmware ver code 11+), which is what a flood carries; older firmware has none, so its
  floods are unscoped.
- The **first ping goes out as soon as the drive has a fix of 50 m or better** (time and distance are both met at once); until
  then the status says "Waiting for GPS (N s)". After 20 s it takes any fix inside 100 m. A cached first fix is never used.
- Due times sit on a grid of the interval on a monotonic clock: a ping that goes out late (a slow fix, a busy phone) does not push
  the ones after it. A ping goes out within 1 s of its due time whenever the last 8 s hold a fix inside 100 m.
- **Which fix:** the best of the last **8 s** of GPS fixes at the due time (smallest accuracy plus speed x age, ties to the fresher),
  not "whatever the platform answers in 4 s". Gate **100 m** (cell-tower guesses are refused); a ping from a fix worse than **50 m**
  is sent with its real accuracy and flagged `low_acc` in the trace. Speed and course the phone does not report are derived from
  the window when the movement clearly exceeds the fixes' error, else left empty.
- The check runs on **every GPS fix** and on a **1 s tick**.
- **Ping now** is allowed any time while driving. It queues behind a ping already on the air, and it **resets both
  the timer and the distance anchor**.
- No GPS fix: the status says "No GPS fix: waiting to ping", and it pings once a fix arrives (if the other rules
  allow).
- After a failed auto ping, the engine waits 5 s before trying again.
- Pings never overlap: each one owns the radio for its listen window.
- Changing interval or distance in Settings **during a drive applies immediately** (`engine.updateConfig`). The
  channel can't change mid-drive.
- Values are clamped by the engine as well as by Settings. The engine also supports `intervalSec = 0` (manual only),
  but Settings can no longer produce it.

### Live dot (the sonar puck)

(`lib/core/puck_motion.dart`, `lib/ui/map/live_puck.dart`; display only, recorded pings keep the engine's fix)

- Every GPS fix goes to the puck; the Map is only told when the phone moved 20 m or 2 s passed (labels, first zoom-in).
- The dot glides: target = last fix pushed up to **1.2 s** along its course at its speed (speed >= 1.5 m/s), the shown dot
  eases toward it (time constant 320 ms). Parked: no push, no drift. Course comes from the fix, else the last two fixes.
- Outlier gate: non-finite / out-of-order fixes dropped; accuracy worse than **100 m** dropped while a better fix is under
  10 s old; a **teleport** (> 90 m/s and further than the accuracies explain) is dropped, and believed only after 3 agreeing
  fixes in a row (then the dot snaps).
- Drawn: accuracy disc (when bigger than the dot), heading cone toward travel, the dot. 30 fps, ticker asleep when settled.
- Camera follows the dot, keeping it where it is on the screen (the middle of the visible map after Recenter; nudged back
  inside only when an overlay such as the panel would cover it). Following never changes the zoom. Any pan, zoom, pinch or
  rotate stops following for good: pings, fixes, coverage redraws and panel (Dock/Medium) changes never move or zoom the map
  again until the Recenter button (no auto re-centre).
- Ping: rings from the dot while the engine is `pinging`; then lines from the moving dot to every live heard repeater with a
  known position (link orange, 5 s full strength, fade to the held look, dashed when older); a silent ping sends one grey ring.
- Reduced motion (system setting): no slide, no push-ahead, no rings; lines appear at once.

### GPS filter

(`lib/core/position_filter.dart`, applies to real GPS only; the simulator's fixes are clean)

| Rule | Value |
|---|---|
| Drop a fix with reported accuracy worse than | **100 m** (was 50) — unless no fix ≤ 100 m has arrived for **10 s**, then poor fixes are used |
| Cached fix | A fix whose own timestamp is older than **8 s** on arrival is dropped (never seeds the smoother or the hold) |
| Accuracy assumed when none is reported | 10 m |
| Smoothing | Accuracy-weighted alpha-beta (constant-velocity Kalman): predicts forward by the estimated velocity, then blends the fix in with gain max(Kalman gain, **0.15**) while moving. Velocity is primed from the reported speed and course. |
| "Stopped" speed | < **1.0 m/s** |
| "Moving" speed | ≥ **2.0 m/s** on 2 fixes in a row |
| "Clearly driving" speed | ≥ **5.0 m/s** on one fix |
| Hold radius around the parked anchor | max(2 × accuracy, **15 m**) |
| Leave the hold without speed | **3** fixes in a row beyond the radius, each further than the last, the last at least max(2 × radius, **50 m**) out (4 × radius when the phone reports speed < 1 m/s) |
| Enter the hold | First fix with no speed or speed < 1 m/s (accuracy <= 50 m); reported speed < 1 m/s on 2 fixes in a row; or, with no speed, the last **8** fixes (over >= 7 s) all within the radius of their centre AND not trending (first-half and second-half means within radius / 3). The old "3 fixes within the radius" took a 10 m/s car for parked at poor accuracy. |
| While holding | The output is the anchor position with speed 0. Accuracy is always the raw value. |
| On leaving | The smoother restarts at the fix that proved movement (no pull-back lag) |
| `current()` | Returns the last filtered fix if it arrived within **3 s**, else asks the platform. An older cached fix never rewinds the filter. |

The filter keeps a parked phone from "driving around" and triggering distance pings. The map, the engine and the
ping positions all share one filter instance.

## Coverage map

(`ui/map/coverage_map.dart`; used on the Drive screen, in full-screen, in drive detail; the report has its own cell map)

**Coverage v2 (coverage redesign, Nov 8 2026; when the server advertises `coverageV2`).** Plan:
meshsonar-infra `docs/planning/coverage-redesign-plan-2026-11-08.md`; colours: `coverage-v2-colours.md`.
- **One cell size** at every zoom: H3 res 11 (about 50 m across). Zoomed out (below zoom 13) every cell is a 2-3 px dot.
- **Colour = the mean SNR** of every ping result in the cell, in five bands by margin over the LoRa floor (SF7: Edge below
  −7.5, Weak −7.5..−2.5, Fair −2.5..+2.5, Good +2.5..+7.5, Excellent above +7.5 dB), plus **No reply** (quiet grey with a red
  outline) and **Heard, no direct signal** (grey). Under 3 pings a cell is faint. Colours follow the chosen palette.
- **Measured coverage**: the server's MVT tiles (`/api/coverage/tiles/measured/...`), drawn by the app's cell painter.
- **Predicted coverage**: the server's estimate near measured cells, same colours, lighter and hatched, always under measured;
  "predicted no coverage" is a thin grey hatch and is not drawn zoomed out.
- **This drive**: your pings this session as res-11 cells with the same mean and bands, built on the phone, with a solid outline.
- **Timeline / window / source**: measured is drawn from `public-coverage?metric=mean&res=11` for that query and Predicted
  hides (it is today's estimate). With no tiles (offline) measured falls back to the saved cells.
- **Tap a cell**: the inspector (`/api/coverage/cell/{h3}`): band and dB range, mean, lowest/highest, spread, replies and reply
  rate, noise floor, first/last measured, sources, and the repeaters that served it by name (with lines to them); a
  predicted cell shows its estimate, the distance to the nearest measured cell and how many cells it came from.
- **Legend** from `/api/coverage/meta` (saved for offline use).
- Without `coverageV2` (an older server) the map keeps the earlier behaviour below, minus the removed controls.

Layers, bottom to top: a chart grid (visible with no tiles), the **online basemap** (docs/MAP_TILES.md; tiles already seen are kept in the on-device tile cache) (colour-graded to the theme; after
two tile errors a "Map offline. Pings still record." pill appears), **network coverage** (every driver's measured
cells from `GET /api/cmh/public-coverage`, squares or H3 hexagons depending on the region's grid, coloured by best
SNR on the website's own 4-step legend — a quiet "where hasn't this been driven" background layer; an area nobody
has measured is simply left blank, which is itself the gap indicator, so there's no "no data" placeholder), **links** to every live heard repeater with a known position (solid for fresh, dashed for
holding, each with a distance label), **repeater markers** (amber diamonds that pop and glow when fresh, stay lit
while holding and grey out when stale; the CMAT list plus heard repeaters found in the public directory, plus the
simulator's repeaters in Simulator mode), **ping dots**, and the current **position**.

- Ping colours (standard palette; see [Map legend and colour palettes](#map-legend-and-colour-palettes)): **grey** = heard
  nothing, **purple** = heard but no signal reading, and heard pings are coloured by best SNR on a **−10 → +10 dB** scale
  (blue → teal → green), or plain green in "Heard / not" mode. Strength colours are only ever used for a measured SNR.
  The newest dot pulses once.
- **Follow mode** keeps the position where it is on the screen (never re-pinned, never zoomed). Any pan, zoom, pinch or rotate
  turns it off and shows **Recenter** (`map-recenter`); until that is tapped the map stays exactly where the person put it.
- **Link lines**: tap a repeater and a line runs to every cell it was heard in; tap a coverage cell and a line runs to every repeater heard there, coloured and labelled by best SNR (strongest 24 labelled, 250 max), with a Fit / Clear chip. Needs an approved key and the server's `cellLinks` (cells) or `reachDriverKey` (repeaters) capability; public drives only.
- **Repeater names** are written beside every repeater marker (layers sheet > Network > Repeater names, on by default and
  remembered): collision-avoided, zoom-dependent (none below zoom 9; heard-this-drive from 9; the rest from 11; at most 8/14/24/36/60
  labels by zoom), heard first then nearest, with a halo for contrast. Names also appear on the drive report map.
- **Grid resolution** (older servers only): follows the zoom for both the drive's hexagons and the network layer: res 7 (zoom
  < 11.5), 8 (< 12.5), 9 (< 14), 10 (< 15.5), 11. With coverage v2 it is always res 11. The Detail chips were removed.
- Tap a repeater to see its name, a short key, "Heard N pings ago", SNR and distance.
- **Layers sheet** (`layers-sheet`), generated from the layer registry, in two sections (coverage plan section 5):
  **Coverage** (Measured coverage, Predicted coverage, This drive with its Ping dots sub-switch and SNR / heard-not colours,
  then "Coverage options": window, growth timeline, source) and **Network** (one **Repeaters** switch with a This region /
  All MeshCore scope and a Names sub-switch, Observers, Lines to repeaters). The colour-by selector, the Detail chips and
  range rings were removed (Nov 8 2026). Everything is on by default except the All MeshCore scope and Observers. A default-on layer the server cannot offer shows off and disabled. Every server-fed layer says where it stands under its switch: a count and source ("3
  repeaters · 4 hidden by their owners · Data: MeshCore Map (map.meshcore.io)", "1 observer with a public position",
  "753 cells measured"), "Loading…", "Couldn't load. Check the connection and retry." with **Retry**, "… · Offline - as
  of 2h ago" for a stored copy (with Retry), or a reason with the switch disabled: "Not available on this server yet"
  (the server answers 404), "No repeaters reported yet", "Pick a region to see its observers". A layer that is on can
  always be switched off. The choices are not saved (except Repeater names). Network coverage
  fetches once at startup (and again if the server URL changes); a fetch failure keeps showing whatever was already
  drawn rather than clearing it.
- **All MeshCore repeaters** (`network`, on by default): every repeater and room server with a public position, from
  the server's `network-repeaters` list (live since Oct 24 2026, 55.6k rows; synced on open, at most every 6 h, stored for offline use, about 6 MB on disk). **Cheap refresh:** once a list is stored and the server advertises `networkRepeatersDelta` (site-config), a refresh asks only for what changed since the stored cursor (`?updated_since=`): about 0.2 MB on the wire instead of 3.6 MB, applied to the stored list (removals first, then rows by key) and saved atomically. Anything unexpected (410 too old, a body that does not add up, a stored list more than 13 days behind, a last full download over 30 days ago, no capability) quietly downloads the full list once instead, never an error. Clustered: one
  painter, only what is on screen, clusters with counts that split as you zoom. Colour = last advert (24 h green, 7 days
  blue, 30 days amber, older grey; room servers are rings). **Scope**: when your region is known (the phone is in it,
  you picked it, or it is the remembered one while the phone's position is unknown) only that region's repeaters plus
  40 km around its edges are drawn ("N repeaters in and around Columbus, US"); otherwise (new visitor, phone outside
  every region) the whole world as count bubbles, like the other online MeshCore maps: bubbles show their total (13/15
  px heavy text on an opaque fill, ink chosen for at least 4.5:1 contrast in light and dark), split as you zoom in,
  merge as you zoom out, single dots at street zoom; screen readers hear "1,234 repeaters". The list is built off the
  UI thread and the layer appears when it is ready. Legend in the sheet with the data's "as of" time, and a
  small legend + "Data: MeshCore Map (map.meshcore.io)" on the map while it is on. Advert-age colours are recomputed
  when the list is refreshed (also a 304 "unchanged") and when the layer is switched on if they are over 10 minutes
  old. With Region repeaters also on, roster repeaters are drawn once, by the roster layer.
- **Region repeaters** (`repeaters`): the viewed region's roster from the repeater sync (offline copy included),
  clustered, coloured by status (active, quiet, new, stale; legend in the sheet).
- **Observers** (`observers`): the viewed region's observers whose owner made the position public
  (`region-observers`, fetched when the layer is switched on and when the viewed region changes), triangles (online
  filled teal, offline outline).
- **Tap for detail**: a coverage cell opens the cell sheet; a repeater (either layer) the repeater sheet (name, type,
  copyable key, last advert / last heard, distance from you in your Units, roster status / SNR / grade / adverts /
  neighbours / hash prefix when known, source, **Open repeater page** for a roster repeater); several repeaters on one
  spot a list; a cluster zooms to its members (follow stops, Recenter appears); an observer the observer sheet (online
  state, last seen, noise floor, packets per hour, nodes heard in 24 h, radio, reported battery mV, distance, source and
  how the position was published).
- Attribution "© OpenStreetMap contributors" is always shown with tiles. Tiles are off under `flutter test`.
- If there's no position or pings, the map centres on Columbus, Ohio (39.9612, −82.9988).

### Map layer engine

Building blocks behind the layers above (stream-1-maps.md), in `ui/map/layers/` and `ui/map/sheets/`:

- **Layer registry**: every map layer with the website's `?show=` key where the website has the same layer
  (`measured`, `repeaters`, `observers`, `regions`, `network`) and app-only keys for the drive layers (`hexes`, `links`,
  `neighbours`, `heard`, `pings`, `rings`). `neighbours` (links of the selected repeater) is registered but not drawn
  yet, so the sheet does not list it.
- **Map links**: `MapViewState` reads and writes `https://<region>.meshsonar.com/coverage?show=…&color=…&since=…&src=…
  &res=…&lat=…&lon=…` (the website's own parameters, same validation) plus `z` and `until`, and the same query on
  `meshsonar://map?…&region=cmh`. Opening such a link in the app (URL scheme, app_links) is not built yet.

## Privacy zones (app counterpart of the website's /me/privacy editor)

(`ui/settings/privacy_zones_screen.dart`, `app/privacy_zones_controller.dart`, `core/privacy_zones.dart`, `core/privacy_zone_store.dart`; Settings > Privacy & data sharing > **Privacy zones**.)
Circles where this driver's pings are hidden from every public view, for drives already uploaded and future ones; the start and end of every drive are also trimmed. The screen says so in those words.

- **Map editor.** The map stays pinned on top (iPad: left) with the zone list and editor scrolling under it. A zone is a numbered circle (its number is also a 48 px tap target for a zone too small to hit). **Tapping a zone selects it and never adds one**; tapping empty map selects nothing. A zone is only added by **Add a zone** (the map says "Tap the map where the zone goes", one tap = one zone, Cancel) or **Use my location** (the phone's last or live fix; with none it says so and adds nothing). Selected zone: name (up to 40 characters), **radius slider 50-5000 m** (logarithmic, 100 steps, spoken as a distance), **Move on map**, **Move here**, **Delete** (with Undo for 8 s). **Trim distance** slider 0-2000 m in 50 m steps ("Trim the start and end of each drive"), saved with the zones. At most **10 zones**; at 10 Add is off and the screen says "10 of 10 zones. Delete one to add another."
- **Rules shared with the website's one validator** (`zones.ts`): latitude clamped, **longitude wrapped into -180..180**, both **rounded to 4 decimals** (about 11 m) before saving and before sending (the website refused 5 decimals in a form), radius 50-5000 m in whole metres, label up to 40 characters. `PrivacyZone.toJson` re-normalises, so no caller can send 5 decimals. Distances are shown in the person's Units; the wire is metres.
- **Server.** `GET/POST /api/cmh/driver-privacy` with `x-driver-key`, body `{privacyZones: [{lat, lon, radiusM, label}], trimM}` (either field), answer `{privacy: {trimM, privacyZones, scope}}`; `scope` `account` = the zones are shared with every driver key of the account, `driver` = this key only; the status line says which. Gated on `site-config.capabilities.driverPrivacy`: a server without it gets a plain message ("does not support privacy zones yet") and no editing; an older server answering 404 is treated the same.
- **Offline and lazy key (decision D9).** The editor works with no driver key and no signal. Every change is written to `privacy_zones.json` before anything else and marked pending; it is sent when there is a key (a key created or pasted later sends it at once), a server that has the endpoint and a connection (retried at launch, on resume, when the upload capabilities arrive and whenever the editor opens). While a change is pending the phone's list wins; with nothing pending the server's list replaces the phone's (it may have been edited on the website). An edit made while a send is in flight is sent by the next pass. The status line says "Saved on this phone. They are sent as soon as this phone has a driver key" / "...when the server can be reached" / "Saved. Shared with every driver key of your account."; a refusal (400, with the server's plain-words reason, or 401) is shown and the zones are kept.
- **Layout.** Phone: map on top (36% of the height, 200-380 px), list and editor scroll below; iPad and landscape (>= 720 dp wide): map left, panel right. Text up to 2.5x scrolls; the map banner and the neighbour names cap their own text at 1.3x so they never swallow the map, and are read in full by VoiceOver. All buttons and the pins are at least 48 px. VoiceOver: the map has a spoken summary ("N zones"), every zone is a labelled selected/unselected button ("Home, radius 400 m"), the sliders speak their value and step, and the zone list does everything the map does.
- **Tests.** `test/core/privacy_zones_test.dart` (rounding, wrap, limits, select-not-add hit test), `test/app/privacy_zones_controller_test.dart` (queue, lazy key, offline, unsupported, refusals, in-flight edits), `test/core/privacy_zones_contract_test.dart` (the app's normalisation and client against the website's real `zones.ts` and `zone-handlers.ts` through bun; skips without bun or the checkout), `test/ui/privacy_zones_screen_test.dart` (the screen on iPhone / iPad, 2.5x text, dark, 48 px, VoiceOver, offline, no key, unsupported).

## Map filter

The **filter** drawer (result, age, repeater, my pings only) opens from the Map layers sheet ("Filter pings and cells",
`layers-filter`). The base map is chosen in the same sheet. (The Drive footer's tool column with the base-map cycler and the
leaderboard trophy went with the old layout in build 70; Leaderboard is in More.) Settings > Wardriving > Ping feedback: haptic
tap (on) and sound (off), different for heard and heard nothing.

## Map legend and colour palettes

**Legend & Info** (`ui/map/legend_sheet.dart`, `legend-sheet`). A bottom sheet that explains every colour and symbol on the
maps in plain words with the real swatches (they are drawn by the same functions as the map, so they cannot disagree):
**Your pings** (the SNR scale with its -10 / 0 / +10 dB samples, grey = nothing heard, purple = heard but no signal
reading; in "Heard / not" mode the single heard colour and grey), **Network coverage cells** (the steps of the map's
current Colour by mode with their dB / % / dBm ranges, "mapped, nothing heard" grey, "heard, signal unknown" purple, and
the faded look of a cell with fewer than 3 pings; chips switch the mode inside the sheet only), **Repeaters** (amber tower
for repeaters this drive heard; advert age 24 h / 7 d / 30 d / older; room-server ring), **Link lines** (orange and solid in
the standard palette, dashed and achromatic in the other two; the label is the best SNR), **Observers** (filled = online,
hollow grey = offline), **Owned by you** (the real chip), and **Why**
(what a hexagon is, why a cell can be grey, what SNR means, why colours fade; expandable). Opened from the info icon in
the Map layers sheet header (`layers-legend`) and from Settings > About >
**Map legend** (`map-legend`). Rows are one spoken item each (VoiceOver says what the colour means), at least 48 px tall,
and wrap at the largest Dynamic Type.

**Colour palette** (Settings > Units & display > Colour palette, `colour-palette`; setting `colour_palette` in settings.json,
default `standard`, an unknown or missing value reads as standard; the retired `high_contrast` (removed Nov 8 2026, M0) reads as colour-blind safe and is saved back as `colour_blind`). Two choices only: Standard (red -> yellow -> green) and Colour-blind safe. One choice recolours every strength colour at once:
your hexes and ping dots, network coverage cells and repeater age dots, link-line labels, heard-box SNR, ping log and
ping sheets, drive report charts and the legend. Every call site reads the colours from `MeshSonarColors` (a theme
extension rebuilt when the setting changes: `levelStrong/Good/Fair/Weak`, `snrStops`, `silent`, `heardUnknown`,
`linkLine`); no screen hardcodes a strength hex. The meaning never changes: grey = mapped, nothing heard; purple = heard,
signal unknown; strength colours only for a measured SNR; cells with fewer than 3 pings are fainter (`cellAlphas`).

Link lines: the standard palette keeps orange `#FF6D00`, solid, with a dark casing. Colour-blind safe uses
orange and yellow for strength, so their link lines are **achromatic and dashed** (9 on, 5 off, 3 px, with a contrasting
casing): near-white on the dark map, near-black on the light map, at least 12:1 against the tiles.

Exact values (sRGB; the website copies these, also in `meshsonar-infra/docs/planning/colour-palettes-2026-10-31.md`). Order
is strong, good, fair, weak (network steps: SNR >= +5, 0 to +5, -5 to 0, below -5 dB), then grey, purple. Ping scale stops
run evenly from -10 to +10 dB.

| palette / theme | strong | good | fair | weak | grey | purple | ping scale stops | link line |
|---|---|---|---|---|---|---|---|---|
| standard dark | `0AA349` | `8DCE3C` | `FCE738` | `F63647` | `8D99A6` | `B59AE0` | `F63647 FCE738 0AA349` | `FF6D00` solid |
| standard light | `18631D` | `749119` | `B07D16` | `B80321` | `8795A1` | `8A63C9` | `B80321 E9B907 18631D` | `FF6D00` solid |
| colour-blind dark | `2B8CE0` | `8EDBFF` | `EDDD55` | `D25637` | `8D99A6` | `B356A4` | `D25637 EDDD55 8EDBFF 2B8CE0` | `F4F7F9` dashed, casing `0D1B26` 85% |
| colour-blind light | `0A4FA0` | `1E88C8` | `9C7F06` | `762608` | `8795A1` | `8E5A8A` | `762608 9C7F06 004E66 0A4FA0` | `0C1E28` dashed, casing `FFFFFF` 85% |

Validation (`test/ui/palette_test.dart`, `test/support/colour_science.dart`, run on every `flutter test`): each colour goes
sRGB to linear RGB, through the Machado, Oliveira and Fernandes (2009) severity-1.0 matrices for protanopia, deuteranopia and
tritanopia, to CIE Lab (D65), and pairs are compared with CIEDE2000. Asserted: all pairs among the six colours >= 10 under
normal vision (both palettes); >= 10 under each deficiency for Colour-blind safe (standard is
reported, not guaranteed, which is why the colour-blind palette exists); the blended
ping scale never comes within 8 of grey or purple in the colour-blind palette; strength colours reach 3:1 against the
map tiles. The colour-blind palette's light-mode ping scale runs brown, gold,
dark teal, blue because a light-blue middle would blend to grey. Repeater roster status colours (active, quiet, new, stale)
are activity states, not signal strength, and are not part of the palette.

## Connect a radio

(`ui/connect_screen.dart`) Scanning starts automatically when nothing is connected. It lists MeshCore companions
advertising the service UUID, sorted by RSSI, with signal bars and dBm labels (≥ −60 strong, ≥ −80 good, else weak).
The page also has a **Scan again** button, a **Simulator (no radio)** entry, and the tip "Only one app can talk to the
radio at a time".

- Errors are mapped to plain text: permission (with where to fix it on iPhone/Android), Bluetooth off/unavailable,
  or a generic failure.
- If a scan stream never closes, the screen stops showing "Scanning" after 15 s.
- A connected radio shows a card with its firmware and **Disconnect**. You can't disconnect or switch radios while
  driving.
- **Saved radios** (when there are any) sit above Nearby radios: tap one to connect without waiting for the scan; a saved
  radio the scan finds reads "In range" there and is not listed again under Nearby radios. Swipe, hold and the info
  button work as described under [Saved radios](#saved-radios).
- Connect timeouts: transport 25 s, `start()` 20 s → "The radio didn't answer…".
- **Connect over Wi-Fi** (build 84, `radio/tcp_transport.dart`): for radios on the MeshCore Wi-Fi companion firmware. Type the
  radio's address (`192.168.1.40`, or `host:port`; port 5000 by default). Frames are the companion protocol wrapped as on USB
  serial: `<` + uint16 LE length to the radio, `>` + length from it. The device id is `tcp:host:port`, so the radio is saved,
  auto-connects and reconnects mid-drive like a Bluetooth one. iOS asks for Local Network access the first time.

## Simulator (debug builds only)

Release and TestFlight builds do not contain the Simulator (`lib/app/build_flags.dart`); the description below applies to debug builds and tests.

(`lib/radio/simulator.dart`) With no hardware, the simulator plays the radio *and* the GPS:

- **GPS:** a ~16 km loop through Westerville, Ohio at 13 m/s (≈ 47 km/h). Accuracy is 4–6 m, with one fix per second.
  The position is a pure function of the clock.
- **Radio:** it speaks the real companion protocol. It has 8 channel slots (slot 0 = Public), firmware v9
  "v1.18.0-sim", 910.525 MHz / 62.5 kHz / SF7 / CR5 / 22 dBm, and a noise floor of −112 ± 2 dBm.
- **Mesh:** 7 made-up repeaters. Echo odds and SNR come from a log-distance path-loss model with shadowing and a
  logistic decode curve. Repeaters that heard a first-hop repeater produce 2-hop echoes. Reported SNR saturates at
  about +11.5 dB like real LoRa. 30% of pings also produce background Public traffic that must not count as an echo.
- **Labelled everywhere:** the connection chip and the map show *SIMULATED GPS & RADIO*. The simulator's repeaters are
  drawn on the map.

## Ping log

(`ui/ping_log_screen.dart`, `ping-log`) Opened from **Log** (the current drive, live; after Stop it shows the drive
that just ended) or from drive detail (a saved drive; live if it's the one being driven).

- Summary: Pings · Heard % (tx) · Repeaters.
- **Pings** tab: newest first, filters **All / Heard / Heard nothing**. Each row shows the time, the result, up to 4
  repeater chips (name + hex id, `?` for an ambiguous id) and an SNR pill. Tap a row for the ping detail.
- **Repeaters** tab: repeaters aggregated over the drive, most heard first, with best SNR, times heard, last distance
  and hops. Stale ones are greyed (live log only). Tap a row for the repeater detail.

### Ping detail sheet

(`ping-detail`) Shows the result, time, SNR, position, GPS accuracy, speed (km/h and mph) and noise floor. **Every
echo** is listed with name, id, SNR, "direct" or "N hops", RSSI, delay, distance + compass bearing, source badge
(CMAT / map) and the "via A → B" path. For an ambiguous short id, the nearest 3 candidates are listed. The neighbour
exchange is shown when present. **Copy as text** (`ping-copy`) leaves unmeasured values out.

### Repeater detail sheet

(`repeater-detail`) Shows the name, id as heard, full key (or "N known repeaters share this id" / "Not in any repeater
list"), position, distance and bearing from the newest ping, times heard, last and best SNR, last heard time and hops,
and "Name from CMAT / map.meshcore.io". An **SNR sparkline** (`snr-sparkline`) plots each hearing, with gaps for
unmeasured values and a dashed 0 dB line.

## Drives list (Tools > Drives)

(`ui/sessions_screen.dart`)

- **Overview card:** "N drives · N pings" and "N pings waiting to upload" (or "N drive names waiting to upload" after
  a rename), with **Sync all** (`sync-all`). Rejected pings don't count as waiting.
- **Drive card:** name (the drive's label, else date/time), date and channel, a "Recording" chip for the
  drive in progress, duration, distance, pings, Heard %, the **heard strip** (one bar per tx ping, bucketed so each bar
  is ≥ ~3 px; red = nothing heard, otherwise SNR colour and height ∝ heard fraction), a **sync badge**, Sync now,
  Export & share, and a menu (Sync now, Drive report, Export & share, Rename, Delete).
- **Sync badge:** *Nothing to sync* (0 pings), *All synced*, *N not synced*, *Name not synced* (renamed, every ping
  already up), *N not synced · Sync failed* (after a failed sync), *Syncing…*. Pings the server **rejected** are
  counted apart and shown as *· N rejected* (e.g. *Synced · 2 rejected*). They stay on the phone and in exports, are
  never re-sent, and don't enable Sync: **Sync now** is enabled only when there are pings waiting or a new name to send.
- **Swipe left to delete** (not for the drive in progress). The confirm dialog warns how many pings are not uploaded.
- **Rename** saves the name in the drive itself (`DriveStore.renameSession` rewrites `session.json`), so exports carry
  it, and marks the drive so the next sync sends the session again with the new name, even if every ping is already
  up. Empty clears the name (the card shows the date). Names typed under 0.2.x, which lived only in `ui_prefs.json`,
  are moved into their drives once at launch.
- **Your progress card** (`progress-card`, under the overview): this ISO week from the drive list ("This week (since
  Monday Oct 12): 2 drives, 412 pings, 61% heard"); tap for **Your progress** (below).
- Pull to refresh, or use the refresh button.

## Your progress

(`ui/report/progress_screen.dart`, maths in `core/personal_progress.dart`) Every drive stored on this phone, and it
says so at the top ("From drives stored on this phone: N drives since ... Drives deleted from this phone or recorded on
another phone are not included."). With a server that offers `driverSummary` and an approved or pending key, a switch adds the account's history from the server (see "Your progress, server view" below). A drive that cannot be read is skipped and counted in a banner.

- **Totals:** drives, distance, time driving, pings, heard %, grid cells, repeaters heard, best SNR.
- **By week** (ISO weeks starting Monday in the phone's local time, zone named in every caption; a drive counts in the
  week it started; weeks run without holes to the current week; charts show the last 26 weeks, tables all):
  distance per week (km or mi), heard % per week (no bar = no pings), new grid cells per week and new repeaters per
  week (new = first time any drive on this phone had it; tables carry the running totals).
- **Best drives:** longest drive, longest time out, best heard % (at least 10 pings), most new grid cells, most
  repeaters on one drive, best SNR; tap one for its drive report.
- **Your radio:** noise floor per drive (median, -100 dBm line), noise floor by hour of day (local), TX power per drive
  (one line when it never changed). Only what the radio reported; "Your radio has not reported ..." otherwise.
- Every chart has the Chart / Table switch and its numbers in the semantics label. Empty store: "No drives yet".

## Drive detail

(`ui/drive_detail_screen.dart`, `drive-detail`) Shows the whole route on a map (framed to the pings, zoom ≤ 15.5, no
rings or links), a header (name, date, channel, radio name, antenna, sync badge), **Sync N / Synced**, **Export**,
**Ping log**, then an 8-tile stats grid, the heard strip, "Repeaters heard" (most pings first, with a bar), and the
pings (newest first, 60 at a time, "Show all N pings"). The app bar has **Report**, **Rename**, **Delete**
(disabled while recording) and a ⋮ menu (`detail-more`) with "Report a problem with this drive".

Stats definitions (`DriveStats.of`):

| Tile | Definition |
|---|---|
| Pings | All readable pings |
| Heard | tx pings not "heard nothing" ÷ tx pings, rounded % |
| Distance | Sum of great-circle distances between consecutive pings in time order. This is ping-to-ping, not the GPS track. |
| Duration | `ended_at` (or the last ping's time) − `started_at` |
| Best SNR / Median SNR | Over each ping's best SNR (echoes and neighbour) |
| Repeaters | Distinct repeater ids heard |
| Multi-hop | Echoes with hops > 1 |

## Drive report

(`ui/report/*`, maths in `core/drive_report.dart` + `core/drive_report_rf.dart`) Opened from the Drive screen card
after Stop, from drive detail ("Report") and from the drive card menu. It's computed once per open. **Export**
(app bar menu `report-export`: `report-export-text`, `report-export-csv`, `report-export-pdf`; buttons
`report-share-button`, `report-csv-button`) shares a plain-text summary (`.txt`, in the person's units and saying
which), ONE CSV file (`core/drive_report_export.dart`: first column `table` = `pings`, `cells`, `repeaters`,
`snr-by-distance`, `heard-by-speed`; SI units in the column names, UTC ISO times; the menu says "Contains your exact
track") or a **PDF** (`core/drive_report_pdf.dart`: summary, SNR / noise floor charts drawn as vector graphics with
their numbers in words, distance and speed bars, TX power, GPS, the repeaters table and the grid-cells table; the menu
says "Contains where you drove (grid cells)"; units as set, phone local time with the zone named; Barlow embedded,
characters it lacks shown as "?" and said in the footer). PDF and CSV are disabled for a drive with no pings.

Build 77 (round 5 section 6): the report's headline is the drive's verdict (Good / Patchy / Poor / Nothing answered /
Listen-only), distance joins the stat row, the radio charts fold into one-line "Radio details" readings that open their
chart, and colour has one meaning: percent heard is its own teal scale (0 % is the neutral No reply), distance bars take
the colour of their own signal, the noise line is neutral and turns to the warning colour only when the noise is high;
the PDF matches and is in UTC. Before build 77: sections: **hero** (distance in km and mi, date, duration, antenna; grids mapped, % pings heard, repeaters),
**highlights**, a **grid map** of cells coloured by heard % (red = 0%, then blue → teal → green), with new cells
outlined and heard repeaters with known positions marked. Then **the drive** numbers, **signal over the drive** (SNR
chart and heard strip), **noise floor** (line with the -100 dBm interference line; "Your radio did not report a noise
floor for this drive." when there is none), **reply strength** (strongest reply RSSI per ping), **transmit power** (one
line, or its change points), **how echoes came back** (hops), **signal by distance** (mean direct-link SNR per band),
**heard by speed**, **GPS accuracy** (median, 90%, fixes worse than 50 m), the **repeater leaderboard** (`NEW`,
`not on CMAT` tags) and **best / dead spot**. Every chart is a `ChartFrame` (`ui/charts/`): a Chart / Table switch and
a semantics label carrying the numbers; times are the phone's local time; distances and speeds follow Settings > Units.

Metric definitions (`DriveReport.compute`):

| Metric | Definition |
|---|---|
| Grid cell | Same as CMAT: `(floor(lat / 0.002), floor(lon / 0.0025))`, ≈ 220 m × 210 m in central Ohio. **tx pings only.** |
| Grids mapped / with coverage | Distinct cells with ≥ 1 tx ping / with ≥ 1 heard tx ping |
| New grids | Cells no earlier drive on this phone pinged in. "Earlier" means drives that started before this one. |
| Heard % | Heard tx pings ÷ tx pings |
| Distance | Ping-to-ping haversine sum (as above) |
| Avg speed | Distance ÷ (last ping time − first ping time) |
| Top speed | Highest GPS-reported `speed_mps`. With none reported, the fastest ping-to-ping segment at least 5 s long, ignoring jumps > 70 m/s. |
| Best SNR | Highest per-ping best SNR |
| Cell best SNR | Highest per-ping best SNR in the cell. This uses **all** echoes; CMAT's map uses direct echoes only. |
| Repeater times heard | Pings on which it was heard (echo or neighbour), once per ping |
| Repeater farthest | Greatest distance from a ping position at which it was heard (known positions only) |
| New repeater | Id not heard on any earlier drive. Prefixes of different lengths match each other. |
| Not on CMAT | Not resolved from CMAT's repeater list. Only flagged when that list is loaded. |
| Hops | Echo counts: direct (1), 2, 3+ (and unknown) |
| Best spot | Heard cell with the highest best SNR, then highest heard % |
| Dead spot | Cell with unanswered pings and the lowest heard %, then the most unanswered |
| Highlights | First drive ("every grid is new"), or N new grids; new repeaters (if there are earlier drives); farthest repeater; repeaters not on CMAT |
| Noise floor | `noise_floor_dbm` of every ping (tx and rx) that carried one; median, range |
| Reply RSSI | Per tx ping, the strongest `rssi_dbm` of its echoes or the neighbour reply |
| TX power | `tx_dbm` change points (first value, then each change) |
| Signal by distance | Direct links only (echo hops = 1, or a neighbour reply's local SNR) from repeaters with a known position, in the server's repeater-reach bands 0-1, 1-2, 2-5, 5-10, 10-20, 20+ km (an edge belongs to the band above). Multi-hop echoes are left out: their SNR is the last hop's, not the named repeater's. |
| Heard by speed | Tx pings with a speed, bands 0-5, 5-15, 15-25, 25+ m/s; heard ÷ pings |
| GPS accuracy | `gps_accuracy_m` of every ping: median, nearest-rank 90th percentile, count above 50 m |

## Settings (Settings tab)

(`ui/settings_screen.dart` is the shell; each section is its own file in `ui/settings/`.) Changes are saved
immediately, and sliders save when the drag ends. Every row has a one-line explanation of what it does. Anything
destructive or that starts sharing asks first and states the consequence; nothing changes silently.

**Layout.** Phone (build 83): a search field and one card of sections (Radio, Messages, Driving, Map & display, Sharing & privacy,
Account, Storage, About), each with a one-line summary; a tap opens the section on its own page
(`SettingsSectionScreen`). Wide screens (>= 840 dp, iPad landscape): sections in a left pane, the chosen section on the
right. **Search** (`settings-search`) matches titles, explanations, keywords and section names (every word must match;
title hits first); tapping a result clears the search, opens the section (and its page), scrolls to the row and tints it,
and announces "<row>, in <section>". Rows that are not on screen in the current state (no key, no site-config yet) are
never offered. The index lives in `ui/settings/settings_index.dart`. **Settings > Radio** holds everything about the
radio: Set up my radio, MeshSonar radio (MeshSonar Firmware only), My radio's settings, auto-connect, saved radios and
antennas. No dead ends: every row is actionable, a declared information row, or says why it is unavailable and how to make
it available; `test/ui/settings_no_dead_end_test.dart` enforces it.

| Section | Item | Behaviour |
|---|---|---|
| Account & driver key (`driver`) | **Driver key** | Without a key (the app normally creates one by itself at launch, `AppState.ensureKey`; not after the person removed theirs): **Create my key** (name, callsign and email optional) → `driver-request`, or paste a key from the website. With a key: a status badge (No key / Waiting for the server / Ready to upload / Turned down / Switched off / Not recognised by this server), the public display name, the masked key (tap to reveal for 30 s, copy), **Refresh** (`driver-status`) and **Remove key** (asks; says drives stay on the phone and headers stop). Approval also downloads repeater names. "Manage your drives at `<server>/me`" and **Get a key on the website**. |
| | **Server URL** | Must be http(s) with a host. Keys are per server: with a key saved, moving to another server asks "Change server and remove your key?", then removes the key. Another address of the same server keeps it. Unsent drives stay on the phone. |
| Region (`region`) | **Region** | Which region the app shows (follows your location unless you pick one; opens the switcher). |
| | **Connected to** (`site-region`), **Radio preset** (`site-radio-preset`) | From `GET /api/cmh/site-config`, shown only once it has answered. The preset row compares the region's suggested preset with the connected radio's own ("Yours"); states: no preset, preset with no radio, both. Information only: the app never writes to the radio. |
| Units & display (`display`) | **Units** | Auto / Metric / Imperial with the explanation of what Auto resolves to on this phone ("Auto follows your phone's region: imperial in the US, Liberia and Myanmar, metric elsewhere. Showing imperial (ft, mi, mph)."). Stored data never changes. With any per-quantity unit set it says which ("Own choice below: speed in mph") and offers **Make every quantity follow Units** (Undo in the snackbar). |
| | **Distance**, **Speed**, **Height and altitude**, **Temperature**, **Air pressure** (`unit-*`) | Each "Follows Units" by default; tap for a picker: Follow / Metric / Imperial (temperature °C / °F; pressure hPa / inHg / mmHg). Applies everywhere numbers are shown (all formatting goes through `core/units.dart`; reports say e.g. "Units: metric, with speed in mph"). Saved as `unit_overrides` in settings.json. |
| | **Colour palette** | Standard or Colour-blind safe, each with a strip of its real colours; applies everywhere at once (see [Map legend and colour palettes](#map-legend-and-colour-palettes)). |
| | **Heard list hold** | 1–10 pings (default 3). |
| Map (`maps`) | **Follow and direction** (`map-follow-options`) | Heading-up map, Zoom out at speed. (The Offline maps row was removed in 0.46.0.) |
| Privacy & data sharing (`privacy`) | **One switch per data category** | From the registry in `ui/settings/data_sharing.dart`; first **Share with MeshSonar** (`telemetry-toggle`; was "Share packet headers" until 0.30.0, "Share what my radio hears (observer)" until 0.38). Since 0.30.0 it sends `meshsonar-telemetry/2` (phone observer, contract meshsonar-infra `docs/planning/phone-observer-contract-v2-2026-11-08.md`): raw bytes of public packets only (ADVERT, PATH, TRACE, and Public / # channel packets proven by MAC, with `channel`), the H3 res-7 cell, a random per-install observer id (Keychain; new after an erase) and the radio's model/firmware/preset/antenna mount; v1 headers only when the server refuses v2 (400 about the format). 5 s batches in front, 60 s or 50 packets in the background; the own-ping hold-back (90 s) applies only to packets heard while this phone's own ping is in flight (since P1, Nov 10 2026; otherwise no hold). The radio block sends the drive antenna profile's mount as `radio.antenna` (the Home observer antenna went with the Home observer in 0.38). The connected radio's own advert is never shared. **Heard adverts (APP-6):** every advert the radio hears is shared raw in drive mode too (signature included, so the server can name the repeater); a forged-short advert (payload under 101 bytes) never leaves the phone; the radio's contact list is not uploaded (no signature to verify). **Since 0.31.0 (contract §8, always-on observer):** own-ping echoes go as `own: true` (raw only for a publicly uploaded ping); during a drive `mode: drive` packets carry the exact `pos` (nearest drive fix ≤ 10 s, after privacy zones / start trim / end trim; Region only = none) instead of the cell; the observer reads a never-paused copy of the Rx stream (`MeshCoreCompanionLink.observerRxPackets`); a status heartbeat (`POST /observer/heartbeat {id, mode, radio}`) goes once at connect and every 5 min for every connected phone; the map's Observers layer draws online moving phones (`kind: mobile`, cell centre, 10-minute fade) and a Heard (no ping) coverage layer (`heardcells`, `capabilities.coverageHeard`). **Since 0.31.1 (§8.7):** at drive stop a durable `POST /observer/drive-end {id, drive_ref, started_at, ended_at, keep_from, keep_until, hidden}` (lib/core/drive_end.dart) tells the server which window of the drive's exact positions it may keep (start/end trim; none for a drive not uploaded, deleted or hidden). On by default (opt-out). The row shows its state: off, on but waiting for a key, or N headers waiting on the phone. Turning it **on** asks first and lists exactly what is shared and never shared. Turning it **off** stops collection at once and deletes the unsent queue; with a key it then offers to erase the server copy (`DELETE /api/cmh/telemetry`). **What is recorded (fixed Nov 8 2026, CR7):** never direct messages or other private point-to-point types; a channel packet only when its MAC verifies under the Public key or the key of a # channel this phone holds (a private channel, or one the phone cannot identify, fails closed, even when its one-byte hash matches Public's). This is also how Chat's routing reaches the network map: the repeats and arrival routes of Public and # channel messages, yours included, are packet headers. Direct-message routes are never shared (decision Nov 8). Group records queued before the fix carry no "checked" mark and are dropped on update. |
| | **Observer location** (`telemetry-location`, Nov 8 2026) | Approximate (~5 km, the default: each packet carries the H3 res-7 cell the phone was in, never coordinates) or Region only (no cell). |
| | **Observer everywhere** (0.38, Nov 15 2026; replaces the Home observer) | The phone is an observer whenever a radio is connected and the app runs, ON by default with one opt-out (**Share with MeshSonar**, `telemetry-toggle`; turning it off stops collection and deletes the unsent queue). No Home observer and no Drive observer mode: packets go as `observer.mode = background`, or `drive` while a drive records (exact `pos`, plan D1). The status heartbeat (`POST /observer/heartbeat`, `lib/core/observer_status.dart`) goes once at connect and every 5 min while sharing; `GET /observer/me` gives the status. A radio that drops by itself outside a drive comes back through the saved-radio auto-connect (Settings > Radio > Auto-connect; a radio released on purpose stays released). No background location (plan D4). The first-run disclosure is version 3 (`collectionDisclosureVersion`), so every user sees the rewritten text once. The server's `observer/home` endpoints stay for builds 61-63 until a later server cleanup. |
| | **Erase shared observer packets** (`telemetry-erase-now`, with a key) | Destructive confirm, then `DELETE`; sharing stays as it was. Shows when an erase is waiting to be retried. |
| | **What MeshSonar shares** | One page: every category (state, shared, never shared, where it goes), the other flows (drives, the on-air ping, problem reports, region/map downloads) and the location points. |
| | **Location while driving** | Opens the same "Always" explainer as first run, read-only (Done; no permission prompt). |
| | **Privacy zones** (`privacy-zones`) | Opens the zone map editor (below). The line under it says how many zones and the trim distance, or "waiting to be sent". |
| | **Manage privacy zones on the website** (`privacy-zones-website`) | Opens `<server>/me/privacy` (the same zones, plus the account's other settings). |
| Wardriving (`wardriving`) | **Wardrive channel** (`channel`) | Default `#wardriving`; `#` is added if missing; the key comes from the lower-cased name. Locked while driving. |
| | **Send pings to the mesh** (`send-pings`) | On (default): each ping goes out as the flood group text `MS:` + 10 random characters; repeaters repeat it and observers report it, which is where a ping's repeaters, hop counts and routes come from. Off = listen-only (stored as `discovery_mode`): nothing is transmitted, only overheard repeaters are recorded, no observer can confirm the drive. Locked while driving. |
| | **What goes on the air** (`ping-message`) | Read-only preview ("KE4BFI: MS:k3x9m2q7ab"), what the text never contains, and that it is an ordinary unscoped flood. |
| | **Airtime per ping** (`ping-airtime`) | Time on air at the connected radio's SF/BW (`wardrivePingAirtimeMs`) and the share of time at the chosen interval. |
| | **Auto-ping** | Every 5 s from **10 to 120 s** (default 30); a ping goes out exactly when the time has passed AND the distance is met (a one-shot timer at the due time, not a 1 s poll). Disabled with a reason while sending is off. |
| | **Minimum distance** | Stops 15 … 500 m (feet in imperial; default 100 m). |
| | **Listen window** | 4–20 s, default 10 s (MeshMapper's); capped at the interval less 1 s. Same three sliders open from the Drive tab's ping chip. |
| | **This drive** (`wardrive-counters`) | Pings sent, repeaters that heard them, pings held back by the arbiter (if any) and `Observers confirmed X of Y uploaded pings` from `GET drive-status` (or why there is no number: waiting for the first upload, no driver key, server without the route). |
| Radio (`radio`) | **Radio details** | Opens the Radio tab's read-only screen. |
| | **Auto-connect** (`auto-connect`) | **Always** (default) / **At launch only** / **Off**, with the footer "While driving, a dropped radio is always reconnected." Stored as `autoConnect` (`always` / `launch` / `off`) in `alert_prefs.json`. See [Alerts](#alerts-notifications-banners-reconnect-m3-wave-2c). |
| | **Saved radios** (`saved-radios`) | "N radios. Auto-connect: <name>"; opens the [Saved radios](#saved-radios) page (the same list as the connect screen; tapping a radio there connects and stays on the page). |
| | **Each saved radio** (`antenna-profile-<key>`) | Mount, gain and height; tap to edit; **Forget** asks. Locked for the radio in use while driving. |
| Drives & uploads (`drives`) | **Upload at end of drive**, **Upload during the drive**, **Upload interval** (1–30 min), last upload line | As before; during-drive needs end-of-drive. |
| Data & storage (`storage`) | **Drives on this phone** | Count and bytes; "N fully uploaded, M not fully uploaded". **Remove uploaded drives** removes only ended drives whose every ping the server confirmed (none waiting, none rejected, no rename pending) and never the drive being recorded; the dialog says what stays and how many pings the server lacks. Others are deleted one by one from Drives. |
| | **Saved region data** | Bytes of the per-region cache and the shared ETag cache; **Clear** (asks) deletes them; they download again. |
| | **Repeater names** (`refresh-repeaters`) | Count; tap to refresh (needs a key); **Forget saved names** (asks). |
| | **Public node map** | Repeaters and bytes of the map.meshcore.io cache; **Clear** (asks); it downloads again around the next drive's first ping. |
| | **Unsent problem report** | Only when one is saved; **Discard** (asks). |
| Diagnostics (`diagnostics`) | **Diagnostic log** | Memory-only log since the app started. View (shown redacted), **Copy** (app line + settings snapshot + log, through `core/redact.dart`: keys/tokens/passwords replaced, coordinates rounded to 3 decimals; the snackbar says how many were hidden/rounded), **Clear** (asks). |
| | **Report a problem** (`report-problem`) | See [Report a problem](#report-a-problem). |
| About (`about-section`) | **About MeshSonar**, **Map legend**, **Show the welcome tour** | Version and licences; the Legend & Info sheet; reopens the intro. |

The first-run disclosure sheet lists every registry category with exactly what is shared and never shared, where it
goes, and "Change your mind any time in Settings, under Privacy & data sharing"; both choices stay pinned on screen.

## Contacts and direct messages (unreleased)

Files: `ui/contacts/*` (screens), `app/chat_wiring.dart` (builds `ContactsTab` for the Chat tab), `chat/contact_manager.dart` (the
book and its sync), `chat/delivery_text.dart` (the words). Nothing here is ever uploaded: contacts, messages and notes live in
the app's own database on this phone.

**Pick several** (build 84): long-press a contact; the bar at the top favourites, unfavourites or removes all picked
contacts (one confirmation). Search `<a1b2` matches keys only.

**Reactions and Reply** (build 84, `chat/reactions.dart`): long-press a message > React or Reply. Reactions are sent in the
MeshCore One format (`@[sender]emoji` + newline + 8-character hash in channels, `emoji` + newline + hash in direct messages;
hash = Crockford base32 of the first 5 bytes of SHA-256(text + LE32 sender timestamp)) and folded onto their message as
chips with counts. Previews and notifications read "Reacted 👍". Reply puts `@[name] ` before the text.

**The idea.** Your phone keeps every contact you have. Your radio keeps a copy of the ones it needs (its list holds 100 by
default). Taking a contact off the radio never deletes it from the phone, and the app puts one back on the radio before you message it.

**Chat > Contacts.** People only (repeaters, rooms and sensors are under Network): Favourites first, then A-Z under sticky letter headers, a
collapsed "New nodes nearby" row, "Search N contacts". Tap opens the profile; swipe right Message / Favourite, left Ping / Remove with Undo. "Add
contact" is the top-right button; contact settings are the "Manage contacts" row at the foot.

| State | What you see |
|---|---|
| No radio ever connected | "Your contacts appear here", what will happen, Connect radio |
| Connected, nobody yet | "No contacts yet": nodes the radio hears appear under New nodes nearby; add one by QR, link or key |
| Radio away, book saved | Banner "Radio not connected. Showing the contacts saved on this phone." and Connect radio; messages wait |
| List coming from the radio | A progress line "Loading contacts from your radio: 120 of 350"; the list stays usable |
| Reading the list failed | The reason in words ("What arrived is saved") and Try again |
| Radio list full | "Your radio's contact list is full (N of M)" and Free up space |
| Radio adds every node it hears | One-time card: "Ask me before adding?" with Ask me first / Keep automatic |
| Search finds nothing | "No contact matches ..." and Clear |

**New nodes nearby.** With the radio on "ask before adding" (Contact settings), a node it hears is shown here, never added behind
your back. Add puts it on the radio with the advert's own time; Ignore hides it (Contact settings lists ignored nodes with Restore).
Per-type switches keep the radio adding repeaters, people, rooms or sensors by itself if you want, plus "replace the oldest when
full (never a favourite)" and a hop limit. Older firmware without the per-type commands shows only the ask-first switch.

**Radio list** (tap "On your radio: 45 of 100"): who could be taken off the radio to make room (never a favourite, anyone you have
talked to, or a message in flight), with the reason ("Last heard 40 days ago"). Adding a contact to a full radio frees one slot by
itself and tells you.

**Add a contact.** Scan a QR code (camera only on that screen), paste a `meshcore://` link or a 64-character key (with an optional
name), or show your own contact QR to someone else. Wrong input is explained under the field in plain words; a channel link says
"Open Channels to join it". With the radio away the contact is saved and goes onto the radio when it connects.

**Contact profile** (replaced the old contact details screen). Name (rename, reset), type, key with Copy and QR, "on your radio" status, position on a small map with the time of
their last advert, route (hops, the repeaters on it, last heard), "Always send by flood", Reset route, notes, favourite, Share
contact (link, QR, or "Send to radios nearby"), Block, Remove (says what it does; optionally deletes the messages), Message,
Claim (repeaters) and Admin (repeaters, when the remote-admin screen exists). Rooms show details only: posting to a room needs a
login that arrives with room support.

**Direct messages.** Written in the shared conversation screen; its title says how the next message travels (Direct, Via N repeaters,
Searching, No route yet). A new contact is reached by flood; the radio learns the
route from the reply and later messages go direct. Delivery under each message: Waiting, Sending, Waiting for confirmation (try n of m, with Cancel), Delivered in 2.4 s, Not delivered.
Build 77, the official MeshCore flow: up to 4 tries along the route the radio has, then one route reset, then up to 4 to everyone
nearby (Settings > Messages > Message delivery: direct 1-4, flood 0-4, fallback on/off); with no route every try goes to everyone
nearby. Each try waits the radio's own estimate x 1.2. The try number goes to the radio untouched, so every try is a new packet.
A confirmation for any try turns the message Delivered, even after Not delivered. Try again is a new message. "They need to add
you as a contact" shows until a contact has ever confirmed. A full radio contact list says so; nothing is removed from the radio.
A message that gets no confirmation says what was tried and offers Try again; its details have the message log (exportable). Long-press a message > Details shows each try, the route, hops, signal, and the explanation.

## Saved radios

(`alerts/saved_radios_store.dart`, `ui/saved_radios_screen.dart`) Every Bluetooth radio this phone has connected to (never the
Simulator), saved on each connect with its Bluetooth id, public key, the name it reports, the board model from DEVICE_INFO when the
firmware reports it, and the time of the connect. Shown on the connect screen above the scan and under Settings > Radio > Saved radios.

- **Card:** nickname (or the radio's own name), a star on the auto-connect radio, "Connected" / "Connecting…" / "In range ·" and
  "Last connected 5 min ago / yesterday / 12 days ago / on 3 Mar 2026", the radio's own name under a nickname, and the model.
- **Tap** connects (through the normal connect path, so antenna prompt, claims and chat binding behave as after a scan). Disabled
  while driving.
- **Swipe left** to **Forget**, after "Forget <name>?" (it says chat history, contacts and the antenna setup stay and that the radio
  comes back on its next connect). Forget removes the entry only.
- **Hold, or the info button:** Add / Change nickname (up to 40 characters, empty = the radio's own name; nothing is written to the
  radio), **Use for auto-connect** (star it), **Follow the most recent radio** (on a starred radio you chose), Forget.
- **The star rule:** auto-connect goes to the starred radio. By default the star follows the most recently connected radio. Starring
  one yourself pins it: later connects to other radios do not move it, until you star another, choose Follow the most recent radio,
  or forget it (the star then goes to the most recent radio left).
- **Order:** the starred radio first, then most recently connected first.
- **Matching:** by public key first, then Bluetooth id, so a radio that comes back at a new Bluetooth id keeps its nickname and star.
  The same Bluetooth id with a different public key is a different radio and replaces the old entry.
- **Deliberate disconnect / hand-over** keeps the radio and holds auto-connect until the next connect (by hand or a tap here).
- **Upgrade from 0.27:** the single remembered radio (`last_radio.json`) becomes the first saved radio, starred, with that file's time
  as its last connect (the file was written on every connect). The old file is left in place and never read again once
  `saved_radios.json` exists. File format: DATA_MODEL.md section 2.

## Claimed radios (unreleased; was "My radios and claims")

Needs a server that lists `nodeClaims` in its site-config capabilities and an approved driver key; otherwise the three rows
under Settings > Claimed radios say why they cannot be used. **A claim only manages a radio** (its name, whether its position is
public, notes, giving it up). Recording, uploading and counting never check it: every radio and every driver keeps feeding data.

- **Settings > Claimed radios** lists the radios this key manages (from `my-radios`): type, how it was verified (radio signature, or an
  observer hearing the code), position public / hidden / server default, a short key. Edit sends only the changed fields
  (`PATCH claim`); Give up asks first and says the data keeps counting (`DELETE claim`). A link opens the website's `/me/radios`.
- **Claim my radio** (needs a connected radio): `claim-start(sign)` with the radio's own public key, the radio signs the
  message (Ed25519, CMD_SIGN_*), `claim-complete`. No password.
- **Claim a repeater** (needs a connected radio within reach of the repeater): `claim-start(advert)` gives a code; the radio logs
  in with the admin password, `get name`, `set name <name cut to 16 bytes> <code>`, `advert`, polls `claim-status` every 5 s,
  then ALWAYS `set name <original>`, `advert`, `get name` to confirm (four tries). The code stays on the name for at most 90 s
  (one extra advert halfway); after the name is back the app keeps listening until the code expires, because an observer's
  report can arrive late. The screen cannot be left while the name is at risk. If the name cannot be confirmed, the two
  commands are shown with copy buttons and a reminder (name only, never the password) stays in Claimed radios with a
  "Put the name back" button.
- Said on the screen: "Your repeater's name will show a short code for about a minute; we restore it automatically; we never
  see or store your admin password; claiming only lets you manage this radio, it never affects whether its data counts."
- **Where else**: the repeater sheet (and the map's collapsed repeater panel body) has "Claim this repeater", or an
  "Owned by you" chip once claimed (the chip is also in the collapsed panel header). Room servers have no claim button.
- Accessibility: every control is at least 48 px, steps and chips have screen-reader labels, progress is a live region, large
  text and dark mode are covered by tests.

## Radios and tools (unreleased)

More > **Radios and tools** (rows `more-trace`, `-discover`, `-adverts`, `-rxLog`, `-noiseFloor`, `-telemetry`, `-radioSetup`). Files:
`ui/tools/*`, `ui/radios/radio_setup/*`, logic in `radio/tools/*` (docs/ARCHITECTURE.md 1.2, frames in docs/PROTOCOL.md 2.6). Every tool is
a `ToolPage` (`Key('tool-<id>')`): with no usable radio the body is `tool-unavailable`, in plain words for each state (no radio, connecting,
reconnecting, handed to another app, a connection that cannot run tools) with a Connect button where that helps. **Nothing transmits by itself.**
Every send follows a button and has a visible cooldown (the button turns into "Wait 23 s"; a cooldown is a normal state, never an error), an
airtime note ("about 0.4 s of airtime; MeshSonar has transmitted 2.1 s in the last hour; its limit is 36 s"), and goes through the command
queue at a class below chat and pings, so tool traffic can never hold up a message or a ping. Every control is at least 48 px, text survives
2.5x, words carry meaning (icon + words, never colour alone), and each screen is tested at iPhone, small iPhone and iPad sizes in light and dark.

- **Trace path** (`trace`). Pick repeaters and rooms from the radio's contact list (names resolved), order them, choose the hash width (1, 2 or
  4 bytes; default 2), send `SEND_TRACE_PATH`. Shows each hop's SNR with a word (strong / good / fair / weak, the website's levels), "heard
  back at" for the return, distance per hop and in total (partial when a hop has no position), the route on a map with numbered pins and SNR
  coloured lines. A 1-byte hash that another known repeater shares is flagged by name. A missing or out-of-range hop is silence from the radio:
  the screen waits the radio's own estimate plus 2 s and then says "No answer" with what to try (the last hop must be one this radio hears
  directly). Save a trace (kept on the phone, newest 40), compare two saved traces or one against the latest (per-hop change in words),
  (the "Network flood routes" link was removed with flood routes in M0, Nov 8 2026).
- **Discover nearby** (`discover`). One zero-hop request; repeaters, rooms and sensors answer with their key and the SNR at which they heard
  the request; this radio measures the SNR of each answer, so every result has both directions plus RSSI, sorted by the weaker direction.
  Repeaters answer 4 requests per 2 minutes, so the app does the same: after 4 scans the button counts down. Results on a map, "In your
  contacts" or "Add to contacts" (needs the full key; a prefix-only answer says why it cannot be added). An empty scan is a normal result.
- **Adverts** (`adverts`). Send a local (zero-hop, 30 s cooldown) or whole-mesh (flood, 5 min cooldown, confirm first) advert. Below, every advert
  heard (RX log and pushes): name, type, hops and path, SNR, first/last seen, position and distance, clock skew over 2 min, whether the radio keeps
  it as a contact, and the **region scope check**: "in scope: #cmh" when the packet's transport code matches the viewed region's name, "scoped to
  another region", or "unscoped". A heard advert is a hint, not proof (no signature check in the app).
- **Rx log** (`rx-log`). Live list of every packet the radio hears, header-decoded: route, payload type, hops, hash size, path hashes, SNR/RSSI,
  length. Counts by type (tap to filter), filter sheet, pause (counts keep running), clear, copy as CSV (headers only). Privacy, said on screen
  and enforced in code: a channel the person has joined is recognised by its 2-byte MAC and, since build 86, its text messages are
  decrypted and shown ("Public: Alice: hi"; the same text Chats shows); other channels and direct messages stay sealed; the export
  never includes text; the last 500 packets are kept in memory only.
- **Noise floor and health** (`noise`). Samples the radio's stats while the screen is open (5-60 s, at the lowest command class, skipped while a
  ping is in flight). Line chart with the -100 dBm interference line and spike ticks, min / average / max, **Quiet / Raised / Noisy** with the
  website's wording and thresholds (`core/rf_thresholds.dart`), last RSSI/SNR, queue length, error flags and receive errors in words, radio-
  reported air time, and **MeshSonar's own airtime** from the transmit ledger against the hourly cap (1% unless the region says otherwise).
- **Telemetry** (`telemetry`). This radio, or a contact: battery voltage, temperature (your unit), humidity, pressure, position if the node reports
  one, and any other readings, decoded from Cayenne LPP (big endian). A node answers only if it shares telemetry, so silence is normal and said so.
  A reported position is shown here only, never stored or uploaded. Latest answers per node are kept while the app runs.
- **Radio setup** (`radio-setup`, `ui/radios/radio_setup`). Name (byte counter, no colon), position (type it, or use the phone's location after a
  consent that says adverts publish it; 0,0 refused), "include the position in adverts" (asks before turning on), add new contacts myself,
  extra acknowledgements, TX power (slider from -9 dBm to the board's own maximum from SELF_INFO), and **the airwaves**: current LoRa settings,
  "Matches the <region> preset" or what differs, and a chooser (the viewed region's preset, a community preset loaded only when asked, or values
  by hand). **Apply radio parameters** is red and opens a confirm that states the change takes effect at once, that the radio will stop hearing
  and being heard by radios on the old settings, that it may disconnect other devices, and which two settings are involved; it needs "I
  understand". After every write the radio's settings are read back and compared ("Saved: the radio reports the new name", or "reads back
  differently: ..." with the field). The last change has an Undo. While a drive records, LoRa parameters and TX power are blocked until the
  drive is stopped (button) or the person confirms the survey will contain two settings. Nothing is ever applied from the Internet or by
  itself; the other Radio screen (More > Radio) stays read-only and now points here.

## Switching region from the map (app counterpart of the website's region switching)

(`core/region_neighbours.dart`, `ui/map/layers/region_neighbours_layer.dart`, `ui/region/region_switch_sheet.dart`, `ui/region/region_switcher.dart`.)
- **Regions layer** (`regions`, the website's `?show=` key; Layers sheet > Coverage > "Neighbouring regions", **on by default**). The 15 regions nearest to the viewed one are drawn as quiet dashed outlines with their names, **only while the map is zoomed out to region level** (zoom 12.5 or less; the street-level drive map stays clean). Worked out **on the phone** from the regions-index it already keeps for offline use (outlines about 300 m), so it works with no signal and makes no request; the order is the website's (`regionsNear`: smallest gap between bounding boxes, then nearest centre), proven equal by a bun contract test against `src/lib/region/neighbours.ts`. Names are real buttons (48 px, spoken "Switch to Dayton"); a neighbour off screen keeps its name pinned to the map edge with an arrow (the nearest six); names are never placed under the map's own controls.
- **Tap an outline or a name** -> sheet "Switch to <region>?" / "The map and stats will show that region." with **Cancel (the default, autofocus) and Switch**, 48 px. A tap inside the region you are already viewing never offers a switch, and a tap on a cell or repeater still opens its sheet first. **Switch** = the app's one existing switch (`AppState.setViewingRegion`, saved as the manual region, survives a restart; "Follow my location" in the switcher goes back). The map frames the new region, the selected repeater and cell are dropped, the map stops following the phone (Recenter is there), and **colour mode, palette and layer switches are untouched**.
- **Switcher.** Searchable (accents, codes, country) as before; now with **Recent** (the last 3 regions switched to by hand, most recent first, kept in `ui_prefs.json`) at the top, then **Near you** (GPS) or, with no fix, **Near <viewed region>**.
- **Outside coverage.** The "Outside coverage" chip on the Drive map is now tappable and opens **Nearest regions** (five, with the reason), each one asking before it switches.
- **Tests.** `test/core/region_neighbours_test.dart` (order, outlines, hit test, 559 regions, website contract), `test/ui/map/region_switch_test.dart` (layer, off-screen pins, tap, confirm / cancel, keeps/clears, recents, outside coverage, iPhone / iPad, 2.5x text, dark, 48 px, VoiceOver).

## Regions at 559 (0.20.1)

Design, numbers and the asks for the server: [REGIONS_AT_SCALE.md](REGIONS_AT_SCALE.md).

- **Picker**: lazily built, search (accents, name, code, country), Near you, countries as headings, "you are also here (shared border)".
- **All regions**: one `regions-figures` read fills every row (no per-region requests; "Numbers as of" line); only a server without it gets the old per-row reads (rows on screen, 3 at a time, 429 pause); collapsed comparison card.
- **Country and outlines**: the server's `country` / `country_code` group and search the list (name-suffix reading only for an older server); a `machine_derived` region shows a quiet "Machine-derived outline" note on the Network tab.
- **Detection**: holes and MultiPolygon, most specific region first, seams within 300 m, exact outline near an edge.
- **Index**: parsed off the main isolate, written only when changed, re-asked after 6 h in the foreground, 429 back-off.

## Region data, telemetry and timeline (0.19)

- **ETag cache** (`lib/core/etag_client.dart`, `region_cache.dart`): region reads send `If-None-Match`; a 304 reuses the stored body. With no network the Network tab shows the stored data labelled "Offline - as of <time>".
- **Idle region detection** (`lib/core/idle_region_watcher.dart`): when not driving, a coarse, distance-filtered location stream (at most one fix per 20 s) feeds the region tracker so the Network tab follows the phone. It is cancelled during a drive and whenever the app is in the background, even with "Always" location granted (background location is for recording a drive only). The last fix is kept in `last_known_fix.json` so the next launch shows the right region before the first GPS fix. The radio preset is never changed silently: same preset notifies and switches, a different preset prompts.
- **Telemetry uploader / phone observer** (`lib/core/telemetry_uploader.dart`, `telemetry.dart`, `observer_identity.dart`, `observer_status.dart`): on by default with a first-run disclosure and a visible opt-out in Settings. Sends `meshsonar-telemetry/2` to `POST /api/cmh/telemetry` with the driver key: headers and signal for every non-private packet, raw bytes only for public types (ADVERT, PATH, TRACE, MAC-proven Public / # channel packets), the ~5 km H3 res-7 cell (unless Region only), a random observer id and radio context; falls back to v1 headers on a 400 about the format. Never DMs, private channels, coordinates, names, the radio's public key, your own pings or your radio's own advert. Turning it off clears the queue and offers `DELETE` to erase what was already shared.
- **Coverage timeline**: Map layers > Network coverage > Coverage options > "Coverage growth (as of)" slider with play/pause and a Live reset. Built from windowed `public-coverage?until=` calls; the first-data day comes from `region-timeline` (days only).

## Network tab offline (region data)

- Every panel (Overview, Observers, Packets, Analysis, Reports, Stats) shows the last copy saved on the phone with an
  "Offline - as of 2 h ago" banner and a Retry.
- Nothing saved yet and no connection: the panel says "No connection" plainly, with no endless spinner, and Retry
  fetches again. Packets keeps polling while offline and the list returns by itself when the connection does.
- Stats: numbers and leaderboard come from the saved copy; the live-drivers chip is never saved and says "Live drivers
  need a connection."
- Live tab: when it can't reach the stream it says "Live needs a connection", keeps retrying in the background, and
  Retry reconnects right away.
- Reports and the Analysis "Busiest hours" card are saved for offline use in every region.

## Opening on the phone (unreleased)

- **Instant start** (`lib/core/startup_location.dart`): at launch the last-known fix (`last_known_fix.json`) is applied
  at once, so the Drive map and the Network tab open on the phone and its region without waiting for GPS. A fresh fix is
  asked for in parallel (up to 20 s) and wins when it arrives: the map moves to it only if the person has not dragged
  it. Every live fix is saved as the next launch's last-known (at most once a minute). The idle region watcher starts
  after that.
- **No fake border crossings:** a region seeded from an old fix (last-known, or an OS-cached one older than 15 min) is
  re-seeded by the first live fix, so opening the app somewhere else never shows "Entered ..." or a preset prompt.
- **Stale fixes** (older than 72 h) are labelled ("Last known location, 4 d ago") and may still centre the map as a
  fallback, but never move the region: no switch, no "Entered ..." notice, no preset prompt. A picked or remembered
  region that does not hold the stale fix wins the map centre. Any non-live fix is labelled until a live fix arrives.
- **Fallbacks:** no fix at all: the last viewed region's centre; never viewed a region: the middle of every region; no
  regions known either: the whole world. A region picked by hand that does not contain the phone opens on that region.
- **Location states** (Drive tab under the map, Network tab on top; `lib/ui/location_status.dart`): not asked / denied
  ("Allow location", which shows the system question only after the tap), denied for good / restricted ("Open
  Settings"), services off ("Open Settings" for location services), approximate ("drives need Precise Location").
  Each offers "Choose region" too, and the app still opens on the last region. The state is read again on every
  resume (back from Settings). Nothing prompts on launch.

## Region RF, Growth and report export

(`ui/region/rf_panel.dart`, `growth_panel.dart`, `region_report_export_sheet.dart`; shared shell
`region_dataset_view.dart`) Two region panels after Analysis, as on the website's /analysis:

- **RF** (`region-rf`, `core/region_rf_api.dart`): the website's one-line reading, figures (observers reporting,
  quietest and noisiest mean noise floor, weak-signal share), "What this means" per observer, noise floor by observer
  over time (up to 6 lines, -100 dBm line, a line breaks after 3 hours without data, the axis runs to the server's
  computedAt), noise floor by hour of day (shifted from the server's UTC hours to the phone's hours when its offset is
  whole hours; otherwise UTC, said so), SNR histogram. An observer that stopped reporting is named with the time of its
  last reading ("INNO-OB-2 has sent no noise reading since ... Its line stops there.").
- **Time window** (only when the viewed region's site-config lists `capabilities.rfWindow`; otherwise no control and the plain request): a selector `rf-window` (24 hours, 7 days, 30 days, 90 days; starts on 7 days; kept while the tab lives) asks `region-rf?bucket=hour|day&days=1|7|30|90`. 24 h and 7 d are hourly; 30 d and 90 d are one point per UTC day (the mean of that day's hourly means, days named as UTC). The x axis spans the server's `window`; a line breaks after 3 hours (hourly) or 2 days (daily) without data; an observer is called silent when its last reading is that much before the window end; the SNR histogram says which days it covers. Each window is cached separately for offline use ('Offline - as of'). States: loading (the selector stays), error with Retry (keeps the window), 400 'This server cannot show the N window', empty window, 404 not published.
- **Growth** (`region-ext-growth?days=365`, `core/region_growth_api.dart`): source attribution, known nodes over time
  (running total, UTC days), churn by week (appeared / gone), nodes by role and by hash size; firmware only when the
  server sends any.
- Both: loading, error with Retry, "not published for this region" (404), the server's status chip and reason, the
  offline "Offline - as of ..." label when the ETag cache served a stored copy, an honest empty state.
- **Export region report** (app bar icon `region-report-export`): fetches `region-report` and shares a text summary,
  the JSON (pretty-printed like the website's download), every table in one CSV, or any single table as the website's
  own file (`<slug>-<table>.csv`, same column heads and bytes; checked against the site's code on the recorded cmh
  body), or a **PDF** (`export-pdf`, `<slug>-region-report.pdf`, `core/region_report_pdf.dart`: overview, packets per
  hour, repeater status and every repeater row, observers, noise floor by hour with the -100 dBm line, SNR histogram,
  noise by observer, hash sizes and shared prefixes, hops and top carriers, coverage in the person's units, recent
  changes; a section the server marks partial/pending quotes its reason). Empty tables are disabled. Times in the files
  are UTC, like the website.

## Repeater "Your drives"

(`ui/your_drives_section.dart`, maths in `core/repeater_history.dart`) At the end of the repeater detail screen (Region
tab) and the drive repeater sheet (ping log): how the drives stored on this phone heard this repeater. A heard id
matches when either it or the key is a prefix of the other; an id the repeater lists give to another repeater is not
counted, and hearings by a short id several known repeaters share are counted and said ("some may be another
repeater"). Shows times heard and on how many drives (direct = 1 hop or a neighbour reply), best SNR and on which
drive, last and first heard, farthest from the repeater (units), the grid cells (about 220 m x 210 m, never the raw
track) on a small map coloured by best SNR, and the 5 newest drives (tap for the drive report). "From drives stored on
this phone."; "None of the N drives on this phone heard this repeater." when none did.

## Your progress, server view

(`ui/report/server_progress.dart`, `core/driver_summary.dart`): when the upload server's site-config says `driverSummary` and the key is approved or pending, a switch (`progress-source`) offers "On the server": your account's history across phones and installs from `GET driver-summary`. It shows:

- totals in your Units and the share confirmed by the mesh among settled pings;
- distance, heard % and new grid cells per UTC Monday week, with the Chart/Table switch;
- the newest 200 server drives;
- a line comparing server drives with this phone by id.

It is the default view when offered and is never mixed with the phone's numbers. The answer is stored on the phone, one file per server and key hash, with no key stored. It is fresh for 5 minutes, pull-to-refresh runs at most every 10 seconds, it shows as "Offline - as of ..." when the server is unreachable, and it is deleted when the key is removed or refused. States: loading, no connection, 401 (key not recognised), 403 (rejected, revoked or banned in words), 429 (pause), empty account, and unreadable rows (counted). Tapping a drive that is on the phone opens its report. A server-only drive opens a detail sheet. At large text sizes the Chart/Table toggle sits under the chart title.

**Repeater "Where MeshSonar drives heard this repeater"** (`ui/repeater_reach_section.dart`, `core/repeater_reach.dart`) Under "Your drives" on the Network tab's repeater screen, and on the drive repeater sheet for a resolved repeater: where ALL MeshSonar drivers heard it, from `GET repeater-reach?key=&lat=&lon=` with the approved driver key. It is shown only when the upload server's site-config has `reachDriverKey` and the repeater's full key is known (at least 8 hex characters). The lat/lon sent is the repeater's own position, never the phone's. The server counts only visible pings of public drives (each drive's start and end trimmed, privacy zones removed), direct echoes, in 0.0025 degree cells, with times rounded down to the hour. The section is labelled as network-wide and says it is not the phone-only "Your drives". Content: tiles (heard pings, drives and drivers, best and median SNR, farthest in Units, last heard), a map of the reach cells coloured by best SNR (cells about 280 m by 210 m, never raw tracks), and a "Signal by distance from this repeater" bar chart (six server bands in Units, Chart / Table switch, numbers in the semantics label). Without the repeater position there is no farthest value and no chart, and the section says why. States: capability absent (nothing shown), key missing or pending (one line plus "Open driver key settings"), loading, 401 / 403 / 429 / other server errors in words with Retry, "No connection" with nothing stored, nothing heard (with the privacy reason), and a stored copy labelled "Offline - as of ...". Answers are stored on disk per server and repeater (10 minutes fresh, at most 40 entries, no driver key stored); a refused key (401/403) never serves a stored copy.

## Repeater 30-day signal trend

`region-repeater` `snrDaily` (shown when the viewed region's site-config lists `capabilities.snrDaily` and the answer carries the field; `ui/region/snr_trend_card.dart`, maths in `core/snr_trend.dart`). Mean SNR per UTC day of this repeater's adverts heard directly (0 hops) by MeshSonar's trusted observers, up to 30 days. Chart/Table switch (the table lists every day with its advert count and 'no reading' for gaps), latest/lowest/highest in words, a trend sentence only with at least 7 days of readings (the last k days with readings against the k before: 'steady within 1 dB' or 'about X dB stronger/weaker'), gaps never interpolated, days are UTC. No readings in 30 days says so and why; an older server or a missing capability shows no card.

## Drive context: data collected (stream 7)

Collected during drives, on this phone, OPT-OUT (on by default, Andy Oct 24 2026), after the person has seen the
version-2 disclosure. Uploaded with the drive only to a server whose `site-config` lists `meshsonar.drive.v1.2`
(stream 7 WP5, see "Upload and erase" below); every other server gets exactly the plain drive. Design:
meshsonar-infra planning `stream-7-data-collection.md`.

- **Categories** (`lib/core/data_categories.dart`, mapped one-to-one in `lib/ui/settings/data_sharing.dart`): packet
  headers (the live feed, unchanged), motion and altitude, air pressure, phone battery, phone and app details, radio
  health, radio settings, weather (the server looks it up from the uploaded drive; live when the upload server says
  `driveEnv` and accepts v1.2, otherwise "Not available yet on this server").
- **No disclosure sheet (build 83).** The "What MeshSonar collects" sheet is gone (North America product: opt-out, no
  up-front consent screen). Finishing the intro, or opening a build 83 app that was installed before, marks the old flags
  (`telemetry_disclosed`, `collection_disclosed_v`), so `AppState.collectionOn` follows the Settings > Sharing & privacy
  switches alone. Each category's own sentence is still on its switch.
- **Settings > Privacy & data sharing**: one switch per category (keys `telemetry-toggle`, `collect-<id>-toggle`),
  subtitle = the category sentence, plus a live status (no barometer support / the last drive got no barometer
  readings / weather not available yet), and one line per category saying where its data goes with the connected
  server: "Uploaded with your drive." (server accepts v1.2), "Saved on this phone only: this server does not accept it
  yet.", or "...until the app can check what this server accepts" while the server is unknown. On asks first with what
  is collected. Off takes effect at once (the collector stops); see "Upload and erase" for what happens to the data.
  Stored as `collection_off: [ids]` in settings.json, only when something is off; unknown ids are kept.
- **When**: only while a drive runs (`lib/core/drive_context_session.dart`, started/stopped by AppState with the
  drive). Radio health every 60 s, never while a ping is in flight; barometer 1 Hz kept as a one-minute median and a
  per-ping median (readings within 15 s of the ping); phone battery once a minute and on charging changes; phone/app
  details and radio identity once per drive. Ping context is written only after the ping itself is saved.
- **Sensors** (`lib/platform/phone_sensors_plus.dart`, seams `lib/core/phone_sensors.dart`): sensors_plus barometer
  (iOS asks Motion & Fitness at the first drive with Air pressure on), battery_plus, device_info_plus (hardware model
  identifier, never the device name). No phone air temperature: iPhones have no sensor; not invented.
- **Radio health** (`lib/radio/radio_health.dart`): GET_STATS radio/core/packets every minute plus
  GET_BATT_AND_STORAGE every 15 min; unsupported commands asked once. `err_flags` is a sticky bitmask shown as flags.
  Channel utilisation is not reported by MeshCore; the report shows own-radio airtime and says it is not channel load.
  BLE signal phone<->radio is NOT read yet (stored key exists, not claimed in the disclosure).
- **Radio chip temperature**: the companion's "self" telemetry (CMD_SEND_TELEMETRY_REQ with 3 reserved bytes, answered
  by PUSH_CODE_TELEMETRY_RESPONSE with CayenneLPP), channel-1 LPP_TEMPERATURE = the board's MCU temperature (ESP32 and
  nRF52 boards; others send none). Read once a minute with the other radio stats (`mcu_temp_c`); everything else in
  that answer (environment sensors, the board's GPS position) is skipped and never stored. The drive report charts it
  (°C / °F) and shows noise floor and SNR by 5-degree band.
- **Privacy manifest and App Store answers** (`ios/Runner/PrivacyInfo.xcprivacy`, `Info.plist`): the manifest lists
  exactly what the categories collect and nothing else. Precise Location = drive positions plus altitude and course
  (motion); Other Data = packet headers and barometer pressure; Performance Data = phone battery; Other Diagnostic Data =
  phone/app details, radio health, radio settings, problem reports; User ID / Name / Email = driver key and key requests;
  Other User Content = problem-report text. All linked to the driver key, none for tracking, no tracking domains. The
  only Info.plist string the sensors need is `NSMotionUsageDescription` (barometer; battery and device model need no
  permission). Android needs no permission for any of them. Change a category and this paragraph, the manifest and the
  App Store answers together.
- **Storage**: `samples.jsonl` (no coordinates), `ctx.jsonl`, `context.json` beside the drive, plus the sent-ledger
  (`ctx_sent.txt`, `samples_sent.txt`, `context_sent.txt`: what the server already has). The upload to a server without
  v1.2 is byte-identical to before. The drive's Export file adds a `context` object (format
  `meshsonar.drive-context.local.v1`) only when context exists; the drive part is byte-identical.
- **Upload and erase** (WP5): the app reads the UPLOAD server's `site-config` (not the viewed region's; cached, works
  offline from the cache). Only when it lists `meshsonar.drive.v1.2` AND there is something to say, an upload is
  Drive Format v1.2: `session.device`, the radio extras merged into `session.companion`, `session.enrich.weather`
  (the Weather switch), each ping's `ctx` and up to 2,000 `samples` per request, never a coordinate and never a
  local-only key (`ble_rssi`); values the server's strict validator would refuse (a desktop OS, a model with a
  parenthesis) are left out, not sent. Unknown or absent capability = the plain drive. If the server answers a v1.2
  body with 400 as a whole, the drive is sent once more as the plain drive for that session this run (never lost; the
  context waits for the next run); a ping whose `ctx` the server refuses is re-sent without it. Refused samples and
  context are counted in the upload line ("3 context items refused by the server"). Context recorded after its ping
  was confirmed, and the context of drives uploaded before the server accepted v1.2, goes through
  `POST drive-context` (ping context) and a ping-less v1.2 upload (samples, device, radio extras), automatically once
  per run after the capability is known. Retries are idempotent (the server dedupes samples by session, source and
  time; marks are written only after a 200).
  **Off**: the collector stops; every drive's context the server does NOT have is stripped from the phone, so it is
  never uploaded later even if the switch is turned back on (what was already uploaded stays on the phone; only for a
  server that accepts v1.2, otherwise the local-delete dialog decides). A switch that is off is never in an upload
  body, whatever is still on the phone. With a key and a server that accepts v1.2, a dialog offers to erase what the
  server already holds (`DELETE drive-context?category=<id>`; Erase is the highlighted button); a server that cannot
  erase says so in plain words and claims nothing else; then the (default Keep) delete of the context saved on this
  phone. Weather off sends `enrich.weather=false` and asks the server to stop and delete (`category=weather`),
  remembered and retried (settings key `context_erase_pending`) when offline or rate limited.
- **Delete my collected data** (Settings > Privacy & data sharing): one action for the server (all drive context,
  `category=all`, and the packet headers), with the server's counts; the hourly limit (429: "try again in an
  hour"), an unknown key, no key, no connection and an older server (button disabled, with the reason) are all said in
  words. A separate action, never the default, deletes the context saved on this phone. The drives stay.
- **Weather** (the switch plus the drive report block below): the Weather switch is the `session.enrich.weather` flag of a v1.2 upload (live in the switch's status when the upload server says `driveEnv` and accepts v1.2); the server looks up Open-Meteo for an uploaded drive
  (about a 5 km cell, UTC hour) and the app shows its answer; the phone contacts no weather service and shows no
  coordinate.
- **Drive report, Weather**: always present, never silent. The server is only asked when `driveEnv` is true (upload
  server first, then the viewed region), the driver key is approved, the Weather category is on and the drive has
  uploaded; otherwise the block says which of these is missing (`AppState.driveWeatherGate`) or, for a drive not yet
  uploaded, that weather is added after upload (the server waits until the drive has been quiet for 2 hours, then
  runs every 30 minutes: expect 2 to 3 hours after the drive ends). The weather choice is also re-sent for drives the
  server holds with the other choice (uploaded as plain v1, or Weather switched on or off since; drives under 60 days). Asked
  once when the block scrolls into view (`GET drive-env`, `lib/core/drive_env_cache.dart`): a `ready` answer is kept
  on disk for 1 hour (and is dropped when the server's weather is erased or the Weather switch goes off), `pending` / `disabled` / `unavailable` are asked again only after 5 minutes, at most 50 asks a
  minute, and a failed ask shows the stored copy as "Offline - as of ...". Content: summary tiles (temperature, dew
  point, humidity, wind with the compass point it comes from, precipitation, cloud, station pressure), charts with
  the Chart / Table switch (temperature and dew point, wind, air pressure) and "All hourly values". Pressure compares
  the weather model's station pressure ("model value for about a 5 km cell") with the phone barometer ("cabin
  pressure") and says the mean difference over the hours both have. Units follow the per-quantity choices
  (temperature, speed, pressure, precipitation mm / in with distance). States: not looked up yet (the server checks
  every 30 minutes after a drive has been quiet for 2 hours), partly looked up, off for this drive, nothing to look up
  (nothing publicly visible - the start / end trim can cause it - or older than 60 days), offline, 404 (server does not
  know the drive), 429 and other errors with Retry. The line "Weather data by Open-Meteo.com (CC BY 4.0)" links to
  open-meteo.com and sits directly under any values; it is also in About and THIRD_PARTY_NOTICES.md. **Exports**: the text
  summary, the CSV (a `weather` table, SI units, UTC hours, empty cell = the source gave none) and the PDF (a Weather
  section with the facts and the hourly table in the person's units, local hours) include the same hourly values when
  the answer is `ready`; with no weather (pending, off, offline with nothing stored, no key, not uploaded) they carry
  no weather section and say nothing about it. Each repeats the Open-Meteo line and says the values are model values
  for a cell of about 5 km, not measured at the car (`core/drive_weather_export.dart`).
- **Drive report**: "Phone and radio context" section: air pressure (hPa / inHg, labelled phone barometer, cabin
  pressure), GPS altitude (m / ft), phone battery %, radio battery V, radio uptime, airtime %, packets sent / heard,
  storage, error flags in words, phone and radio details. "No phone or radio context was recorded" for older drives.
- **Simulator**: answers every stats command, so a simulator drive records radio health.

## Uploads

- **During the drive:** a timer every `syncEveryMin` minutes runs while *driving* **and** both toggles are on
  **and** the key is approved. Settings changes start, stop or restart it right away. A tick is skipped while the
  previous upload is still running or a start/stop is in progress. Uploads wait for pending local writes. Failures
  are quiet (shown in Settings → Last upload) and retried on the next tick. A 403 or "not approved" triggers a quiet
  key-status refresh.
- **At Stop:** after the drive is closed and any in-flight upload finishes, the drive is synced if *Upload at end of
  drive* is on and the key is approved. The user then sees "Uploaded N new pings…", or "Drive saved. Nothing new to
  upload." If the key isn't approved yet: "Drive saved. It will upload once the server accepts your driver key." Otherwise:
  "Drive saved on this phone."
- **Manual:** Sync on a drive card or in drive detail, and Sync all. Without an approved key these explain what to do.
  Sync is enabled when pings are waiting or a renamed drive's new name hasn't been sent; rejected pings never enable it.
- **At launch:** drives closed after a crash (see Drive screen) are uploaded quietly when the key is approved.
- Rules for what's sent are in [DATA_MODEL.md §5](DATA_MODEL.md#5-sync-rules).
- **Where data goes:** drives (and problem reports) are sent **only to the server in Settings**. The only other
  hosts the app contacts are `map.meshcore.io` (a GET of the public node map, with no location in it) and the map
  tiles. There is no MeshMapper forwarding (`test/integration/hosts_test.dart`).

## Report a problem

(`ui/report_problem_screen.dart`, `report-screen`) From Settings → About or a drive's ⋮ menu (which attaches that
drive). Needs a driver key that is pending or approved; otherwise the screen says why (`report-needs-key`), and
**Open driver key settings** (`report-key-settings`) opens the driver key over the form; Back returns to the form as
it was.

- **Form:** category chips (`report-category-<bug|radio|gps|upload|map|idea|other>`); description, 1 to 4,000
  characters with a live counter (`report-counter`, red over the limit); **Include app log** (on by default);
  **Attach a drive** (none or one of the 20 most recent; only its id is sent). **Review report** (`report-review`).
- **Review** (`report-preview`): the exact JSON body that will be sent, selectable; its size ("0.2 MB of 5 MB");
  "We removed N keys and rounded M locations."; "Log shortened to fit 5 MB." when the oldest log lines had to go.
  **Send report** (`report-send`) is the only Send button.
- **What's added:** app name, version, build and platform; the phone's OS, OS version and locale; the connected
  radio's name, firmware and radio settings (not its public key); with the log, the last 1,000 app events plus a
  settings snapshot (server host only). Everything is redacted on the phone first (`lib/core/redact.dart`), and the
  driver key and full server address are removed word for word from the log.
- **Results:** 201 "Sent. Thank you." with the first 8 characters of the report id; 401 "The server doesn't
  recognise this driver key."; 403 "This driver key can't send reports (rejected or revoked)."; 429 "Too many reports
  in the last hour. Try again later." (each followed by "Your report is saved on this phone."); 404/503 "This server
  doesn't accept problem reports."; 413 "The report is too large."; 400 "The server couldn't accept this report as
  written." with **Edit report** (`report-edit`) and **Discard** (`report-discard`); no signal, a timeout or a 5xx
  "Not sent. Your report is saved on this phone; send it when you have signal."
- **Saved report:** the report and its form are saved (`report_draft.json`) before sending and deleted only when the
  server takes it. Opening Report a problem then restores the form and offers **Send saved report** (the same review
  again) or **Discard**. It is never sent without that tap.

## Repeater directory (names and positions)

- **CMAT list** (`drive-repeaters`, needs an approved key): fetched at launch when approved, after approval, and on
  "Repeater names" tap. It's cached in `repeaters.json`. An empty answer never wipes existing names.
- **Public node map** (`https://map.meshcore.io/api/v1/nodes`, ~66k nodes, ~17 MB gzipped): the body is streamed and
  split object by object. The app keeps **repeaters (type 2) with a position within 150 km** of the centre, nearest
  first, max 3,000. It skips adverts older than 180 days (never-heard dates are kept) and (0,0) positions, and caps
  names at 64 chars. The cache goes to `node_directory.json`.
  - Refreshed when the cache is older than **7 days** (the app setting; the class default is 24 h), when the drive
    area moves more than **75 km** (half the radius), or when forced.
  - It's triggered at launch (if stale) and on the **first ping of each drive** (around that position).
  - A failure backs off for **30 min**. There's a 20 s idle timeout, a 120 s total cap, and the download stops above
    120 MiB. It never throws: offline only means fewer names.
- **Synced lists (unreleased, `lib/core/repeater_sync.dart`):** on app open, on resume and on a region switch the app
  syncs the roster of the region the phone is in and of the viewed region (`region-repeaters`, ETag/304) and the global
  network list (`GET <server>/api/cmh/network-repeaters`, not deployed yet: a 404 means "not offered", logged only). Both
  are stored in `repeater_sync/` (versioned, atomic, at most 8 rosters, 24 MB per file) and read at launch before any
  network call, so names and pins work offline. Limits: no background fetch; a roster at most once per region per
  10 min on resume (launch always revalidates, a cheap 304); the network list at most once per 6 h unless pull to
  refresh; failures back off; a forced refresh is floored at 10 s. No key, no identifier and no position is sent.
- **Network list replaces the 17 MB download:** once the server offers the network list (and a copy confirmed within
  14 days is stored), the app no longer downloads map.meshcore.io's node list; names come from the network list near the
  phone (same 150 km / 180-day / 3,000 rules). Without it the directory works exactly as before.
- **Lookup order:** region roster, then `drive-repeaters` (both "MeshSonar"), then the network list near the phone, then
  the map.meshcore.io directory (both "map"). A prefix that matches several different keys is "ambiguous" and is never
  guessed; a prefix the region roster marks as shared (`ambiguous: true`) never resolves to one name from any list (a
  longer heard id can still). Two entries with the same full key count as one.

## Export & share

The drive card and drive detail write a Drive Format v1 JSON file (see [DATA_MODEL.md §3](DATA_MODEL.md#3-export-file--drive-format-v1))
to the temp folder and open the platform share sheet (`share_plus`). The server takes at most 5,000 pings per upload,
so a drive with more is written as several files (`...-part1of3.json`, ...), each a complete upload body for the same
session, shared in one sheet; the recorded drive context rides in part 1 only. A drive of 5,000 pings or fewer is the
single file it always was. The drive report shares a `.txt` file and its text.

## When the phone, the radio or the server misbehaves

- **Radio drops mid-drive** (walked away, Bluetooth switched off, radio rebooted): the drive stays open and the status
  row reads "Radio disconnected. Reconnecting (try N)…" (or "Bluetooth is off. Turn it on and MeshSonar reconnects by
  itself."). The app reconnects to the same radio (1 s, then 4, 6, … up to 20 s apart, until it answers or you press
  Stop), rejoins the channel and carries on in the same drive with the same ping cadence. A different radio answering
  at that address is refused.
- **No GPS** (Location turned off, permission taken away): pings wait; after 20 s the status says "No GPS fix. Check
  that Location is on and allowed for MeshSonar." and the drive resumes by itself when GPS is back. A remembered
  position older than 30 s is never used for a ping.
- **Wrong phone clock**: when GPS time and the phone clock differ by more than 5 minutes on three fixes in a row the
  app says so once per drive (the server refuses a ping stamped more than a day ahead).
- **App killed or phone died mid-drive**: every ping is on disk before anything else happens; at the next launch the
  open drive is closed at its last ping and uploaded.
- **Uploads that could not go out** (no signal, server down, rate limit) are tried again at launch and each time the
  app comes back to the front (at most every 2 minutes, never while driving, never during a server-requested wait).
  429 and 503 (with `Retry-After`) pause automatic uploads; 5xx and no network stop the run after the first failure;
  413 halves the request until the server takes it; 401/403 stop the run and refresh the key status. Nothing is
  marked uploaded before a 200.

## Messages

All errors are turned into one short plain-language line (`lib/app/messages.dart`). Data-safety wording ("your data is
safe on this phone") is used for network and server errors. 401, 403, 413 and 429 each get their own text.

**M3 map layers (Nov 12 2026).** Layers sheet > Coverage > **Redundancy** (res-11 cells coloured by how many distinct repeaters were measured there: 1 is a single point of failure; off by default; hides while a time window looks at the past) and Network > **Links by SNR** (a line per located repeater pair, colour = SNR band, width = packets, dashed neutral = seen relaying only; off by default) and **Estimated positions** (repeaters with no GPS drawn at the server's estimate, paler the less sure; tap says it is approximate; on by default). Parity with the website; labels and colours come from the Map Definition; offered only when it advertises `layer.redundancy` / `layer.snrlinks` / `layer.estimated`.

## MeshSonar radio (build 78)

Shown only when the connected radio runs MeshSonar Firmware. More > Radio has a "MeshSonar radio" row with the MeshSonar version and a chip (Paired, Not paired, Not on Wi-Fi). The page has: Pairing (Pair over Wi-Fi, Ask on the radio, Enter address, Forget this radio), Overview, Sharing and wardrive, Log and backlog (save the log to the phone, show GPS points on a map), Map pack (send an `.msmp`), Firmware (check, install over Wi-Fi, send a `.bin`, Beta channel, Daily check, Restart), Radio screen and sounds (name, brightness, timeout, buzzer, events, quiet hours, PIN lock), Owner link (hidden while radio proof is off) and Apps paired with this radio. Lua apps and RF tools (spectrum scan, signal probe) were removed with radio firmware 0.3 and are no longer in the app; old probe records in a radio's log are not shown. The phone and radio must be on the same Wi-Fi with the radio's web console On; Bluetooth chat keeps working without it.
