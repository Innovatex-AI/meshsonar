// The app shell: five tabs on the bar (Chats, Contacts, Map, Tools, Settings; build 83 order) plus the two full-screen
// tabs opened from Tools (Network explorer, Planner), a bottom bar on phones and a navigation rail from 700 dp wide (iPad,
// phones in landscape), and the mini drive bar above the tabs while a drive runs.
//
// Tab API: see shell_controller.dart (ShellScope). Seams for other work: ChatTabHost (chat_tab_host.dart) and
// MiniDriveBar (mini_drive_bar.dart). The last open tab is remembered (UiPrefs.lastTab, by name). A shared plan link that
// reached the app (AppState.planInbox) opens the Plan tab with it (ShellController.openPlan); a Network link
// (AppState.networkInbox) opens the Network tab at its section (ShellController.openNetwork).
import 'dart:async';

import 'package:flutter/material.dart';

import '../../alerts/alerts_runtime.dart';
import '../../app/app_state.dart';
import '../../app/drive_visibility.dart';
import '../alerts/alerts_status_strip.dart';
import '../alerts/in_app_banner.dart';
import '../always_location_screen.dart';
import '../antenna_sheet.dart';
import '../app.dart';
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart' show AppToastHost, AppToastKind, ToastAnchor, dismissAppToast, showAppAlert, showAppToast;
import '../../app/chat_wiring.dart' show ChatWiring;
import '../../chat/mesh_links.dart' show AdvertLink, ContactLink, MeshLinks;
import '../chat/channel_flows.dart' show handleMeshLink;
import '../chat/network_radio.dart' show AppNetworkRadio;
import '../map/main_map_focus.dart' show MainMapFocus;
import '../radio/radio_bar_button.dart' show openRadio;
import '../drive_screen.dart';
import '../onboarding/setup_screen.dart' show openSetup, setupDue;
import '../onboarding/ui_prefs.dart';
import 'blur_bar.dart';
import '../../chat/conversation_row.dart' show unreadCountLabel;
import '../chat/chat_banner_host.dart';
import 'chat_tab.dart';
import 'chat_tab_host.dart';
import 'mini_drive_bar.dart';
import 'more_tab.dart';
import 'network_tab.dart';
import 'plan_tab.dart';
import '../../core/conditions_api.dart' show ConditionsApi;
import '../../core/drive_next.dart' show driveNextTargets;
import '../../core/hex_cells.dart' show loadHexEngine;
import '../../platform/car_map.dart';
import '../../platform/car_speech.dart';
import 'package:h3_flutter/h3_flutter.dart' show H3;
import 'shell_controller.dart';
import '../../platform/open_url.dart' show openInAppBrowser;
import '../../platform/push_channel.dart';
import '../../core/v1/insights_api.dart' show insightsApiFactory;
import '../../platform/car_messaging.dart';
import '../my_repeaters/my_repeaters_common.dart' show favouriteRegionOf, hubUrlOf, myRepeaterAlertsFor, myRepeatersRanked, repeaterChecksFor, ownerStatusOf, ownerStatusWord;
import '../network/network_context.dart' show myNodesOf;
import '../network/nodes/node_ui.dart' show readableName;
import '../network/nodes/node_routes.dart' show openNetworkNode;
import 'siri_screens.dart';
import 'tools_tab.dart';

/// From this width the tabs sit in a rail on the left instead of a bar at the bottom.
const double shellRailWidth = 700;

class HomeShell extends StatefulWidget {
  /// Opens this tab; null restores the last open tab (Chats on a fresh install, build 83: a MeshCore companion first).
  /// The saved tab is a name, so one saved by an older build restores to the same tab.
  final AppTab? initialTab;

  /// Opens where a pre-0.25 tab index lives now (0 Drive, 1 Region, 2 Drives, 3 Radio, 4 Settings). For old callers.
  final int? legacyTab;
  const HomeShell({super.key, this.initialTab, this.legacyTab});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  late final ShellController _shell;
  AppState? _state;
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  bool _antennaSheetScheduled = false, _antennaSheetOpen = false;
  bool _setupScheduled = false;
  bool _restored = false;
  StreamSubscription<PushTap>? _pushTaps;

  /// Keeps every tab's state (map, scroll, More's Navigator) when the layout flips between rail and bar on rotation.
  final _contentKey = GlobalKey();
  AppTab _lastTab = AppTab.chat;

  @override
  void initState() {
    super.initState();
    // The Drive screen is always built (its map and the drive engine's wiring), whichever tab shows first.
    _shell = ShellController(initial: widget.initialTab ?? AppTab.chat)..visited.add(AppTab.drive);
    ShellController.active = _shell;
    _shell.visited.add(_shell.tab);
    _shell.addListener(_onShell);
    // Battery (A2): the compass in Auto mode runs only while the Drive tab is shown and the app is in front.
    DriveVisibility.ensureObserving();
    DriveVisibility.setDriveTab(_shell.tab == AppTab.drive);
    // A tap on a message notification or in-app banner: go to the Chat tab and open that conversation
    // (ChatTabHost.openConversation, set by the chat wiring).
    AlertsHost.runtime.addListener(_bindAlerts);
    _bindAlerts();
    // App 1.0, My repeaters alerts: a tapped repeater alert opens that repeater's page; with alerts on, the push token and list
    // are sent again at launch (iOS can change the token).
    _pushTaps = PushChannel.instance.taps.listen(_openRepeaterAlert);
    // Build 101, CarPlay: the car's Radio tab buttons and its Repeaters tab (lib/platform/car_messaging.dart).
    CarMessaging.action = _carAction;
    CarMessaging.repeaters = _carRepeaters;
    CarMessaging.map = _carMap;
    CarMessaging.gaps = _carGaps;
    CarMessaging.position = _carPosition;
    CarMessaging.conditions = _carConditions;
    CarMessaging.speak = _carSpeak;
    CarMessaging.shellReady();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final tap = await PushChannel.instance.takeLaunchTap();
      if (tap != null && mounted) _openRepeaterAlert(tap);
      if (!mounted) return;
      final app = AppScope.maybeOf(context);
      if (app == null) return;
      repeaterChecksFor(app).start(); // the once-a-day status check, when it is on
      final alerts = myRepeaterAlertsFor(app);
      await alerts.load();
      if (alerts.enabled) unawaited(alerts.sync());
    });
    // iOS only (no-op elsewhere): explain, then ask for "Always" location once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) maybeAskAlwaysLocation(context);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.read(context);
    if (!identical(s, _state)) {
      _state?.removeListener(_onState);
      _state?.planInbox.removeListener(_onPlanInbox);
      _state?.networkInbox.removeListener(_onNetworkInbox);
      _state?.tabRequest.removeListener(_onTabRequest);
      _state = s;
      s.addListener(_onState);
      s.planInbox.addListener(_onPlanInbox);
      s.networkInbox.addListener(_onNetworkInbox);
      s.tabRequest.addListener(_onTabRequest);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _onState();
        _onPlanInbox();
        _onNetworkInbox();
        _onTabRequest();
      });
    }
    if (!_restored) {
      _restored = true;
      if (widget.legacyTab != null) {
        _shell.openLegacy(LegacyTab.fromIndex(widget.legacyTab!));
      } else if (widget.initialTab == null) {
        final saved = AppTab.byName(uiPrefsFor(s).lastTab);
        if (saved != null && saved != _shell.tab) _shell.select(saved);
      }
      _lastTab = _shell.tab;
    }
  }

  AlertsRuntime? _alerts;
  void _bindAlerts() {
    final rt = AlertsHost.runtime.value;
    if (identical(rt, _alerts)) return;
    _alerts?.coordinator.pendingOpen.removeListener(_onPendingOpen);
    _alerts = rt;
    rt?.coordinator.pendingOpen.addListener(_onPendingOpen);
    if (rt?.coordinator.pendingOpen.value != null) WidgetsBinding.instance.addPostFrameCallback((_) => _onPendingOpen());
  }

  void _onPendingOpen() {
    if (!mounted || _alerts?.coordinator.pendingOpen.value == null) return;
    // Notices that are not messages (new node, contact list full, radio disconnected) open a place, not a chat.
    final v = _alerts!.coordinator.pendingOpen.value!;
    if (v.startsWith('tab:')) {
      _alerts!.coordinator.takePendingOpen();
      if (v == 'tab:contacts') _shell.select(AppTab.contacts);
      if (v == 'tab:radio') openConnect(context);
      return;
    }
    if (v.isEmpty) {
      _alerts!.coordinator.takePendingOpen();
      return;
    }
    // A drive on the Drive tab stays on screen: the conversation opens over it and Back returns to the map.
    if (!(_shell.tab == AppTab.drive && (_state?.driving ?? false))) _shell.select(AppTab.chat);
    final key = _alerts!.coordinator.takePendingOpen();
    final open = ChatTabHost.openConversation;
    if (key != null && open != null) open(context, key);
  }

  /// Siri, the home-screen widget and a Live Activity tap ask for Chats or the Map (AppState.tabRequest).
  void _onTabRequest() {
    if (!mounted) return;
    final t = _state?.takeTabRequest();
    if (t == null) return;
    if (t == 'chat') return _shell.select(AppTab.chat);
    if (t == 'drive') return _shell.select(AppTab.drive);
    if (t.startsWith('zoom:')) {
      _shell.select(AppTab.drive);
      MainMapFocus.zoomBy(int.tryParse(t.substring(5)) ?? 1);
      return;
    }
    if (t.startsWith('announce:')) {
      unawaited(_announce(wide: t.endsWith('wide')));
      return;
    }
    if (t.startsWith('web:')) {
      unawaited(openInAppBrowser(Uri.parse(t.substring(4))));
      return;
    }
    if (t.startsWith('mesh:')) {
      unawaited(_openMeshLink(t.substring(5)));
      return;
    }
    if (t.startsWith('open:')) _openScreen(t.substring(5));
  }

  /// A `meshcore://` contact or channel link opened from another app (Android). Asks before adding anything: any web page can
  /// open such a link. Waits for chat when the link started the app.
  Future<void> _openMeshLink(String link) async {
    final chat = ChatWiring.controller.value;
    if (chat == null) {
      if (_waitingMeshLink == null) ChatWiring.controller.addListener(_onChatReady);
      _waitingMeshLink = link;
      return;
    }
    final p = MeshLinks.parse(link);
    final contact = p is ContactLink || p is AdvertLink;
    Navigator.of(context).popUntil((r) => r.isFirst);
    _shell.select(contact ? AppTab.contacts : AppTab.chat);
    if (contact) {
      final name = p is ContactLink ? p.name : '';
      final ok = await showAppAlert(
        context,
        title: name.isEmpty ? 'Add this contact?' : 'Add $name?',
        message: 'It is added to your contacts and to your radio when one is connected.',
        confirmLabel: 'Add',
        cancelLabel: 'Not now',
        dialogKey: const Key('mesh-link-dialog'),
        confirmKey: const Key('mesh-link-confirm'),
      );
      if (ok != true || !mounted) return;
    }
    await handleMeshLink(context, chat, link);
  }

  String? _waitingMeshLink;

  void _onChatReady() {
    final link = _waitingMeshLink;
    if (link == null || ChatWiring.controller.value == null) return;
    ChatWiring.controller.removeListener(_onChatReady);
    _waitingMeshLink = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_openMeshLink(link));
    });
  }

  /// Siri "Open … in MeshSonar": a screen by its spoken name ([siriScreens]).
  void _openScreen(String name) {
    final s = siriScreens[name];
    if (s == null) return;
    // A page left open over the shell would hide the screen asked for.
    Navigator.of(context).popUntil((r) => r.isFirst);
    switch (s) {
      case AppTab t:
        _shell.select(t);
      case MoreItem m:
        _shell.openMore(m);
      case 'radio':
        _shell.select(AppTab.chat);
        unawaited(openRadio(context));
    }
  }

  /// A `meshsonar://radio/announce` link: asks, then sends the radio's advert, nearby or through repeaters, and says how it
  /// went. It asks because any web page can open such a link (Siri and the car use [_carAction], which the person spoke or tapped).
  Future<void> _announce({required bool wide}) async {
    final s = _state;
    if (s == null) return;
    final yes = await showAppAlert(
      context,
      title: wide ? 'Send a flood advert?' : 'Send a zero-hop advert?',
      message: 'Your radio sends its name, and its position if it shares one.',
      confirmLabel: 'Send',
      dialogKey: const Key('announce-link-dialog'),
    );
    if (yes != true || !mounted) return;
    final r = await AppNetworkRadio(s).announce(wide: wide);
    if (!mounted) return;
    showAppToast(context, r.message, kind: r.ok ? AppToastKind.success : AppToastKind.error);
  }

  /// A button on the car's Radio tab. Answers in a few words the car shows for two seconds.
  Future<({bool ok, String message})> _carAction(String name) async {
    final s = _state;
    if (s == null || !mounted) return (ok: false, message: 'MeshSonar is still starting.');
    switch (name) {
      case 'announce_near':
      case 'announce_wide':
        if (!s.connected) return (ok: false, message: 'Connect your radio first.');
        return AppNetworkRadio(s).announce(wide: name == 'announce_wide');
      case 'drive_start':
        if (s.driving) return (ok: false, message: 'A drive is already running.');
        if (!s.connected) return (ok: false, message: s.startDriveWhenConnected());
        await s.startDrive();
        return s.driving ? (ok: true, message: 'Drive started.') : (ok: false, message: 'The drive did not start. Check the app.');
      case 'drive_stop':
        if (!s.driving) return (ok: false, message: 'No drive is running.');
        await s.stopDrive();
        return (ok: true, message: 'Drive stopped and saved.');
      case 'connect':
        if (s.connected) return (ok: true, message: 'Your radio is connected.');
        if (s.reconnecting) return (ok: false, message: 'Your radio dropped. MeshSonar is reconnecting.');
        final r = AlertsHost.runtime.value?.reconnect;
        if (r == null) return (ok: false, message: 'Connect your radio on the iPhone once first.');
        final got = await r.askedFor();
        if (s.connected) return (ok: true, message: 'Connected to ${s.selfInfo?.name ?? 'your radio'}.');
        return (ok: false, message: carConnectWords(got, radio: r.radioName, problem: s.connectError == null ? null : s.connectProblem, why: s.connectError));
      case 'ping':
        if (!s.driving) return (ok: false, message: 'Start a drive first.');
        final p = await s.pingNow();
        return p == null ? (ok: false, message: 'The ping did not go out.') : (ok: true, message: 'Ping sent.');
    }
    return (ok: false, message: 'Unknown button.');
  }

  /// My repeaters for the car's Repeaters tab, worst first; null when they could not load.
  Future<List<Map<String, Object?>>?> _carRepeaters() async {
    if (!mounted) return null;
    final keys = myNodesOf(context).keys;
    if (keys.isEmpty) return const [];
    final api = insightsApiFactory(hubUrlOf(context));
    try {
      final rows = myRepeatersRanked((await api.repeatersByKeys(keys)).where((r) => r.role == 'repeater' || r.role == 'room'), DateTime.now());
      return [
        for (final r in rows)
          {
            'key': r.key,
            'name': readableName(r.label),
            'word': ownerStatusWord(ownerStatusOf(r, DateTime.now())),
            'status': ownerStatusOf(r, DateTime.now()).name,
            'lastTsMs': r.lastHeardAt?.millisecondsSinceEpoch,
            'role': r.role,
          },
      ];
    } catch (_) {
      return null;
    } finally {
      api.close();
    }
  }

  /// My repeaters' statuses for the car's map, kept for two minutes (the map asks at most once a minute).
  Map<String, Map<String, Object?>> _carMine = const {};
  DateTime? _carMineAt;

  /// The CarPlay Map tab (build 103): the 12 repeaters that matter near the car (lib/platform/car_map.dart).
  /// Where the car is: the position CarPlay sent, else the drive's last ping.
  ({double lat, double lon})? _carWhere(double? lat, double? lon) {
    if (lat != null && lon != null) return (lat: lat, lon: lon);
    final s = _state;
    if (s == null) return null;
    final pings = s.drivePings.isNotEmpty ? s.drivePings : s.recentPings;
    return pings.isEmpty ? null : (lat: pings.last.lat, lon: pings.last.lon);
  }

  void _carPosition(double lat, double lon, DateTime at) => _state?.noteCarPosition(lat, lon, at);

  late final H3? _carH3 = loadHexEngine();

  /// Coverage gaps for the car (Drive here tab and the map's Spots layer), nearest first.
  Future<({String state, List<Map<String, Object?>> rows})> _gapRows(double? lat, double? lon, {int limit = 6}) async {
    final s = _state;
    final at = _carWhere(lat, lon);
    if (!mounted || s == null) return (state: 'loading', rows: const <Map<String, Object?>>[]);
    if (at == null) return (state: 'nofix', rows: const <Map<String, Object?>>[]);
    if (!s.viewHoldsPhone) return (state: 'elsewhere', rows: const <Map<String, Object?>>[]);
    final cov = s.networkCoverage;
    if (cov == null) {
      unawaited(s.refreshNetworkCoverage());
      return (state: s.networkCoverageFailed ? 'failed' : 'loading', rows: const <Map<String, Object?>>[]);
    }
    final units = s.units;
    final targets = driveNextTargets(coverage: cov, lat: at.lat, lon: at.lon, h3: _carH3, limit: limit);
    return (state: 'ok', rows: carGapRows(targets, lat: at.lat, lon: at.lon, distance: (m) => units.distance(m)));
  }

  Future<Map<String, Object?>> _carGaps(double? lat, double? lon) async {
    final r = await _gapRows(lat, lon);
    return {'state': r.state, 'rows': r.rows};
  }

  Map<String, Object?>? _carCond;
  DateTime? _carCondAt;
  ({double lat, double lon})? _carCondWhere;

  /// The radio outlook where the car is (meshsonar.com/propagation for that spot), cached ten minutes and per ~5 km.
  Future<Map<String, Object?>> _carConditions(double? lat, double? lon) async {
    final s = _state;
    final at = _carWhere(lat, lon);
    if (!mounted || s == null) return const {'state': 'loading'};
    if (at == null) return const {'state': 'nofix'};
    final was = _carCondWhere, when = _carCondAt, cached = _carCond;
    final near = was != null && (was.lat - at.lat).abs() < 0.05 && (was.lon - at.lon).abs() < 0.05;
    if (cached != null && near && when != null && DateTime.now().difference(when) < const Duration(minutes: 10)) return cached;
    final api = ConditionsApi(s.settings.serverUrl);
    final r = await api.fetch(at.lat, at.lon);
    final c = r.data;
    final m = c == null ? null : carConditions(c, DateTime.now());
    if (m == null) return {'state': r.notFound ? 'none' : 'failed'};
    _carCond = {'state': 'ok', ...m};
    _carCondAt = DateTime.now();
    _carCondWhere = at;
    return _carCond!;
  }

  String _clock(DateTime t) {
    final l = MaterialLocalizations.of(context);
    final tod = TimeOfDay.fromDateTime(t);
    final now = DateTime.now();
    final day = DateTime(t.year, t.month, t.day), today = DateTime(now.year, now.month, now.day);
    final time = l.formatTimeOfDay(tod);
    if (day == today) return time;
    if (day == today.subtract(const Duration(days: 1))) return 'yesterday $time';
    if (day == today.add(const Duration(days: 1))) return 'tomorrow $time';
    return '${l.formatShortMonthDay(t)} $time';
  }

  /// Siri's spoken answers for the hands-free commands (ios/Runner/DriveIntents.swift and the car screen).
  Future<Map<String, Object?>> _carSpeak(String what, double? lat, double? lon) async {
    final s = _state;
    if (s == null || !mounted) return const {'ok': false, 'text': 'MeshSonar is still starting. Try again in a moment.'};
    Map<String, String> names() => {for (final r in s.knownRepeaters) r.key.toLowerCase(): r.name};
    switch (what) {
      case 'repeaters':
        final rows = await _carRepeaters();
        if (!mounted) return const {'ok': false, 'text': ''};
        return {'ok': rows != null, 'text': repeatersSpeech(rows, clock: _clock)};
      case 'conditions':
        final m = await _carConditions(lat, lon);
        if (!mounted) return const {'ok': false, 'text': ''};
        return {'ok': m['state'] == 'ok', 'text': conditionsSpeech(m, clock: _clock)};
      case 'gap':
        final r = await _gapRows(lat, lon, limit: 4);
        final row = r.rows.isEmpty ? null : r.rows.first;
        return {
          'ok': row != null,
          'text': gapSpeech(row, state: r.state),
          if (row != null) ...{'lat': row['lat'], 'lon': row['lon'], 'label': row['label']},
        };
      case 'ping':
        if (!s.connected) return const {'ok': false, 'text': 'Connect your radio first.'};
        if (!s.driving) return const {'ok': false, 'text': 'Start a drive first, then ask for a ping.'};
        final p = await s.pingNow();
        return {'ok': p != null, 'text': pingSpeech(p, names())};
      case 'lastping':
        final pings = s.drivePings;
        if (!s.driving || pings.isEmpty) return const {'ok': false, 'text': ''};
        final p = pings.last;
        return {'ok': true, 'text': pingSpeech(p, names()), 'atMs': p.ts.millisecondsSinceEpoch};
      case 'stop':
        if (!s.driving) return const {'ok': false, 'text': 'No drive is running.'};
        final st = CarMessaging.status?.call() ?? const {};
        final started = st['startedAtMs'];
        final minutes = started is int ? DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(started)).inMinutes : 0;
        final pings = s.txPingCount, heard = s.heardCount;
        await s.stopDrive();
        return {'ok': true, 'text': driveSummarySpeech(minutes: minutes, pings: pings, heard: heard)};
    }
    return const {'ok': false, 'text': "I don't know that one."};
  }

  Future<List<Map<String, Object?>>> _carMap(double? lat, double? lon, String layer) async {
    final s = _state;
    if (!mounted || s == null) return const [];
    if (layer == 'spots') {
      final r = await _gapRows(lat, lon, limit: 6);
      return [
        for (final g in r.rows)
          {
            'key': 'gap-${g['lat']}-${g['lon']}',
            'name': (g['kind'] == 'silent') ? 'Silent spot' : 'Not driven yet',
            'lat': g['lat'],
            'lon': g['lon'],
            'status': g['kind'],
            'word': g['detail'],
            'km': (g['metres'] as int) / 1000,
            'away': s.units.distance((g['metres'] as int).toDouble()),
            'gap': true,
          },
      ];
    }
    final pings = s.drivePings.isNotEmpty ? s.drivePings : s.recentPings;
    final where = _carWhere(lat, lon);
    if (where == null) return const [];
    lat = where.lat;
    lon = where.lon;
    final mine = myNodesOf(context).keys.map((k) => k.toLowerCase()).toSet();
    final at = _carMineAt;
    if (mine.isNotEmpty && (at == null || DateTime.now().difference(at) > const Duration(minutes: 2))) {
      final rows = await _carRepeaters();
      if (rows != null) {
        _carMine = {for (final r in rows) (r['key'] as String).toLowerCase(): r};
        _carMineAt = DateTime.now();
      }
    }
    final pins = nearestCarRepeaters(
      // Around the car, not the list of one region: before build 179 the car got the server's own list (Columbus), so far from
      // there "Repeaters near you" named repeaters hundreds of miles away.
      all: s.repeatersAround(lat, lon, always: layer == 'mine' ? mine : const {}),
      lat: lat,
      lon: lon,
      mine: mine,
      mineStatus: _carMine,
      heard: heardOnDrive(pings),
      lastPing: s.driving && pings.isNotEmpty ? lastPingEchoes(pings.last) : const {},
      driving: s.driving,
      distance: s.units.distance,
      limit: layer == 'mine' ? 1000 : carMapMaxPins,
    );
    return layer == 'mine' ? pins.where((p) => p['mine'] == true).take(carMapMaxPins).toList() : pins;
  }

  /// Plan links waiting in the inbox open the Plan tab. When several arrived at once only the newest counts (the person
  /// opened that one last), as a newer request replaces one the Plan tab has not taken yet.
  void _onPlanInbox() {
    final inbox = _state?.planInbox;
    if (!mounted || inbox == null) return;
    Uri? last;
    for (var u = inbox.take(); u != null; u = inbox.take()) {
      last = u;
    }
    if (last != null) _shell.openPlan(PlanRequest.openLink(last));
  }

  /// Network links waiting in the inbox open the Network tab; as with plan links only the newest counts.
  void _onNetworkInbox() {
    final inbox = _state?.networkInbox;
    if (!mounted || inbox == null) return;
    NetworkRequest? last;
    for (var r = inbox.take(); r != null; r = inbox.take()) {
      last = r;
    }
    if (last != null) {
      // A link asks for a view: pages left open over the shell (a tool, a site page, a packet) would hide it, since the
      // sections open their pages on this navigator. Close them first, as "Show on map" does.
      Navigator.of(context).popUntil((r) => r.isFirst);
      _shell.openNetwork(last);
    }
  }

  void _onShell() {
    final s = _state;
    final tab = _shell.tab;
    DriveVisibility.setDriveTab(tab == AppTab.drive);
    if (s != null) {
      if (tab != _lastTab) unawaited(uiPrefsFor(s).setLastTab(tab.name));
    }
    _lastTab = tab;
  }

  void _onState() {
    final s = _state;
    if (s == null || !mounted) return;
    // First use (Dec 14 2026): a radio is connected and this phone's account still has no name of its own: the setup page,
    // once. It carries the antenna row, so the antenna sheet is not shown on top of it.
    if (!_setupScheduled && setupDue(s)) {
      _setupScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !setupDue(s)) return;
        s.takeAntennaPrompt();
        unawaited(openSetup(_contentKey.currentContext ?? context));
      });
      return;
    }
    // A radio connected for the first time: ask about its antenna once the connect screen has closed.
    if (s.antennaPromptPending && !_antennaSheetScheduled) {
      _antennaSheetScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _antennaSheetScheduled = false;
        // A radio that dropped and came back while the question is open does not ask it a second time.
        if (!mounted || !s.takeAntennaPrompt() || _antennaSheetOpen) return;
        _antennaSheetOpen = true;
        unawaited(showAntennaSheet(context, userInitiated: false).whenComplete(() => _antennaSheetOpen = false));
      });
    }
    if (s.pendingNotice == null) return;
    final msg = s.takeNotice();
    if (msg == null) return;
    // The finished dock already says "Drive saved" (Drive plan 4.18 rule 3): the same sentence as a toast is deleted.
    if (msg.startsWith('Drive saved') && _shell.tab == AppTab.drive) return;
    // Top-anchored on the Drive tab (its bottom is the dock and controls), bottom elsewhere (AppToastHost below).
    showAppToast(_contentKey.currentContext ?? context, msg, duration: const Duration(seconds: 6));
  }

  void _openRepeaterAlert(PushTap tap) {
    if (!mounted) return;
    openNetworkNode(context, baseUrl: hubUrlOf(context), regionSlug: favouriteRegionOf(context, tap.key) ?? 'hub', nodeKey: tap.key);
  }

  @override
  void dispose() {
    dismissAppToast();
    _pushTaps?.cancel();
    if (CarMessaging.action == _carAction) CarMessaging.action = null;
    if (CarMessaging.repeaters == _carRepeaters) CarMessaging.repeaters = null;
    if (CarMessaging.map == _carMap) CarMessaging.map = null;
    if (CarMessaging.gaps == _carGaps) CarMessaging.gaps = null;
    if (CarMessaging.position == _carPosition) CarMessaging.position = null;
    if (CarMessaging.conditions == _carConditions) CarMessaging.conditions = null;
    if (CarMessaging.speak == _carSpeak) CarMessaging.speak = null;
    _state?.removeListener(_onState);
    _state?.planInbox.removeListener(_onPlanInbox);
    _state?.networkInbox.removeListener(_onNetworkInbox);
    _state?.tabRequest.removeListener(_onTabRequest);
    ChatWiring.controller.removeListener(_onChatReady);
    _shell.removeListener(_onShell);
    AlertsHost.runtime.removeListener(_bindAlerts);
    _alerts?.coordinator.pendingOpen.removeListener(_onPendingOpen);
    if (identical(ShellController.active, _shell)) ShellController.active = null;
    _shell.dispose();
    super.dispose();
  }

  /// A tap on the tab bar or the rail: a selection tick when the tab changes (Settings > Haptics switches it off).
  void _onTabTap(int i) {
    final t = AppTab.barTabs[i];
    if (t != _shell.tab) unawaited(AppHaptics.selection());
    _shell.select(t);
  }

  Widget _page(AppTab t) => switch (t) {
        AppTab.chat => const ChatTab(),
        AppTab.contacts => const ChatTab(kind: ChatTabKind.contacts),
        AppTab.tools => const ToolsTab(),
        AppTab.drive => const DriveScreen(),
        AppTab.network => const NetworkTab(),
        AppTab.plan => const PlanTab(),
        AppTab.more => const MoreTab(),
      };

  /// The Chat tab's icon, with the unread count when chat services report one.
  Widget _icon(AppTab t, {required bool selected}) {
    final icon = t.iconWidget(selected: selected);
    // A drive that is recording shows a red dot on the Drive tab (build 76), so it is plain from any tab that it runs.
    if (t == AppTab.drive) {
      return Builder(builder: (context) {
        final driving = AppScope.maybeOf(context)?.driving ?? false;
        if (!driving) return icon;
        return Badge(key: const Key('drive-badge'), smallSize: 9, backgroundColor: Theme.of(context).colorScheme.error, child: icon);
      });
    }
    if (t != AppTab.chat) return icon;
    return ListenableBuilder(
      listenable: Listenable.merge([ChatTabHost.provider, ChatTabHost.provider.value?.changes]),
      builder: (_, _) {
        final n = ChatTabHost.unread;
        if (n <= 0) return icon;
        return Badge(key: const Key('chat-badge'), label: Text(unreadCountLabel(n)), child: icon);
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ChatBannerHost(
      child: ShellScope(
      controller: _shell,
      child: ListenableBuilder(
        listenable: _shell,
        builder: (context, _) {
          final tab = _shell.tab;
          final wide = MediaQuery.sizeOf(context).width >= shellRailWidth;
          final immersive = _shell.immersive;
          final onDrive = tab == AppTab.drive;
          // Phone: the body runs behind the translucent tab bar (extendBody). The Drive tab uses that room; every other
          // tab is padded up to the bar so nothing sits underneath it. Wide: the rail sits beside the body, no overlap.
          final behindBar = !wide;
          return PopScope(
            // Android Back: see ShellController.onSystemBack.
            canPop: _shell.backLeavesApp,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) _shell.onSystemBack();
            },
            child: ScaffoldMessenger(
            key: _messengerKey,
            child: Scaffold(
              extendBody: behindBar,
              body: _DrivingOnly(child: Builder(builder: (context) {
                // With extendBody the body's bottom padding is the bar's height (the device inset when it is hidden).
                final barPad = behindBar ? MediaQuery.paddingOf(context).bottom : 0.0;
                // Wide (rail, no tab bar): nothing at the bottom takes the device inset (the Android gesture bar or taskbar, the
                // iPad home indicator), so a page keeps it, except while the mini drive bar sits under the page: then the bar
                // keeps clear of it instead. Stripping it here put the Network card and the Plan sheet under the gesture bar
                // on an Android tablet (2026-11-28).
                final wideInset = wide ? MediaQuery.paddingOf(context).bottom : 0.0;
                // Read through _DrivingOnly: the shell rebuilds when a drive starts or ends, not on every AppState tick.
                final wideBar = wide && !onDrive && _DrivingOnly.of(context);
                final pages = IndexedStack(
                  index: tab.index,
                  children: [
                    // Hidden tabs keep their state but get a disabled TickerMode: their animations and 1 s clocks stop (battery plan A5).
                    for (final t in AppTab.values)
                      if (_shell.visited.contains(t) || t == AppTab.drive)
                        TickerMode(
                          enabled: t == tab,
                          // Drive runs behind the tab bar, except while the alerts strip sits between them (AlertsStripSeat).
                          child: t == AppTab.drive
                              ? AlertsStripSeat(child: _page(t))
                              : MediaQuery.removePadding(context: context, removeBottom: !wide || wideBar, child: AlertsStripSeat(drive: false, child: _page(t))),
                        )
                      else
                        const SizedBox.shrink(),
                  ],
                );
                // The Drive tab already is the drive screen (its dock is the bar); the bar is for every other tab.
                final bar = onDrive ? const SizedBox.shrink() : MiniDriveBar(onOpen: _shell.openDrive);
                final content = AppToastHost(
                  anchor: onDrive ? ToastAnchor.top : ToastAnchor.bottom,
                  // Drive: below the region chip and up to two state chips (plan 4.18); elsewhere above the tab bar.
                  inset: onDrive ? 96 : 72,
                  band: onDrive,
                  child: InAppBannerHost(
                    child: Column(key: _contentKey, children: [
                      Expanded(child: pages),
                      // Drive: the Dock says Reconnecting… / Not connected itself, so the strip's radio row is not repeated there.
                      // Wide: the strip is the lowest thing on the screen unless the drive bar is under it, so it keeps clear of Android's
                      // taskbar, which covered its buttons on a real tablet (2026-12-26).
                      AlertsStatusStrip(bottomInset: wide ? (wideBar ? 0 : wideInset) : (onDrive ? barPad : 0), radioRow: !onDrive),
                      bar,
                      SizedBox(height: onDrive ? 0 : (wideBar ? wideInset : barPad)),
                    ]),
                  ),
                );
                if (!wide) return content;
                return Row(children: [
                  if (!immersive) ...[
                    SafeArea(
                      right: false,
                      child: NavigationRail(
                        key: const Key('shell-rail'),
                        selectedIndex: tab.barIndex,
                        labelType: NavigationRailLabelType.all,
                        onDestinationSelected: _onTabTap,
                        destinations: [
                          for (final t in AppTab.barTabs)
                            NavigationRailDestination(
                              icon: _icon(t, selected: false),
                              selectedIcon: _icon(t, selected: true),
                              label: Text(t.label),
                            ),
                        ],
                      ),
                    ),
                    const VerticalDivider(width: 1),
                  ],
                  // Its own semantic node: a page of the tabs with their own navigator (Tools, Settings) hides what was painted before
                  // it, and that was the rail, so VoiceOver had no tabs there (iPad, 2026-12-25).
                  Expanded(child: Semantics(container: true, explicitChildNodes: true, child: content)),
                ]);
              })),
              bottomNavigationBar: wide || immersive
                  ? null
                  : BlurBar(
                      // Like the iOS tab bar, the labels grow only a little with Dynamic Type: at AX3 a full-size label
                      // would push the bar off the bottom of the screen. VoiceOver still reads the full label.
                      // withClampedTextScaling reads the MediaQuery the Scaffold gives its bottom bar (top padding removed).
                      // Copying the outer MediaQuery here put the status-bar inset back, and the bar's SafeArea then added
                      // it above the icons: a blank band as tall as the status bar (62 pt on an iPhone 17 Pro) on every tab.
                      // Build 91: on a phone as narrow as an iPhone SE (five tabs of 75 pt) even 1.3x broke "Contacts" and
                      // "Settings" over two lines at AX sizes, so the labels stay at their normal size there, as iOS's own
                      // tab bar does (it shows the large-content viewer on a long press instead).
                      child: MediaQuery.withClampedTextScaling(
                        maxScaleFactor: MediaQuery.sizeOf(context).width < 400 ? 1.0 : 1.3,
                        child: NavigationBar(
                        key: const Key('shell-tabs'),
                        backgroundColor: Colors.transparent,
                        surfaceTintColor: Colors.transparent,
                        elevation: 0,
                        selectedIndex: tab.barIndex,
                        onDestinationSelected: _onTabTap,
                        destinations: [
                          for (final t in AppTab.barTabs)
                            NavigationDestination(
                              icon: _icon(t, selected: false),
                              selectedIcon: _icon(t, selected: true),
                              label: t.label,
                            ),
                        ],
                        ),
                      ),
                    ),
            ),
          ));
        },
      ),
      ),
    );
  }
}

/// Tells the widgets under it whether a drive is running, and rebuilds them only when that changes (not on every
/// AppState notification, which can be several a second while driving).
class _DrivingOnly extends StatefulWidget {
  final Widget child;
  const _DrivingOnly({required this.child});

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_DrivingFlag>()?.driving ?? false;

  @override
  State<_DrivingOnly> createState() => _DrivingOnlyState();
}

class _DrivingOnlyState extends State<_DrivingOnly> {
  AppState? _s;
  bool _driving = false;

  void _changed() {
    final d = _s?.driving ?? false;
    if (d != _driving) setState(() => _driving = d);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = (context.getElementForInheritedWidgetOfExactType<AppScope>()?.widget as AppScope?)?.notifier;
    if (!identical(s, _s)) {
      _s?.removeListener(_changed);
      _s = s;
      _s?.addListener(_changed);
      _driving = s?.driving ?? false;
    }
  }

  @override
  void dispose() {
    _s?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _DrivingFlag(driving: _driving, child: widget.child);
}

class _DrivingFlag extends InheritedWidget {
  final bool driving;
  const _DrivingFlag({required this.driving, required super.child});

  @override
  bool updateShouldNotify(_DrivingFlag old) => old.driving != driving;
}
