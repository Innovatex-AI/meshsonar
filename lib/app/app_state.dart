// App-wide state: settings, radio connection, the running drive, live stats and sync.
// A plain ChangeNotifier (no state-management packages). The UI reads it through AppScope.
//
// Save-first rule: every ping the engine finishes is appended to the DriveStore before anything else
// happens to it. If a write fails, the ping stays in memory and is retried on the next ping and at Stop,
// and the user is told. Sync failures never touch stored pings.
import '../radio/tools/device_settings.dart' show BatteryChemistry, activeBatteryChemistry;
import '../radio/tools/telemetry_history.dart';
import '../platform/drive_live_activity.dart';
import '../core/smart_ping.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File, Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:h3_flutter/h3_flutter.dart' show H3;

import '../core/antenna_profile.dart';
import '../core/api.dart';
import '../core/app_foreground.dart';
import '../core/claim_flow.dart';
import '../core/cmat_client.dart' show HttpCmatClient;
import '../core/coverage_query.dart';
import '../core/coverage_v2.dart';
import '../core/signal_scale.dart';
import '../core/diagnostics.dart';
import '../core/data_categories.dart' show CategoryId, dataCategories;
import '../core/drive_context.dart' show ContextSyncLedger, stripContextCategories, stripUnsentContextCategories;
import '../core/drive_context_session.dart';
import '../core/drive_health_sink.dart';
import '../core/drive_timing.dart';
import '../core/gps_health.dart';
import '../core/power_profile.dart';
import '../core/plan/plan_store.dart';
import '../core/driver_account.dart';
import '../core/driver_settings.dart' show SettingField;
import '../core/driver_summary.dart';
import '../core/map_links.dart';
import '../core/repeater_reach.dart';
import '../core/time_format.dart' show activeTimeZone;
import '../core/drive_store.dart' show ChunkedExport, TraceStore, closeOrphanedSessions;
import '../core/heard.dart';
import '../core/model.dart';
import '../core/etag_client.dart';
import '../core/idle_region_watcher.dart';
import '../core/region_cache.dart';
import '../core/region_lookup.dart';
import '../core/region_pick.dart';
import '../core/region_preset.dart';
import '../core/region_stats_api.dart' show HubRegions, RegionCatalogEntry;
import '../core/region_tracker.dart';
import '../core/repeater_directory.dart';
import '../core/repeater_sync.dart';
import '../core/startup_location.dart';
import '../core/report_body.dart';
import '../core/server_url.dart';
import '../core/sync_service.dart' show DefaultSyncService;
import '../chat/channel_secret.dart' show hashtagSecret16, publicChannelSecret16, regionSecret16;
import '../core/drive_end.dart';
import '../core/observer_status.dart';
import '../core/hex_cells.dart' show hexCellOf, hexId, loadHexEngine;
import '../core/observer_engine.dart';
import '../core/observer_identity.dart';
import '../core/plan/plan_repository.dart';
import '../core/privacy_zones.dart' show distanceM;
import '../core/telemetry.dart';
import '../core/telemetry_uploader.dart';
import '../core/phone_sensors.dart';
import '../core/units.dart';
import '../core/user_agent.dart';
import 'build_flags.dart';
import '../platform/app_lifecycle_bridge.dart';
import '../platform/coverage_tile_disk_cache.dart';
import '../platform/test_device.dart' show TestDeviceReason;
import '../radio/packet.dart' show MeshPacket;
import '../radio/radio_api.dart';
import '../radio/radio_session_impl.dart';
import '../core/mqtt/radio_handoff.dart' show MeshSonarRadioUplink, RadioBacklogPuller, RadioHandoffStatus;
import '../radio/companion_link.dart' show MeshCoreCompanionLink;
import '../radio/protocol.dart' show DefaultFloodScopeFrame, encodeGetDefaultFloodScope;
import '../radio/session.dart' show LinkState;
import '../radio/session_manager.dart';
import '../radio/simulator.dart' show SimulatedRadioScanner;
import '../core/wardrive_api.dart';
import '../radio/radio_leftovers.dart';
import '../radio/repeater_probe.dart';
import '../radio/inbound.dart' show FloodScope;
import '../radio/wardrive_engine.dart' show DefaultWardriveEngine, floodScopeWords;
import 'gps_monitor.dart';
import '../core/privacy_zone_store.dart' show MemoryPrivacyZoneStore;
import '../core/region_neighbours.dart';
import '../core/v1/favourites_store.dart';
import 'account_sync.dart';
import 'claims.dart';
import 'driver_key_vault.dart';
import 'person_devices.dart';
import 'person_observers.dart';
import 'repeater_batch.dart';
import 'radio_proof.dart';
import 'driver_settings_controller.dart';
import 'privacy_zones_controller.dart';
import 'region_answer_uploader.dart';
import 'repeater_readings.dart';
import 'context_upload_hook.dart';
import 'drive_context_hook.dart';
import 'connect_errors.dart';
import 'messages.dart';
import 'network_inbox.dart';
import 'plan_inbox.dart';
import 'ping_feedback.dart';
import 'services.dart';
import 'app_flags.dart' show AppFlags;
import 'chat_wiring.dart' show ChatWiring;
import 'chat_controller.dart' show ChatController;
import 'meshtrack_wiring.dart' show FileMtLastKnownStore, MeshTrackGroupOps, MeshTrackService, MeshTrackWiring, MtChatBinding, MtLastKnownStore;
import 'drive_auto_end_notice.dart';
import 'drive_power_governor.dart' show DriveAutoEnd;
import '../core/report/report_model.dart' show DriveRoutes;

part 'observer_wiring.dart';

enum RadioKind { none, bluetooth, simulator }

/// What became of a problem report the person sent.
class ProblemReportOutcome {
  final bool sent;

  /// The server refused the report as written (400): sending it again won't help, editing it might.
  final bool rejected;

  /// Plain-language result to show.
  final String message;
  const ProblemReportOutcome({required this.sent, required this.message, this.rejected = false});
}

class AppState extends ChangeNotifier with _ObserverWiring {
  final AppServices services;
  AppState(this.services);

  // ---------- settings ----------
  Settings _settings = const Settings();
  Settings get settings => _settings;

  /// Distance/speed/height formatting for the current Units setting (Auto follows the phone's region).
  Units get units => Units.resolve(_settings.units, localeName: localeNameProvider(), overrides: _settings.unitOverrides);

  /// The device locale name for Auto units; tests replace it so results do not depend on the host Mac's region.
  static String? Function() localeNameProvider = () {
    try {
      return Platform.localeName;
    } catch (_) {
      return null;
    }
  };
  bool _loaded = false;
  bool get loaded => _loaded;

  CmatClient? _client;
  CmatClient get client {
    final url = Uri.tryParse(_settings.serverUrl) ?? Uri.parse(const Settings().serverUrl);
    if (_client == null || _client!.baseUrl != url) {
      _client = services.cmatClientFactory(url);
      final c = _client;
      if (c is HttpCmatClient) c.driverKeyProvider = () => _settings.driverKey;
    }
    return _client!;
  }

  SyncService? _sync;
  CmatClient? _syncClient;
  SyncService get _syncService {
    final c = client;
    if (_sync == null || !identical(_syncClient, c)) {
      _syncClient = c;
      final s = _sync = services.syncServiceFactory(c);
      // Drive context (stream 7 WP5): the upload server's capabilities and the opt-out switches (with the
      // disclosure gate) decide what rides with a drive.
      if (s is DefaultSyncService) {
        s
          ..capabilities = _uploadCapabilities
          ..categoryOn = collectionOn
          ..zones = privacyZones.ensureLoaded;
      }
    }
    return _sync!;
  }

  bool get hasKey => (_settings.driverKey ?? '').isNotEmpty;
  bool get keyApproved => hasKey && _settings.keyStatus == DriverKeyStatus.approved;

  /// Deletes the weather answers that builds before 1.0.30 kept on the phone. Never throws.
  Future<void> clearDriveWeatherCache() async {
    final rc = services.regionCache?.dir;
    if (rc == null) return;
    try {
      await Directory('${rc.parent.path}${Platform.pathSeparator}drive_env').delete(recursive: true);
    } catch (_) {}
  }

  // ---------- Plan tools (lib/core/plan, lib/ui/plan): the last good answer of each tool, kept on disk for offline ----------
  PlanStore? _planStore;

  /// Last results of the native Plan tools (link profile, painted coverage, channel load). Memory only when there is no cache dir.
  PlanStore get planStore {
    final rc = services.regionCache?.dir;
    return _planStore ??= PlanStore(dir: rc == null ? null : Directory('${rc.parent.path}${Platform.pathSeparator}plan_tools'), clock: services.clock);
  }

  /// What the app still has to take off a radio (lib/radio/radio_leftovers.dart).
  late final RadioLeftovers leftovers = RadioLeftovers(switch (services.uiPrefsFile?.parent) {
    null => null,
    final d => File('${d.path}${Platform.pathSeparator}radio_leftovers.json'),
  });

  /// Chat hooks: a drive put its channel in a slot of the radio, or took it off again.
  Future<void> Function(String radioKey, int slot, String name, Uint8List secret16)? onDriveChannelAdded;
  Future<void> Function(String radioKey)? onDriveChannelRemoved;

  /// The drive's channel is written down before it goes on the radio, so it comes off again whatever happens in between.
  void _watchDriveChannel(CompanionLink link) {
    if (link is! MeshCoreCompanionLink) return;
    link
      ..onChannelAdding = (name, _) async {
        final radio = _radioKey;
        if (driving && radio != null) leftovers.channelAdding(radio, name);
      }
      ..onChannelAdded = (slot, name, secret) {
        final radio = _radioKey;
        if (radio != null) unawaited(onDriveChannelAdded?.call(radio, slot, name, secret));
      };
  }

  Future<void>? _tidying;
  Future<void>? _removing;
  bool _driveStarting = false;

  /// Leaves the radio as other apps expect it: no region override, and nothing on it that only a drive of this app needed.
  /// Runs after a connect and after a drive; never during one.
  Future<void> _tidyRadio({bool afterDrive = false}) {
    final before = _tidying, link = _link;
    late final Future<void> run;
    run = () async {
      if (afterDrive && link is MeshCoreCompanionLink) await link.clearFloodScope();
      await before;
      await _tidyNow();
    }()
        .whenComplete(() {
      if (identical(_tidying, run)) _tidying = null;
    });
    return _tidying = run;
  }

  /// How long a connect waits for the radio's stored messages before it takes the channel they may belong to off.
  @visibleForTesting
  Duration leftoverDrainWait = const Duration(seconds: 60);

  Future<void> _tidyNow() async {
    final l = _link, radio = _radioKey;
    bool drive() => driving || _driveStarting;
    if (drive() || l is! MeshCoreCompanionLink || !l.isConnected || radio == null || !leftovers.any(radio)) return;
    try {
      await leftovers.takeOff(l, radio, channel: false);
      if (drive() || leftovers.channel(radio) == null) return;
      // Messages waiting on the radio name their channel by slot: read them while the slot still holds it.
      if (!l.sync.caughtUp) await l.sync.firstDrainDone.timeout(leftoverDrainWait);
      await l.sync.drain();
      if (drive()) return;
      await (_removing = () async {
        if (!await leftovers.takeOff(l, radio)) return;
        await l.sync.drain();
        await onDriveChannelRemoved?.call(radio);
      }());
    } catch (_) {
      // Still written down: the next connect tries again.
    } finally {
      _removing = null;
    }
  }

  /// Saved plans of the Master Planner (lib/core/plan/plan_repository.dart). Memory only when the build gives none (tests).
  late final PlanRepository plans = services.planRepository ?? MemoryPlanRepository();

  /// Shared plan links that reached the app and wait for the Plan tab (lib/app/plan_inbox.dart). Fed from
  /// [AppServices.incomingLinks] from [init] on; a pasted link goes in with [PlanInbox.offer].
  final PlanInbox planInbox = PlanInbox();

  /// Network links (lib/app/network_inbox.dart) waiting for the Network tab: every incoming link that is not a plan link
  /// is offered here (AZ-3.1).
  final NetworkInbox networkInbox = NetworkInbox();
  StreamSubscription<Uri>? _incomingLinkSub;

  /// Routes one incoming link: an app action (Siri, the widget, a Live Activity tap), a plan link to [planInbox], a
  /// Network route to [networkInbox]; anything else is ignored.
  bool offerLink(Uri u) => _meshLink(u) || _actionLink(u) || planInbox.offer(u) || networkInbox.offer(u) || _siteLink(u);

  /// A meshsonar.com page the phone sent here that no screen of the app shows: opened as the web page it is, not dropped.
  bool _siteLink(Uri u) {
    if (u.scheme != 'https' || !(u.host == 'meshsonar.com' || u.host.endsWith('.meshsonar.com'))) return false;
    tabRequest.value = 'web:$u';
    return true;
  }

  /// `meshcore://contact/add…` and `meshcore://channel/add…` from another app: the shell asks, then adds it.
  bool _meshLink(Uri u) {
    if (u.scheme != 'meshcore') return false;
    tabRequest.value = 'mesh:$u';
    return true;
  }

  DateTime? _startDriveAsked;

  /// Start drive was asked for (Siri, the car, the widget) before the radio is connected, as when that opened the app: the
  /// drive starts if the radio connects within a minute. Returns what to tell the person.
  String startDriveWhenConnected() {
    _startDriveAsked = services.clock();
    return 'Connect your radio. The drive starts when it is connected.';
  }

  void _startDriveIfAsked() {
    final at = _startDriveAsked;
    _startDriveAsked = null;
    if (at == null || driving || services.clock().difference(at).abs() > const Duration(minutes: 1)) return;
    unawaited(startDrive());
  }

  /// What an app action asked the shell for: 'chat', 'drive', 'mesh:LINK', 'web:URL', 'open:SCREEN', 'announce:wide' or 'announce:near', 'zoom:LEVELS'; the
  /// shell takes it ([takeTabRequest]).
  final ValueNotifier<String?> tabRequest = ValueNotifier<String?>(null);

  String? takeTabRequest() {
    final v = tabRequest.value;
    tabRequest.value = null;
    return v;
  }

  /// `meshsonar://drive/start`, `/stop`, `/ping`, `meshsonar://drive`, `meshsonar://chats`, `meshsonar://open/<screen>`,
  /// `meshsonar://radio[/announce]`, `meshsonar://map/zoomin|zoomout`.
  bool _actionLink(Uri u) {
    if (u.scheme != 'meshsonar') return false;
    final path = u.path.replaceAll('/', '');
    switch (u.host) {
      case 'chats':
        tabRequest.value = 'chat';
        return true;
      case 'drive':
        tabRequest.value = 'drive';
        if (path == 'start') {
          if (driving) {
            _say('A drive is already running.');
          } else if (!connected) {
            _say(startDriveWhenConnected());
          } else {
            unawaited(startDrive());
          }
        } else if (path == 'stop') {
          _startDriveAsked = null;
          if (driving) unawaited(stopDrive());
        } else if (path == 'ping') {
          if (driving) {
            unawaited(pingNow());
          } else {
            _say('Start a drive first, then ask for a ping.');
          }
        }
        return true;
      // Siri everywhere (Dec 7 2026, ios/Runner/DriveIntents.swift): the shell takes these (home_shell.dart _onTabRequest).
      case 'open': // meshsonar://open/<screen>: chats, contacts, map, tools, settings, planner, network, radio, conditions, …
        if (path.isEmpty) return false;
        tabRequest.value = 'open:$path';
        return true;
      case 'radio': // meshsonar://radio, meshsonar://radio/announce?wide=1
        tabRequest.value = path == 'announce' ? 'announce:${u.queryParameters['wide'] == '1' ? 'wide' : 'near'}' : 'open:radio';
        return true;
      case 'map': // meshsonar://map/zoomin, meshsonar://map/zoomout (?by=2 for more than one level)
        final by = (int.tryParse(u.queryParameters['by'] ?? '') ?? 1).clamp(1, 6);
        if (path != 'zoomin' && path != 'zoomout') return false;
        tabRequest.value = 'zoom:${path == 'zoomin' ? by : -by}';
        return true;
    }
    return false;
  }

  void _listenForLinks() {
    final links = services.incomingLinks;
    if (links == null || _incomingLinkSub != null) return;
    try {
      _incomingLinkSub = links().listen(offerLink, onError: (Object e) => _logError('Incoming link failed', e));
    } catch (e) {
      _logError('Incoming links unavailable', e);
    }
  }

  /// The server the Plan tools ask: the viewed region's own host (its repeaters and boundary feed the coverage model),
  /// else the server the app is set to.
  String get planBaseUrl => viewingRegion?.url ?? _settings.serverUrl;

  // ---------- driver summary (the account's history beyond this phone: lib/core/driver_summary.dart) ----------
  DriverSummaryCache? _driverSummaryCache;

  /// The upload server (the one the key belongs to) serves `driver-summary` and the key can use it (approved or
  /// pending; a rejected or revoked key would be refused). Unknown capability counts as no.
  bool get driverSummaryAvailable =>
      (uploadSiteConfig?.driverSummary ?? false) && hasKey && (_settings.keyStatus == DriverKeyStatus.approved || _settings.keyStatus == DriverKeyStatus.pending);

  String? _driverSummaryTag() {
    final key = _settings.driverKey;
    if (key == null || key.isEmpty) return null;
    return DriverSummaryCache.tagOf(Uri.tryParse(_settings.serverUrl)?.host ?? _settings.serverUrl, key);
  }

  DriverSummaryCache _summaryCache() {
    final rc = services.regionCache?.dir;
    return _driverSummaryCache ??= DriverSummaryCache(
        dir: rc == null ? null : Directory('${rc.parent.path}${Platform.pathSeparator}driver_summary'), clock: services.clock);
  }

  /// The stored account summary without asking the server (null when none).
  Future<DriverSummaryResult?> storedDriverSummary() async {
    final tag = _driverSummaryTag();
    return tag == null ? null : _summaryCache().stored(tag);
  }

  /// The account summary: the stored answer while it is under 5 minutes old, else the server's (a forced refresh is
  /// floored at 10 s). A failed ask serves the stored copy flagged stale. Throws [CmatException] with nothing stored.
  Future<DriverSummaryResult> driverSummary({bool force = false}) {
    final key = _settings.driverKey;
    final tag = _driverSummaryTag();
    if (key == null || key.isEmpty || tag == null) return Future.error(const CmatException('no driver key', status: 401));
    return _summaryCache().get(tag, () => client.driverSummary(key), force: force);
  }

  /// Forgets the stored account summaries (the key was removed or changed).
  Future<void> clearDriverSummaryCache() async {
    try {
      await _summaryCache().clear();
    } catch (_) {}
  }

  // ---------- the account pages by driver key (lib/core/driver_account.dart; server capability `driverAccount`) ----------
  /// The upload server answers the account endpoints and this key may use them (approved; a pending key is refused).
  bool get accountAvailable => (uploadSiteConfig?.driverAccount ?? false) && keyApproved;

  /// `DELETE driver-delete` is on the upload server and a key exists (any state may delete itself).
  bool get serverCanDeleteDriver => (uploadSiteConfig?.driverDelete ?? false) && hasKey;

  String _requireKey() {
    final key = _settings.driverKey;
    if (key == null || key.isEmpty) throw const CmatException('no driver key', status: 401);
    return key;
  }

  Future<DriverDevices> loadDriverDevices() async => client.driverDevices(_requireKey());

  /// The key itself from the server's sealed copy (`kind` driver or mm). Not stored anywhere; the caller shows it for 30 s.
  Future<RevealedKey> revealKeyOnServer(String kind, String id) async => client.revealKey(_requireKey(), kind: kind, id: id);

  Future<ServerDriveDetail> loadServerDrive(String sessionId) async => client.driverDrive(_requireKey(), sessionId);

  /// Where the floods of a drive went; null when the server has not been taught to say.
  Future<DriveRoutes?> loadServerDriveRoutes(String sessionId) async => client.driverDriveRoutes(_requireKey(), sessionId);

  Future<void> updateServerDrive(String sessionId, {String? label, bool clearLabel = false, bool? hidden}) async {
    // Hidden: a confirmation still waiting keeps nothing; the server drops the drive's positions by drive_ref (section 8.7).
    if (hidden == true) await driveEnds.hide(sessionId);
    await client.updateServerDrive(_requireKey(), sessionId, label: label, clearLabel: clearLabel, hidden: hidden);
    await clearDriverSummaryCache(); // the list shows the new name / state on the next read
  }

  Future<void> deleteServerDrive(String sessionId) async {
    await driveEnds.hide(sessionId);
    await client.deleteServerDrive(_requireKey(), sessionId);
    await clearDriverSummaryCache();
  }

  Future<List<ReportRow>> loadServerReports() async => client.driverReports(_requireKey());

  /// Downloads everything the server holds for this account and opens the share sheet with it. Returns the file.
  Future<File> exportAccountData() async {
    final bytes = await client.exportAccount(_requireKey());
    final dir = await services.exportDir();
    final d = services.clock().toUtc();
    final name = 'meshsonar-account-export-${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}.json';
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    await file.writeAsBytes(bytes, flush: true);
    await services.shareFile(file);
    return file;
  }

  /// Replaces this phone's driver key by a new one made here (`driver-key-rotate`): the old key stops working at once, the
  /// drives stay. The new key is written to [Settings.pendingDriverKey] BEFORE the call, so a lost answer is settled by
  /// [settlePendingKey] and never locks the phone out. Returns null when done, else a sentence for the person.
  Future<String?> rotateDriverKey() async {
    if (_keyBusy) return null;
    final old = _requireKey();
    final next = newDriverKey();
    _keyBusy = true;
    notifyListeners();
    try {
      await _updateKey(_settings.copyWith(pendingDriverKey: next));
      try {
        await client.rotateKey(old, next);
      } on CmatException catch (e) {
        if (e.status == null) {
          // No answer: the server may or may not have switched. Keep the pending key; the next key check settles it.
          unawaited(settlePendingKey());
          return 'No answer from the server. The new key is kept safe on this phone and the app will check which key is live.';
        }
        await _updateKey(_settings.copyWith(clearPendingKey: true));
        return friendlyError(e, action: 'Making a new key');
      }
      await _updateKey(_settings.copyWith(driverKey: next, clearPendingKey: true));
      await clearDriverSummaryCache();
      return null;
    } finally {
      _keyBusy = false;
      notifyListeners();
    }
  }

  /// A rotation whose answer was lost: asks the server which of the two keys it knows. The new one live = adopt it; the old
  /// one still live = drop the pending one. Anything else (no connection) leaves both keys alone for the next try.
  Future<void> settlePendingKey() async {
    final pending = _settings.pendingDriverKey;
    if (pending == null) return;
    try {
      final r = await client.status(pending);
      if (_settings.pendingDriverKey != pending) return;
      if (r.status == DriverKeyStatus.approved || r.status == DriverKeyStatus.pending) {
        await _updateKey(_settings.copyWith(driverKey: pending, keyStatus: r.status, display: r.display, clearPendingKey: true));
        await clearDriverSummaryCache();
        notifyListeners();
        return;
      }
    } on CmatException catch (e) {
      if (e.status != 401) return; // no connection or a server hiccup: try again later
    }
    final old = _settings.driverKey;
    if (old == null || _settings.pendingDriverKey != pending) return;
    try {
      await client.status(old);
      await updateSettings(_settings.copyWith(clearPendingKey: true)); // the old key is still live: the rotation never happened
    } on CmatException catch (e) {
      if (e.status == 401) await updateSettings(_settings.copyWith(clearPendingKey: true)); // neither key is known: nothing to keep
    }
    notifyListeners();
  }

  /// "Delete my account": `DELETE driver-delete` removes the key and every drive, ping, sample, telemetry row, weather link and
  /// report the server holds for it. On success (or 401: already gone) the phone forgets the key and never makes a new one by
  /// itself ([Settings.autoKey] off; "Create my key" is the way back); drives on this phone stay unless [alsoOnPhone].
  /// Returns what the server counted (null when the key was already gone). Throws [CmatException] (offline, 429, 5xx: nothing
  /// changed on the phone).
  Future<DriverDeleteCounts?> deleteAccountOnServer({bool alsoOnPhone = false}) async {
    final key = _requireKey();
    DriverDeleteCounts? counts;
    try {
      counts = await client.deleteDriver(key);
    } on CmatException catch (e) {
      if (e.status != 401) rethrow;
    }
    await _updateKey(_settings.copyWith(clearKey: true, autoKey: false, clearSignupKey: true));
    await _dropSignupKeyCopy();
    await clearDriverSummaryCache();
    if (alsoOnPhone) {
      final recording = _session?.id;
      for (final x in await services.store.sessions()) {
        if (x.session.id != recording) await deleteSession(x.session.id, quiet: true);
      }
    }
    return counts;
  }

  // ---------- where all MeshSonar drivers heard a repeater (lib/core/repeater_reach.dart, lib/ui/repeater_reach_section.dart) ----------
  RepeaterReachCache? _reachCache;

  /// The upload server answers `repeater-reach` for an approved driver key (`capabilities.reachDriverKey`).
  bool get serverHasReach => uploadSiteConfig?.reachDriverKey == true;

  /// Reach can be asked now: the server has it. `repeater-reach` is a public read (live check, Nov 2 2026: 200 with no key; the
  /// website draws it for everyone), so no approved driver key is needed (Drive plan 7.3 F8); a key is sent when there is one.
  bool get reachEnabled => serverHasReach;

  /// Reach of [repeaterKey] (full key, hex) from the on-disk cache while fresh. [lat]/[lon] are the REPEATER's position.
  /// Throws [CmatException] (401/403/429, no connection with nothing stored).
  Future<ReachResult> repeaterReach(String repeaterKey, {double? lat, double? lon}) {
    final h3 = uploadSiteConfig?.reachH3 == true; // finest cells (res 11) when the server has them
    final key = _settings.driverKey ?? '';
    final rc = services.regionCache?.dir;
    final cache = _reachCache ??= RepeaterReachCache(
        dir: rc == null ? null : Directory('${rc.parent.path}${Platform.pathSeparator}repeater_reach'), clock: services.clock);
    final withPos = lat != null && lon != null;
    final at = _clientAt(lat, lon);
    return cache.get(at.baseUrl.host, repeaterKey,
        withPosition: withPos, h3: h3, fetch: () => at.repeaterReach(key, repeaterKey, lat: lat, lon: lon, h3: h3));
  }

  // ---------- link lines on the map (lib/core/map_links.dart) ----------
  final Map<String, ({DateTime at, CellLinks links})> _cellLinksMem = {};
  H3? _linkH3;

  /// Tests: the hexagon engine loaded from the machine's own libh3.
  @visibleForTesting
  set linkCells(H3? engine) => _linkH3 = engine;

  /// The server answers `cell-links` (`capabilities.cellLinks`). Also a public read, no approved key needed (F8).
  bool get cellLinksEnabled => uploadSiteConfig?.cellLinks == true;

  /// The server takes radio claims (`capabilities.nodeClaims`) and this phone's key is approved. A claim only manages a
  /// radio; recording, uploading and counting never depend on it.
  bool get nodeClaimsEnabled => uploadSiteConfig?.nodeClaims == true && keyApproved;

  /// Claiming a REPEATER by logging in needs the server's login attestation (`nodeClaimsLogin`); older servers only had the
  /// rename-and-wait-for-an-observer proof, which the app no longer does.
  bool get repeaterClaimEnabled => nodeClaimsEnabled && uploadSiteConfig?.nodeClaimsLogin == true;

  PrivacyZonesController? _privacyZones;

  /// The privacy zones (lib/app/privacy_zones_controller.dart): edited and saved on the phone at any time, sent to the
  /// server's `driver-privacy` as soon as there is a driver key, a server that has it and a connection.
  PrivacyZonesController get privacyZones => _privacyZones ??= PrivacyZonesController(
        store: services.privacyZoneStore ?? MemoryPrivacyZoneStore(),
        driverKey: () => _settings.driverKey,
        client: () => client,
        support: () {
          final c = uploadSiteConfig;
          return c == null ? ZoneSupport.unknown : (c.driverPrivacy ? ZoneSupport.yes : ZoneSupport.no);
        },
        clock: services.clock,
        purgeSupported: () => uploadSiteConfig?.zonePurge == true,
      );

  RegionAnswerUploader? _regionAnswers;

  /// Tools > Discover regions answers, sent to the server's repeater checks in the background (lib/app/region_answer_uploader.dart):
  /// only with a driver key, a server that has `repeaterChecks` (or has not said), and never from inside a privacy zone.
  RegionAnswerUploader get regionAnswers => _regionAnswers ??= RegionAnswerUploader(
        driverKey: () => _settings.driverKey,
        api: _wardriveApi,
        position: () {
          final f = _phoneFix?.fix;
          if (f == null || services.clock().toUtc().difference(f.at.toUtc()).abs() > const Duration(minutes: 10)) return null;
          return (lat: f.lat, lon: f.lon);
        },
        zones: () => privacyZones.gate,
        enabled: () => (uploadSiteConfig ?? _siteConfig)?.repeaterChecks != false,
        log: (l) => debugPrint(l),
      );

  /// Repeater batteries the person reads, shown on the repeater's MeshSonar page (lib/app/repeater_readings.dart).
  late final RepeaterReadings repeaterReadings = () {
    final dir = services.uiPrefsFile?.parent;
    return RepeaterReadings(
      driverKey: () => _settings.driverKey,
      api: _wardriveApi,
      sharing: () => _radioKind != RadioKind.simulator && _settings.telemetryEnabled && _telemetryDisclosed(), // the Simulator's batteries are made up
      supported: () => (uploadSiteConfig ?? _siteConfig)?.repeaterReadings ?? false,
      clock: services.clock,
      file: dir == null ? null : File('${dir.path}${Platform.pathSeparator}repeater_readings.json'),
    );
  }();

  /// `GET /api/cmh/repeater-regions?key=` (public): the regions [repeaterKey] last told a driver's app it serves.
  Future<RepeaterRegions> repeaterRegions(String repeaterKey) => _wardriveApi().repeaterRegions(repeaterKey);

  DriverSettingsController? _driverSettings;

  /// The callsign, display name, anonymous and leaderboard settings (lib/app/driver_settings_controller.dart): saved on the
  /// phone at once, mirrored on the server when it has `driverSettings`; older servers never see a call.
  DriverSettingsController get driverSettings => _driverSettings ??= DriverSettingsController(
        store: services.driverSettingsStore ?? MemoryDriverSettingsStore(),
        driverKey: () => _settings.driverKey,
        client: () => client,
        support: () {
          final c = uploadSiteConfig;
          return c == null ? ZoneSupport.unknown : (c.driverSettings ? ZoneSupport.yes : ZoneSupport.no);
        },
      );

  /// Sends privacy-zone changes that are waiting (offline, or made before there was a key). Quiet and cheap when none are.
  Future<void> syncPrivacyZonesIfPending() async {
    try {
      final z = privacyZones;
      await z.load();
      if (z.pending) await z.sync();
      final d = driverSettings;
      await d.load();
      if (d.hasPending) await d.sync();
    } catch (e) {
      _logError('Sending privacy zones failed', e);
    }
  }

  ClaimController? _claims;

  /// Waits and hold times of the claim flows; tests shorten them before the first use of [claims].
  @visibleForTesting
  ClaimTiming claimTiming = const ClaimTiming();
  @visibleForTesting
  Future<void> Function(Duration d)? claimWait;

  /// Claimed radios, the running claim flow and the name restores still owed (lib/app/claims.dart).
  ClaimController get claims => _claims ??= ClaimController(
        client: () => client,
        driverKey: () => _settings.driverKey,
        radio: () {
          final s = radioSessions.session;
          return s != null && s.isConnected && s.supportsClaims ? s : null;
        },
        enabled: () => nodeClaimsEnabled,
        store: services.claimRestoreStore ?? MemoryClaimRestoreStore(),
        clock: services.clock,
        timing: claimTiming,
        wait: claimWait,
      )..addListener(notifyListeners);

  /// A file next to the UI preferences; null without storage (tests).
  File? _besidePrefs(String name) {
    final dir = services.uiPrefsFile?.parent;
    return dir == null ? null : File('${dir.path}${Platform.pathSeparator}$name');
  }

  /// Starred repeaters and observers: this phone's copy of the account's (lib/core/v1/favourites_store.dart).
  late final NetworkFavouritesStore stars = NetworkFavouritesStore(file: _besidePrefs('network_favourites.json'));

  bool _applyingAccount = false;

  /// Stars, muted repeaters, units, clock, refresh time and alert quiet time, the same on every device of the person (lib/app/account_sync.dart).
  late final AccountSync accountSync = AccountSync(
    file: _besidePrefs('account_sync.json'),
    stars: stars,
    baseUrl: () => Uri.tryParse(_settings.serverUrl) ?? Uri.parse('https://meshsonar.com'),
    driverKey: () => _settings.driverKey,
    enabled: () => keyApproved && uploadSiteConfig?.accountSync == true,
    clock: services.clock,
    localSettings: () => {
      if (_settings.units != UnitsPreference.auto) settingUnits: _unitsWire(_settings.units),
      if (_settings.clock != ClockPreference.auto) settingClock: _clockWire(_settings.clock),
      if (_settings.refreshMinutes != 1) settingRefresh: '${_settings.refreshMinutes}',
    },
    applySettings: (m) async {
      final units = UnitsPreference.values.where((u) => _unitsWire(u) == m[settingUnits]).firstOrNull ?? _settings.units;
      final time = ClockPreference.values.where((c) => _clockWire(c) == m[settingClock]).firstOrNull ?? _settings.clock;
      final refresh = refreshChoices.where((r) => '$r' == m[settingRefresh]).firstOrNull ?? _settings.refreshMinutes;
      if (units == _settings.units && time == _settings.clock && refresh == _settings.refreshMinutes) return;
      _applyingAccount = true;
      try {
        await updateSettings(_settings.copyWith(units: units, clock: time, refreshMinutes: refresh));
      } finally {
        _applyingAccount = false;
      }
    },
  );

  // The website's words for the same choices.
  static String _unitsWire(UnitsPreference u) => u == UnitsPreference.imperial ? 'us' : u.name;
  static String _clockWire(ClockPreference c) => switch (c) { ClockPreference.h12 => '12', ClockPreference.h24 => '24', ClockPreference.auto => 'auto' };

  /// Reads everything that belongs to the account again: claimed radios, stars and choices. Quiet; for coming back to the app, opening
  /// My repeaters and a pull.
  Future<void> refreshAccount() async {
    await Future.wait([if (nodeClaimsEnabled) claims.refresh(), accountSync.sync()]);
  }

  DateTime? _nameReadAt;

  /// The callsign and name are the account's, so one set on another device shows here too: read at the start and on coming back, at most every
  /// 10 minutes (the server allows 60 an hour).
  Future<void> _refreshAccountName() async {
    final now = services.clock(), last = _nameReadAt;
    if (!hasKey || (last != null && now.difference(last).abs() < const Duration(minutes: 10))) return;
    _nameReadAt = now;
    await driverSettings.sync();
  }

  /// This phone was just linked to an account: also its name on drives and its privacy zones are the account's now.
  Future<void> accountLinked() async {
    await Future.wait([
      refreshAccount(),
      () async {
        try {
          await privacyZones.sync();
          await driverSettings.sync();
        } catch (e) {
          _logError('Reading the account after linking failed', e);
        }
      }(),
    ]);
  }

  // ---------- ID steps 2 and 3 (capabilities.radioProof; OFF on production at build 73) ----------
  /// The server advertises radio proof and person devices (`capabilities.radioProof`, its flag is on) and this phone has a key.
  /// False (the production state at build 73) = the old flow runs and none of the calls below is ever made.
  bool get radioProofCapable => hasKey && radioProofOffered;

  /// The server advertises radio proof (with or without a key on this phone yet).
  bool get radioProofOffered => uploadSiteConfig?.radioProof == true;

  /// Radio proof at connect needs an approved key as well.
  bool get radioProofEnabled => radioProofCapable && keyApproved;

  RadioProofController? _radioProof;

  /// Radio proof at connect and the "Is that you?" question (lib/app/radio_proof.dart). Only built when [radioProofEnabled].
  RadioProofController get radioProof => _radioProof ??= RadioProofController(
        client: () => client,
        driverKey: () => _settings.driverKey,
        radio: () {
          final s = radioSessions.session;
          return s != null && s.isConnected && s.supportsClaims ? s : null;
        },
        enabled: () => radioProofEnabled,
        clock: services.clock,
        wait: claimWait,
        say: _say,
        onOwnershipChanged: () async {
          if (nodeClaimsEnabled) await claims.refresh();
          await personDevices.refresh();
        },
      )..addListener(notifyListeners);

  PersonDevicesController? _personDevices;

  /// The person's devices, notices and "ask me first" (lib/app/person_devices.dart).
  PersonDevicesController get personDevices => _personDevices ??= PersonDevicesController(
        client: () => client,
        driverKey: () => _settings.driverKey,
        enabled: () => radioProofCapable,
      )..addListener(notifyListeners);

  PersonObserversController? _personObservers;

  /// The person's observers and owner offers (lib/app/person_observers.dart).
  PersonObserversController get personObservers => _personObservers ??= PersonObserversController(
        client: () => client,
        driverKey: () => _settings.driverKey,
        enabled: () => radioProofCapable,
        onClaimsChanged: () async {
          if (nodeClaimsEnabled) await claims.refresh();
        },
      )..addListener(notifyListeners);

  RepeaterBatchController? _repeaterBatch;

  /// "Claim several repeaters" (ID step 6): the session's rows, kept while the app runs. Only used while [repeaterBatchEnabled].
  RepeaterBatchController get repeaterBatch => _repeaterBatch ??= RepeaterBatchController(claims: claims, connected: () => connected)
    ..addListener(notifyListeners);

  /// ID step 6 (repeaters in one sitting, the "how it was proven" label, the transfer notice) shows only when the server offers
  /// radio proof. Off (production at build 75) = Claimed radios behaves exactly as in build 74.
  bool get repeaterBatchEnabled => radioProofCapable && repeaterClaimEnabled;

  DriverKeyVault? _keyVault;

  /// Keychain copy of the driver key, kept only while radio proof is on (see lib/app/driver_key_vault.dart). settings.json
  /// stays the primary copy for every build; with the capability absent the Keychain is never read or written for the key.
  Future<void> _reconcileKeyVault() async {
    final store = services.secretStore;
    if (store == null || !radioProofOffered) return;
    try {
      final host = Uri.tryParse(_settings.serverUrl)?.host ?? '';
      if (host.isEmpty) return;
      final vault = _keyVault ??= DriverKeyVault(store);
      final r = await vault.reconcile(host, _settings.driverKey);
      if (r.adopted && r.key != null && !hasKey) {
        await _updateKey(_settings.copyWith(driverKey: r.key, keyStatus: DriverKeyStatus.pending));
        unawaited(refreshKeyStatus(quiet: true));
      }
    } catch (e) {
      _logError('Saving the driver key to the Keychain failed', e);
    }
  }

  /// This driver key has claimed the radio [pubkey] (false until the list has loaded, or without claims support).
  bool ownsRadio(String pubkey) => _claims?.owns(pubkey) ?? false;

  /// The repeaters heard in H3 cell [h3], from memory for 10 minutes. Throws [CmatException] (401/403/429, offline).
  Future<CellLinks> cellLinks(String h3) async {
    final key = _settings.driverKey ?? '';
    final id = h3.toLowerCase();
    final hit = _cellLinksMem[id];
    if (hit != null && services.clock().difference(hit.at) < const Duration(minutes: 10)) return hit.links;
    ({double lat, double lon})? centre;
    try {
      final c = (_linkH3 ??= loadHexEngine())?.cellToGeo(BigInt.parse(id, radix: 16));
      if (c != null) centre = (lat: c.lat, lon: c.lon);
    } catch (_) {} // no cell id: the viewed region answers
    final fresh = await _clientAt(centre?.lat, centre?.lon).cellLinks(key, id);
    if (_cellLinksMem.length >= 60) _cellLinksMem.remove(_cellLinksMem.keys.first);
    _cellLinksMem[id] = (at: services.clock(), links: fresh);
    return fresh;
  }

  // ---------- region data disk cache (offline / as-of labels) ----------
  CachedBody? _siteConfigMeta;
  CachedBody? _coverageMeta;

  /// Loads [load] live and mirrors it into the region disk cache; when the live load fails, serves the cached copy
  /// (flagged offline). Rethrows only when there is nothing cached either. Without a cache it is a plain call.
  Future<({T value, CachedBody? meta})> _cachedFetch<T>(
      String key, Future<T> Function() load, String Function(T) encode, T? Function(String) decode) async {
    final cache = services.regionCache;
    if (cache == null) return (value: await load(), meta: null);
    Object? failure;
    T? live;
    final got = await cache.fetch(key, (etag) async {
      try {
        live = await load();
      } catch (e) {
        failure = e;
        rethrow;
      }
      return CacheFetch.fresh(encode(live as T));
    });
    if (got == null) throw failure ?? StateError('nothing cached for $key');
    if (!got.offline && live != null) return (value: live as T, meta: got);
    final cachedValue = decode(got.body);
    if (cachedValue == null) throw failure ?? StateError('cached $key unreadable');
    return (value: cachedValue, meta: got);
  }

  /// The network coverage on screen is the saved copy from the disk cache because the live fetch failed (Drive plan 7.3 F5).
  bool get networkCoverageFromCache => _coverageMeta?.offline ?? false;

  /// When the saved network coverage copy was fetched; null when it is live.
  DateTime? get networkCoverageSavedAt => networkCoverageFromCache ? _coverageMeta?.fetchedAt : null;

  /// "Offline - as of 3h ago" when the coverage/preset on screen came from the disk cache because the live fetch
  /// failed; null when everything is live (or no cache is in use).
  String? get regionDataOfflineLabel {
    final m = (_coverageMeta?.offline ?? false) ? _coverageMeta : ((_siteConfigMeta?.offline ?? false) ? _siteConfigMeta : null);
    if (m != null) return asOfLabel(m.fetchedAt, services.clock(), offline: true);
    // A region panel was served from the on-disk ETag cache just now; one lost answer does not keep the label for long.
    final wire = sharedEtagClient?.recentlyOffline(services.clock());
    return wire == null ? null : asOfLabel(wire, services.clock(), offline: true);
  }

  // ---------- site config (region + radio preset) ----------
  SiteConfig? _siteConfig;

  /// The server's active region and its suggested radio preset, from `GET /api/cmh/site-config`. Null until the
  /// first fetch answers (or if it fails) — informational only, so Settings must keep working either way.
  SiteConfig? get siteConfig => _siteConfig;

  /// Fetches [siteConfig] once. Failures are swallowed quietly (logged, not shown) so the Server URL tile keeps
  /// working regardless of whether this server's `site-config` endpoint exists or answers. Called unawaited at
  /// startup and again whenever the server URL changes.
  Future<void> refreshSiteConfig() => _siteConfigLatest = _refreshSiteConfig();
  Future<void>? _siteConfigLatest; // the newest fetch: the launch repeater sync waits for it (delta capability)

  Future<void> _refreshSiteConfig() async {
    final server = _settings.serverUrl;
    unawaited(refreshUploadSiteConfig()); // what the upload server accepts (drive context), separate from the viewed region
    try {
      final viewing = viewingRegion;
      final r = await _cachedFetch<SiteConfig>('siteconfig_${viewing?.code ?? 'default'}', () => _coverageClient(viewing).siteConfig(),
          siteConfigToJson, siteConfigFromJson);
      if (_settings.serverUrl != server) return; // the server changed again while this was in flight
      if (viewing?.code != viewingRegion?.code) return;
      _siteConfig = r.value;
      _siteConfigMeta = r.meta;
      _retrySavedCopy();
      notifyListeners();
      // Coverage v2 switches on this flag: the coverage fetched before site-config answered used the old path, so ask again.
      if (coverageV2 != _coverageFetchedV2) unawaited(refreshNetworkCoverage());
      if (coverageV2 && _coverageMetaV2 == null) unawaited(refreshCoverageMeta());
    } catch (e) {
      _logError('Fetching site-config failed', e);
    }
  }

  // ---------- coverage v2 (plan coverage-redesign-plan-2026-11-08.md): tiles, meta, inspector ----------
  /// The server offers coverage v2 (`site-config.capabilities.coverageV2`). Without it every map keeps the old public-coverage
  /// path (D12).
  bool get coverageV2 => _siteConfig?.coverageV2 ?? false;

  /// The server draws the Heard (no ping) coverage layer (`capabilities.coverageHeard`, contract section 8.5).
  bool get coverageHeard => coverageV2 && ((_siteConfig?.coverageHeard ?? false) || coverageMeta.heard);
  bool? _coverageFetchedV2;

  /// Test seam: how the coverage v2 client is made for the server's origin.
  @visibleForTesting
  CoverageV2Client Function(Uri origin) coverageV2ClientFactory = (u) => CoverageV2Client(u, userAgent: AppUserAgent.value);

  /// Test seam: where coverage tile bytes are kept between runs (platform/coverage_tile_disk_cache.dart). None under
  /// `flutter test`, so tests never touch the disk unless they hand one in.
  @visibleForTesting
  CoverageTileByteCache? coverageTileDiskCache = Platform.environment.containsKey('FLUTTER_TEST') ? null : FileCoverageTileCache.shared;
  CoverageV2Client? _cv2;
  CoverageTileStore? _tileStore;
  String? _cv2Server;

  /// The coverage v2 reads for the configured server (global: every host answers the same).
  CoverageV2Client get coverageV2Client {
    final server = _settings.serverUrl;
    if (_cv2 == null || _cv2Server != server) {
      _cv2?.close();
      _cv2 = coverageV2ClientFactory(client.baseUrl);
      _cv2Server = server;
      _tileStore?.onOfflineChanged = null;
      _tileStore = null;
    }
    return _cv2!;
  }

  /// Decoded coverage tiles, shared by every map of the app.
  CoverageTileStore get coverageTiles => _tileStore ??= CoverageTileStore(coverageV2Client, disk: coverageTileDiskCache)..onOfflineChanged = _onTilesOfflineChanged;

  CoverageMeta? _coverageMetaV2;

  /// The coverage legend and tile rules (`/api/coverage/meta`), saved for offline use; [CoverageMeta.fallback] until read.
  CoverageMeta get coverageMeta => _coverageMetaV2 ?? CoverageMeta.fallback;

  /// True once a real meta answer (live or saved) is in hand.
  bool get hasCoverageMeta => _coverageMetaV2 != null;

  /// Reads the meta (and keeps the saved copy when offline). A new data version empties the tile memory so tiles of the new
  /// build are fetched.
  Future<void> refreshCoverageMeta() async {
    if (!coverageV2) return;
    final server = _settings.serverUrl;
    try {
      final r = await _cachedFetch<CoverageMeta>(
        'coverage_v2_meta',
        () => coverageV2Client.meta(),
        (m) => m.toJsonString(),
        CoverageMeta.fromJsonString,
      );
      if (_settings.serverUrl != server) return;
      final was = _coverageMetaV2?.version;
      _coverageMetaV2 = r.value;
      signalSf = presetSf(r.value.defaultPreset);
      // A server with per-layer `tileVersions` puts the layer's token in every tile key, so a new token already makes that
      // layer's tiles new and the other layers keep theirs. Without them a new global version empties the memory, as before.
      if (was != null && was != r.value.version && r.value.tileVersions.isEmpty) _tileStore?.clear();
      notifyListeners();
    } catch (e) {
      _logError('Fetching coverage meta failed', e);
    }
  }

  /// The inspector answer for one res-11 cell.
  Future<CoverageCellInfo> coverageCell(String h3) => coverageV2Client.cell(h3, preset: coverageMeta.defaultPreset);

  // ---------- network coverage (the website's /coverage cells, network-wide) ----------
  PublicCoverage? _networkCoverage;
  CoverageQuery _coverageQuery = const CoverageQuery();
  int _coverageSeq = 0;
  bool _coverageLoading = false;
  bool _coverageFailed = false;

  /// True while the newest network-coverage request is in flight (the timeline slider's "loading" state).
  bool get networkCoverageLoading => _coverageLoading;

  /// True when the newest network-coverage request failed (cells already on screen, if any, are stale).
  bool get networkCoverageFailed => _coverageFailed;

  /// What the layer last asked for (res null = server default).
  CoverageQuery get coverageQuery => _coverageQuery;

  /// Network-wide measured coverage cells (`GET /api/cmh/public-coverage`) — the map's background "where hasn't
  /// this been driven" layer (see lib/ui/map/map_layers.dart's `networkCoverage`). Null until the first fetch
  /// answers.
  PublicCoverage? get networkCoverage => _networkCoverage;

  /// No coverage, and an answer still on its way is ignored. The hub answers with Columbus when no region is named, and the map
  /// would open there: with [noRegionYet] nothing is drawn.
  void _dropCoverage() {
    _coverageSeq++;
    _networkCoverage = null;
    _coverageMeta = null;
    _coverageLoading = _coverageFailed = false;
  }

  /// Fetches [networkCoverage] once. A failure never clears cells already on screen — stale coverage is still
  /// useful for "where hasn't this been driven", so it's kept rather than blanked on a network hiccup; failures
  /// are logged quietly, same as [refreshSiteConfig]. Called unawaited at startup and again whenever the server
  /// URL changes.
  Future<void> refreshNetworkCoverage({CoverageQuery? query}) async {
    final server = _settings.serverUrl;
    if (query != null) _coverageQuery = query;
    final q = _coverageQuery;
    final seq = ++_coverageSeq;
    if (noRegionYet) {
      final had = _networkCoverage != null || _coverageLoading;
      _dropCoverage();
      if (had) notifyListeners();
      return;
    }
    // The meta carries the data version the tiles are keyed by: re-read it with every coverage refresh so new drives show.
    if (coverageV2) unawaited(refreshCoverageMeta());
    _coverageLoading = true;
    notifyListeners();
    try {
      final viewing = viewingRegion;
      final until = q.until;
      // Coverage v2: always res 11 with the mean (the zoom never changes the cell, D1); the old path keeps res by zoom.
      final v2 = coverageV2;
      _coverageFetchedV2 = v2;
      final key = 'coverage_${viewing?.code ?? 'default'}_${v2 ? 'v2' : 'r${q.res ?? 'd'}'}_${q.since.name}_${q.source.name}'
          '${until == null ? '' : '_u${until.toUtc().millisecondsSinceEpoch ~/ 1000}'}';
      final r = await _cachedFetch<PublicCoverage>(
        key,
        () => _coverageClient(viewing).publicCoverage(
          res: v2 ? kCoverageV2Res : q.res,
          metric: v2 ? 'mean' : null,
          // "Measured in the last X" is relative to the as-of instant when the timeline is scrubbed back.
          since: q.since.window == null ? null : (until ?? DateTime.now().toUtc()).subtract(q.since.window!),
          until: until,
          source: q.source.wire,
        ),
        publicCoverageToJson,
        publicCoverageFromJson,
      );
      if (seq != _coverageSeq) return; // a newer request (zoom/filter change) superseded this one
      if (_settings.serverUrl != server) return; // the server changed again while this was in flight
      if (viewing?.code != viewingRegion?.code) return; // the viewed region changed while this was in flight
      _networkCoverage = r.value;
      _coverageMeta = r.meta;
      _retrySavedCopy();
      _coverageLoading = false;
      _coverageFailed = false;
      notifyListeners();
    } catch (e) {
      _logError('Fetching network coverage failed', e);
      if (seq == _coverageSeq) {
        _coverageLoading = false;
        _coverageFailed = true;
        notifyListeners();
      }
    }
  }

  /// The client that reads coverage: the viewed region's own host when this app talks to the MeshSonar hub, else
  /// the configured server (a custom server keeps single-region behaviour).
  CmatClient _coverageClient(RegionIndexEntry? viewing) {
    if (viewing != null && isSameServer(_settings.serverUrl, defaultServerUrl)) {
      final u = Uri.tryParse(viewing.url);
      if (u != null && u.host.isNotEmpty) return services.cmatClientFactory(u);
    }
    return client;
  }

  /// The client that reads what was measured at a place: the host of the region that holds it, else the viewed region's.
  /// The hub answers `repeater-reach` and `cell-links` for its own region (Columbus) only.
  CmatClient _clientAt(double? lat, double? lon) =>
      _coverageClient((lat == null || lon == null ? null : regionContaining(regionIndex, lat, lon, seamM: 300)) ?? viewingRegion);

  // ---------- viewed region (the switcher) ----------
  /// Andy's rule (Oct 21): the app opens on the region the phone's GPS is in; the switcher lists every region; outside
  /// every region the nearest one shows. A manual pick wins until the person goes back to "follow my location".
  RegionIndexEntry? get viewingRegion {
    final idx = regionIndex;
    if (idx.isEmpty) return null;
    final codes = _codeMap(idx);
    RegionIndexEntry? byCode(String? c) => c == null ? null : codes[c];

    final manual = byCode(_settings.regionManual);
    if (manual != null) return manual;
    if (_currentRegion != null) return _currentRegion;
    final f = _lastRegionFix;
    if (f != null) {
      final n = _nearestMemo(idx, f);
      if (n != null) return n;
    }
    final last = byCode(_settings.regionLast);
    if (last != null) return last;
    // Never located, nothing picked: no region is guessed (it used to be Columbus for everyone, with its radio preset). The map
    // says "Choose region". A server with one region has nothing to choose.
    return idx.length == 1 ? idx.single : null;
  }

  // At 559 regions `viewingRegion` runs on every notification (each GPS fix, each state change): its lookups are
  // remembered per index and per fix instead of rescanning 559 outlines every time.
  List<RegionIndexEntry>? _codeMapFor;
  Map<String, RegionIndexEntry> _codeMapOf = const {};
  Map<String, RegionIndexEntry> _codeMap(List<RegionIndexEntry> idx) {
    if (!identical(_codeMapFor, idx)) {
      _codeMapOf = {for (final r in idx) r.code: r};
      _codeMapFor = idx;
    }
    return _codeMapOf;
  }

  List<RegionIndexEntry>? _nearestFor;
  GeoFix? _nearestFix;
  RegionIndexEntry? _nearestResult;
  RegionIndexEntry? _nearestMemo(List<RegionIndexEntry> idx, GeoFix f) {
    if (!identical(_nearestFor, idx) || !identical(_nearestFix, f)) {
      _nearestResult = nearestRegion(idx, f.lat, f.lon);
      _nearestFor = idx;
      _nearestFix = f;
    }
    return _nearestResult;
  }

  // ---------- region catalogue (/v1/regions: radio presets with provenance, groups) ----------
  HubRegions? _catalog;

  /// The hub's catalogue of regions, or null until it has been read (or offline with nothing stored).
  HubRegions? get regionCatalog => _catalog;

  /// The catalogue row of [code], or null.
  RegionCatalogEntry? catalogFor(String? code) => code == null ? null : _catalog?.byCode[code];

  /// Reads the catalogue once per call; a failure keeps what is held (offline: the ETag cache answers). Never throws.
  Future<void> refreshRegionCatalog() async {
    final f = services.regionCatalogFetch;
    if (f == null) return;
    final server = _settings.serverUrl;
    try {
      final c = await f(server);
      if (_settings.serverUrl != server) return;
      _catalog = c;
      notifyListeners();
    } catch (e) {
      _logError('Fetching the region list failed', e);
    }
  }

  /// On the MeshSonar hub, which has many regions, with none known: never located and none picked.
  bool get noRegionYet => regionIndex.length > 1 && viewingRegion == null && isSameServer(_settings.serverUrl, defaultServerUrl);

  /// True when [siteConfig] belongs to the viewed region. On the MeshSonar hub it is fetched per region, so for a moment
  /// after a switch it is still the previous region's: nothing about a preset may be shown from it then.
  bool get siteConfigIsForViewing {
    final sc = _siteConfig, v = viewingRegion;
    if (sc == null) return false;
    if (!isSameServer(_settings.serverUrl, defaultServerUrl)) return true;
    // The hub's own answer names one region (Columbus): with none viewed it is nobody's preset.
    return v != null && sc.region.slug == v.slug;
  }

  /// The viewed region's preset is not known yet: its site config has not arrived (no signal, or just switched).
  bool get viewingPresetUnknown => viewingRegion != null && !siteConfigIsForViewing;

  /// The viewed region's radio preset, with its provenance from the catalogue; null when none is on file (see
  /// [viewingPresetNone]) or while the site config is not the viewed region's yet. Never another region's, never a default.
  RadioPreset? get viewingPreset {
    if (!siteConfigIsForViewing) return null;
    return _siteConfig!.radioPreset?.withProvenance(catalogFor(viewingRegion?.code)?.preset);
  }

  /// The stored reason the viewed region has no preset, when the server sends it (site-config first, then the catalogue).
  PresetNone? get viewingPresetNone {
    if (!siteConfigIsForViewing || _siteConfig!.radioPreset != null) return null;
    return _siteConfig!.radioPresetNone ?? catalogFor(viewingRegion?.code)?.presetNone;
  }

  /// The viewed region's IANA time zone when the server sends it (site-config first, then the catalogue).
  String? get viewingTimezone => (siteConfigIsForViewing ? _siteConfig!.timezone : null) ?? catalogFor(viewingRegion?.code)?.timezone;

  /// True when the person picked the region (not following GPS).
  bool get viewingIsManual => _settings.regionManual != null && viewingRegion?.code == _settings.regionManual;

  /// Every region for the switcher: GPS region first, then nearest.
  List<RegionIndexEntry> get switcherRegions {
    final idx = regionIndex, f = _lastRegionFix, gps = _currentRegion?.code;
    if (!identical(_switcherFor, idx) || !identical(_switcherFix, f) || _switcherGps != gps) {
      _switcherList = regionsForSwitcher(idx, gpsRegion: _currentRegion, lat: f?.lat, lon: f?.lon);
      _switcherFor = idx;
      _switcherFix = f;
      _switcherGps = gps;
    }
    return _switcherList;
  }

  List<RegionIndexEntry>? _switcherFor;
  GeoFix? _switcherFix;
  String? _switcherGps;
  List<RegionIndexEntry> _switcherList = const [];

  List<RegionIndexEntry>? _neighboursFor;
  String? _neighboursCode;
  RegionNeighbourSet? _neighboursSet;

  /// The regions next to the viewed one (outlines, names), for the map's Regions layer. Worked out on the phone from the
  /// regions-index it already holds, so it works offline; remembered per index and viewed region. Null with no index.
  RegionNeighbourSet? get regionNeighbours {
    final v = viewingRegion, idx = regionIndex;
    if (v == null || idx.isEmpty) return null;
    if (!identical(_neighboursFor, idx) || _neighboursCode != v.code) {
      _neighboursSet = neighboursOf(idx, v);
      _neighboursFor = idx;
      _neighboursCode = v.code;
    }
    return _neighboursSet;
  }

  /// A position from the car's screen, which has its own when the app itself gets none behind a locked phone: the region
  /// follows it like any other fix.
  void noteCarPosition(double lat, double lon, DateTime at) {
    if (driving) return; // the drive's own fixes decide
    final last = _phoneFix;
    final utc = at.toUtc();
    if (last != null && !utc.isAfter(last.fix.at.toUtc())) return;
    if (services.clock().toUtc().difference(utc) > const Duration(minutes: 2)) return;
    _updateRegion(GeoFix(lat: lat, lon: lon, at: utc));
  }

  /// False when a region was picked by hand that does not hold the place the phone is in, so the coverage on hand says
  /// nothing about it.
  bool get viewHoldsPhone {
    final here = _currentRegion, viewed = viewingRegion?.code;
    return !viewingIsManual || here == null || viewed == here.code || _regionAlsoIn.any((r) => r.code == viewed);
  }

  /// Picks [code] to view, or null to follow the phone's GPS region again.
  Future<void> setViewingRegion(String? code) {
    // A location tap earlier in this run must not hold the map where the phone is.
    _locateAsked = false;
    return updateSettings(code == null ? _settings.copyWith(clearRegionManual: true) : _settings.copyWith(regionManual: code));
  }

  /// Back to the region the phone is in, when a region was picked that does not hold it: the location button and the start of
  /// a drive. The map would show this place without its repeaters. False when nothing had to change.
  bool showPhoneRegion() {
    if (viewHoldsPhone) return false;
    unawaited(updateSettings(_settings.copyWith(clearRegionManual: true)));
    return true;
  }

  String? _viewCode;
  void _syncViewing() {
    final v = viewingRegion;
    // The first launch asks before the region list is here.
    if (v == null && (_networkCoverage != null || _coverageLoading) && noRegionYet) _dropCoverage();
    if (v?.code == _viewCode) return;
    _viewCode = v?.code;
    _refreshSyncedNames();
    // The first-region fallback (nothing picked, never located) is not remembered: it is a guess, and remembering it
    // would hide the hub view (Stream 4) on the next launch without a fix.
    final guess = _settings.regionManual == null && _currentRegion == null && _lastRegionFix == null;
    if (v != null && v.code != _settings.regionLast && !(guess && _settings.regionLast == null)) {
      _settings = _settings.copyWith(regionLast: v.code);
      unawaited(services.settingsStore.save(_settings).catchError((_) {}));
    }
    if (v != null) {
      unawaited(refreshNetworkCoverage());
      unawaited(refreshSiteConfig());
      unawaited(syncRepeaterLists(SyncTrigger.view));
      if (keyApproved && isSameServer(_settings.serverUrl, defaultServerUrl)) unawaited(refreshRepeaters(quiet: true));
    }
  }

  @override
  void notifyListeners() {
    if (_loaded) _syncViewing();
    super.notifyListeners();
  }

  // ---------- region awareness (live, local; GET /api/cmh/regions-index) ----------
  // The server already tags every ping's true region correctly at upload time regardless of connectivity — this
  // is purely live, in-app feedback: "which region is the phone physically in right now", for a badge on the
  // Drive screen and a one-shot notice on a border crossing mid-drive. Boundary-exact (lib/core/region_pick.dart
  // regionsContaining, lib/core/region_tracker.dart); see docs/REGIONS_AT_SCALE.md.
  late final RegionIndexService _regionIndexService = RegionIndexService(
    fetch: () => client.regionsIndex(),
    fetchDetail: (slugs) => client.regionsIndex(slugs: slugs),
    cache: services.regionIndexCache ?? MemoryRegionIndexCache(),
    clock: () => services.clock(),
  );

  /// Every region `regions-index` knows about: the on-disk cache before the first fetch answers, then whatever
  /// the most recent successful fetch returned. Empty before anything has ever loaded (first run, offline).
  List<RegionIndexEntry> get regionIndex => _regionIndexService.regions;

  /// True once [regionIndex] holds something (cache or a live fetch); false only on a first run with no cache
  /// and no connectivity yet. Drives the Drive screen's region badge: nothing to show before this is true.
  bool get regionIndexLoaded => _regionIndexService.everLoaded;

  /// True when [regionIndex] is the last-known cache rather than a fresh fetch — the live `regions-index` fetch
  /// most recently failed (offline, server hiccup). Region matching still runs off the stale cache; this only
  /// says it might be stale.
  bool get regionIndexStale => _regionIndexService.lastError != null;

  /// True when the last `regions-index` fetch failed because the server could not be reached at all (no answer, no HTTP
  /// status), as opposed to the server answering with an error. The Network tab's offline state reads it.
  bool get regionIndexOffline => _regionIndexService.lastError != null && _regionIndexService.lastErrorStatus == null;

  RegionIndexEntry? _currentRegion;

  /// Which MeshSonar region the phone is physically in right now (outline match against [regionIndex]). Null
  /// with no GPS fix yet, or with a fix outside every known region's bbox — both real, expected states, not
  /// errors.
  RegionIndexEntry? get currentRegion => _currentRegion;

  GeoFix? _lastRegionFix;

  /// Where the phone is, as last known. Null before the first fix.
  GeoFix? get lastKnownFix => _phoneFix?.fix ?? _lastRegionFix;

  /// True once a GPS fix has ever been used to evaluate [currentRegion] (distinguishes "still locating" from
  /// "located, but outside coverage" — both show as [currentRegion] == null).
  bool get regionFixKnown => _lastRegionFix != null;

  /// Re-evaluates [currentRegion] for [fix] against [regionIndex]. A genuine crossing into a different *known*
  /// region while driving fires the one-shot notice (reusing [_say]/[takeNotice], the same mechanism the upload
  /// success/error banners use) — detection at startup or while idle updates the badge quietly, with no popup.
  void _updateRegion(GeoFix? fix, {bool live = true}) {
    if (fix == null) return;
    if (live) {
      // The region was seeded at launch from an old position (last-known on disk, or an OS-cached fix): the first live
      // fix re-seeds it, so opening the app somewhere else never reads as "you crossed a border" (no notice, no prompt).
      if (_regionSeededFromOld && _isLiveAge(fix)) {
        _regionSeededFromOld = false;
        _tracker.reset();
      }
      _notePhoneFix(fix);
    }
    // Older than [staleFixAge] (72 h): never moves the region (no switch, no notice, no preset prompt). It can still
    // centre the map as [phoneFix], labelled with its age.
    if (services.clock().toUtc().difference(fix.at.toUtc()) > staleFixAge) {
      notifyListeners();
      return;
    }
    _lastRegionFix = fix;
    final u = _tracker.update(regionIndex, fix.lat, fix.lon, fix.at);
    _regionNearEdge = u.nearEdge;
    _regionAlsoIn = u.alsoIn;
    final regionBefore = _currentRegion?.code;
    _currentRegion = u.current;
    // The MQTT feeds publish under the region's airport code (meshcore/{IATA}/...): a new region retopics them, and a
    // region found after the radio connected gives slots without their own code a topic at last.
    if (_currentRegion?.code != regionBefore) _updateObserverEngine();
    if (u.nearEdge || u.alsoIn.isNotEmpty || (u.current == null && regionIndex.isNotEmpty)) unawaited(_refineOutlines(fix));
    // Outside every region the phone knows: the server may have added one here since the last fetch. Ask again (at most every
    // [outsideIndexAge]; a 304 when nothing changed) so a new region shows while driving, without a relaunch.
    if (live && u.current == null && _regionIndexService.dueAfter(outsideIndexAge)) unawaited(_refreshRegionIndexOutside());
    if (_loaded) _refreshSyncedNames();
    if (u.changed) {
      final next = u.current;
      if (next != null && u.previous != null) unawaited(_onRegionChanged(u.previous!, next));
    }
    notifyListeners();
  }

  final RegionTracker _tracker = RegionTracker();
  bool _regionNearEdge = false;
  List<RegionIndexEntry> _regionAlsoIn = const [];

  /// The other regions that also hold the phone's position (a shared border or a nested zone), most specific first.
  /// Empty almost everywhere. The server lists nodes in each of them and tags a ping with one.
  List<RegionIndexEntry> get regionAlsoIn => _regionAlsoIn;

  bool _refining = false;

  /// Near an edge (or between two outlines) the hub's 300 m-thinned outlines are coarser than a GPS fix: ask the server
  /// for the exact outline of the regions around the phone, once per region per index.
  Future<void> _refineOutlines(GeoFix fix) async {
    if (_refining) return;
    final near = <String>[];
    for (final r in regionIndex) {
      final b = r.bbox;
      if (b == null) continue;
      const pad = 0.02; // ~2 km
      if (fix.lon >= b[0] - pad && fix.lon <= b[2] + pad && fix.lat >= b[1] - pad && fix.lat <= b[3] + pad) near.add(r.code);
      if (near.length >= 6) break;
    }
    if (near.isEmpty) return;
    _refining = true;
    try {
      if (await _regionIndexService.refine(near)) {
        final best = _lastRegionFix;
        if (best != null) _updateRegion(best, live: false);
      }
    } finally {
      _refining = false;
    }
  }

  /// True when the last fix was within a few hundred metres of the current region's edge (the badge can hint
  /// "near the border"; the tracker already refuses to flap there).
  bool get regionNearEdge => _regionNearEdge;

  /// Genuine crossing into [next] from [prev] (the tracker has already debounced it). The view follows GPS (unless the
  /// person chose a region) and a short notice says so. When the region's suggested preset differs from the radio,
  /// the notice says where to compare (Settings > Radio > Region preset); there is no question to answer (overhaul
  /// 12-13: the border prompt was removed). Nothing here ever touches the radio.
  Future<void> _onRegionChanged(RegionIndexEntry prev, RegionIndexEntry next) async {
    SiteConfig? sc;
    try {
      sc = (await _cachedFetch<SiteConfig>('siteconfig_${next.code}', () => _coverageClient(next).siteConfig(), siteConfigToJson, siteConfigFromJson)).value;
    } catch (e) {
      _logError('Fetching ${next.code} site-config for the border crossing failed', e);
    }
    if (_currentRegion?.code != next.code) return; // moved on again while this was in flight
    final radio = _selfInfo?.radio;
    final preset = sc?.radioPreset;
    final manual = _settings.regionManual != null;
    final differs = radio != null && preset != null && !presetMatchesRadio(preset, radio);
    // No preset on file for the region we entered: say so, never imply the radio is right for it.
    final none = sc != null && preset == null ? ' It has no radio preset on file; check your radio with your local community.' : '';
    final diff = differs ? ' Its suggested radio preset differs from your radio; compare in Settings › Radio › Region preset.' : '';
    _say(manual ? 'Entered ${next.name}. Still viewing your chosen region.$none$diff' : 'Entered ${next.name}. Now showing ${next.code}.$none$diff');
    notifyListeners();
  }

  /// Loads the cached regions-index (if any), fetches the live one, and re-checks [currentRegion] against the
  /// best GPS fix available — all at startup, before any drive begins (the owner wants region awareness the
  /// moment the app opens, not only once a drive starts). Called unawaited by [init] and again whenever the
  /// server URL changes. Failures are quiet (logged, not shown): the badge just falls back to "no fix"/"no
  /// region" states, exactly like [refreshSiteConfig].
  Future<void> refreshRegionIndex() async {
    await _regionIndexService.loadCached();
    notifyListeners();
    // Stream 4: never wait for GPS to show something. The last place the phone was seen goes on screen at once; a fresh
    // fix refines it in parallel (bounded by [launchFixWait]); the idle watcher starts after that.
    Future<void>? locating;
    if (!_launchLocated) {
      _launchLocated = true;
      final last = await services.lastKnownStore?.load();
      if (last != null && _phoneFix == null) {
        _phoneFix = PhoneFix(last, live: false);
        _regionSeededFromOld = true;
        _updateRegion(last, live: false);
      }
      locating = _locateFresh();
    }
    unawaited(refreshRegionCatalog());
    await _regionIndexService.refresh();
    final regionErr = _regionIndexService.lastError;
    if (regionErr != null) diagnostics.add('Fetching regions-index failed: $regionErr');
    _retryEmptyRegionIndex();
    // The index may have just changed (first fetch, or a different index than the cache): re-check the best fix.
    final best = _phoneFix?.fix ?? _lastRegionFix;
    if (best != null) _updateRegion(best, live: false);
    notifyListeners();
    // The rosters need the region, the region needs the index: sync once both are in (and init has finished loading).
    final syncing = () async {
      if (!_loaded) await _loadedSignal.future;
      await syncRepeaterLists(SyncTrigger.launch);
    }();
    if (locating == null) {
      unawaited(syncing);
      return;
    }
    await locating;
    _startIdleWatcher();
    await syncing;
    await _initSync;
    await services.repeaterSync?.writesDone;
    if (!_launchSettled.isCompleted) _launchSettled.complete();
  }

  final Completer<void> _loadedSignal = Completer<void>();
  final Completer<void> _launchSettled = Completer<void>();
  Future<void>? _initSync;

  /// Completes once launch has done everything it starts in the background: the regions index, the fresh GPS fix
  /// (or its timeout), the launch repeater sync and the store writes it queued. For tests and diagnostics; the app
  /// never waits on it.
  Future<void> get launchSettled => _launchSettled.future;

  // ---------- where the phone is (Stream 4: open on the phone at once) ----------
  bool _launchLocated = false;
  bool _regionSeededFromOld = false;
  PhoneFix? _phoneFix;
  DateTime? _lastKnownSavedAt;

  /// How long launch waits for a fresh GPS fix (the last-known fix is already on screen). Tests shorten it.
  @visibleForTesting
  Duration launchFixWait = launchFixTimeout;

  /// The best-known position of the phone: a live GPS fix of this run, else the last-known one from disk (labelled by
  /// [phoneFixLabel] when it is not live). Null when the phone has never been located.
  PhoneFix? get phoneFix => _phoneFix;

  /// "Last known location, 2 d ago" while the position on screen is not a live fix; null otherwise.
  String? get phoneFixNote => phoneFixLabel(_phoneFix, services.clock());

  /// Where a map with no drive on it opens (phone, else the viewed region, else every region, else the world).
  MapStart get mapStart => mapStartFor(
        phone: _phoneFix,
        viewing: viewingRegion,
        viewingIsManual: viewingIsManual,
        viewingRemembered: _settings.regionLast != null,
        index: regionIndex,
        now: services.clock(),
      );

  bool _isLiveAge(GeoFix f) {
    final d = services.clock().toUtc().difference(f.at.toUtc());
    return d <= liveFixAge;
  }

  /// A GPS fix of this run: becomes [phoneFix] (unless older than the one held) and is saved as the last-known
  /// position (at most once a minute, so a drive's 1 Hz fixes do not hammer the disk).
  void _notePhoneFix(GeoFix fix) {
    final cur = _phoneFix;
    if (cur != null && cur.live && fix.at.isBefore(cur.fix.at)) return;
    _phoneFix = PhoneFix(fix, live: true);
    final now = services.clock();
    final saved = _lastKnownSavedAt;
    if (saved == null || now.difference(saved).abs() >= const Duration(minutes: 1)) {
      _lastKnownSavedAt = now;
      unawaited(services.lastKnownStore?.save(fix));
    }
  }

  Future<void> _locateFresh() async {
    final fix = await fixWithin(services.location, launchFixWait,
        onError: (e) => _logError('Getting a GPS fix at launch failed', e));
    if (fix == null) {
      if (_phoneFix == null) diagnostics.add('No GPS fix at launch; showing the last region');
      return;
    }
    _updateRegion(fix);
  }

  /// How long a tap that needs the phone's position waits for one.
  static const Duration freshFixWait = Duration(seconds: 15);

  /// One new position for a tap that needs it now (Share location). Null when none came in [freshFixWait].
  Future<GeoFix?> freshFix() async {
    final fix = await fixWithin(services.location, freshFixWait, onError: (e) => _logError('Getting a GPS fix failed', e));
    if (fix != null) _updateRegion(fix);
    return fix;
  }

  LocationAccess _locationAccess = LocationAccess.unknown;

  /// Location permission as last read (never prompts). Drives [locationNote].
  LocationAccess get locationAccess => _locationAccess;

  /// The plain-language location state and its action for the Drive and Region screens; null when all is well.
  LocationNote? get locationNote => locationNoteFor(_locationAccess, regionName: viewingRegion?.name);

  /// True when location is off in a way a tap on Start drive cannot fix. When the system question can still be shown, Start
  /// shows it ([startDrive]); approximate location still drives.
  bool get locationStopsStart {
    final note = locationNote;
    return note != null && note.action != LocationAction.ask && _locationAccess != LocationAccess.approximate;
  }

  /// Re-reads the permission (launch and every resume, e.g. back from Settings). When it just became usable, locates
  /// the phone and lets the idle watcher start. Asks again when iOS dropped the answer it had.
  Future<void> refreshLocationAccess() async {
    final probe = services.locationAccess;
    if (probe == null) return;
    LocationAccess a;
    try {
      a = await probe.check();
    } catch (_) {
      a = LocationAccess.unknown;
    }
    _setLocationAccess(a);
    if (a != LocationAccess.notAsked) return;
    try {
      final again = await probe.askIfDropped();
      if (again == null) return;
      diagnostics.add('iOS had no answer for location any more; asked again: ${again.name}');
      _setLocationAccess(again);
    } catch (e) {
      _logError('Asking for location again failed', e);
    }
  }

  /// Development builds only (screenshot harness): pretend the Location permission is [a], so the denied and granted frames do not
  /// depend on the simulator's privacy database. No effect in a release build.
  void debugSetLocationAccess(LocationAccess a) {
    if (isDevelopmentBuild) _setLocationAccess(a);
  }

  void _setLocationAccess(LocationAccess a) {
    final was = _locationAccess;
    _locationAccess = a;
    final usable = a == LocationAccess.granted || a == LocationAccess.approximate;
    final wasUsable = was == LocationAccess.granted || was == LocationAccess.approximate;
    if (usable && !wasUsable && was != LocationAccess.unknown) {
      diagnostics.add('Location allowed; locating the phone');
      unawaited(_locateFresh());
      unawaited(_idle?.setForeground(true)); // re-checks the permission and opens the idle stream
    }
    if (a != was) notifyListeners();
  }

  /// Where MeshSonar's location permission is, in words for a toast when Settings could not be opened.
  static String get _appLocationSettingsHint => defaultTargetPlatform == TargetPlatform.android
      ? 'Open Settings, then Apps, MeshSonar, Permissions, Location.'
      : 'Open the Settings app, then Privacy, Location Services, MeshSonar.';

  /// The action of [locationNote], after the person tapped it: the system question, or the phone's Settings.
  Future<void> resolveLocationNote() async {
    final probe = services.locationAccess;
    final note = locationNote;
    if (probe == null || note == null) return;
    try {
      switch (note.action) {
        case LocationAction.ask:
          _setLocationAccess(await probe.request());
        case LocationAction.openAppSettings:
          if (!await probe.openAppSettings()) _say(_appLocationSettingsHint);
        case LocationAction.openLocationSettings:
          if (!await probe.openLocationSettings()) {
            _say(defaultTargetPlatform == TargetPlatform.android
                ? 'Open Settings and turn on Location.'
                : 'Open the Settings app and turn on Location Services.');
          }
        case null:
          break;
      }
    } catch (e) {
      _logError('Location permission action failed', e);
    }
  }

  // ---------- the map's location button between drives ----------
  // Until 1.0.14 the button only moved the camera to whatever position was held: the idle watcher's (1 km accuracy, 500 m
  // filter, a stream iOS could pause for good) or last week's from disk. It never asked the GPS, never asked for permission,
  // and with the camera already following, a tap only flipped heading-up (which does nothing without a drive). So it looked
  // hung until some later fix happened along. Now a tap asks for permission when needed and runs a short precise stream
  // ([IdleLocationSource.locate]); the first fresh fix moves the dot and the camera, and later ones refine it.

  bool _locating = false;
  bool _locateAsked = false;
  StreamSubscription<GeoFix>? _locateSub;
  Timer? _locateTimer;
  Timer? _locateEnd;
  int _locateGen = 0;
  DateTime? _locateShownAt;

  /// True while the location button waits for its first fresh fix (the button shows a spinner).
  bool get locating => _locating;

  /// The person tapped the location button this run: the map shows the phone even in a picked region elsewhere.
  bool get locateAsked => _locateAsked;

  /// A fix the location button accepts: taken at most this long ago (iOS hands a cached one over when a stream starts).
  static const Duration locateFixMaxAge = Duration(seconds: 10);

  /// How long the location button's precise stream runs at most, and how long it waits for a first fix.
  @visibleForTesting
  Duration locateRunFor = const Duration(seconds: 30);
  @visibleForTesting
  Duration locateGiveUpAfter = const Duration(seconds: 20);

  /// The location button with no drive running (a drive's own GPS already follows the phone). Never throws.
  Future<void> locateNow() async {
    _locateAsked = true;
    if (driving) {
      notifyListeners();
      return;
    }
    final src = services.idleLocation;
    final probe = services.locationAccess;
    if (src == null) return;
    final gen = ++_locateGen;
    if (probe != null) {
      var a = _locationAccess;
      try {
        a = await probe.check();
        // Never asked (or refused once on Android): the tap is the moment to show the system question.
        if (a == LocationAccess.notAsked || a == LocationAccess.denied) a = await probe.request();
      } catch (_) {
        a = LocationAccess.unknown;
      }
      if (gen != _locateGen) return;
      _setLocationAccess(a);
      final usable = a == LocationAccess.granted || a == LocationAccess.approximate || a == LocationAccess.unknown;
      if (!usable) {
        // Off for the phone, refused for good, or restricted: the same one action the location note offers (Settings).
        _stopLocate(gen);
        notifyListeners();
        await resolveLocationNote();
        return;
      }
    }
    _startLocate(src, gen);
  }

  DateTime? _oldFixAskedAt;

  /// A map shows the phone where it was a while ago: look again, without a question, a spinner or moving the map.
  /// Before the first fix of this run the launch is still asking.
  void refreshOldFix() {
    final src = services.idleLocation;
    final now = services.clock();
    final asked = _oldFixAskedAt;
    if (src == null || driving || _locating || _locateSub != null || !(_phoneFix?.live ?? false) || phoneFixNote == null) return;
    if (_locationAccess != LocationAccess.granted && _locationAccess != LocationAccess.approximate) return;
    if (asked != null && now.difference(asked).abs() < const Duration(minutes: 1)) return;
    _oldFixAskedAt = now;
    _startLocate(src, ++_locateGen, quiet: true);
  }

  void _startLocate(IdleLocationSource src, int gen, {bool quiet = false}) {
    unawaited(_locateSub?.cancel());
    _locateTimer?.cancel();
    _locating = !quiet;
    _locateShownAt = null;
    notifyListeners();
    GeoFix? best;
    try {
      _locateSub = src.locate().listen((fix) {
        if (gen != _locateGen) return;
        final age = services.clock().toUtc().difference(fix.at.toUtc()).abs();
        if (age > locateFixMaxAge) return; // a cached position from when the stream started
        final acc = fix.accuracyM ?? double.infinity;
        final b = best;
        final now = services.clock();
        // The map rebuilds on every change it is told about: tell it about the first fix at once, then only a clearly better
        // or moved one, at most every 2 s.
        final better = b == null ||
            acc < (b.accuracyM ?? double.infinity) * 0.7 ||
            distanceM(b.lat, b.lon, fix.lat, fix.lon) > 15;
        final shown = _locateShownAt;
        if (!better || (b != null && shown != null && now.difference(shown) < const Duration(seconds: 2))) return;
        best = fix;
        _locateShownAt = now;
        _locating = false;
        _updateRegion(fix);
        // Good enough: no need to keep the precise GPS running.
        if (acc <= 15) _stopLocate(gen);
      }, onError: (Object e) {
        _logError('Locating the phone failed', e);
        _stopLocate(gen, failed: best == null);
      });
    } catch (e) {
      _logError('Locating the phone failed', e);
      _stopLocate(gen, failed: true);
      return;
    }
    _locateTimer = Timer(locateGiveUpAfter, () {
      if (gen != _locateGen || best != null) return;
      _stopLocate(gen, failed: true);
      // Keep the precise stream off; the idle watcher keeps trying in the background of the screen.
    });
    _locateEnd?.cancel();
    _locateEnd = Timer(locateRunFor, () => _stopLocate(gen));
  }

  void _stopLocate(int gen, {bool failed = false}) {
    if (gen != _locateGen) return;
    final s = _locateSub;
    _locateSub = null;
    _locateTimer?.cancel();
    _locateTimer = null;
    _locateEnd?.cancel();
    _locateEnd = null;
    unawaited(s?.cancel());
    final was = _locating;
    _locating = false;
    if (failed && was) {
      _say('No location fix yet. Indoors it can take a while; the map moves as soon as one arrives.');
    } else if (was) {
      notifyListeners();
    }
  }

  // ---------- repeater lists (Stream 3: roster + network list, synced on open and resume) ----------
  /// The region roster / network repeater sync, or null when this build has none (tests). The map layer reads
  /// `repeaterSync.regionSet(slug)` and `repeaterSync.globalSet`; AppState notifies whenever either changes.
  RepeaterSync? get repeaterSync => services.repeaterSync;

  /// The viewed region's roster as map rows (empty without a sync or a stored roster).
  RepeaterSet get regionRepeaterSet => services.repeaterSync?.regionSet(viewingRegion?.slug) ?? RepeaterSet.empty;

  /// The whole network's repeaters as map rows (empty until the server offers network-repeaters).
  RepeaterSet get globalRepeaterSet => services.repeaterSync?.globalSet ?? RepeaterSet.empty;

  bool _syncListening = false;

  /// Where a region's roster is read: its own host on the MeshSonar hub, else the configured server (custom server).
  String _rosterBase(RegionIndexEntry r) => isSameServer(_settings.serverUrl, defaultServerUrl) ? r.url : _settings.serverUrl;

  /// Syncs the rosters of the region the phone is in and the viewed one, and the network list, within the sync's rate
  /// limits. [trigger] force = pull to refresh. Never throws; failures only reach the diagnostics log.
  Future<void> syncRepeaterLists(SyncTrigger trigger) async {
    final sync = services.repeaterSync;
    if (sync == null || !_loaded) return;
    final regions = <String, RegionIndexEntry>{};
    for (final r in [_currentRegion, viewingRegion]) {
      if (r != null) regions[r.slug] = r;
    }
    final server = Uri.tryParse(_settings.serverUrl);
    await Future.wait([
      for (final r in regions.values) sync.syncRoster(baseUrl: _rosterBase(r), slug: r.slug, trigger: trigger),
      if (server != null && server.host.isNotEmpty) _syncNetworkWithCapability(sync, server, trigger),
    ]);
    _retryFailedRosters();
  }

  Timer? _rosterRetry;

  /// Counts the times the connection came back after something had failed. The map asks again for its layers that failed.
  int get connectionReturned => _connectionReturned;
  int _connectionReturned = 0;

  /// A roster that failed is asked for again when its wait is over (30 s, doubling), without a tap or a region change: a
  /// phone driven into a new region through a dead spot kept a map without repeaters.
  void _retryFailedRosters() {
    _rosterRetry?.cancel();
    _rosterRetry = null;
    final sync = services.repeaterSync;
    if (!retryAfterFailure || sync == null) return;
    Duration? wait;
    for (final slug in {_currentRegion?.slug, viewingRegion?.slug}.nonNulls) {
      final w = sync.rosterRetryIn(slug);
      if (w != null && (wait == null || w < wait)) wait = w;
    }
    if (wait == null) return;
    _rosterRetry = Timer(wait + const Duration(milliseconds: 100), () {
      // Behind, nothing is asked; coming back to the front asks.
      if (AppForeground.inForeground) unawaited(_syncFailedRosters(SyncTrigger.view));
    });
  }

  Future<void> _syncFailedRosters(SyncTrigger trigger) async {
    final sync = services.repeaterSync;
    bool failing() => sync != null && {_currentRegion?.slug, viewingRegion?.slug}.nonNulls.any((s) => sync.rosterError(s) != null);
    if (!failing()) return;
    await syncRepeaterLists(trigger);
    if (failing()) return;
    _connectionReturned++;
    notifyListeners();
  }

  /// The coverage tiles lost or regained the server. Regained: whatever else failed meanwhile is asked for at once.
  void _onTilesOfflineChanged() {
    if (_tileStore?.offline == false) {
      _connectionReturned++;
      unawaited(_syncFailedRosters(SyncTrigger.force));
    }
    notifyListeners();
  }

  /// The network list, after the site config answered (it says whether `?updated_since=` deltas exist), but never
  /// waiting more than a few seconds: without an answer the sync simply downloads the full list.
  Future<void> _syncNetworkWithCapability(RepeaterSync sync, Uri server, SyncTrigger trigger) async {
    if (_siteConfig == null) {
      try {
        await _siteConfigLatest?.timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
    await sync.syncNetwork(server: server, trigger: trigger);
  }

  /// Pull to refresh on a region's repeater list: that roster and the network list, forced (still floored so a
  /// repeated pull cannot loop).
  Future<void> refreshRegionRoster(String baseUrl, String slug) async {
    final sync = services.repeaterSync;
    if (sync == null) return;
    final server = Uri.tryParse(_settings.serverUrl);
    await Future.wait([
      sync.syncRoster(baseUrl: baseUrl, slug: slug, trigger: SyncTrigger.force),
      if (server != null && server.host.isNotEmpty) sync.syncNetwork(server: server, trigger: SyncTrigger.force),
    ]);
  }

  /// Back in front: permission may have changed in Settings, and the lists may be due (rate limits apply).
  @visibleForTesting
  void debugOnForeground() => _onForeground(true);

  /// The app went behind (tests).
  @visibleForTesting
  void debugOnBackground() => _onForeground(false);

  Timer? _regionRetry;

  /// False after dispose (a fetch still under way must not start another timer), and in tests, which must end with no timer.
  @visibleForTesting
  bool retryAfterFailure = true;

  /// How often a phone that has never held a region list (first start without internet) asks for it again.
  static const Duration emptyRegionRetry = Duration(seconds: 30);

  /// Without a region list there is no map, no repeater and no region to pick, and it was asked for only at launch and on
  /// coming back to the front: a phone that found its internet meanwhile stayed empty. While nothing has loaded, ask again
  /// every [emptyRegionRetry]; after an answer that was an error, not before the server's pause is over.
  void _retryEmptyRegionIndex() {
    _regionRetry?.cancel();
    _regionRetry = null;
    if (!retryAfterFailure || regionIndexLoaded || _regionIndexService.lastError == null) return;
    var wait = emptyRegionRetry;
    final until = _regionIndexService.backoffUntil;
    if (_regionIndexService.lastErrorStatus != null && until != null) {
      final left = until.difference(services.clock());
      if (left > wait) wait = left;
    }
    _regionRetry = Timer(wait, () {
      // Behind, nothing is asked; coming back to the front asks at once.
      if (AppForeground.inForeground) unawaited(refreshRegionIndex());
    });
  }

  Timer? _savedCopyRetry;
  int _savedCopyTries = 0;

  /// One slow or lost answer put the saved copy on the map, and nothing asked again before the next start: the map said
  /// "Offline" for hours with the internet there. While a saved copy is on screen, ask again after 30 s, then ever less
  /// often, at most every 5 minutes.
  void _retrySavedCopy() {
    _savedCopyRetry?.cancel();
    _savedCopyRetry = null;
    if (!(_coverageMeta?.offline ?? false) && !(_siteConfigMeta?.offline ?? false)) {
      _savedCopyTries = 0;
      return;
    }
    if (!retryAfterFailure) return;
    final s = 30 * (1 << _savedCopyTries.clamp(0, 4));
    _savedCopyTries++;
    _savedCopyRetry = Timer(Duration(seconds: s > 300 ? 300 : s), _askForSavedCopies);
  }

  void _askForSavedCopies() {
    if (_siteConfigMeta?.offline ?? false) unawaited(refreshSiteConfig());
    if (_coverageMeta?.offline ?? false) unawaited(refreshNetworkCoverage());
  }

  void _onForeground(bool fg) {
    if (fg) unawaited(repeaterReadings.flush());
    AppForeground.set(fg); // the radio layer's safety poll and other pure-Dart cadences follow it (battery plan A7)
    _mt?.setForeground(fg);
    _telemetry?.foreground = fg; // 5 s batches in front, 60 s or 50 packets behind (contract section 6)
    _observerForegroundChanged(fg);
    if (!fg) return;
    _askForSavedCopies();
    if (_observerTimer != null) unawaited(pollObservers()); // skipped while behind (battery plan A6): ask once now
    unawaited(flushDriveEnds());
    _claims?.appResumed();
    unawaited(refreshAccount()); // something may have been claimed, removed or starred on another device
    unawaited(_refreshAccountName());
    unawaited(refreshLocationAccess());
    unawaited(ensureKey());
    unawaited(syncPrivacyZonesIfPending());
    if (_unsaved.isNotEmpty) unawaited(retryUnsaved());
    unawaited(_retryPendingUploads());
    unawaited(syncRepeaterLists(SyncTrigger.resume));
    unawaited(regionIndexLoaded || _regionIndexService.lastErrorStatus != null ? _refreshRegionIndexIfDue() : refreshRegionIndex());
  }

  /// How often a phone outside every known region asks the server for the region list again.
  static const Duration outsideIndexAge = Duration(minutes: 10);

  Future<void> _refreshRegionIndexOutside() async {
    final before = regionIndex;
    await _regionIndexService.refresh();
    final err = _regionIndexService.lastError;
    if (err != null) diagnostics.add('Fetching regions-index failed: $err');
    if (!identical(before, regionIndex)) {
      final best = _phoneFix?.fix ?? _lastRegionFix;
      if (best != null) _updateRegion(best, live: false);
    }
    notifyListeners();
  }

  /// Back in front after a long time: ask for the region list again (a 304 most of the time), but never while a failure
  /// or a 429 is still backing off, and not more than every few hours.
  Future<void> _refreshRegionIndexIfDue() async {
    if (!_regionIndexService.due) return;
    final before = regionIndex;
    await _regionIndexService.refreshIfDue();
    final err = _regionIndexService.lastError;
    if (err != null) diagnostics.add('Fetching regions-index failed: $err');
    if (!identical(before, regionIndex)) {
      final best = _phoneFix?.fix ?? _lastRegionFix;
      if (best != null) _updateRegion(best, live: false);
    }
    notifyListeners();
  }

  List<RosterRecord> _lookupRosterSrc = const [];
  List<RepeaterRef> _rosterRefs = const [];
  Set<String> _rosterShared = const {};
  NetworkRecord? _nearbySrc;
  ({double lat, double lon})? _nearbyAt;
  List<RepeaterRef> _networkNearby = const [];

  /// Called when the sync's stored lists change: names and pins follow at once.
  void _onRepeaterSync() {
    _refreshSyncedNames();
    notifyListeners();
  }

  /// Rebuilds the name sources that come from the sync, only when their inputs changed.
  void _refreshSyncedNames() {
    final sync = services.repeaterSync;
    if (sync == null) return;
    var changed = false;
    // Rosters of the region the phone is in and the viewed one (current first).
    final slugs = <String>{?_currentRegion?.slug, ?viewingRegion?.slug};
    final records = [for (final slug in slugs) ?sync.roster(slug)];
    final same = records.length == _lookupRosterSrc.length &&
        [for (var i = 0; i < records.length; i++) identical(records[i].data, _lookupRosterSrc[i].data)].every((x) => x);
    if (!same) {
      final refs = <String, RepeaterRef>{};
      final shared = <String>{};
      for (final r in records) {
        for (final x in r.data.rows) {
          if (x.ambiguous) shared.add(x.hashPrefix);
          if (x.hasPosition) refs.putIfAbsent(x.key, () => RepeaterRef(key: x.key, name: x.name?.trim() ?? '', lat: x.lat!, lon: x.lon!, kind: x.role == 'room' ? RepeaterKind.room : RepeaterKind.repeater));
        }
      }
      _lookupRosterSrc = records;
      _rosterRefs = refs.values.toList();
      _rosterShared = shared;
      changed = true;
    }
    // The network list near the phone (the same 150 km neighbourhood the map.meshcore.io directory keeps).
    final n = sync.network;
    final centre = _phoneFix == null ? null : (lat: _phoneFix!.fix.lat, lon: _phoneFix!.fix.lon);
    final at = centre ?? (viewingRegion == null ? null : regionCenter(viewingRegion!));
    final moved = at == null || _nearbyAt == null || haversineM(at.lat, at.lon, _nearbyAt!.lat, _nearbyAt!.lon) > 75000;
    if (n == null) {
      if (_networkNearby.isNotEmpty) {
        _networkNearby = const [];
        changed = true;
      }
    } else if (at != null && (!identical(n, _nearbySrc) || moved)) {
      final next = n.data.nearby(at.lat, at.lon, now: services.clock().toUtc());
      if (!identical(n.data, _nearbySrc?.data) || moved) {
        _networkNearby = next;
        changed = true;
      }
      _nearbySrc = n;
      _nearbyAt = at;
    }
    if (changed) _rebuildLookup();
  }

  // Idle region detection (WP-R4): a low-power foreground stream while NOT driving feeds the same tracker the drive
  // uses, so a same-preset crossing notifies and switches the view, and a different-preset one prompts (never a
  // silent radio change). Paused during drives and, unless "Always" location is granted, while backgrounded.
  IdleRegionWatcher? _idle;
  AppLifecycleBridge? _lifecycle;
  AppLifecycleBridge? _resumeBridge;

  void _startIdleWatcher() {
    final src = services.idleLocation;
    if (src == null || _idle != null) return;
    final w = _idle = IdleRegionWatcher(source: src, store: services.lastKnownStore, onFix: _updateRegion);
    _lifecycle = AppLifecycleBridge((fg) => unawaited(w.setForeground(fg)))..attach();
    unawaited(w.setDriving(driving));
    unawaited(w.start());
  }

  /// Last few characters only; the full key is never shown.
  String get maskedKey {
    final k = _settings.driverKey ?? '';
    if (k.isEmpty) return '';
    return '••••${k.length > 4 ? k.substring(k.length - 4) : ''}';
  }

  // ---------- messages ----------
  /// One plain-language message for a snackbar/banner. Cleared once shown.
  String? _notice;
  String? takeNotice() {
    final n = _notice;
    _notice = null;
    return n;
  }

  String? get pendingNotice => _notice;

  void _say(String msg) {
    _notice = msg;
    diagnostics.add(msg);
    notifyListeners();
  }

  /// What happened in the app recently (memory only), for problem reports.
  late final Diagnostics diagnostics = Diagnostics(clock: services.clock);

  /// Logs a caught error: its type and message, never a stack trace.
  void _logError(String what, Object e) =>
      diagnostics.add('$what: ${e is CmatException ? 'HTTP ${e.status ?? 'none'}, ${e.message}' : '${e.runtimeType}: $e'}');

  // ---------- MeshTrack (lib/app/meshtrack_wiring.dart; meshsonar-infra docs/planning/meshtrack-plan-2026-11-16.md) ----------
  MeshTrackWiring? _mt;

  /// The MeshTrack engine; null when the build has MeshTrack off (AppFlags.meshTrack) or before [init].
  MeshTrackService? get meshTrack => _mt?.service;

  /// Group operations for the MeshTrack UI; null when MeshTrack is off.
  MeshTrackGroupOps? get meshTrackGroups => _mt?.groups;

  @visibleForTesting
  MeshTrackWiring? get meshTrackWiring => _mt;

  /// Tests: where `meshtrack_last.json` goes instead of the app support folder.
  @visibleForTesting
  MtLastKnownStore? meshTrackLastKnownOverride;

  ChatController? _mtChat;
  bool? _mtConnected;
  int _mtGroupCount = 0;

  /// Builds the one MeshTrack wiring (flag on only), at [init].
  Future<void> _startMeshTrack() async {
    if (!AppFlags.meshTrackOn || _mt != null) return;
    final dir = services.telemetryQueueFile?.parent;
    final w = _mt = MeshTrackWiring(
      zones: () => privacyZones.gate,
      readSettings: () => _settings.meshtrack,
      writeSettings: _saveMeshTrackSettings,
      keychain: services.secretStore,
      lastKnown: meshTrackLastKnownOverride ??
          (dir == null ? null : FileMtLastKnownStore(File('${dir.path}${Platform.pathSeparator}meshtrack_last.json'))),
      radioParams: () => _selfInfo?.radio,
      wardriveChannelName: () => _settings.channel,
      // Between drives MeshTrack has its own cheaper GPS request (battery plan A8), never the drive source.
      phoneLocation: () => _radioKind == RadioKind.simulator ? _locationSource : (services.meshTrackLocation ?? _locationSource),
      log: diagnostics.add,
      now: services.clock,
    );
    w.setTrackGate(radioSessions.arbiter);
    // Screens that only show MeshTrack when a group exists (the Drive map's long-press) follow the group count.
    w.groups.addListener(() {
      final n = w.service.state.groups.length;
      if (n == _mtGroupCount) return;
      _mtGroupCount = n;
      notifyListeners();
    });
    _meshTrackSync();
    addListener(_meshTrackSync);
    ChatWiring.controller.addListener(_meshTrackChat);
    _meshTrackChat();
    await w.start();
  }

  /// `meshtrack.*` in settings.json, written by the MeshTrack wiring only.
  Future<void> _saveMeshTrackSettings(MeshTrackSettings m) async {
    _settings = _settings.copyWith(meshtrack: m);
    try {
      await services.settingsStore.save(_settings);
    } catch (e) {
      _logError('Saving the MeshTrack settings failed', e);
    }
  }

  /// Radio state follows [connected] (every change of this object).
  void _meshTrackSync() {
    final c = connected;
    if (c == _mtConnected) return;
    _mtConnected = c;
    _mt?.setRadioConnected(c);
  }

  void _meshTrackChat() {
    final c = ChatWiring.controller.value;
    if (identical(c, _mtChat)) return;
    _mtChat = c;
    _mt?.bindChat(c == null ? null : MtChatBinding.of(c));
  }

  /// Delete my data (Settings): MeshTrack's friends' last positions, meet pins and the group list on this phone. Returns
  /// how many groups were removed (0 with MeshTrack off).
  /// Also forgets every telemetry / Ask for location answer the connected radio's Tools keep in memory (MT-13), with or
  /// without MeshTrack in the build.
  Future<int> clearMeshTrackLocal() async {
    radioSession?.tools?.forgetPositions();
    await telemetryHistory.clearAll();
    repeaterReadings.discard();
    return await _mt?.clearLocal() ?? 0;
  }

  /// Battery and sensor answers kept across restarts (Tools > Telemetry history); beside the UI prefs, memory only in tests.
  late final TelemetryHistory telemetryHistory = () {
    final dir = services.uiPrefsFile?.parent;
    return dir == null ? TelemetryHistory() : FileTelemetryHistory.openSync(File('${dir.path}${Platform.pathSeparator}telemetry_history.json'));
  }();

  // ---------- radio ----------
  RadioKind _radioKind = RadioKind.none;
  RadioKind get radioKind => _radioKind;
  RadioDevice? _device;
  RadioDevice? get device => _device;
  /// The one owner of the radio link: connect, hand-over, reconnect, link state, the TX arbiter (lib/radio/session_manager.dart).
  late final RadioSessionManager radioSessions = RadioSessionManager(linkFactory: services.linkFactory, clock: services.clock);

  /// The live radio session (the chat layer talks to this), or null without a connected radio.
  LinkRadioSession? get radioSession => radioSessions.session;

  CompanionLink? get _link => radioSessions.link;
  SelfInfo? _selfInfo;
  SelfInfo? get selfInfo => _selfInfo;
  bool _connecting = false;
  bool get connecting => _connecting;
  String? _connectError;
  String? get connectError => _connectError;

  /// What kind of failure [connectError] is, for the advice under it.
  ConnectProblem get connectProblem => _connectProblem;
  ConnectProblem _connectProblem = ConnectProblem.noAnswer;
  bool get connected => _link != null && _link!.isConnected;

  String get connectionLabel {
    if (_connecting) return 'Connecting…';
    if (_reconnecting && driving) return 'Reconnecting…';
    if (!connected) return 'Not connected';
    if (_radioKind == RadioKind.simulator) return 'Simulator';
    return _selfInfo?.name ?? _device?.name ?? 'Radio';
  }

  RadioScanner scannerFor(RadioKind kind) =>
      kind == RadioKind.simulator ? services.simulatorScanner : services.bluetoothScanner;

  LocationSource get _locationSource =>
      _radioKind == RadioKind.simulator ? services.simulatedLocation : services.location;

  /// The location source a drive uses with the current radio (read-only; the Drive screen's map follows it).
  LocationSource get activeLocation => _locationSource;

  // ---------- packet-header telemetry (lib/core/telemetry_uploader.dart) ----------
  // On by default, off with the Settings toggle; headers and signal metadata only, sent only to the configured server.
  StreamSubscription<RxPacket>? _telemetrySub;
  bool _telemetryDisclosedSeen = false;
  TelemetryUploader? _telemetry;
  TelemetryUploader get _tele => _telemetry ??= TelemetryUploader(
        // Nothing is collected before the person has seen the first-run disclosure (the sheet in lib/ui/telemetry_sheet.dart).
        // The Simulator's packets are made up: never shared.
        enabled: () => _radioKind != RadioKind.simulator && _settings.telemetryEnabled && _telemetryDisclosed(),
        driverKey: () => _settings.driverKey,
        keyApproved: () => keyApproved,
        transport: () {
          final c = client;
          return c is TelemetryTransport ? c as TelemetryTransport : null;
        },
        appVersion: services.appInfo.version,
        platform: services.appInfo.platform,
        queueFile: services.telemetryQueueFile,
        now: () => services.clock().toUtc(),
        observer: _telemetryObserver,
        zones: () => privacyZones.gate,
        // Battery mode: how often a locked phone uploads what it heard (nothing is dropped, the queue batches).
        backgroundGap: () => Duration(seconds: PowerProfile.current.observerUploadBackS),
        // The status heartbeat goes with a batch when one is due, instead of waking the network on its own clock.
        onBatchSent: () => _observerStatus.rideAlong(),
        onServerErased: () => unawaited(_afterServerErase()),
        onObserver: (o) {
          final k = o['key'];
          if (k is String && RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(k)) _observerKey = k.toLowerCase();
        },
      );

  // ---------- phone observer (contract meshsonar-infra docs/planning/phone-observer-contract-v2-2026-11-08.md) ----------
  late final ObserverIdentity observerIdentity = services.observerIdentity ?? ObserverIdentity.memory();
  String? _observerKey;


  /// The observer block of a v2 batch heard in [mode]: random id + the connected radio's context, with the drive antenna
  /// profile's mount in every mode. Null until the id is loaded.
  TelemetryObserver? _telemetryObserver(ObserverMode mode) {
    final id = observerIdentity.id;
    if (id == null) return null;
    final info = _selfInfo;
    final r = info?.radio;
    final profile = antennaProfile;
    return TelemetryObserver(
      id: id,
      radio: TelemetryRadio(
        model: radioSessions.link is MeshCoreCompanionLink ? (radioSessions.link as MeshCoreCompanionLink).companionDetails?.model : null,
        firmware: info?.firmware,
        freqMhz: r?.freqMhz,
        bwKhz: r?.bwKhz,
        sf: r?.sf,
        cr: r?.cr,
        antenna: profile == null || profile.isUnknown ? null : antennaToken(profile.mount), // build 77: "Don't know" sends no token
      ),
    );
  }

  /// The antenna mount as a contract token (`^[a-z0-9_-]{1,24}$`): insideCar -> inside_car.
  @visibleForTesting
  static String antennaToken(AntennaMount m) => m.name.replaceAllMapped(RegExp('[A-Z]'), (x) => '_${x[0]!.toLowerCase()}');

  H3? _h3;
  bool _h3Tried = false;

  H3? _hexEngine() {
    if (!_h3Tried) {
      _h3Tried = true;
      _h3 = loadHexEngine();
    }
    return _h3;
  }

  RecentCoverage? _recentCov;
  Duration? _recentFresh;
  PublicCoverage? _recentFrom;
  DateTime? _recentAt;

  /// Spots the network map shows as recently heard (lib/core/smart_ping.dart), rebuilt when the coverage answer changes or
  /// hourly. Null until the coverage has loaded.
  RecentCoverage? _recentCoverage() {
    final cov = _networkCoverage;
    if (cov == null) return null;
    final now = DateTime.now();
    final at = _recentAt;
    final fresh = Duration(days: wardriveRulesHere.freshnessDays);
    if (_recentCov != null && identical(cov, _recentFrom) && _recentFresh == fresh && at != null && now.difference(at) < const Duration(hours: 1)) {
      return _recentCov;
    }
    _recentFresh = fresh;
    final h = cov.grid.kind == CoverageGridKind.h3 ? _hexEngine() : null;
    _recentCov = RecentCoverage.build(
      cells: [for (final c in cov.cells) (lat: c.lat, lon: c.lon, heard: c.heard, lastAt: c.lastAt, h3: c.h3)],
      now: now,
      maxAge: fresh,
      gridRes: cov.grid.res,
      cellDeg: cov.grid.cellDeg,
      hexOf: h == null ? null : (lat, lon, res) => hexCellOf(h, lat, lon, res: res),
      parentOf: h == null
          ? null
          : (id, res) {
              try {
                final idx = BigInt.parse(id, radix: 16);
                return h.getResolution(idx) > res ? h.cellToParent(idx, res) : idx;
              } catch (_) {
                return null;
              }
            },
    );
    _recentFrom = cov;
    _recentAt = now;
    return _recentCov;
  }

  /// For tests: the H3 engine the cell is computed with (the app loads libh3 itself).
  @visibleForTesting
  set debugHexEngine(H3? h) {
    _h3 = h;
    _h3Tried = true;
  }

  /// The H3 res-7 cell (~2.4 km) the phone was in at [at], per the person's choice: null for "Region only" or
  /// without a fix from within 10 minutes of [at]. Never coordinates.
  String? _telemetryCell(DateTime at) {
    if (_settings.telemetryRegionOnly) return null;
    final f = _phoneFix;
    if (f == null || !f.live) return null;
    if (f.fix.at.toUtc().difference(at.toUtc()).abs() > const Duration(minutes: 10)) return null;
    // Inside a privacy zone the packet carries no position at all, not even the ~2.4 km cell (it would still name the area).
    final gate = privacyZones.gate;
    if (gate.hides(f.fix.lat, f.fix.lon)) return null;
    if (_driveFixes.isNotEmpty && gate.hides(_driveFixes.last.lat, _driveFixes.last.lon)) return null;
    if (!_h3Tried) {
      _h3Tried = true;
      _h3 = loadHexEngine();
    }
    final h = _h3;
    if (h == null) return null;
    try {
      return hexId(hexCellOf(h, f.fix.lat, f.fix.lon, res: 7));
    } catch (_) {
      return null;
    }
  }

  // ---------- observer (sharing, heartbeat, observer engine): lib/app/observer_wiring.dart ----------

  // ---------- drive position for observer packets (contract section 8.2) ----------
  final List<GeoFix> _driveFixes = [];
  GeoFix? _driveStartFix;

  /// The whole drive's track, one point per 5 s at most, for the trim window at the end (section 8.7).
  final List<TrackPoint> _driveTrack = [];

  // ---------- drive-end confirmation (contract section 8.7, lib/core/drive_end.dart) ----------
  late final DriveEndQueue driveEnds = DriveEndQueue(file: services.driveEndQueueFile, now: () => services.clock().toUtc());
  Timer? _driveEndTimer;

  /// Sends the drive-end confirmations that are due (also called at launch, on coming back to the front and on a timer).
  Future<void> flushDriveEnds() {
    final c = client;
    return driveEnds.flush(
      c is DriveEndTransport ? c as DriveEndTransport : null,
      keyApproved ? _settings.driverKey : null,
      // The drive must be on the server first (8.7a: an unknown drive_ref hides the whole window).
      uploaded: (ref) async => (await services.store.unsyncedPings(ref)).isEmpty,
    );
  }

  /// The drive just stopped: confirm which part of its exact observer positions may be kept (the trimmed window), or none.
  Future<void> _queueDriveEnd(DriveSession session, DateTime endedAt) async {
    final id = observerIdentity.id ?? await observerIdentity.load();
    final uploaded = _settings.autoSync && keyApproved;
    final trim = privacyZones.trimM.toDouble();
    final keep = uploaded ? driveKeepWindow(_driveTrack, trim) : null;
    await driveEnds.add(DriveEndRecord(
      observerId: id,
      driveRef: uploaded ? session.id : null,
      startedAt: session.startedAt.toUtc(),
      endedAt: endedAt.toUtc(),
      keepFrom: keep?.from,
      keepUntil: keep?.until,
      hidden: false,
      // After the drive's last held packets (90 s hold + a minute to be sent) so none of them arrives after the confirmation.
      notBefore: endedAt.toUtc().add(const Duration(minutes: 3)),
    ));
    if (services.observerHeartbeatTimer) {
      _driveEndTimer?.cancel();
      _driveEndTimer = Timer(const Duration(minutes: 3, seconds: 5), () => unawaited(flushDriveEnds()));
    }
  }

  void _noteDriveFix(GeoFix f) {
    if (_driveTrack.isEmpty || f.at.difference(_driveTrack.last.at).abs() >= const Duration(seconds: 5)) {
      _driveTrack.add(TrackPoint(f.at.toUtc(), f.lat, f.lon));
    }
    _driveStartFix ??= f;
    _driveFixes.add(f);
    final cut = f.at.subtract(const Duration(minutes: 2));
    _driveFixes.removeWhere((x) => x.at.isBefore(cut));
  }

  /// For tests: a drive GPS fix as the engine's monitor would report it.
  @visibleForTesting
  void debugDriveFix(GeoFix f) => _noteDriveFix(f);

  /// For tests: a phone fix re-evaluating the current region (as a live GPS fix does).
  @visibleForTesting
  void debugUpdateRegion(GeoFix f) => _updateRegion(f);

  /// The drive's own pings go to the server publicly (uploads on, key accepted): only then may observer packets carry the
  /// exact drive position or own echoes their raw bytes.
  bool get _driveUploadsPublic => driving && _settings.autoSync && keyApproved;

  /// A position is protected by the drive privacy rules: inside a privacy zone, or within the start trim of this drive.
  bool _privacyProtected(double lat, double lon) {
    final z = privacyZones; // created on first use; until its file is read the gate hides everything (fail closed)
    if (z.gate.hides(lat, lon)) return true;
    final start = _driveStartFix;
    final trim = z.trimM.toDouble();
    if (start != null && trim > 0 && distanceM(lat, lon, start.lat, start.lon) <= trim) return true;
    return false;
  }

  /// The exact position of a packet heard at [at] during a drive: the drive fix nearest [at] within 10 s, unless the
  /// person chose Region only, the drive is not uploaded publicly, the fix is poor (> 500 m) or the drive privacy rules
  /// protect it. Null = fall back to the cell (or nothing for Region only).
  TelemetryPos? _drivePos(DateTime at) {
    if (!_driveUploadsPublic || _settings.telemetryRegionOnly) return null;
    GeoFix? best;
    var bestD = const Duration(seconds: 11);
    for (final f in _driveFixes) {
      final d = f.at.toUtc().difference(at.toUtc()).abs();
      if (d <= const Duration(seconds: 10) && d < bestD) {
        best = f;
        bestD = d;
      }
    }
    if (best == null) return null;
    final acc = best.accuracyM;
    if (acc != null && (acc > 500 || !acc.isFinite)) return null;
    if (_privacyProtected(best.lat, best.lon)) return null;
    final p = TelemetryPos(best.lat, best.lon, accM: acc != null && acc > 0 ? acc : null);
    return p.valid ? p : null;
  }

  /// A ping of ours was uploaded publicly: it has a position, the drive goes up and no privacy rule hides it. Only then
  /// do its echoes carry their raw bytes (section 8.1).
  bool _pingPublic(DrivePing ping) {
    if (!_driveUploadsPublic) return false;
    final la = ping.lat, lo = ping.lon;
    if (!la.isFinite || !lo.isFinite || (la == 0 && lo == 0)) return false;
    return !_privacyProtected(la, lo);
  }

  String? _cellAt(double lat, double lon) {
    if (_settings.telemetryRegionOnly) return null;
    if (privacyZones.gate.hides(lat, lon)) return null; // inside a zone (or zones unread): not even the ~2.4 km cell
    if (!_h3Tried) {
      _h3Tried = true;
      _h3 = loadHexEngine();
    }
    final h = _h3;
    if (h == null) return null;
    try {
      return hexId(hexCellOf(h, lat, lon, res: 7));
    } catch (_) {
      return null;
    }
  }

  bool _telemetryDisclosed() {
    if (_telemetryDisclosedSeen) return true;
    final f = services.uiPrefsFile;
    if (f == null) return _telemetryDisclosedSeen = true; // tests / no file system: nothing is ever sent anyway
    try {
      final j = jsonDecode(f.readAsStringSync());
      if (j is Map && j['telemetry_disclosed'] == true) return _telemetryDisclosedSeen = true;
    } catch (_) {}
    return false;
  }

  /// The # channel keys this phone holds (set by the chat wiring); with them and the Public key, a group packet's channel
  /// is proven readable by anyone before its header may be shared. Without chat, only Public.
  List<List<int>> Function()? hashtagChannelKeys;
  ///
  /// [hashtagChannelNames] names the # channels too, so their packets (and Public's) may carry raw bytes in v2.
  List<String> Function()? hashtagChannelNames;

  /// The private channel keys this phone holds whose on-air hash byte is the argument (set by the chat wiring,
  /// lib/chat/private_channel_keys.dart). Null answer = a key is still being read: the packet counts as private. A group
  /// packet proven under any of them never reaches an MQTT feed or the upload (third gate, lib/app/observer_wiring.dart).
  List<List<int>>? Function(int channelHash)? privateChannelKeys;
  late final ShareableChannels _shareable = ShareableChannels(
    () => [publicChannelSecret16, ...?hashtagChannelKeys?.call()],
    named: () => [
      (name: 'public', key: publicChannelSecret16),
      for (final n in {
        ...?hashtagChannelNames?.call(),
        // The wardrive channel (our own pings): its packets are proven like any # channel the phone holds.
        if (_settings.channel.trim().startsWith('#')) _settings.channel,
      })
        (name: _channelLabel(n), key: hashtagSecret16(n)),
    ],
  );

  static String _channelLabel(String n) {
    final t = n.trim().toLowerCase();
    return t.startsWith('#') ? t : '#$t';
  }

  /// The link's packets for the observer: the never-paused stream of a real MeshCore link (section 8.2).
  static Stream<RxPacket> _observerStream(CompanionLink link) =>
      link is MeshCoreCompanionLink ? link.observerRxPackets : link.rxPackets;

  void _onTelemetryRx(RxPacket rx) {
    if (!_settings.telemetryEnabled) return;
    unawaited(privacyZones.ensureLoaded()); // the gate fails closed until the zones are read
    final mode = observerMode;
    final pos = mode == ObserverMode.drive ? _drivePos(rx.at) : null;
    final r = TelemetryRecord.fromRx(
      rx,
      region: _currentRegion?.code,
      channelMatch: _shareable.match,
      cell: pos != null ? null : _telemetryCell(rx.at),
      mode: mode,
      pos: pos,
      ownPublicKey: _selfInfo?.publicKey,
    );
    // Third gate (MeshTrack plan section 15): a group packet proven under a private key the phone holds is never
    // uploaded either, even if a future change let its key into the shareable set.
    if (r != null && !_onPrivateChannel(rx)) {
      // A MeshSonar radio that shares by itself sends these under its own key: the phone key must not send them again.
      if (!radioSharesItself) _tele.add(r);
      _feedObserverEngine(r, rx);
    }
  }

  /// Packet headers waiting on this phone to be sent (Settings > Privacy & data sharing shows the count).
  int get telemetryQueued => _telemetry?.queued ?? 0;

  /// An erase of the server's copy was asked for but has not gone through yet (it is retried).
  bool get telemetryErasePending => _telemetry?.pendingErase ?? false;

  /// Sends what is due now (the uploader also does this on its own timer). For tests and an app-resume hook.
  Future<void> flushTelemetry() => _tele.flush();

  /// Opt-out follow-up: asks the server to erase every packet header this phone ever sent. Returns the number erased, or
  /// null if it could not be done yet (it is remembered and retried).
  Future<int?> eraseTelemetry() {
    _tele.discard();
    return _tele.eraseServerData();
  }

  // ---------- drive context (stream 7: lib/app/drive_context_hook.dart, lib/core/drive_context_session.dart) ----------
  DriveContextSession? _ctx;
  bool _collectionSeen = false;
  SensorStatus? _baroStatus;

  /// The collection category [id] is on: its switch (opt-out) AND the disclosure that lists it has been seen. Read at
  /// every write of the drive context, so off takes effect at the next sample.
  bool collectionOn(String id) =>
      _settings.collectionOn(id) && (id == 'packet_headers' ? _telemetryDisclosed() : _collectionDisclosed());

  bool _collectionDisclosed() {
    if (_collectionSeen) return true;
    final f = services.uiPrefsFile;
    if (f == null) return _collectionSeen = true; // tests / no file system, as for packet headers
    return _collectionSeen = collectionDisclosureSeenIn(f);
  }

  /// The disclosure sheet was just seen: collection may start now (also mid-drive).
  void noteCollectionDisclosed() {
    _collectionSeen = true;
    _telemetryDisclosedSeen = true;
    _ctx?.refresh();
    // The disclosure gates the observer (observerSharing): it may start now, without waiting for the next link change.
    if (_loaded) _applyObserverState();
    notifyListeners();
  }

  /// The phone barometer as last seen by a drive (Settings shows it); unsupported when this build has none.
  SensorStatus get barometerStatus =>
      services.barometer == null ? SensorStatus.unsupported : (_ctx?.barometerStatus ?? _baroStatus ?? SensorStatus.notStarted);

  /// Deletes category [id]'s recorded context from every drive on this phone. Returns how many drives changed.
  Future<int> deleteCollectedLocally(String id) async {
    final ledger = contextLedgerOf(services);
    if (ledger == null) return 0;
    final ids = [for (final x in await services.store.sessions()) x.session.id];
    return (await stripContextCategories(ledger, ids, {id})).length;
  }

  // ---------- drive context upload (stream 7 WP5: lib/core/sync_service.dart, lib/app/context_upload_hook.dart) ----------
  SiteConfig? _uploadCaps;
  String? _uploadCapsServer;
  DateTime? _uploadCapsAt;
  Future<void>? _uploadCapsLoading;
  final Set<String> _contextCatchUp = {};

  /// What the server drives upload to says it accepts (its own site-config, not the viewed region's); null until
  /// known. Unknown counts as "plain drive format" everywhere.
  SiteConfig? get uploadSiteConfig => _uploadCapsServer == _settings.serverUrl ? _uploadCaps : null;

  /// The upload server accepts Drive Format v1.2 (sensors, radio health, device, weather flag with the drive).
  bool get serverAcceptsDriveContext => uploadSiteConfig?.acceptsDriveV12 == true;

  /// The upload server can erase drive context (`DELETE drive-context`). Unknown (site-config never answered) is not
  /// "no": the erase is tried and an old server's 404 says so.
  bool get serverCanEraseContext => uploadSiteConfig?.driveContextErase == true;

  /// The server looks up weather for uploaded drives (`capabilities.driveEnv`).
  bool get serverDoesWeather => (uploadSiteConfig ?? _siteConfig)?.driveEnv == true;

  /// Fetches the upload server's site-config (at most every 30 minutes; the disk cache answers when offline). The
  /// sync service reads it through this before every upload.
  Future<void> refreshUploadSiteConfig({bool force = false}) {
    final server = _settings.serverUrl;
    final at = _uploadCapsAt;
    if (!force && _uploadCapsServer == server && at != null && services.clock().difference(at) < const Duration(minutes: 30)) {
      return Future<void>.value();
    }
    return _uploadCapsLoading ??= _loadUploadCaps(server).whenComplete(() => _uploadCapsLoading = null);
  }

  Future<void> _loadUploadCaps(String server) async {
    try {
      final host = Uri.tryParse(server)?.host ?? 'server';
      final r = await _cachedFetch<SiteConfig>('siteconfig_upload_$host', () => client.siteConfig(), siteConfigToJson, siteConfigFromJson);
      if (_settings.serverUrl != server) return;
      _uploadCaps = r.value;
      _uploadCapsServer = server;
      _uploadCapsAt = (r.meta?.offline ?? false) ? null : services.clock();
      notifyListeners();
      unawaited(_afterUploadCaps(server));
      unawaited(syncPrivacyZonesIfPending());
      unawaited(refreshAccount());
      unawaited(_refreshAccountName());
      if (radioProofOffered) {
        unawaited(_reconcileKeyVault());
        if (radioProofEnabled) radioProof.radioChanged(); // a radio that connected before the site-config arrived
      }
    } catch (e) {
      _logError('Fetching the upload server\'s site-config failed', e);
    }
  }

  Future<SiteConfig?> _uploadCapabilities() async {
    try {
      await refreshUploadSiteConfig().timeout(const Duration(seconds: 8));
    } catch (_) {}
    return uploadSiteConfig;
  }

  /// The Weather switch changed: send the new choice (`session.enrich.weather`) for drives the server already holds.
  Future<void> _weatherChoiceChanged() async {
    try {
      if (!(serverAcceptsDriveContext && keyApproved && _settings.autoSync)) return;
      final s = _syncService;
      if (s is DefaultSyncService) {
        _logSync('Weather choice', await s.syncContextOnly());
        await refreshSessions();
      }
    } catch (e) {
      _logError('Sending the weather choice failed', e);
    }
  }

  /// Once the upload server's capabilities are known: finish erase requests that could not go through, and (once per
  /// run and server) deliver the context of drives that were uploaded before the server accepted it.
  Future<void> _afterUploadCaps(String server) async {
    try {
      if (hasKey && _settings.contextErasePending.isNotEmpty) await _retryPendingContextErase();
      if (serverAcceptsDriveContext && keyApproved && _settings.autoSync && _contextCatchUp.add(server)) {
        final s = _syncService;
        if (s is DefaultSyncService) {
          final r = await s.syncContextOnly();
          _logSync('Drive context catch-up', r);
          // Offline or rate limited: the catch-up is tried again with the next capabilities refresh, not skipped for the run.
          if (r.error != null) _contextCatchUp.remove(server);
          await refreshSessions();
        }
      }
    } catch (e) {
      _logError('Drive context catch-up failed', e);
    }
  }

  /// Categories just switched off: strips their context from every drive the server does not have it for (what the
  /// server already holds stays on the phone, the person can erase it on the server), and for weather asks the
  /// server to stop looking it up and delete it. Only when the upload server accepts context: otherwise nothing was
  /// ever going to leave the phone and the Settings dialog offers the (default Keep) local delete instead.
  Future<void> _contextCategoriesOff(List<String> ids) async {
    try {
      if (ids.contains(CategoryId.weather)) await clearDriveWeatherCache();
      final st = services.store;
      if (serverAcceptsDriveContext && st is ContextSyncLedger) {
        final sessions = [for (final x in await st.sessions()) x.session.id];
        await stripUnsentContextCategories(st as ContextSyncLedger, sessions, ids.toSet());
      }
      if (ids.contains(CategoryId.weather) && hasKey && uploadSiteConfig?.driveContextErase == true) {
        final o = await eraseServerContext(CategoryId.weather);
        if (!o.done) _say(o.message); // the Settings text already says what a successful erase did
      }
    } catch (e) {
      _logError('Switching a drive-context category off failed', e);
    }
  }

  /// `DELETE drive-context?category=<id>` for this driver key. Remembered until it succeeds (offline, rate limit), so a
  /// switch turned off is never left half done.
  Future<ContextEraseOutcome> eraseServerContext(String category) async {
    final key = _settings.driverKey;
    if (key == null || key.isEmpty) return ContextEraseOutcome.noKey;
    if (uploadSiteConfig != null && !serverCanEraseContext) return ContextEraseOutcome.unavailable;
    await _setErasePending(category, true);
    try {
      final r = await client.deleteDriveContext(key, category);
      await _setErasePending(category, false);
      if (category == CategoryId.weather || category == 'all') await clearDriveWeatherCache();
      return ContextEraseOutcome.fromResult(r);
    } catch (e) {
      final o = ContextEraseOutcome.fromError(e);
      if (o.status == ContextEraseStatus.keyRefused || o.status == ContextEraseStatus.unavailable) await _setErasePending(category, false);
      return o;
    }
  }

  Future<void> _setErasePending(String category, bool pending) async {
    final has = _settings.contextErasePending.contains(category);
    if (has == pending) return;
    final next = {..._settings.contextErasePending};
    pending ? next.add(category) : next.remove(category);
    await updateSettings(_settings.copyWith(contextErasePending: next));
  }

  Future<void> _retryPendingContextErase() async {
    for (final c in _settings.contextErasePending.toList()..sort()) {
      final o = await eraseServerContext(c);
      if (o.retrying) break;
    }
  }

  /// Whether any drive context was ever confirmed by a server (so a "nothing has left this phone" claim would be false).
  Future<bool> contextEverUploaded() async {
    final st = services.store;
    if (st is! ContextSyncLedger) return false;
    final ledger = st as ContextSyncLedger;
    for (final x in await st.sessions()) {
      final id = x.session.id;
      if ((await ledger.ctxSentPingIds(id)).isNotEmpty ||
          (await ledger.samplesSentKeys(id)).isNotEmpty ||
          await ledger.sessionContextMark(id) != null) {
        return true;
      }
    }
    return false;
  }

  /// Erase requests the server has not completed yet (shown next to the delete button).
  bool get contextErasePending => _settings.contextErasePending.isNotEmpty;

  /// "Delete my collected data" on the server: all drive context (`category=all`) and every packet header this phone
  /// shared. The drives themselves (pings) are not touched: they are deleted from the drive's own screen.
  Future<({ContextEraseOutcome context, int? headers})> deleteMyDataOnServer() async {
    final ctx = await eraseServerContext('all');
    final headers = hasKey ? await eraseTelemetry() : null;
    return (context: ctx, headers: headers);
  }

  /// Deletes the recorded drive context of every category from every drive on this phone. Returns the drives changed.
  Future<int> deleteAllCollectedLocally() async {
    final ledger = contextLedgerOf(services);
    if (ledger == null) return 0;
    final ids = [for (final x in await services.store.sessions()) x.session.id];
    final cats = {for (final c in dataCategories) if (c.id != CategoryId.packetHeaders) c.id};
    return (await stripContextCategories(ledger, ids, cats)).length;
  }

  void _stopDriveContext() {
    final c = _ctx;
    if (c == null) return;
    _baroStatus = c.barometerStatus;
    c.stop();
    _ctx = null;
  }

  /// Alerts layer hooks (lib/alerts): a radio just connected / the person disconnected on purpose. Plain callbacks so
  /// AppState does not import lib/alerts. Null in tests.
  void Function(RadioDevice device, RadioKind kind, SelfInfo info)? onRadioConnected;
  void Function()? onRadioReleased;

  /// The person restarts the connected radio from the app: its link drops and is to come back within the given time.
  void Function(Duration within)? onRadioRestarts;

  /// Call just before a restart is sent to the radio: the app connects again by itself, whatever Auto-connect says.
  void radioRestarts({Duration within = const Duration(minutes: 2)}) => onRadioRestarts?.call(within);

  /// Radio settings changed what the radio does with a node it hears: the contact book reads it again.
  Future<void> Function()? onContactRulesChanged;

  /// Every answered battery read of the connected radio, in millivolts (0 = the board cannot tell).
  void Function(int millivolts)? onRadioBattery;

  int _connectGen = 0;

  /// The companion radio's battery in millivolts, for the map's radio pill (Andy 2026-12-20). Null = not known yet, no radio, or
  /// a board without battery sensing (it reports 0). Read on connect, then every [radioBatteryEvery] while something shows it (the
  /// map's radio pill listens); skipped while a ping is in flight so it never delays one.
  late final RadioBatteryNotifier radioBatteryMv = RadioBatteryNotifier(onWatched: _radioBatteryWatched);
  Duration radioBatteryEvery = const Duration(minutes: 2);
  Timer? _radioBatteryTimer;
  bool _readingBattery = false;

  void _radioBatteryWatched(bool watched) {
    _radioBatteryTimer?.cancel();
    _radioBatteryTimer = null;
    if (!watched) return;
    if (connected) unawaited(readRadioBattery());
    _radioBatteryTimer = Timer.periodic(radioBatteryEvery, (_) => unawaited(readRadioBattery()));
  }

  void _startRadioBattery() => unawaited(readRadioBattery());

  void _stopRadioBattery() => radioBatteryMv.value = null;

  /// Reads the radio's battery now (also on a pull from the connection sheet). Keeps the last value when a read fails.
  Future<void> readRadioBattery() async {
    final session = radioSessions.session;
    if (_readingBattery || session == null || !connected) return;
    final e = _engine;
    if (_pinging || (driving && e != null && e.current.state == EngineState.pinging)) return;
    _readingBattery = true;
    try {
      final b = await session.batteryAndStorage().timeout(const Duration(seconds: 5));
      final mv = b?.batteryMv;
      if (connected) {
        radioBatteryMv.value = mv == null || mv <= 0 ? null : mv;
        if (mv != null) onRadioBattery?.call(mv);
      }
    } catch (_) {
      // No answer this time: the pill keeps the last reading.
    } finally {
      _readingBattery = false;
    }
  }

  /// Cancel a connect in progress (the Drive dock's Cancel): nothing was recorded, so it goes back to idle at once with no
  /// error. A late answer from the radio is dropped.
  void cancelConnect() {
    if (!_connecting) return;
    _connectGen++;
    _connecting = false;
    _selfInfo = null;
    _device = null;
    _radioKind = RadioKind.none;
    _connectError = null;
    notifyListeners();
  }

  Future<bool> connect(RadioDevice device, RadioKind kind) async {
    if (driving) {
      _say('Stop the drive before switching radios.');
      return false;
    }
    await disconnect(quiet: true);
    final gen = ++_connectGen;
    _connecting = true;
    _connectError = null;
    _device = device;
    _radioKind = kind;
    notifyListeners();
    try {
      final session = await radioSessions.connect(scannerFor(kind), device);
      if (gen != _connectGen) {
        // Cancelled (Drive dock Cancel) while the radio was answering: drop the link, change nothing else.
        try {
          await radioSessions.disconnect();
        } catch (_) {}
        return false;
      }
      final link = session.link;
      final info = session.selfInfo!;
      _selfInfo = info;
      unawaited(_telemetrySub?.cancel());
      _telemetrySub = _observerStream(link).listen(_onTelemetryRx, onError: (Object _) {});
      _connecting = false;
      _claims?.radioChanged();
      if (radioProofEnabled) radioProof.radioChanged();
      // A radio used for the first time is asked once how its antenna is set up (the UI opens the sheet). Build 77 (round 5
      // decision 4): the question can be swiped away; Start drive no longer waits for it and records "Don't know".
      // Closed without an answer it stays closed: a radio that drops and comes back does not ask again. The Map tab's hint and
      // the radio's own page still open it.
      _antennaPrompt = antennaProfile == null && !_settings.antennaAsked.contains(_radioKey);
      diagnostics.add('Connected to ${kind == RadioKind.simulator ? 'the simulator' : 'radio "${info.name}"'}, '
          'firmware ${info.firmware ?? 'unknown'}');
      notifyListeners();
      onRadioConnected?.call(device, kind, info);
      _watchDriveChannel(link);
      unawaited(_tidyRadio());
      _observerOnConnected();
      _startRadioBattery();
      _startDriveIfAsked();
      return true;
    } catch (e) {
      if (gen != _connectGen) return false; // cancelled: no error to show
      _connecting = false;
      _selfInfo = null;
      _device = null;
      _radioKind = RadioKind.none;
      final why = describeConnectFailure(e, device, android: defaultTargetPlatform == TargetPlatform.android);
      _connectError = why.text;
      _connectProblem = why.problem;
      _logError('Connecting failed', e);
      notifyListeners();
      return false;
    }
  }

  /// Connects to the simulator's device (the first one listed: the stock simulated radio). [meshSonar] (build 78) picks the
  /// simulated MeshSonar Firmware radio instead when the simulator lists it (SimulatedRadioScanner.meshSonarDevice).
  Future<bool> connectSimulator({bool meshSonar = false}) async {
    if (!simulatorAvailable) return false;
    try {
      final lists = await services.simulatorScanner.scan(timeout: const Duration(seconds: 2)).toList();
      final all = lists.expand((l) => l).toList();
      final ms = meshSonar ? all.where((d) => d.id == SimulatedRadioScanner.meshSonarDevice.id).firstOrNull : null;
      final dev = ms ?? (all.isNotEmpty ? all.first : const RadioDevice(id: 'simulator', name: 'MeshSonar Simulator'));
      return await connect(dev, RadioKind.simulator);
    } catch (e) {
      _connectError = friendlyError(e, action: 'Starting the simulator');
      notifyListeners();
      return false;
    }
  }

  // ---------- radio dropped mid-drive: reconnect and resume in the same session ----------
  bool _skewSaid = false; // the clock warning is shown once per drive
  bool _reconnecting = false;
  int _reconnectAttempt = 0;
  String? _reconnectProblem;

  /// The radio dropped during a drive and the app is trying to get it back (the drive stays open).
  bool get reconnecting => _reconnecting;

  /// Which try this is (1-based) while [reconnecting].
  int get reconnectAttempt => _reconnectAttempt;

  /// Why the last reconnect try failed ("Bluetooth is off", ...); null when none failed since the drop.
  String? get reconnectProblem => _reconnectProblem;

  /// Wait before reconnect try [attempt] (1-based): quick at first, then up to 20 s, then 60 s after 5 min of failing
  /// (battery plan A10, [ReconnectBackoff]). Tests shorten it.
  @visibleForTesting
  late Duration Function(int attempt) reconnectDelay = _reconnectBackoff.delay;
  late final ReconnectBackoff _reconnectBackoff = ReconnectBackoff(clock: () => services.clock());

  Future<void> _reconnectRadio() async {
    final device = _device, kind = _radioKind, engine = _engine, sid = _session?.id, expectedKey = _radioKey;
    if (device == null || engine == null || sid == null || kind == RadioKind.none) return;
    bool same() => _session?.id == sid && identical(_engine, engine);
    _reconnecting = true;
    _reconnectAttempt = 0;
    _reconnectProblem = null;
    _reconnectBackoff.reset(); // quick tries again after every drop; slower only after 5 min of failing
    diagnostics.add('Radio dropped during the drive; reconnecting');
    notifyListeners();
    try {
      final session = await radioSessions.reconnect(
        scannerFor(kind),
        device,
        keepGoing: same,
        delay: reconnectDelay,
        onConnected: (session) async {
          final link = session.link;
          _selfInfo = session.selfInfo;
          _startRadioBattery();
          _claims?.radioChanged();
          if (radioProofEnabled) radioProof.radioChanged();
          unawaited(_telemetrySub?.cancel());
          _telemetrySub = _observerStream(link).listen(_onTelemetryRx, onError: (Object _) {});
          _attachGate(engine);
          _watchDriveChannel(link);
          await engine.resumeOnLink(link);
          // Radio-health sampling follows the new link (the old one is gone).
          _stopDriveContext();
          _ctx = newDriveContext(
              services: services,
              sessionId: sid,
              session: session,
              isOn: collectionOn,
              pingBusy: () => _pinging || engine.current.state == EngineState.pinging,
              onStatus: notifyListeners);
          unawaited(_ctx?.start());
        },
        expectedKeyHex: expectedKey,
        onAttempt: (n) {
          _reconnectAttempt = n;
          notifyListeners();
        },
        onFailure: (e) {
          _reconnectProblem = reconnectProblemText(e);
          diagnostics.add('Reconnect try $_reconnectAttempt failed: ${e.runtimeType}');
          notifyListeners();
        },
      );
      if (session != null) {
        _reconnectProblem = null;
        diagnostics.add('Radio reconnected after $_reconnectAttempt ${_reconnectAttempt == 1 ? 'try' : 'tries'}; drive continues');
        _say('Radio reconnected. The drive carries on.');
      }
    } finally {
      _reconnecting = false;
      notifyListeners();
    }
  }

  /// Pings go through the session's TX arbiter (lib/radio/tx_arbiter.dart). Engines that are not the default one (test
  /// fakes) have no gate and ping as before.
  void _attachGate(WardriveEngine engine) {
    final session = radioSessions.session;
    if (session != null && engine is DefaultWardriveEngine) engine.pingGate = session.pingGate;
    // Packets heard while our own ping is in flight wait for its echo window (telemetry_uploader.dart pingSent); all
    // others go at the normal cadence.
    // The MQTT feeds hold the same way (observer_wiring.dart _observerPingSent).
    if (engine is DefaultWardriveEngine) {
      engine.onPingSent = (at) {
        _tele.pingSent(at);
        _observerPingSent(at);
      };
    }
  }

  /// "3 min ahead of", "2 h behind", "5 days ahead of" ... for a clock-skew warning.
  @visibleForTesting
  static String describeClockSkew(Duration gpsMinusPhone) {
    final ahead = gpsMinusPhone.isNegative; // the phone shows a later time than GPS
    final d = gpsMinusPhone.abs();
    final n = d.inDays >= 2 ? '${d.inDays} days' : d.inHours >= 2 ? '${d.inHours} h' : '${math.max(1, d.inMinutes)} min';
    return '$n ${ahead ? 'ahead of' : 'behind'}';
  }

  /// One plain sentence for why a reconnect try failed.
  @visibleForTesting
  static String reconnectProblemText(Object e) {
    final m = e.toString().toLowerCase();
    if (m.contains('turned on') || m.contains('adapter') || m.contains('powered off') || m.contains('bluetooth is off')) {
      return 'Bluetooth is off. Turn it on and MeshSonar reconnects by itself.';
    }
    if (m.contains('permission') || m.contains('unauthorized') || m.contains('not authorized')) {
      return 'Bluetooth permission was turned off for MeshSonar. Allow it in your phone\'s Settings.';
    }
    if (e is TimeoutException) return 'The radio isn\'t answering. Is it on and nearby?';
    return 'Couldn\'t reach the radio yet. Trying again.';
  }

  Future<void> disconnect({bool quiet = false}) async {
    if (driving) await stopDrive();
    try {
      await _tidying?.timeout(const Duration(seconds: 5));
    } catch (_) {} // the rest is done at the next connect
    _observerOnUserDisconnect();
    final hadRadio = radioSessions.session != null;
    unawaited(_telemetrySub?.cancel());
    _telemetrySub = null;
    _stopRadioBattery();
    _selfInfo = null;
    _device = null;
    _radioKind = RadioKind.none;
    _antennaPrompt = false;
    if (hadRadio) {
      diagnostics.add('Radio disconnected');
      try {
        await radioSessions.disconnect();
      } catch (_) {}
    }
    if (!quiet) {
      if (hadRadio) onRadioReleased?.call();
      notifyListeners();
    }
  }

  // ---------- drive ----------
  WardriveEngine? _engine;

  /// The drive's engine (tests).
  @visibleForTesting
  WardriveEngine? get debugEngine => _engine;

  /// This drive's well-covered cells (smart pinging, Settings > Drive).
  final SmartPingCells _smartCells = SmartPingCells();

  // ------------------------------------------------------------------ wardriving region rules (plan v2, Stage 3/4)

  /// Every region's wardriving rules from the server (GET wardrive-rules), by slug; fetched at most hourly.
  Map<String, WardriveRules> _wardriveRules = const {};
  DateTime? _wardriveRulesAt;
  Timer? _checkinTimer;
  CheckinAnswer? _checkin;
  DateTime? _checkinAt;
  bool _checkinFailed = false;
  DateTime? _probeAt;
  final Set<String> _probedThisDrive = {};

  /// The name of the region the phone is in by GPS, null when unknown.
  String? get currentRegionName => _currentRegion?.name;

  /// The rules of the region the phone is in (defaults where it set nothing or the server has none).
  WardriveRules get wardriveRulesHere {
    final slug = _currentRegion?.slug;
    final c = _checkin;
    if (c != null && c.region != null && c.region == slug) return c.rules;
    return (slug == null ? null : _wardriveRules[slug]) ?? WardriveRules.defaults;
  }

  /// The latest answer of the shared flood budget (null before the first check-in of a drive).
  CheckinAnswer? get wardriveCheckin => _checkin;

  /// True when the last check-in failed: the region's last known per-driver rules apply until one gets through.
  bool get wardriveBudgetOffline => _checkinFailed;

  WardriveApi _wardriveApi() => services.wardriveApiFactory(Uri.tryParse(_settings.serverUrl) ?? Uri.parse(const Settings().serverUrl));

  Future<void> refreshWardriveRules({bool force = false}) async {
    final at = _wardriveRulesAt;
    if (!force && at != null && services.clock().difference(at) < const Duration(hours: 1)) return;
    try {
      _wardriveRules = await _wardriveApi().rules();
      _wardriveRulesAt = services.clock();
      notifyListeners();
    } catch (_) {
      // An older server (404) or no signal: the defaults apply.
    }
  }

  DriveMode get _driveMode => _settings.discoveryMode ? DriveMode.listen : (_settings.survey ? DriveMode.survey : DriveMode.standard);

  /// Applies the region's rules to [engine] now: forced quiet mode, scope, flood interval and the drivers nearby.
  void _applyWardriveRules(DefaultWardriveEngine engine) {
    final r = wardriveRulesHere;
    engine.transmitHold = () => wardriveRulesHere.forcedMode == ForcedMode.listen ? 'This region asks for listen only: nothing is sent' : null;
    final scope = r.floodScope;
    engine.floodScope = scope == null ? null : FloodScope.key(regionSecret16(scope));
    if (scope != null) engine.floodScopeLabel = floodScopeWords(scope);
    final c = _checkin;
    final fresh = c != null && _checkinAt != null && services.clock().difference(_checkinAt!) <= c.validFor + const Duration(seconds: 60);
    // The driver's switch, the region's rules, and the slower of the region's per-driver budget (the server's answer when fresh)
    // and the driver's own limit of 1 or 2 a minute.
    final g = driverFloodGap(
      floodsOn: _settings.floodsOn,
      floodEverySec: _settings.floodEverySec,
      rules: r,
      checkin: fresh && !_checkinFailed ? c.floodInterval : null,
    );
    engine.floodMinGap = g.gap;
    if (g.gap == null) engine.floodsOffWhy = g.why;
    engine.nearbyDrivers = fresh && !_checkinFailed ? c.activeDrivers : 1;
    engine.checkEvery = Duration(seconds: _settings.intervalSec);
  }

  Future<void> _startWardriveRules(DefaultWardriveEngine engine) async {
    _checkin = null;
    _checkinAt = null;
    _checkinFailed = false;
    _probedThisDrive.clear();
    await refreshWardriveRules().timeout(const Duration(seconds: 4), onTimeout: () {});
    if (!_settings.discoveryMode) await _wardriveCheckin(engine).timeout(const Duration(seconds: 5), onTimeout: () {});
    _applyWardriveRules(engine);
    _checkinTimer?.cancel();
    if (_settings.discoveryMode) return;
    _checkinTimer = Timer.periodic(const Duration(seconds: 120), (_) {
      final e = _engine;
      if (e is DefaultWardriveEngine && driving) unawaited(_wardriveCheckin(e).then((_) => _applyWardriveRules(e)));
    });
  }

  void _stopWardriveRules() {
    _checkinTimer?.cancel();
    _checkinTimer = null;
  }

  Future<void> _wardriveCheckin(DefaultWardriveEngine engine) async {
    final key = _settings.driverKey;
    final f = engine.current.lastFix ?? _lastRegionFix;
    if (key == null || key.isEmpty || f == null) {
      _checkinFailed = true;
      return;
    }
    try {
      final a = await _wardriveApi().checkin(key, lat: f.lat, lon: f.lon, mode: _driveMode, sending: !_settings.discoveryMode && !pingsPaused);
      _checkin = a;
      _checkinAt = services.clock();
      _checkinFailed = false;
    } catch (_) {
      _checkinFailed = true;
    }
  }

  /// Plan v2 section 6: after a zero-hop check answered, ask the answering repeaters MeshCore's anonymous "regions" and "basic"
  /// questions, but only those the server says nobody asked in 3 days, at most one round per 2 minutes, never during a ping.
  Future<void> _probeRepeaters(DrivePing ping) async {
    final caps = _siteConfig;
    if (caps != null && !caps.repeaterChecks) return;
    final key = _settings.driverKey;
    final l = _link;
    final radio = _radioKey;
    if (key == null || key.isEmpty || l is! MeshCoreCompanionLink || !l.isConnected || radio == null) return;
    final now = services.clock();
    if (_probeAt != null && now.difference(_probeAt!) < const Duration(minutes: 2)) return;
    final keys = [
      for (final e in ping.echoes)
        if (e.hops == 1 && RegExp(r'^[0-9a-f]{64}$').hasMatch(e.repeater) && !_probedThisDrive.contains(e.repeater)) e.repeater,
    ];
    if (keys.isEmpty) return;
    // Dec 20 2026: a check carries the ping's position, so a ping inside a privacy zone (or before the zones are read) asks and sends
    // nothing, like every other upload (sync_service fails closed the same way).
    if (privacyZones.gate.hides(ping.lat, ping.lon)) return;
    _probeAt = now;
    _probedThisDrive.addAll(keys);
    final api = _wardriveApi();
    try {
      final due = await api.checksDue(key, keys.take(8).toList());
      final all = {...due.regions, ...due.basic};
      final results = <RepeaterCheckResult>[];
      for (final k in all) {
        if (!driving || _engine?.current.state == EngineState.pinging) break;
        final a = await RepeaterProbe(l, leftovers: leftovers, radio: radio).ask(k, regions: due.regions.contains(k), basic: due.basic.contains(k));
        if (a == null) continue;
        if (a.regionsAsked) results.add(RepeaterCheckResult.regions(k, ok: a.regions != null, regions: a.regions));
        if (a.basicAsked) {
          final c = a.clock;
          results.add(RepeaterCheckResult.basic(k,
              ok: c != null, clockSkewS: c == null ? null : c.epochSecs - services.clock().toUtc().millisecondsSinceEpoch ~/ 1000, repeatOff: c?.repeatDisabled));
        }
      }
      await api.reportChecks(key, results, lat: ping.lat, lon: ping.lon);
      if (results.isNotEmpty) diagnostics.add('Repeater checks: ${results.length} answer(s) reported (${all.length} repeater(s) due)');
    } catch (_) {
      // Best effort: nothing about the drive depends on it.
    }
  }

  /// The scope this drive's floods carry: '' = unscoped, a name = that region, null = not known (no radio answer).
  String? _driveFloodScope;
  String? get driveFloodScope => _driveFloodScope;

  /// The radio's saved default flood scope, which is what a wardrive flood carries (the app sends pings "don't care" and
  /// clears any chat override first: lib/radio/scope_guard.dart). '' = unscoped, null = could not be read. Firmware before
  /// v1.15 (ver code 11) has no default scope, so its floods are unscoped.
  Future<String?> _readFloodScope() async {
    final l = _link;
    if (l is! MeshCoreCompanionLink) return null;
    final code = l.firmwareVerCode;
    if (code != null && code < 11) return '';
    try {
      final f = await l.sendToolCommand(encodeGetDefaultFloodScope()).timeout(const Duration(seconds: 3));
      if (f is DefaultFloodScopeFrame) return f.name ?? '';
    } catch (_) {}
    return null;
  }

  /// Reads the flood scope again for the settings page (no drive needed). Null when no radio answers.
  Future<String?> refreshFloodScope() async {
    final v = await _readFloodScope();
    if (v != null) {
      _driveFloodScope = v;
      notifyListeners();
    }
    return v;
  }

  /// The drive's Live Activity (iOS Lock Screen and Dynamic Island). main.dart sets the real one; tests leave this.
  DriveActivitySink driveActivity = const NoDriveActivity();
  final Set<String> _actRepeaters = {};
  DriveActivityState? _actShown;
  DateTime? _actShownAt;

  DriveActivityState _activityState() => DriveActivityState(
        pings: _txCount,
        heard: _heardCount,
        repeaters: _actRepeaters.length,
        distance: units.distance(driveDistanceM),
        status: statusLine,
        lastHeard: lastPingAnswered,
      );

  @visibleForTesting
  void debugActivityUpdate() => _activityUpdate();

  /// Sends the numbers to the Live Activity when they changed: at once after a ping, else at most every 10 s.
  void _activityUpdate({bool now = false}) {
    if (!driving || _actShown == null) return; // not started yet, or already ended
    final st = _activityState();
    final t = services.clock();
    // Unchanged (parked): still sent every 5 minutes, or the iPhone marks the activity as out of date after 15.
    if (st == _actShown && _actShownAt != null && t.difference(_actShownAt!) < const Duration(minutes: 5)) return;
    if (!now && _actShownAt != null && t.difference(_actShownAt!) < const Duration(seconds: 10)) return;
    _actShown = st;
    _actShownAt = t;
    unawaited(driveActivity.update(st));
  }
  EngineStatus _status = const EngineStatus(EngineState.idle);
  EngineStatus get status => _status;

  /// The drive engine's status at full rate (every GPS fix), for drive widgets that want each one. AppState itself notifies
  /// on a status tick only when something other than the position moved (state, countdown, wait reason, heard count...),
  /// and at most once per [statusNotifyEvery] for position-only ticks, so hidden tabs do not rebuild on every fix (battery
  /// plan A4). [status] always returns the newest value.
  final ValueNotifier<EngineStatus> driveStatus = ValueNotifier<EngineStatus>(const EngineStatus(EngineState.idle));
  static const Duration statusNotifyEvery = Duration(seconds: 2);
  EngineStatus? _statusNotified;
  DateTime? _statusNotifiedAt;
  GeoFix? _regionFedFix;

  /// Whether this engine status tick is worth an AppState notify (see [driveStatus]).
  bool _statusWorthNotify(EngineStatus st) {
    final was = _statusNotified;
    final now = services.clock();
    bool moving(EngineStatus e) => (e.metresToGo ?? 0) > 0;
    final significant = was == null ||
        was.state != st.state ||
        was.message != st.message ||
        was.nextPingAt != st.nextPingAt ||
        was.waitingFor != st.waitingFor ||
        was.clockSkew != st.clockSkew ||
        was.heardSoFar != st.heardSoFar ||
        (was.lastFix == null) != (st.lastFix == null) ||
        (was.metresToGo == null) != (st.metresToGo == null) ||
        moving(was) != moving(st);
    final at = _statusNotifiedAt;
    if (!significant && at != null && now.difference(at).abs() < statusNotifyEvery) return false;
    _statusNotified = st;
    _statusNotifiedAt = now;
    return true;
  }
  DriveSession? _session;
  DriveSession? get currentSession => _session;
  bool get driving => _session != null;
  bool _busy = false; // starting/stopping
  bool get busy => _busy;
  bool _pinging = false;
  bool get pinging => _pinging;

  final List<DrivePing> _recent = [];
  List<DrivePing> get recentPings => List.unmodifiable(_recent);

  /// Every ping of the current drive, oldest first (the map and the ping log use the whole drive).
  final List<DrivePing> _drivePings = [];
  List<DrivePing> get drivePings => List.unmodifiable(_drivePings);

  /// This drive's nearby checks nobody answered. They count as pings sent, but the map and the heard list leave them out.
  final List<DrivePing> _missedChecks = [];

  /// Everything this drive recorded, in time order: [drivePings] and the checks nobody answered.
  List<DrivePing> get loggedPings => [..._drivePings, ..._missedChecks]..sort((a, b) => a.ts.compareTo(b.ts));

  /// Metres driven, along every ping: the drive report's distance.
  double get driveDistanceM {
    if (_distanceOf != _drivePings.length + _missedChecks.length) {
      final all = loggedPings;
      _distanceOf = all.length;
      _distanceM = 0;
      for (var i = 1; i < all.length; i++) {
        _distanceM += haversineM(all[i - 1].lat, all[i - 1].lon, all[i].lat, all[i].lon);
      }
    }
    return _distanceM;
  }

  double _distanceM = 0;
  int _distanceOf = 0;

  /// Whether the last ping this phone sent was answered; null before the first.
  bool? get lastPingAnswered => _lastPingAnswered;
  bool? _lastPingAnswered;

  /// Who's in range: repeaters heard this drive; "live" until not heard for settings.heardHoldPings pings.
  final HeardTracker heard = HeardTracker();

  /// Prefix → repeater (name, key, position) from CMAT's list plus any extra directories.
  RepeaterLookup _lookup = RepeaterLookup.empty;
  RepeaterLookup get lookup => _lookup;
  List<RepeaterRef> _extraRepeaters = const [];

  /// Adds repeaters from another source (e.g. a public node map) used after CMAT's list.
  void setExtraRepeaters(List<RepeaterRef> list) {
    _extraRepeaters = list;
    _rebuildLookup();
    notifyListeners();
  }

  /// Name priority (Stream 3): the region roster (MeshSonar's own, per-region, freshest view) before drive-repeaters
  /// (MeshSonar's key-gated list), then the network list near the phone, then the map.meshcore.io directory download.
  /// Prefixes the roster marks as shared never resolve to one name (RepeaterLookup.ambiguousPrefixes).
  void _rebuildLookup() {
    _known = _ofRegion = null;
    _lookup = RepeaterLookup([
      (RepeaterSource.cmat, _rosterRefs),
      (RepeaterSource.cmat, _repeaters),
      (RepeaterSource.publicMap, _networkNearby),
      (RepeaterSource.publicMap, _extraRepeaters),
    ], ambiguousPrefixes: _rosterShared);
    _nameCache.clear(); // names from either list may have changed
    heard.relookup(_lookup);
  }

  // ---------- antenna, per radio ----------
  String? get _radioKey => _selfInfo?.publicKey.toLowerCase();

  /// How the connected radio's antenna is set up; null when no radio is connected or it was never set up.
  AntennaProfile? get antennaProfile {
    final k = _radioKey;
    return k == null ? null : _settings.antennaProfiles[k];
  }

  /// A radio is connected whose antenna hasn't been set up yet; Start drive waits for it.
  bool get needsAntennaSetup => connected && antennaProfile == null;

  bool _antennaPrompt = false;

  /// A radio without an antenna profile just connected and the setup sheet should open (once).
  bool get antennaPromptPending => _antennaPrompt;

  /// True once per radio that needs the antenna setup; the caller opens the sheet.
  bool takeAntennaPrompt() {
    final p = _antennaPrompt && needsAntennaSetup;
    _antennaPrompt = false;
    final k = _radioKey;
    if (p && k != null) unawaited(updateSettings(_settings.copyWith(antennaAsked: {..._settings.antennaAsked, k})));
    return p;
  }

  /// The single antenna setting from before 0.4.0, if the person ever changed it from the default; it prefills a
  /// radio's first setup.
  Antenna? get legacyAntenna {
    final a = _settings.antenna;
    return (a.type == 'external' || a.gainDbi != null || a.heightM != null) ? a : null;
  }

  /// Saves [profile] for [radioKey] (default: the connected radio). Used by the next drive with that radio.
  Future<void> saveAntennaProfile(AntennaProfile profile, {String? radioKey}) async {
    final k = (radioKey ?? _radioKey)?.toLowerCase();
    if (k == null) return;
    _antennaPrompt = false;
    await updateSettings(_settings.copyWith(antennaProfiles: {..._settings.antennaProfiles, k: profile}));
  }

  /// Forgets a radio's antenna; it is asked again the next time it connects.
  Future<void> forgetAntennaProfile(String radioKey) async {
    final k = radioKey.toLowerCase();
    await updateSettings(_settings.copyWith(antennaAsked: {..._settings.antennaAsked}..remove(k), antennaProfiles: {
      for (final e in _settings.antennaProfiles.entries)
        if (e.key != k) e.key: e.value,
    }));
  }

  /// A radio's name: the connected radio's, else the one recorded with its most recent drive.
  String? radioName(String radioKey) {
    final k = radioKey.toLowerCase();
    if (_radioKey == k) return _selfInfo?.name;
    for (final x in _sessions) {
      final c = x.session.companion;
      if (c.publicKey?.toLowerCase() == k && (c.name ?? '').isNotEmpty) return c.name;
    }
    return null;
  }
  static const int recentLimit = 50;

  int _pingCount = 0;
  int _txCount = 0;
  int _heardCount = 0;
  int _syncedCount = 0;
  int get pingCount => _pingCount;
  int get heardCount => _heardCount;
  int get syncedCount => _syncedCount;

  /// tx-aware guard, same as [lib/ui/drive_stats.dart]'s `DriveStats.heardPercent` and `SessionSummary.txCount`:
  /// an all-rx (discovery/listen-only) drive has no tx pings at all, so "0% heard" would misread live as a failed
  /// drive rather than a successful listen session.
  int? get heardPercent => _txCount == 0 ? null : (100 * _heardCount / _txCount).round();

  /// What the repeaters and the network's observers made of this drive's pings (see ping_feedback.dart).
  final PingFeedback pingFeedback = PingFeedback();
  Timer? _observerTimer;
  static const Duration observerPollPeriod = Duration(seconds: 45);

  /// The period actually used (tests shorten it).
  @visibleForTesting
  Duration observerPollEvery = observerPollPeriod;

  /// Repeater hearings this drive: the sum, over transmitted pings, of repeaters that repeated each one.
  int get echoCount => _drivePings.where((p) => p.kind == PingKind.tx).fold(0, (a, p) => a + p.echoes.length);

  /// Transmitted pings of this drive.
  int get txPingCount => _txCount;

  /// Pings the engine did not send because the arbiter held them back, by reason (empty for a plain drive).
  Map<String, int> get skippedPingCounts {
    final e = _engine;
    if (e is! DefaultWardriveEngine) return const {};
    return {for (final x in e.skippedPings.entries) x.key.name: x.value};
  }

  void _startObserverPolling() {
    pingFeedback.reset();
    _observerTimer?.cancel();
    _observerTimer = null;
    if (!hasKey) {
      pingFeedback.markNoKey(); // nothing is uploaded without a key, so there is nothing to ask the server about
      return;
    }
    // Battery plan A6: the answer only feeds the screen, so a locked phone does not ask; it asks once on return
    // ([_onForeground]).
    _observerTimer = Timer.periodic(observerPollEvery, (_) {
      if (AppForeground.inForeground) unawaited(pollObservers());
    });
  }

  void _stopObserverPolling({bool finalPoll = false}) {
    _observerTimer?.cancel();
    _observerTimer = null;
    // The drive's last pings were just uploaded; observers have usually reported by the time the person looks again, and the
    // Wardriving settings page asks once more on open ([pollObservers]). No timer outlives the drive.
    if (finalPoll) unawaited(pollObservers(sessionId: _lastFinishedSessionId));
  }

  /// Asks the server how many observers heard this drive's uploaded pings. Quiet: failures never reach the driver.
  Future<void> pollObservers({String? sessionId}) async {
    final sid = sessionId ?? _session?.id ?? _lastFinishedSessionId;
    if (sid == null) return;
    if (!hasKey) {
      pingFeedback.markNoKey();
      notifyListeners();
      return;
    }
    if (!keyApproved) return;
    final changed = await pingFeedback.poll(client, _settings.driverKey!, sid, services.clock());
    if (changed) notifyListeners();
  }

  final Set<String> _seenPingIds = {};
  // With the drive each belongs to: a later drive must never receive them.
  final List<(String, DrivePing)> _unsaved = [];
  bool _writeRefused = false;

  /// Pings the phone refused to write and that wait for another try. One that is being written now does not count.
  int get unsavedCount => _writeRefused ? _unsaved.length : 0;
  Future<void> _writeChain = Future.value();
  StreamSubscription<DrivePing>? _pingSub;
  StreamSubscription<EngineStatus>? _statusSub;

  /// Stats for the drive screen when not driving: the last finished drive stays visible.
  DriveSession? _lastSession;
  DriveSession? get lastSession => _lastSession;

  // ---------- uploads during / at the end of a drive (Agent 4) ----------
  /// When the last upload (during a drive, at Stop, or a manual sync) finished without error.
  DateTime? _lastUploadAt;
  DateTime? get lastUploadAt => _lastUploadAt;

  /// Plain-language reason the last upload failed; null after a successful one.
  String? _lastUploadError;
  String? get lastUploadError => _lastUploadError;

  bool _uploading = false;

  /// An upload is running (the periodic in-drive upload, the one at Stop, or a manual sync).
  bool get uploading => _uploading || _syncing.isNotEmpty;

  /// The drive that just stopped (for the "View drive report" card); cleared when a new drive starts or it's deleted.
  String? _lastFinishedSessionId;
  String? get lastFinishedSessionId => _lastFinishedSessionId;

  /// Period of the in-drive upload timer for a [Settings.syncEveryMin] value. Tests shorten it.
  @visibleForTesting
  Duration Function(int minutes) syncPeriodFor = (m) => Duration(minutes: m);

  Timer? _driveSyncTimer;
  Duration? _driveSyncPeriod;
  Future<void>? _driveSyncInFlight;

  /// Whether the in-drive upload timer should be running with the current settings. Both the person's "Upload during
  /// the drive" switch and the battery mode (PowerSettings.uploadDuringDrive; Saver = at drive end only) must allow it;
  /// otherwise the drive uploads when it ends, as with the switch off.
  bool get _wantDriveSync =>
      driving && _settings.autoSync && _settings.syncDuringDrive && PowerProfile.current.uploadDuringDrive && keyApproved;

  bool _powerListening = false;

  /// The battery mode changed: the in-drive upload follows at once.
  void _onPowerProfile() {
    _scheduleDriveSync();
    _handoffFollows();
  }

  /// Starts, restarts (new period) or stops the in-drive upload timer to match the settings.
  void _scheduleDriveSync() {
    if (!_wantDriveSync) {
      _cancelDriveSync();
      return;
    }
    final period = syncPeriodFor(_settings.syncEveryMin);
    if (_driveSyncTimer != null && _driveSyncPeriod == period) return;
    _driveSyncTimer?.cancel();
    _driveSyncPeriod = period;
    _driveSyncTimer = Timer.periodic(period, (_) => _driveSyncTick());
  }

  void _cancelDriveSync() {
    _driveSyncTimer?.cancel();
    _driveSyncTimer = null;
    _driveSyncPeriod = null;
  }

  /// One in-drive upload of the current drive's saved pings. Never overlaps another; failures are quiet (status
  /// line only) and retried on the next tick.
  void _driveSyncTick() {
    if (_driveSyncInFlight != null || _busy || !_wantDriveSync || _syncBackingOff) return;
    final sid = _session?.id;
    if (sid == null) return;
    _driveSyncInFlight = _uploadQuietly(sid).whenComplete(() => _driveSyncInFlight = null);
  }

  Future<void> _uploadQuietly(String sessionId) async {
    _uploading = true;
    notifyListeners();
    try {
      await _writeChain; // only pings already saved on the phone are sent
      final r = await _syncService.syncSession(sessionId);
      _logSync('Upload during the drive', r);
      _noteSyncBackoff(r);
      if (r.error != null) {
        _lastUploadError = friendlySyncError(r.error!);
        final l = r.error!.toLowerCase();
        if (l.contains('403') || l.contains('not approved') || l.contains('not recognised')) {
          unawaited(refreshKeyStatus(quiet: true));
        }
      } else {
        _lastUploadAt = services.clock();
        _lastUploadError = null;
      }
    } catch (e) {
      _logError('Upload during the drive failed', e);
      _lastUploadError = friendlyError(e, action: 'Upload');
      if (e is CmatException && e.status == 403) unawaited(refreshKeyStatus(quiet: true));
    } finally {
      _uploading = false;
      await refreshSessions(); // updates syncedCount live
    }
  }

  Future<void> startDrive({String? label}) async {
    if (driving || _busy) return;
    final link = _link;
    if (link == null || !link.isConnected) {
      _say('Connect a radio first.');
      return;
    }
    // Every drive records how its radio's antenna is set up (the simulator's too, like a real radio).
    final profile = antennaProfile;
    if (profile == null) {
      _say('Set up this radio\'s antenna before driving with it.');
      return;
    }
    _busy = true;
    _driveStarting = true;
    showPhoneRegion();
    notifyListeners();
    final location = _locationSource;
    try {
      try {
        await _removing; // the last drive's channel is just being taken off
      } catch (_) {}
      final ok = await location.ensurePermission();
      if (_locationAccess != LocationAccess.granted) unawaited(refreshLocationAccess()); // the question may just have been answered
      if (!ok) {
        _say('MeshSonar needs location access to record where each ping was sent. '
            'Turn on location for MeshSonar in your phone\'s settings.');
        return;
      }
      final s = _settings;
      final info = _selfInfo;
      final session = DriveSession(
        id: services.newId(),
        startedAt: services.clock().toUtc(),
        label: (label == null || label.trim().isEmpty) ? null : label.trim(),
        channel: s.channel,
        radio: info?.radio ?? const Radio(),
        antenna: profile.toAntenna(),
        companion: Companion(
          publicKey: info?.publicKey.toLowerCase(),
          name: info?.name,
          firmware: info?.firmware,
        ),
      );
      await services.store.startSession(session);
      _session = session;
      _handoffFollows();
      _lastSession = null;
      _lastFinishedSessionId = null;
      _recent.clear();
      _drivePings.clear();
      _missedChecks.clear();
      _distanceOf = -1;
      _lastPingAnswered = null;
      heard
        ..holdPings = s.heardHoldPings
        ..reset();
      _seenPingIds.clear();
      _skewSaid = false;
      _pingCount = 0;
      _txCount = 0;
      _heardCount = 0;
      _syncedCount = 0;
      _pingsPaused = false;

      final engine = services.engineFactory(link, location);
      _engine = engine;
      // Keep the GPS stream open for the whole drive, whatever the screen or the engine does: with no listener the stream
      // (and, on iOS, the background location session that keeps the app alive behind navigation) is torn down. Pause
      // pings, a closed Drive tab or listen-only mode must not stop the position.
      _attachGate(engine);
      final storeForTrace = services.store;
      _healthSink = const NullDriveHealthSink();
      if (storeForTrace is TraceStore) {
        final sidForTrace = session.id;
        final TraceStore sink = storeForTrace as TraceStore;
        void write(Map<String, Object?> r) => unawaited(sink.appendTrace(sidForTrace, r).catchError((Object _) {}));
        _healthSink = TraceDriveHealthSink(write, clock: services.clock);
        if (engine is DefaultWardriveEngine) engine.onTrace = write;
      }
      if (engine is DefaultWardriveEngine) engine.health = _healthSink;
      _lastDriveTiming = null;
      // The GPS stays open for the whole drive (see GpsMonitor): the keepalive, every fix to the puck, and the health line.
      unawaited(_gpsMonitor?.dispose());
      final monitor = GpsMonitor(
        location: location,
        clock: services.clock,
        sink: _healthSink,
        onFix: (f) {
          _noteDriveFix(f); // drive position for observer packets (section 8.2)
          _rawFixes.add(f);
          _mt?.onDriveFix(f); // MeshTrack sharing rides the drive's GPS stream
        },
        onHealth: (h) => gpsHealth.value = h,
        access: services.locationAccess?.check,
        background: services.backgroundLocation,
        firstPingPending: () => _txCount == _missedChecks.length,
        distance: (m) => units.shortLength(m),
        // Battery (build 70): no radio caps the GPS at High; a drive left parked / without a radio ends and is saved.
        radioConnected: () => connected,
        onAutoEnd: (end) => unawaited(_autoEndDrive(end)),
      );
      _gpsMonitor = monitor;
      monitor.start();
      _startObserverPolling();
      _status = engine.current;
      driveStatus.value = _status;
      _statusNotified = null;
      _regionFedFix = null;
      _pingSub = engine.pings.listen(_onPing, onError: (Object e) => _say(friendlyError(e, action: 'A ping')));
      _statusSub = engine.status.listen((st) {
        _status = st;
        _mt?.onEngineStatus(st); // MeshTrack never sends inside the ping's listen window
        // The radio dropped mid-drive: get it back and carry on in this same drive (never a new session).
        final skew = st.clockSkew;
        if (skew != null && !_skewSaid && _radioKind != RadioKind.simulator) {
          _skewSaid = true;
          _say('Your phone\'s clock is ${describeClockSkew(skew)} GPS time. Set Date & Time to Automatic, '
              'or this drive\'s pings carry the wrong times and the server may refuse them.');
        }
        if (st.state == EngineState.error && !_reconnecting && _link?.isConnected == false) unawaited(_reconnectRadio());
        if (st.lastFix != null) _ctx?.onFix(st.lastFix!);
        driveStatus.value = st;
        // Battery plan A4: AppState (and every tab listening to it) hears about a position-only tick at most every 2 s.
        // Region awareness rides the engine's own GPS stream (already gated to active drives only) rather than opening a
        // second, always-on Geolocator subscription. It is fed on the notify cadence, and on any fix 100 m or more from the
        // last one it saw so a border crossing is never missed; _updateRegion notifies itself, so it is that or ours.
        final notify = _statusWorthNotify(st);
        if (notify) _activityUpdate();
        final f = st.lastFix;
        final fed = _regionFedFix;
        if (f != null && (notify || fed == null || haversineM(fed.lat, fed.lon, f.lat, f.lon) >= 100)) {
          _regionFedFix = f;
          _updateRegion(f);
        } else if (notify) {
          notifyListeners();
        }
      });
      _smartCells.clear();
      _driveFloodScope = null;
      if (engine is DefaultWardriveEngine) {
        // Wardriving plan v2 (Andy 2026-12-15): where this drive or the network map has a good result from the region's freshness
        // window (default 3 days), the automatic ping is zero-hop discovery only; elsewhere it may flood, at most as often as the
        // region's shared budget allows (wardrive-checkin), never more than once every 3 minutes.
        engine.mappedHere = (lat, lon) => _smartCells.covered(lat, lon) || (_recentCoverage()?.covered(lat, lon) ?? false);
        engine.survey = s.survey && !s.discoveryMode;
        if (!s.discoveryMode) {
          final scope = await _readFloodScope();
          _driveFloodScope = scope;
          engine.floodScopeLabel = scope == null ? '' : floodScopeWords(scope);
        }
        await _startWardriveRules(engine);
      }
      final txW = info?.radio.txDbm == null ? null : _dbmToWatts(info!.radio.txDbm!);
      await engine.start(WardriveConfig(
        channel: s.channel,
        // Automatic pings take 15 s turns (check, flood, check); "Check every" and "Flood every" space each kind (engine.checkEvery,
        // engine.floodMinGap).
        intervalSec: Settings.pingStepSec,
        minDistanceM: s.minDistanceM,
        listenWindow: Duration(seconds: s.listenWindowSec),
        txPowerW: txW,
        txDbm: info?.radio.txDbm,
        listenOnly: s.discoveryMode,
      ));
      _ctx = newDriveContext(
          services: services,
          sessionId: session.id,
          session: radioSessions.session!,
          isOn: collectionOn,
          pingBusy: () => _pinging || engine.current.state == EngineState.pinging,
          onStatus: notifyListeners);
      unawaited(_ctx?.start());
      _scheduleDriveSync();
      _actRepeaters.clear();
      _actShown = _activityState();
      _actShownAt = services.clock();
      unawaited(driveActivity.start(services.clock(), _actShown!));
      unawaited(_idle?.setDriving(true));
      _stopLocate(_locateGen); // the drive's own GPS follows the phone now
      _mt?.driveStarted();
      diagnostics.add(s.discoveryMode
          ? 'Drive started on ${s.channel}, listen-only (nothing transmitted)'
          : 'Drive started on ${s.channel}, check every ${s.intervalSec} s, flood every ${s.floodEverySec} s');
      unawaited(refreshSessions());
    } catch (e) {
      // The session folder may exist. With no pings it's just an empty drive, so remove it; otherwise close it so it
      // doesn't look "still driving".
      final sid = _session?.id;
      _cancelDriveSync();
      _stopDriveContext();
      await _teardownEngine();
      await _flushWrites();
      _driveFixes.clear();
      _driveTrack.clear();
      _driveStartFix = null;
      if (sid != null) {
        try {
          final saved = await services.store.pings(sid);
          if (saved.isEmpty && _unsaved.isEmpty && _drivePings.isEmpty) {
            await services.store.deleteSession(sid);
          } else {
            await services.store.endSession(sid, services.clock().toUtc());
          }
        } catch (_) {
          try {
            await services.store.endSession(sid, services.clock().toUtc());
          } catch (_) {}
        }
      }
      _session = null;
      _handoffFollows();
      _mt?.driveStopped();
      _logError('Starting the drive failed', e);
      _say(friendlyError(e, action: 'Starting the drive'));
    } finally {
      _busy = false;
      _driveStarting = false;
      if (!driving) unawaited(_tidyRadio(afterDrive: true)); // it may have got as far as adding the channel
      notifyListeners();
    }
  }

  static double _dbmToWatts(double dbm) => math.pow(10, dbm / 10) / 1000;

  @visibleForTesting
  void debugOnPing(DrivePing ping) => _onPing(ping);

  /// Called for every ping this phone transmitted (the chat layer counts them for the System channel row). Not for heard-only pings.
  void Function(DrivePing ping)? onTxPing;

  void _onPing(DrivePing ping) {
    if (!_seenPingIds.add(ping.id)) return;
    // Our own transmission (and so its echoes) is never telemetry.
    // Our own transmission: its echoes are observer packets too, marked own (contract section 8.1); raw only when this
    // ping itself goes up publicly.
    final public = _pingPublic(ping);
    if (ping.pktHash != null) _telemetry?.markOwn(ping.pktHash!, publicRaw: public);
    // The MQTT feeds never get an echo of our own ping, public or not (observer_wiring.dart, WS-OUT 4).
    _observerPingResolved(ping.pktHash, tx: ping.kind == PingKind.tx);
    final sid = _session?.id;
    if (sid == null) return;
    if (ping.noAnswer) {
      // A check nobody answered counts as a ping sent, as in the drive report. No map and no heard list: a miss is no gap.
      _pingCount++;
      _txCount++;
      _missedChecks.add(ping);
      _lastPingAnswered = false;
      notifyListeners();
      _activityUpdate(now: true);
      _enqueueWrite(sid, ping);
      return;
    }
    _pingCount++;
    if (ping.kind == PingKind.tx && !ping.noAnswer && ping.wireTag == null && ping.echoes.isNotEmpty) unawaited(_probeRepeaters(ping));
    if (ping.kind == PingKind.tx) {
      _txCount++;
      onTxPing?.call(ping);
      if (!ping.heardNothing) _heardCount++;
      _smartCells.record(ping.lat, ping.lon, {for (final e in ping.echoes) e.repeater}.length);
      _lastPingAnswered = !ping.unanswered;
      for (final e in ping.echoes) {
        _actRepeaters.add(e.repeater);
      }
    }
    _recent.insert(0, ping);
    if (_recent.length > recentLimit) _recent.removeLast();
    _drivePings.add(ping);
    heard.addPing(ping);
    // First GPS fix of the drive: make sure the public node directory covers this area (no-op when fresh).
    if (_drivePings.length == 1) unawaited(refreshDirectory(lat: ping.lat, lon: ping.lon));
    notifyListeners();
    _activityUpdate(now: true);
    _enqueueWrite(sid, ping);
  }

  void _enqueueWrite(String sessionId, DrivePing ping) {
    _writeChain = _writeChain.then((_) async {
      // Retry anything that failed earlier first, in order.
      final again = _unsaved.isNotEmpty;
      _unsaved.add((sessionId, ping));
      final e = await _writeUnsaved();
      if (e != null && !again) _say(friendlyError(e, action: 'Saving a ping')); // once; the Map's strip counts what waits
    });
  }

  /// Writes the pings that wait, oldest first, each to its own drive. Returns the error when the phone still refuses.
  Future<Object?> _writeUnsaved() async {
    while (_unsaved.isNotEmpty) {
      final (id, ping) = _unsaved.first;
      try {
        await services.store.appendPing(id, ping);
      } catch (e) {
        if (!_writeRefused) {
          _writeRefused = true;
          notifyListeners();
        }
        return e;
      }
      _unsaved.remove((id, ping)); // not removeAt(0): the drive may have been deleted meanwhile
      if (_session?.id == id) unawaited(_ctx?.onPingSaved(ping)); // context only after the ping is saved
    }
    if (_writeRefused) {
      _writeRefused = false;
      notifyListeners();
    }
    return null;
  }

  /// Tries again to write the pings the phone refused (storage full); each goes to the drive it belongs to.
  Future<void> retryUnsaved() async {
    await _flushWrites();
    await refreshSessions();
  }

  Future<void> _flushWrites() async {
    final had = _unsaved.isNotEmpty;
    _writeChain = _writeChain.then((_) => _writeUnsaved()).then((_) {});
    await _writeChain;
    if (had) notifyListeners();
  }

  Future<DrivePing?> pingNow() async {
    final engine = _engine;
    if (engine == null || !driving) {
      _say('Start a drive first.');
      return null;
    }
    if (_pinging) return null;
    if (_reconnecting || !connected) {
      _say('No ping sent: the radio is not connected. Pings go on when it is back.');
      return null;
    }
    _pinging = true;
    notifyListeners();
    try {
      final p = await engine.pingNow();
      _onPing(p); // de-duplicated against the stream
      return p;
    } catch (e) {
      _say(friendlyError(e, action: 'The ping'));
      return null;
    } finally {
      _pinging = false;
      notifyListeners();
    }
  }

  /// The notification for a drive that ended on its own; tests replace it.
  @visibleForTesting
  Future<void> Function(DriveAutoEnd end) driveAutoEndNotice = postDriveAutoEndNotice;

  @visibleForTesting
  Future<void> debugAutoEndDrive(DriveAutoEnd end) => _autoEndDrive(end);

  /// A drive left open (parked / no radio for the battery profile's minutes): ended through the normal stop path, so it is
  /// saved, never deleted, then the person is told.
  Future<void> _autoEndDrive(DriveAutoEnd end) async {
    if (!driving) return;
    // A stop or start already in progress: try once more shortly instead of racing it.
    if (_busy) {
      await Future<void>.delayed(const Duration(seconds: 2));
      if (!driving || _busy) return;
    }
    diagnostics.add('${end.message} (battery setting); drive saved');
    await stopDrive();
    if (driving) return;
    _say('${end.message}. The drive is saved.');
    try {
      await driveAutoEndNotice(end);
    } catch (_) {}
  }

  Future<void> stopDrive() async {
    final session = _session;
    if (session == null || _busy) return;
    _busy = true;
    _cancelDriveSync();
    notifyListeners();
    try {
      try {
        await _engine?.stop();
      } catch (e) {
        _say(friendlyError(e, action: 'Stopping'));
      }
      final eng = _engine;
      if (eng is DefaultWardriveEngine && !_settings.discoveryMode) {
        final t = eng.timingSummary();
        _lastDriveTiming = t.sent > 0 ? t : null;
      }
      // Let any ping emitted during stop arrive, then write everything.
      await Future<void>.microtask(() {});
      await _teardownEngine();
      await _flushWrites();
      // The drive's end trim (section 8.2): exact positions still waiting near where the drive ended go out as their cell.
      final end = _driveFixes.isNotEmpty ? _driveFixes.last : null;
      final trim = privacyZones.trimM.toDouble();
      if (end != null && trim > 0) _telemetry?.trimDriveEnd(end.lat, end.lon, trim, _cellAt);
      // Section 8.7: the server holds this drive's exact positions until it hears which window the drive keeps.
      try {
        await _queueDriveEnd(session, services.clock().toUtc());
      } catch (e) {
        _logError('Queueing the drive-end confirmation failed', e);
      }
      _driveFixes.clear();
      _driveTrack.clear();
      _driveStartFix = null;
      _stopDriveContext();
      try {
        await services.store.endSession(session.id, services.clock().toUtc());
      } catch (e) {
        _say(friendlyError(e, action: 'Closing the drive'));
      }
      if (_unsaved.isNotEmpty) {
        _say('${_unsaved.length} ping${_unsaved.length == 1 ? '' : 's'} not saved yet. Check your phone\'s free storage and keep the app open.');
      }
      _lastSession = session.copyWith(endedAt: services.clock().toUtc());
      _lastFinishedSessionId = session.id;
      diagnostics.add('Drive stopped after $_pingCount ping${_pingCount == 1 ? '' : 's'}');
      _session = null;
      _handoffFollows();
      _pingsPaused = false;
      unawaited(_idle?.setDriving(false));
      _mt?.driveStopped(); // "This drive" shares end with the stop message
      unawaited(_tidyRadio(afterDrive: true));
      _status = const EngineStatus(EngineState.idle);
      driveStatus.value = _status;
    } finally {
      _busy = false;
      notifyListeners();
    }
    // An in-drive upload may still be running; let it finish so the final one sends what's left plus ended_at.
    final inFlight = _driveSyncInFlight;
    if (inFlight != null) await inFlight;
    await refreshSessions();
    if (_settings.autoSync && keyApproved) {
      await syncSession(session.id, quietIfNothing: true);
      unawaited(flushDriveEnds()); // goes once it is due and the drive is up (section 8.7)
    } else if (_settings.autoSync && hasKey && !keyApproved) {
      _say('Drive saved. It will upload once this phone is set up.');
    } else {
      _say('Drive saved on this phone.');
    }
    _stopObserverPolling(finalPoll: true);
  }

  GpsMonitor? _gpsMonitor;
  final StreamController<GeoFix> _rawFixes = StreamController<GeoFix>.broadcast();
  DriveHealthSink _healthSink = const NullDriveHealthSink();
  DriveTimingSummary? _lastDriveTiming;

  /// EVERY fix of the running drive as it arrives (speed and course filled in when the OS gave none), for the map's puck. Broadcast, never
  /// replayed; the handler on the way here does no work beyond handing the fix on, so a listener that is slow only delays itself.
  /// Nothing is emitted outside a drive.
  Stream<GeoFix> get rawFixes => _rawFixes.stream;

  /// How the GPS is doing, as one value with a plain-English line (lib/core/gps_health.dart). Changes a few times a minute, not per fix.
  /// The drive screen shows it with `GpsHealthBanner` (lib/ui/drive/gps_health_banner.dart). `GpsHealth.idle` outside a drive.
  final ValueNotifier<GpsHealth> gpsHealth = ValueNotifier<GpsHealth>(GpsHealth.idle);

  /// Where drive-health facts go while a drive records (the trace). `record(kind, data)`: see lib/core/drive_health_sink.dart. The map
  /// agent reports UI frame lateness through it.
  DriveHealthSink get driveHealthSink => _healthSink;

  /// How the drive that just ended kept its schedule; null while driving or when it sent nothing.
  DriveTimingSummary? get lastDriveTiming => _lastDriveTiming;

  /// The GPS health line's action (Precise Location, Location permission, Location Services): the system question when it can
  /// still be shown, else the phone's Settings.
  Future<void> openGpsSettings(GpsHealthAction action) async {
    final probe = services.locationAccess;
    if (probe == null || action == GpsHealthAction.none) return;
    if (action == GpsHealthAction.openAppSettings) {
      final a = await probe.check();
      if (a == LocationAccess.notAsked || a == LocationAccess.denied) {
        _setLocationAccess(await probe.request());
        return;
      }
    }
    final ok = action == GpsHealthAction.openLocationSettings ? await probe.openLocationSettings() : await probe.openAppSettings();
    if (!ok) _say(_appLocationSettingsHint);
  }

  /// The timing summary of any saved drive, read from its trace (the engine writes it when the drive stops); null when it has none.
  Future<DriveTimingSummary?> driveTimingFor(String sessionId) async {
    try {
      final st = services.store;
      final f = st is TraceStore ? await (st as TraceStore).traceFile(sessionId) : null;
      if (f == null) return null;
      final lines = await f.readAsLines();
      for (var i = lines.length - 1; i >= 0; i--) {
        if (!lines[i].contains('"health":"timing"')) continue;
        final j = jsonDecode(lines[i]);
        if (j is Map<String, dynamic>) return timingFromJson(j);
      }
    } catch (_) {}
    return null;
  }

  Future<void> _teardownEngine() async {
    _stopWardriveRules();
    unawaited(_gpsMonitor?.dispose());
    _gpsMonitor = null;
    gpsHealth.value = GpsHealth.idle;
    // Not awaited: nothing depends on the cancel finishing, and some stream cancels complete late.
    unawaited(_pingSub?.cancel());
    unawaited(_statusSub?.cancel());
    _pingSub = null;
    _statusSub = null;
    _engine = null;
    _mt?.engineStopped(); // no engine, no ping listen window: MeshTrack sends are not held any more
    _actShown = null;
    unawaited(driveActivity.end());
  }

  String get statusLine {
    final st = _status;
    if (_reconnecting && driving) return _reconnectProblem ?? 'Radio disconnected. Reconnecting (try $_reconnectAttempt)…';
    if (pingsPaused && st.state != EngineState.error) return 'Auto-pings paused. Resume to keep mapping.';
    if (st.message != null && st.message!.isNotEmpty) return st.message!;
    switch (st.state) {
      case EngineState.idle:
        return connected ? 'Ready. Press Start drive.' : 'Connect a radio to begin.';
      case EngineState.starting:
        return 'Starting…';
      case EngineState.driving:
        final next = st.nextPingAt;
        if (next == null) return 'Driving.';
        final secs = next.difference(services.clock()).inSeconds;
        return secs > 0 ? 'Driving. Next ping in ${secs}s.' : 'Driving. Ping due.';
      case EngineState.pinging:
        return 'Pinging… listening for repeaters.';
      case EngineState.stopping:
        return 'Stopping…';
      case EngineState.error:
        return 'Radio problem. Check the connection.';
    }
  }

  // ---------- sessions ----------
  List<SessionSummary> _sessions = const [];
  List<SessionSummary> get sessions => _sessions;
  bool _sessionsLoading = false;
  bool get sessionsLoading => _sessionsLoading;
  String? _sessionsError;
  String? get sessionsError => _sessionsError;

  Future<void> refreshSessions() async {
    _sessionsLoading = true;
    try {
      _sessions = await services.store.sessions();
      _sessionsError = null;
      final cur = _session ?? _lastSession;
      if (cur != null) {
        for (final s in _sessions) {
          if (s.session.id == cur.id) {
            _syncedCount = s.syncedCount;
            if (_session == null) {
              _pingCount = s.pingCount;
              _txCount = s.txCount;
              _heardCount = s.heardCount;
            }
          }
        }
      }
    } catch (e) {
      _sessionsError = 'Couldn\'t read saved drives. ${friendlyError(e, action: 'Reading')}';
    } finally {
      _sessionsLoading = false;
      notifyListeners();
    }
  }

  // ---------- sync ----------
  final Set<String> _syncing = {};
  bool isSyncing(String sessionId) => _syncing.contains(sessionId);
  bool get anySyncing => _syncing.isNotEmpty;
  String? _lastSyncMessage;
  String? get lastSyncMessage => _lastSyncMessage;
  bool _lastSyncFailed = false;
  bool get lastSyncFailed => _lastSyncFailed;
  // Screenshot tour only: show the "Sync failed" state without running a sync (no key, no request).
  @visibleForTesting
  void debugShowSyncFailed() => _syncFailed(friendlyError(TimeoutException('upload timed out'), action: 'Upload'), null);

  // The server said "slow down" (429 / 503): no automatic upload until this time. A person pressing Sync still can.
  DateTime? _syncBackoffUntil;
  bool get _syncBackingOff => _syncBackoffUntil != null && services.clock().isBefore(_syncBackoffUntil!);

  void _noteSyncBackoff(SyncReport r) {
    final sec = r.retryAfterSec;
    if (sec == null) {
      if (r.error == null) _syncBackoffUntil = null;
      return;
    }
    _syncBackoffUntil = services.clock().add(Duration(seconds: sec.clamp(1, 900)));
  }

  /// Retry waiting uploads right after launch (always on in the app; tests that look at an un-uploaded drive turn it off).
  @visibleForTesting
  bool retryPendingAtLaunch = true;

  DateTime? _lastPendingRetry;
  bool _retryingPending = false;

  /// Drives finished or recovered earlier but never fully uploaded (offline in the field, server down, rate limit):
  /// tried again when the app starts and each time it comes back to the front, quietly, at most every 2 minutes.
  /// Nothing here shows an error: the drives list already says "not synced".
  Future<void> _retryPendingUploads() async {
    if (_retryingPending || driving || !_settings.autoSync || !keyApproved || _syncBackingOff || anySyncing) return;
    final now = services.clock();
    final last = _lastPendingRetry;
    if (last != null && now.difference(last) < const Duration(minutes: 2)) return;
    final waiting = _sessions.any((x) => x.session.endedAt != null && x.hasSomethingToSync);
    if (!waiting) return;
    _retryingPending = true;
    _lastPendingRetry = now;
    try {
      final r = await _syncService.syncAll();
      _logSync('Retry of waiting uploads', r);
      _noteSyncBackoff(r);
      if (r.error == null) {
        _lastUploadAt = services.clock();
        _lastUploadError = null;
        if (r.stored > 0) _say('Uploaded ${r.stored} waiting ping${r.stored == 1 ? '' : 's'}.');
      } else {
        final l = r.error!.toLowerCase();
        if (l.contains('403') || l.contains('not approved') || l.contains('not recognised')) {
          unawaited(refreshKeyStatus(quiet: true));
        }
      }
    } catch (e) {
      _logError('Retry of waiting uploads failed', e);
    } finally {
      _retryingPending = false;
      await refreshSessions();
    }
  }

  bool _canSync() {
    if (!hasKey) {
      unawaited(ensureKey()); // normally already done at launch; this catches a phone that was offline then
      _say(_settings.autoKey
          ? 'Setting up this phone. Your drives are saved on this phone; tap Upload again in a moment.'
          : 'This phone is not set up yet. See Settings › Account. Your drives are saved on this phone.');
      return false;
    }
    if (_settings.keyStatus != DriverKeyStatus.approved) {
      _say('The server hasn\'t confirmed this phone yet. Drives upload once it does.');
      return false;
    }
    return true;
  }

  Future<SyncReport?> syncSession(String sessionId, {bool quietIfNothing = false}) async {
    if (!_canSync()) return null;
    if (driving && _session?.id == sessionId) {
      await _flushWrites();
    }
    _syncing.add(sessionId);
    notifyListeners();
    try {
      final r = await _syncService.syncSession(sessionId);
      _logSync('Upload of one drive', r);
      _handleReport(r, quietIfNothing: quietIfNothing);
      return r;
    } catch (e) {
      _logError('Upload of one drive failed', e);
      _syncFailed(friendlyError(e, action: 'Upload'), e);
      return null;
    } finally {
      _syncing.remove(sessionId);
      await refreshSessions();
    }
  }

  Future<SyncReport?> syncAll() async {
    if (!_canSync()) return null;
    _syncing.add('*');
    notifyListeners();
    try {
      final r = await _syncService.syncAll();
      _logSync('Upload of all drives', r);
      _handleReport(r);
      return r;
    } catch (e) {
      _logError('Upload of all drives failed', e);
      _syncFailed(friendlyError(e, action: 'Upload'), e);
      return null;
    } finally {
      _syncing.remove('*');
      await refreshSessions();
    }
  }

  void _logSync(String what, SyncReport r) => diagnostics.add(r.error != null
      ? '$what failed: ${r.error}'
      : '$what: ${r.stored} stored, ${r.duplicate} already on the server, ${r.rejected} rejected'
          '${contextReportParts(r).map((p) => '; $p').join()}');

  void _handleReport(SyncReport r, {bool quietIfNothing = false}) {
    _noteSyncBackoff(r);
    if (r.error != null) {
      _syncFailed(friendlySyncError(r.error!), null);
      final l = r.error!.toLowerCase();
      if (l.contains('403') || l.contains('not approved') || l.contains('not recognised')) {
        unawaited(refreshKeyStatus(quiet: true));
      }
      return;
    }
    _lastSyncFailed = false;
    _lastUploadAt = services.clock();
    _lastUploadError = null;
    final parts = <String>['Uploaded ${r.stored} new result${r.stored == 1 ? '' : 's'}'];
    if (r.duplicate > 0) parts.add('${r.duplicate} already on the server');
    if (r.rejected > 0) parts.add('${r.rejected} rejected');
    parts.addAll(contextRefusedParts(r));
    _lastSyncMessage = '${parts.join(', ')}.';
    if (quietIfNothing && r.stored == 0 && r.duplicate == 0 && r.rejected == 0 && !r.hasContextActivity) {
      _say('Drive saved. Nothing new to upload.');
    } else {
      _say(_lastSyncMessage!);
    }
  }

  void _syncFailed(String msg, Object? e) {
    _lastSyncFailed = true;
    _lastSyncMessage = msg;
    _lastUploadError = msg;
    _say(msg);
    if (e is CmatException && e.status == 403) unawaited(refreshKeyStatus(quiet: true));
  }

  // ---------- rename ----------
  /// Names a drive (blank clears it). The name is saved in the drive itself, so exports carry it, and the drive is
  /// marked so the next sync sends the new name to the server.
  Future<bool> renameSession(String sessionId, String? label, {bool quiet = false}) async {
    final v = label?.trim();
    final name = (v == null || v.isEmpty) ? null : v;
    try {
      await services.store.renameSession(sessionId, name);
      final cur = _session;
      if (cur != null && cur.id == sessionId) _session = _withLabel(cur, name);
      final last = _lastSession;
      if (last != null && last.id == sessionId) _lastSession = _withLabel(last, name);
      await refreshSessions();
      return true;
    } catch (e) {
      if (!quiet) _say(friendlyError(e, action: 'Renaming'));
      return false;
    }
  }

  static DriveSession _withLabel(DriveSession s, String? label) => DriveSession(
        id: s.id,
        startedAt: s.startedAt,
        endedAt: s.endedAt,
        label: label,
        channel: s.channel,
        radio: s.radio,
        antenna: s.antenna,
        companion: s.companion,
      );

  // ---------- export / delete ----------
  Future<void> exportAndShare(String sessionId) async {
    try {
      final dir = await services.exportDir();
      final st = services.store;
      // More than 5,000 pings can't go up as one body (the server refuses it), so a long drive is split in files that
      // are each a complete upload.
      final files = st is ChunkedExport
          ? await (st as ChunkedExport).exportSessionParts(sessionId, services.appInfo, dir)
          : [await st.exportSession(sessionId, services.appInfo, dir)];
      final many = services.shareFiles;
      if (files.length > 1 && many != null) {
        await many(files);
      } else {
        for (final f in files) {
          await services.shareFile(f);
        }
      }
    } catch (e) {
      _say(friendlyError(e, action: 'Export'));
    }
  }

  /// Shares the drive's per-ping trace (`trace.jsonl`, see docs/PROTOCOL.md 5.6) as `<drive>-ping-trace.jsonl`. Says so when
  /// the drive has none (drives recorded before the trace existed).
  Future<void> shareTrace(String sessionId) async {
    try {
      final st = services.store;
      final f = st is TraceStore ? await (st as TraceStore).traceFile(sessionId) : null;
      if (f == null) {
        _say('This drive has no ping trace. Drives recorded from this version on keep one.');
        return;
      }
      final dir = await services.exportDir();
      final out = await f.copy('${dir.path}/meshsonar-ping-trace-${sessionId.length > 8 ? sessionId.substring(0, 8) : sessionId}.jsonl');
      await services.shareFile(out);
    } catch (e) {
      _say(friendlyError(e, action: 'Sharing the ping trace'));
    }
  }

  /// [quiet]: no "Drive deleted." notice (Settings > Data & storage removes several at once and says so itself).
  Future<bool> deleteSession(String sessionId, {bool quiet = false}) async {
    if (_session?.id == sessionId) {
      if (!quiet) _say('Stop the drive before deleting it.');
      return false;
    }
    // A confirmation still waiting for this drive keeps nothing now (section 8.7, fail closed).
    try {
      await driveEnds.hide(sessionId);
    } catch (_) {}
    try {
      await services.store.deleteSession(sessionId);
      _unsaved.removeWhere((x) => x.$1 == sessionId);
      if (_lastFinishedSessionId == sessionId) _lastFinishedSessionId = null;
      if (_lastSession?.id == sessionId) {
        _lastSession = null;
        _pingCount = 0;
        _txCount = 0;
        _heardCount = 0;
        _syncedCount = 0;
        _recent.clear();
      }
      await refreshSessions();
      if (!quiet) _say('Drive deleted.');
      return true;
    } catch (e) {
      if (!quiet) _say(friendlyError(e, action: 'Delete'));
      return false;
    }
  }

  // ---------- settings / key ----------
  Future<void> init() async {
    try {
      _settings = await services.settingsStore.load();
      _settingsUnreadable = false;
    } on SettingsUnreadable catch (e) {
      // There but locked (a background launch before the first unlock): run on defaults in memory, write nothing over the
      // real file and make no driver key until it can be read (double sign-up fix, Dec 14 2026).
      _settings = const Settings();
      _settingsUnreadable = true;
      diagnostics.add('Settings file could not be read yet ($e); waiting before saving or making a key');
    } catch (e) {
      _settings = const Settings();
      _notice = 'Settings couldn\'t be read, so defaults are in use.';
    }
    activeBatteryChemistry = _settings.lifepo4 ? BatteryChemistry.lifepo4 : BatteryChemistry.liIon;
    activeTimeZone = _settings.timeZone; // build 77: one app-wide Time zone setting (lib/core/time_format.dart)
    // 0.5.0: the website moved off Lovable to MeshSonar's own server (same API and database), so a saved retired
    // address is rewritten to https://meshsonar.com and the driver key is kept (see lib/core/server_url.dart).
    final migrated = migratedServerUrl(_settings.serverUrl);
    if (migrated != null) {
      final from = Uri.tryParse(_settings.serverUrl.trim())?.host ?? 'the old address';
      _settings = _settings.copyWith(serverUrl: migrated);
      diagnostics.add('Server address moved from $from to $migrated (same server, driver key kept)');
      try {
        await services.settingsStore.save(_settings);
      } catch (e) {
        // In use for this run either way; the rewrite repeats at the next launch until a save succeeds.
        _logError('Saving the moved server address failed', e);
        debugPrint('MeshSonar: saving the moved server address failed: $e');
      }
    }
    heard.holdPings = _settings.heardHoldPings;
    // The privacy zones are read before anything can leave the phone: until they are, every position counts as hidden.
    await privacyZones.ensureLoaded();
    try {
      _setRepeaters(await services.repeaterCache.load());
    } catch (_) {}
    final rs = services.repeaterSync;
    if (rs != null) {
      rs.log ??= diagnostics.add;
      rs.deltaCapable = () => _siteConfig?.networkRepeatersDelta ?? false; // unknown site config = full list
      if (!_syncListening) {
        _syncListening = true;
        rs.addListener(_onRepeaterSync);
      }
      await rs.load(); // stored rosters + network list: names and pins before any network call
      _refreshSyncedNames();
    }
    unawaited(refreshLocationAccess());
    _resumeBridge ??= (AppLifecycleBridge(_onForeground)..attach());
    if (!_powerListening) {
      _powerListening = true;
      PowerProfile.addListener(_onPowerProfile);
    }
    _listenForLinks();
    unawaited(_loadDirectory());
    unawaited(refreshSiteConfig());
    unawaited(refreshNetworkCoverage());
    unawaited(refreshRegionIndex());
    await _loadSavedReport();
    await _startMeshTrack();
    _loaded = true;
    notifyListeners();
    _initSync = syncRepeaterLists(SyncTrigger.launch);
    if (!_loadedSignal.isCompleted) _loadedSignal.complete();
    // A drive cut off by a crash or an app kill is still open; close it at its last ping so its end gets synced.
    var orphans = const <String>[];
    try {
      orphans = await closeOrphanedSessions(services.store, except: {if (_session != null) _session!.id});
    } catch (_) {}
    await refreshSessions();
    if (services.telemetryQueueFile != null) {
      // Resume queued headers and any erase request that could not reach the server last time.
      await _tele.load();
      unawaited(_tele.flush());
    }
    unawaited(observerIdentity.load());
    _applyObserverState();
    unawaited(flushDriveEnds()); // confirmations left from a previous run (killed app, no signal)
    if (keyApproved) unawaited(refreshRepeaters(quiet: true));
    unawaited(ensureKey().then((ok) {
      if (ok && _settings.autoSync && keyApproved && orphans.isNotEmpty) unawaited(_syncClosedQuietly(orphans));
    }));
    if (orphans.isNotEmpty && _settings.autoSync && keyApproved) {
      unawaited(_syncClosedQuietly(orphans).then((_) => retryPendingAtLaunch ? _retryPendingUploads() : null));
    } else if (retryPendingAtLaunch) {
      unawaited(_retryPendingUploads());
    }
  }

  /// Background upload of drives closed at startup (their remaining pings and ended_at). Failures stay quiet; the
  /// drives show as not synced and go up with the next sync.
  Future<void> _syncClosedQuietly(List<String> ids) async {
    for (final id in ids) {
      try {
        await _syncService.syncSession(id);
      } catch (_) {}
    }
    await refreshSessions();
  }

  Future<void> updateSettings(Settings s) async {
    // `meshtrack.*` belongs to the MeshTrack wiring: a settings screen's copy made earlier never rolls it back.
    if (_mt != null) s = s.copyWith(meshtrack: _settings.meshtrack);
    // The driver key belongs to the account code below (requestKey, forgetKey, rotation...). A settings screen's copy made
    // before the key arrived carries no key: saving it must not drop the key, or the next launch signs up again (one of
    // the double sign-up causes, Dec 14 2026). Only [_keyWriteAllowed] writes may remove or swap it.
    if (!_keyWriteAllowed && s.driverKey != _settings.driverKey && s.serverUrl == _settings.serverUrl) {
      s = _withAccountOf(s, _settings);
    }
    final keyBefore = _settings.driverKey;
    final unitsBefore = _settings.units, clockBefore = _settings.clock, refreshBefore = _settings.refreshMinutes;
    // Keys belong to one server: a new server URL with the old key would only be refused, so the key goes with it.
    // Another address of the same server (lib/core/server_url.dart sameServerHosts) keeps it.
    if (s.serverUrl != _settings.serverUrl &&
        !isSameServer(s.serverUrl, _settings.serverUrl) &&
        s.driverKey != null &&
        s.driverKey == _settings.driverKey) {
      s = s.copyWith(clearKey: true, clearSignupKey: true);
      _keyError = null;
    }
    // A new server means a new (or no) region/preset; the old one must never display against the new server, so it
    // is cleared immediately and refetched, rather than left stale until the fetch comes back.
    final serverChanged = s.serverUrl != _settings.serverUrl;
    if (serverChanged) {
      _siteConfig = null;
      _uploadCaps = null;
      _uploadCapsServer = null;
      _uploadCapsAt = null;
    }
    // Same reasoning as _siteConfig: a new server means new (or no) network-wide coverage; the old server's
    // cells must never display against the new one.
    if (serverChanged) {
      _networkCoverage = null;
      _coverageMeta = null;
      _coverageMetaV2 = null;
      _coverageFetchedV2 = null;
      _siteConfigMeta = null;
      _tracker.reset();
    }
    if (_settings.telemetryEnabled && !s.telemetryEnabled) {
      _telemetry?.discard(); // the opt-out takes effect at once
      repeaterReadings.discard();
    }
    final prevWeather = _settings.collectionOn(CategoryId.weather);
    final switchedOff = [
      for (final c in dataCategories)
        if (c.id != CategoryId.packetHeaders && _settings.collectionOn(c.id) && !s.collectionOn(c.id)) c.id,
    ];
    // The Keychain copy of a key the person removed goes with it (only while radio proof is on: otherwise the Keychain is untouched).
    final vaultStore = services.secretStore;
    final dropVaultHost = keyBefore != null && s.driverKey == null && radioProofCapable && vaultStore != null ? Uri.tryParse(_settings.serverUrl)?.host : null;
    final floodsChanged = s.floodsOn != _settings.floodsOn || s.floodEverySec != _settings.floodEverySec || s.intervalSec != _settings.intervalSec;
    _settings = s;
    // The driver's flood switch and limit apply at once, mid-drive too.
    final eng = _engine;
    if (floodsChanged && driving && eng is DefaultWardriveEngine) _applyWardriveRules(eng);
    activeTimeZone = s.timeZone;
    activeBatteryChemistry = s.lifepo4 ? BatteryChemistry.lifepo4 : BatteryChemistry.liIon;
    if (dropVaultHost != null && dropVaultHost.isNotEmpty) unawaited(DriverKeyVault(vaultStore!).delete(dropVaultHost));
    if (_loaded) _applyObserverState(); // sharing switched: the heartbeat and the observer engine follow at once
    if (switchedOff.isNotEmpty) unawaited(_contextCategoriesOff(switchedOff)); // unsent context is stripped, weather erased
    // Weather switched on or off: drives the server holds with the other choice get the new one (one small request each).
    if (s.collectionOn(CategoryId.weather) != prevWeather) unawaited(_weatherChoiceChanged());
    heard.holdPings = s.heardHoldPings; // the heard list's live/stale rule follows the slider at once, even mid-drive
    _scheduleDriveSync(); // in-drive upload follows the toggles, the period and the key status
    _applyPingCadence(s);
    _ctx?.refresh(); // a drive-context category switched off stops at once, one switched on starts now
    notifyListeners();
    if (!_applyingAccount && s.units != unitsBefore) accountSync.recordSetting(settingUnits, _unitsWire(s.units));
    if (!_applyingAccount && s.clock != clockBefore) accountSync.recordSetting(settingClock, _clockWire(s.clock));
    if (!_applyingAccount && s.refreshMinutes != refreshBefore) accountSync.recordSetting(settingRefresh, '${s.refreshMinutes}');
    if (serverChanged) unawaited(refreshSiteConfig());
    if (!serverChanged && keyBefore != s.driverKey && (s.driverKey ?? '').isNotEmpty) unawaited(syncPrivacyZonesIfPending()); // the lazy key arrived
    if (serverChanged) _autoKeyNotBefore = null;
    if (serverChanged && !hasKey) unawaited(ensureKey());
    if (serverChanged) unawaited(refreshNetworkCoverage());
    // Not cleared immediately like siteConfig/networkCoverage: the phone's physical region hasn't changed just
    // because the server did, and the old index is a defensible stale guess until the new one answers.
    if (serverChanged) unawaited(refreshRegionIndex());
    if (_settingsUnreadable) return; // never write defaults over a settings file we could not read; kept in memory
    try {
      await services.settingsStore.save(s);
    } catch (e) {
      _say('Couldn\'t save settings. ${friendlyError(e, action: 'Saving')}');
    }
  }

  /// The settings file was there but could not be read at launch (locked phone). Nothing is saved and no key is made
  /// until [_rereadSettings] reads it.
  bool _settingsUnreadable = false;

  /// Reads the settings file again after a launch that could not ([_settingsUnreadable]). True once it is readable.
  Future<bool> _rereadSettings() async {
    if (!_settingsUnreadable) return true;
    try {
      final read = await services.settingsStore.load();
      _settingsUnreadable = false;
      _settings = read;
      diagnostics.add('Settings file readable again; using it');
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Set only around the writes that are meant to change the driver key.
  bool _keyWriteAllowed = false;

  /// A key change: lets [updateSettings] remove or replace the driver key.
  Future<void> _updateKey(Settings s) async {
    _keyWriteAllowed = true;
    try {
      await updateSettings(s);
    } finally {
      _keyWriteAllowed = false;
    }
  }

  static Settings _withAccountOf(Settings s, Settings cur) => cur.driverKey == null
      ? s.copyWith(clearKey: true, signupKey: cur.signupKey, autoKey: cur.autoKey)
      : s.copyWith(
          driverKey: cur.driverKey,
          keyStatus: cur.keyStatus,
          display: cur.display,
          pendingDriverKey: cur.pendingDriverKey,
          clearPendingKey: cur.pendingDriverKey == null,
          signupKey: cur.signupKey,
          autoKey: cur.autoKey);

  /// Auto-pings are paused for this drive (the mini drive bar's Pause pings): the engine runs with interval 0 (manual
  /// pings only) until resumed. Never saved; a new drive always starts unpaused.
  bool _pingsPaused = false;
  bool get pingsPaused => _pingsPaused && driving;

  /// Pause or resume the automatic pings of the running drive. Position and saved pings are untouched.
  void setPingsPaused(bool paused) {
    if (!driving || _pingsPaused == paused) return;
    _pingsPaused = paused;
    _applyPingCadence(_settings);
    notifyListeners();
  }

  /// Auto-ping interval/distance changed mid-drive: the running engine picks them up at once.
  void _applyPingCadence(Settings s) {
    final engine = _engine;
    if (engine == null || !driving) return;
    final txDbm = _selfInfo?.radio.txDbm;
    engine.updateConfig(WardriveConfig(
      channel: s.channel,
      intervalSec: _pingsPaused ? 0 : Settings.pingStepSec,
      minDistanceM: s.minDistanceM,
      listenWindow: Duration(seconds: s.listenWindowSec),
      txPowerW: txDbm == null ? null : _dbmToWatts(txDbm),
      txDbm: txDbm,
      listenOnly: s.discoveryMode, // ignored by a running engine anyway: listenOnly can't change mid-drive
    ));
  }

  bool _keyBusy = false;
  bool get keyBusy => _keyBusy;
  String? _keyError;
  String? get keyError => _keyError;
  bool _keyErrorIsPaste = false;

  /// [keyError] unless it is about a key the person pasted: "Set up this phone now" makes a key itself, so "check you
  /// copied all of it" under that button would make no sense.
  String? get keySetupError => _keyErrorIsPaste ? null : _keyError;

  DateTime? _autoKeyNotBefore;
  int _autoKeyFails = 0;

  /// One-tap onboarding: a phone with no driver key asks the server for one by itself (no form). The server issues
  /// keys at once when registration is open; the name is generic, a callsign or email can be added on the website.
  /// Quiet on failure (offline, rate-limited) and retried with a growing pause; never runs after the person removed
  /// their key ([Settings.autoKey]) or while a request is already in flight.
  ///
  /// Single flight: launch, app resume and the upload path all call this within the same second on a first launch, and
  /// the site-config and Keychain checks below await before [requestKey] marks itself busy. Every caller shares the one
  /// call in flight, so a new phone becomes one driver, not two (seen on the server 2026-12-06..08: same-second pairs).
  Future<bool> ensureKey() {
    final inFlight = _ensureKeyInFlight;
    if (inFlight != null) return inFlight;
    final run = _ensureKeyOnce();
    _ensureKeyInFlight = run;
    return run.whenComplete(() {
      if (identical(_ensureKeyInFlight, run)) _ensureKeyInFlight = null;
    });
  }

  Future<bool>? _ensureKeyInFlight;

  Future<bool> _ensureKeyOnce() async {
    if (!_loaded || _keyBusy) return hasKey;
    if (!await _rereadSettings()) return false; // a locked settings file is not a new phone: no sign-up until it reads
    if (hasKey || !_settings.autoKey) return hasKey;
    if (!services.mayAutoCreateKey(_settings.serverUrl)) return false; // a dev build never makes a driver on production
    final now = DateTime.now();
    if (_autoKeyNotBefore != null && now.isBefore(_autoKeyNotBefore!)) return false;
    // ID step 2: a reinstall (settings.json gone, the Keychain kept) gets its old key back instead of a new person. Only when the
    // server offers radio proof; otherwise this is skipped and the key is requested exactly as before.
    if (services.secretStore != null) {
      await refreshUploadSiteConfig();
      if (radioProofOffered) {
        await _reconcileKeyVault();
        if (hasKey) return true;
      }
    }
    // Our own runs of the store build on a simulator or emulator made a new driver on production every time (32 from Dec 24 to 25 2026).
    if (isProductionServer(_settings.serverUrl) && await services.testDeviceReason?.call() == TestDeviceReason.simulator) return false;
    final ok = await requestKey(name: autoKeyName);
    if (ok) {
      _autoKeyFails = 0;
      _autoKeyNotBefore = null;
      diagnostics.add('Driver key created automatically (${_settings.keyStatus.name})');
    } else {
      _autoKeyFails++;
      final secs = (30 * (1 << (_autoKeyFails - 1).clamp(0, 6))).clamp(30, 1800);
      _autoKeyNotBefore = now.add(Duration(seconds: secs));
      diagnostics.add('Automatic driver key failed (attempt $_autoKeyFails), next try in ${secs}s: $_keyError');
      _keyError = null; // an unasked failure is not an error banner; Settings still offers the form
      notifyListeners();
    }
    return ok;
  }

  /// The generic registration name. The server shows drivers as "Driver N" unless a callsign is set.
  static const autoKeyName = 'MeshSonar driver';

  /// Signs this phone up (`driver-request`). One phone is one driver: the request carries a key this phone made and saved
  /// (settings and Keychain/Keystore) BEFORE it goes out, so a retry after a lost answer, the automatic and the manual
  /// sign-up racing, or a reinstall that kept the Keychain all get the SAME driver back from the server (Dec 14 2026; the
  /// server answers 200 `existing`). An older server ignores the key and returns its own, which is then kept as the phone's.
  Future<bool> requestKey({required String name, String? callsign, String? email}) async {
    _keyErrorIsPaste = false;
    if (hasKey) return true; // a key arrived meanwhile (the automatic sign-up finished): never a second sign-up
    _keyBusy = true;
    _keyError = null;
    notifyListeners();
    final server = _settings.serverUrl;
    try {
      final signup = await _signupKey();
      if (signup == null) {
        _keyError = 'This phone\'s secure storage is locked. Unlock the phone and try again.';
        return false;
      }
      final r = await client.requestKey(
        name: name.trim().length < 2 ? autoKeyName : name.trim(), // the server wants 2-60 characters
        callsign: _blankToNull(callsign),
        email: _blankToNull(email),
        key: signup,
        test: await services.testDeviceReason?.call(), // a test device is kept out of the install counts (site 0236)
      );
      if (_settings.serverUrl != server) {
        _keyError = 'The server changed while the key was being requested. Request it again.';
        return false;
      }
      await _updateKey(_settings.copyWith(driverKey: r.key, keyStatus: r.status, display: r.display, autoKey: true, signupKey: r.key));
      if (r.key != signup) await _writeSignupKeyCopy(r.key); // an older server made its own key: that one is the phone's now
      // The account already existed (the automatic sign-up won the race): what the form asked for is set the normal way.
      final cs = _blankToNull(callsign);
      if (r.existing && cs != null) unawaited(driverSettings.set(SettingField.callsign, cs));
      unawaited(driverSettings.sync()); // a callsign or name chosen before the key existed goes up now
      if (r.status == DriverKeyStatus.approved) unawaited(refreshRepeaters(quiet: true));
      return true;
    } catch (e) {
      if (e is CmatException && e.status == 409) {
        // The server knows this phone's sign-up key and it was turned off. Start over with a new key next time.
        await _updateKey(_settings.copyWith(clearSignupKey: true));
        await _dropSignupKeyCopy();
      }
      _keyError = friendlyError(e, action: 'The key request');
      return false;
    } finally {
      _keyBusy = false;
      notifyListeners();
    }
  }

  /// "Use the website too" (setup page): puts [email] on this phone's key, so the website's Devices page offers Link this
  /// phone when that email signs in. Returns null when done, else a sentence for the person.
  Future<String?> linkEmail(String email) async {
    final key = _settings.driverKey;
    if (key == null || key.isEmpty) return 'Your account is still being made. Try again in a moment.';
    try {
      await client.setDriverEmail(key, email.trim());
      return null;
    } on CmatException catch (e) {
      if (e.status == 409) return 'This phone is already linked to a website account.';
      if (e.status == 404) return 'This server cannot link phones from the app yet.';
      return friendlyError(e, action: 'Adding the email');
    }
  }

  /// One-tap "Link to my account" (Dec 21 2026): asks the server for a code made from this phone's key and opens the website's
  /// page for it. Null when the page opened; otherwise a sentence for the screen. Any sign-in on the website takes the phone.
  Future<String?> openPhoneLink() async {
    final key = _settings.driverKey;
    if (key == null || key.isEmpty) return 'This phone is still being set up. Try again in a moment.';
    try {
      final start = await client.driverLinkStart(key);
      await openWebPage(start.path);
      return null;
    } on CmatException catch (e) {
      if (e.status == 404) return 'This server can\'t link phones from the app yet.';
      if (e.status == 401) return 'This phone\'s key no longer works. Check Settings › Account.';
      return friendlyError(e, action: 'Linking');
    }
  }

  static String _signupRef(String host) => 'driver-signup.${host.toLowerCase()}';
  String get _serverHost => Uri.tryParse(_settings.serverUrl)?.host ?? '';
  Future<String?>? _signupKeyRun;

  /// This phone's sign-up key for the current server: the Keychain copy (survives a reinstall on iOS), else the settings
  /// copy, else a new one; saved in both places before it is used. One at a time, so two callers never make two keys.
  /// Null when the secure storage cannot be read right now (locked): better no sign-up than a second driver.
  Future<String?> _signupKey() {
    final running = _signupKeyRun;
    if (running != null) return running;
    final run = _makeSignupKey();
    _signupKeyRun = run;
    return run.whenComplete(() {
      if (identical(_signupKeyRun, run)) _signupKeyRun = null;
    });
  }

  Future<String?> _makeSignupKey() async {
    final store = services.secretStore;
    final host = _serverHost;
    String? k;
    if (store != null && host.isNotEmpty) {
      try {
        final b = await store.read(_signupRef(host));
        final v = b == null ? null : utf8.decode(b, allowMalformed: false);
        if (v != null && isDriverKeyShape(v)) k = v;
      } catch (e) {
        diagnostics.add('Sign-up key: secure storage not readable now ($e)');
        return null;
      }
    }
    final saved = _settings.signupKey;
    k ??= saved != null && isDriverKeyShape(saved) ? saved : null;
    k ??= newDriverKey();
    if (_settings.signupKey != k) await _updateKey(_settings.copyWith(signupKey: k));
    await _writeSignupKeyCopy(k);
    return k;
  }

  Future<void> _writeSignupKeyCopy(String key) async {
    final store = services.secretStore;
    final host = _serverHost;
    if (store == null || host.isEmpty) return;
    try {
      await store.write(_signupRef(host), Uint8List.fromList(utf8.encode(key)));
    } catch (_) {
      // without the copy only the reinstall recovery is lost; settings.json still holds the key
    }
  }

  Future<void> _dropSignupKeyCopy() async {
    final store = services.secretStore;
    final host = _serverHost;
    if (store == null || host.isEmpty) return;
    try {
      await store.delete(_signupRef(host));
    } catch (_) {}
  }

  /// Uses a driver key created on the website (or copied from another device). The key is checked with the
  /// server first and saved only if it can upload (pending or approved), so a typo, a key from another server or a
  /// dead key never replaces a working setup.
  Future<bool> useExistingKey(String raw) async {
    // Keys never contain whitespace; a paste from a wrapped page or an email can carry a line break mid-key.
    final key = raw.replaceAll(RegExp(r'\s+'), '');
    _keyErrorIsPaste = true;
    if (key.isEmpty) {
      _keyError = 'Paste your key (from the website or another phone).';
      notifyListeners();
      return false;
    }
    _keyBusy = true;
    _keyError = null;
    notifyListeners();
    final server = _settings.serverUrl;
    try {
      final r = await client.status(key);
      if (_settings.serverUrl != server) {
        _keyError = 'The server changed while the key was being checked. Paste it again.';
        return false;
      }
      if (r.status != DriverKeyStatus.pending && r.status != DriverKeyStatus.approved) {
        final why = switch (r.status) {
          DriverKeyStatus.rejected => 'was rejected',
          DriverKeyStatus.revoked => 'was revoked',
          _ => "can't upload",
        };
        _keyError = 'That key $why. Create a new one at ${webPage('/me/devices')}.';
        return false;
      }
      await _updateKey(_settings.copyWith(driverKey: key, keyStatus: r.status, display: r.display));
      if (r.status == DriverKeyStatus.approved) unawaited(refreshRepeaters(quiet: true));
      return true;
    } catch (e) {
      _keyError = (e is CmatException && e.status == 401)
          ? "This server doesn't recognize that key. Check you copied all of it, and that it came from ${webPage('/me/devices')}."
          : friendlyError(e, action: 'Checking the key');
      return false;
    } finally {
      _keyBusy = false;
      notifyListeners();
    }
  }

  Future<void> refreshKeyStatus({bool quiet = false}) async {
    await settlePendingKey();
    final key = _settings.driverKey;
    if (key == null || key.isEmpty) return;
    _keyBusy = true;
    _keyErrorIsPaste = false;
    _keyError = null;
    notifyListeners();
    try {
      final r = await client.status(key);
      if (_settings.driverKey != key) return; // the key was removed or replaced (e.g. server changed) meanwhile
      await updateSettings(_settings.copyWith(keyStatus: r.status, display: r.display));
      if (r.status == DriverKeyStatus.approved) unawaited(refreshRepeaters(quiet: true));
    } catch (e) {
      if (e is CmatException && e.status == 401 && _settings.driverKey == key) {
        await updateSettings(_settings.copyWith(keyStatus: DriverKeyStatus.unknown));
      }
      if (!quiet) _keyError = friendlyError(e, action: 'Checking the key');
    } finally {
      _keyBusy = false;
      notifyListeners();
    }
  }

  /// The server's own web page at [path] (e.g. `/me`, `/me/devices`), from the configured server URL.
  String webPage(String path) => '${_settings.serverUrl.replaceAll(RegExp(r'/+$'), '')}$path';

  /// Opens one of the server's web pages in the browser. If no browser can open it, says where to go instead.
  Future<bool> openWebPage(String path) async {
    final url = webPage(path);
    final uri = Uri.tryParse(url);
    var ok = false;
    if (uri != null) {
      try {
        ok = await services.openUrl(uri);
      } catch (_) {}
    }
    if (!ok) _say('Couldn\'t open a browser. Go to $url');
    return ok;
  }

  Future<void> forgetKey() async {
    // removed on purpose: never re-created unasked; a later "Create my key" is a new sign-up, so its phone-made key goes too
    await _updateKey(_settings.copyWith(clearKey: true, autoKey: false, clearSignupKey: true));
    await _dropSignupKeyCopy();
    await clearDriverSummaryCache(); // the account's drive list must not outlive its key on this phone
  }

  static String? _blankToNull(String? s) => (s == null || s.trim().isEmpty) ? null : s.trim();

  // ---------- repeater names ----------
  List<RepeaterRef> _repeaters = const [];

  /// The region [_repeaters] was read for in this run; null = the list kept from an earlier one, or a server of its own.
  String? _repeatersOf;
  List<RepeaterRef> get repeaters => _repeaters;
  DateTime? _repeatersAt;
  DateTime? get repeatersUpdatedAt => _repeatersAt;

  List<RepeaterRef>? _known, _ofRegion;

  /// The lists of the region the phone is in and the viewed one, with the server's own list: what a drive's map draws.
  List<RepeaterRef> get regionRepeaters {
    final was = _ofRegion;
    if (was != null) return was;
    final have = {for (final r in _rosterRefs) r.key.toLowerCase()};
    return _ofRegion = List.unmodifiable([..._rosterRefs, for (final r in _repeaters) if (have.add(r.key.toLowerCase())) r]);
  }

  /// Every repeater the app can name, one per key: the lists of the region the phone is in and the viewed one, the
  /// list read with the driver key ([repeaters], the viewed region's), the network list around the phone, and the public node map. For search and names; the map draws its own.
  List<RepeaterRef> get knownRepeaters {
    final was = _known;
    if (was != null) return was;
    final byKey = <String, RepeaterRef>{};
    for (final list in [_rosterRefs, _repeaters, _networkNearby, _extraRepeaters]) {
      for (final r in list) {
        byKey.putIfAbsent(r.key.toLowerCase(), () => r);
      }
    }
    return _known = List.unmodifiable(byKey.values);
  }

  /// The repeaters within [radiusM] of a place, whatever region the app shows: [knownRepeaters] plus the whole network's
  /// list, there without the ones quiet for more than two weeks. Those with a key in [always] come along however far away.
  List<RepeaterRef> repeatersAround(double lat, double lon, {double radiusM = 150000, Set<String> always = const {}}) {
    final byKey = <String, RepeaterRef>{};
    for (final r in knownRepeaters) {
      if (always.contains(r.key.toLowerCase()) || haversineM(lat, lon, r.lat, r.lon) <= radiusM) byKey[r.key.toLowerCase()] = r;
    }
    final net = services.repeaterSync?.network?.data;
    if (net != null) {
      for (final r in net.nearby(lat, lon, radiusKm: radiusM / 1000, maxAdvertAge: const Duration(days: 14), now: services.clock().toUtc())) {
        byKey.putIfAbsent(r.key, () => r);
      }
      if (always.isNotEmpty) {
        for (final r in net.rows) {
          if (always.contains(r.key)) byKey.putIfAbsent(r.key, r.toRef);
        }
      }
    }
    return byKey.values.toList();
  }

  /// The repeaters whose name holds [text] or whose key starts with it, for a search field: [knownRepeaters] first, then
  /// the whole network's list. So a search also answers without a location or a chosen region, and for another region.
  List<RepeaterRef> searchRepeaters(String text, {int max = 8, bool Function(RepeaterRef r)? where}) {
    final q = text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final byKey = <String, RepeaterRef>{};
    for (final r in knownRepeaters.followedBy((services.repeaterSync?.network?.data.rows ?? const []).map((n) => n.toRef()))) {
      if (!r.name.toLowerCase().contains(q) && !r.key.toLowerCase().startsWith(q)) continue;
      if (where == null || where(r)) byKey.putIfAbsent(r.key.toLowerCase(), () => r);
      if (byKey.length >= max) break;
    }
    return byKey.values.toList();
  }

  void _setRepeaters(List<RepeaterRef> list) {
    _repeaters = list;
    _nameCache.clear();
    _rebuildLookup();
  }

  final Map<String, String?> _nameCache = {};

  /// Name of the repeater whose key starts with [prefix], if exactly one known repeater matches.
  String? repeaterName(String prefix) {
    final p = prefix.toLowerCase();
    return _nameCache.putIfAbsent(p, () {
      final m = _lookup.resolve(p);
      return (m.ref == null || m.ref!.name.isEmpty) ? null : m.ref!.name;
    });
  }

  /// Name if known, else the hex prefix.
  String repeaterLabel(String prefix) => repeaterName(prefix) ?? prefix.toUpperCase();

  Future<void> refreshRepeaters({bool quiet = false}) async {
    if (!quiet) unawaited(refreshDirectory(force: true)); // a manual refresh also refetches the public node map
    final key = _settings.driverKey;
    if (key == null || key.isEmpty) {
      if (!quiet) _say('Set up this phone first, in Settings › Account.');
      return;
    }
    // meshsonar.com itself answers with its own region (Columbus): ask the viewed region's host. None known yet: this runs
    // again when it is ([_syncViewing]).
    final viewing = viewingRegion;
    final hub = isSameServer(_settings.serverUrl, defaultServerUrl);
    if (hub && viewing == null) {
      if (!quiet) _say('Choose a region first.');
      return;
    }
    try {
      final list = await _coverageClient(viewing).repeaters(key);
      if (hub && viewing?.code != viewingRegion?.code) return; // switched meanwhile: that region's own read follows
      _repeatersAt = services.clock();
      // An empty answer never wipes the names of the same region (names are only a display aid).
      if (list.isNotEmpty || _repeaters.isEmpty || _repeatersOf != viewing?.code) {
        _repeatersOf = viewing?.code;
        _setRepeaters(list);
        await services.repeaterCache.save(list);
      }
      diagnostics.add('Repeater names: ${list.length} from the server');
      if (!quiet) _say('Updated ${list.length} repeater names.');
      notifyListeners();
    } catch (e) {
      _logError('Updating repeater names failed', e);
      if (!quiet) _say(friendlyError(e, action: 'Updating repeater names'));
    }
  }

  /// Settings > Data & storage: forgets the saved repeater names (on disk and in memory). Repeaters show as short codes
  /// until [refreshRepeaters] downloads the list again.
  Future<void> clearRepeaterNames() async {
    try {
      await services.repeaterCache.save(const []);
    } catch (e) {
      _logError('Clearing the saved repeater names failed', e);
    }
    _setRepeaters(const []);
    _repeatersAt = null;
    notifyListeners();
  }

  /// Settings > Data & storage: forgets the cached public node map (map.meshcore.io). It downloads again around the
  /// first ping of the next drive.
  Future<void> clearPublicNodeMap() async {
    await services.directory?.clear();
    _directory = null;
    setExtraRepeaters(const []);
  }

  // ---------- problem reports ----------
  /// Reports go with the driver key; the server takes them from pending and approved keys.
  bool get canReport =>
      hasKey && (_settings.keyStatus == DriverKeyStatus.pending || _settings.keyStatus == DriverKeyStatus.approved);

  ProblemReportDraft? _savedReport;

  /// The last report that wasn't sent, with its form, kept on the phone until it is sent or discarded. Never sent on
  /// its own.
  ProblemReportDraft? get savedReport => _savedReport;

  Future<void> _loadSavedReport() async {
    try {
      final raw = await services.reportDraftStore?.load();
      if (raw != null) _savedReport = ProblemReportDraft.fromJson((jsonDecode(raw) as Map).cast<String, dynamic>());
    } catch (e) {
      _logError('The saved problem report couldn\'t be read', e);
    }
  }

  /// Builds the report exactly as it would be sent: what the person wrote, app, phone and radio details, and (if
  /// [includeLog]) the diagnostic log plus a settings snapshot, all redacted. [driveId] attaches a drive by id only.
  Future<ProblemReport> previewProblemReport({
    required String category,
    required String description,
    bool includeLog = true,
    String? driveId,
  }) async {
    final info = connected ? _selfInfo : null;
    return buildProblemReport(
      category: category,
      description: description,
      app: services.appInfo,
      device: {'os': Platform.operatingSystem, 'osVersion': Platform.operatingSystemVersion, 'locale': Platform.localeName},
      radio: info == null
          ? null
          : {
              'name': info.name,
              'firmware': info.firmware,
              'freqMhz': info.radio.freqMhz,
              'bwKhz': info.radio.bwKhz,
              'sf': info.radio.sf,
              'cr': info.radio.cr,
              'txDbm': info.radio.txDbm,
            },
      driveId: driveId,
      log: includeLog ? [...diagnostics.lines, ...settingsSnapshot(_settings, antenna: antennaProfile)] : null,
      // The app's own log may hold the key and the server's full address; they never leave in a report.
      driverKey: _settings.driverKey,
      serverUrl: _settings.serverUrl,
    );
  }

  /// Sends a report the person reviewed. It is saved on the phone first (with [form], so the form can be restored;
  /// without one, the form is read back from the report) and stays saved unless the server takes it.
  Future<ProblemReportOutcome> sendProblemReport(ProblemReport report, {ReportForm? form}) async {
    final key = _settings.driverKey;
    if (!canReport || key == null) {
      return const ProblemReportOutcome(sent: false, message: 'This phone is not set up to send reports. Check Settings › Account.');
    }
    if (report.tooLarge) return const ProblemReportOutcome(sent: false, message: 'The report is too large.');
    final draft = ProblemReportDraft(report: report, form: form ?? ReportForm.fromBody(report.body));
    _savedReport = draft;
    notifyListeners();
    try {
      await services.reportDraftStore?.save(jsonEncode(draft.toJson()));
    } catch (e) {
      _logError('Saving the problem report on the phone failed', e);
    }
    try {
      final r = await client.reportProblem(key, report.body);
      final id = r.id.length > 8 ? r.id.substring(0, 8) : r.id;
      diagnostics.add('Problem report sent ($id)');
      await _clearSavedReport();
      return ProblemReportOutcome(sent: true, message: 'Sent. Thank you. Your report number is $id.');
    } catch (e) {
      _logError('Problem report not sent', e);
      return ProblemReportOutcome(
        sent: false,
        message: friendlyReportError(e),
        rejected: e is CmatException && e.status == 400,
      );
    } finally {
      notifyListeners();
    }
  }

  /// Deletes the saved report without sending it.
  Future<void> discardSavedReport() async {
    await _clearSavedReport();
    notifyListeners();
  }

  Future<void> _clearSavedReport() async {
    _savedReport = null;
    try {
      await services.reportDraftStore?.clear();
    } catch (e) {
      _logError('Deleting the saved problem report failed', e);
    }
  }

  // ---------- public node directory (map.meshcore.io; Agent 2) ----------
  /// True when the MeshSonar server's network list (synced, confirmed within 14 days) stands in for the direct
  /// map.meshcore.io download. Without it (404, never fetched, too old) the directory works exactly as before.
  bool get _networkListReplacesDirectory => services.repeaterSync?.networkUsable() ?? false;

  DirectorySnapshot? _directory;

  /// The cached public node directory (repeaters near the last drive area), or null.
  DirectorySnapshot? get directory => _directory;

  void _applyDirectory(DirectorySnapshot? s) {
    if (s == null || identical(s, _directory)) return;
    _directory = s;
    setExtraRepeaters(s.repeaters);
  }

  Future<void> _loadDirectory() async {
    final d = services.directory;
    if (d == null) return;
    try {
      final s = await d.load();
      _applyDirectory(s);
      if (s != null && d.isStale(s) && !_networkListReplacesDirectory) await refreshDirectory(); // once a day, around the last area used
    } catch (_) {}
  }

  /// Refreshes the public node directory around [lat]/[lon] (default: the last drive position, else the cached
  /// centre). Respects the directory's 24 h cache unless [force]. Never throws; offline just keeps the cache.
  Future<void> refreshDirectory({double? lat, double? lon, bool force = false}) async {
    final d = services.directory;
    if (d == null) return;
    if (lat == null || lon == null) {
      final last = _drivePings.isNotEmpty ? _drivePings.last : null;
      lat = last?.lat ?? _directory?.centerLat;
      lon = last?.lon ?? _directory?.centerLon;
    }
    if (lat == null || lon == null) return;
    if (_networkListReplacesDirectory) {
      // The server's network list already holds every repeater with a position: no 17 MB map.meshcore.io download.
      _refreshSyncedNames();
      notifyListeners();
      return;
    }
    try {
      final snap = await d.refresh(lat: lat, lon: lon, force: force);
      if (snap != null && !identical(snap, _directory)) {
        diagnostics.add('Public node map: ${snap.repeaters.length} repeaters nearby');
      }
      _applyDirectory(snap);
    } catch (e) {
      _logError('Refreshing the public node map failed', e);
    }
  }

  @override
  void dispose() {
    _radioBatteryTimer?.cancel();
    _regionRetry?.cancel();
    _savedCopyRetry?.cancel();
    retryAfterFailure = false;
    _rosterRetry?.cancel();
    _tileStore?.onOfflineChanged = null;
    _radioProof?.dismiss(); // an unanswered "Is that you?" stops waiting
    removeListener(_meshTrackSync);
    ChatWiring.controller.removeListener(_meshTrackChat);
    unawaited(_mt?.dispose());
    _lifecycle?.detach();
    _resumeBridge?.detach();
    services.repeaterSync?.removeListener(_onRepeaterSync);
    unawaited(_idle?.dispose());
    _locateGen++;
    _locateTimer?.cancel();
    _locateEnd?.cancel();
    unawaited(_locateSub?.cancel());
    unawaited(_gpsMonitor?.dispose());
    unawaited(_rawFixes.close());
    gpsHealth.dispose();
    _cancelDriveSync();
    PowerProfile.removeListener(_onPowerProfile);
    _observerTimer?.cancel();
    _pingSub?.cancel();
    _statusSub?.cancel();
    _telemetrySub?.cancel();
    unawaited(_telemetry?.dispose());
    _driveEndTimer?.cancel();
    _disposeObserver();
    unawaited(_incomingLinkSub?.cancel());
    accountSync.dispose();
    super.dispose();
  }
}

/// The radio battery reading, which tells AppState when the first listener arrives and the last one leaves, so the radio is
/// asked again only while something on screen shows it.
class RadioBatteryNotifier extends ValueNotifier<int?> {
  final void Function(bool watched) onWatched;
  int _listeners = 0;
  RadioBatteryNotifier({required this.onWatched}) : super(null);

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (_listeners++ == 0) onWatched(true);
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (_listeners > 0 && --_listeners == 0) onWatched(false);
  }
}
