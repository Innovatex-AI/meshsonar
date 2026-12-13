// The state behind the repeater admin screens. One controller per repeater screen: it owns the [RepeaterAdminSession], the
// last thing read for each tab, the health findings, and the changes made in this visit. Screens read it and call it; they
// never talk to the radio. Passwords arrive here as the person types them, go to the session's login and (only when the
// person chose "Remember passwords on this phone") the vault - nowhere else.
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../chat/db/stats_history_repository.dart';
import '../../../core/api.dart' show RadioPreset;
import '../../../radio/caps.dart';
import '../../../radio/admin_password_vault.dart';
import '../../../radio/has_connection.dart';
import '../../../radio/default_passwords.dart';
import '../../../radio/login_outcome.dart';
import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_health.dart';
import '../../../radio/repeater_settings.dart';
import '../../../radio/repeater_wire.dart';

enum AdminStage { login, connecting, ready }

/// A line of the "what happened" list on a tab.
class AdminNotice {
  final String text;
  final bool error;
  const AdminNotice(this.text, {this.error = false});
}

class RepeaterAdminController extends ChangeNotifier {
  final RepeaterAdminSession session;

  /// What the screen calls the repeater until the repeater says its own name.
  final String title;
  final bool isRoom;

  /// This region's radio preset (to compare); null when the region has none.
  final RadioPreset? regionPreset;

  /// Contact lookups on the phone's radio: name for a key prefix (hex), and the full key for a prefix (null if unknown or
  /// ambiguous).
  final String? Function(String prefixHex)? nameForPrefix;
  final String? Function(String prefixHex)? fullKeyForPrefix;

  /// Epoch seconds of the last advert the phone's radio heard from this repeater (contact `lastAdvert`), or 0 / null.
  final int? lastAdvertEpoch;
  final AdminPasswordVault? vault;

  /// Asks the radio whether it still holds a login to this node (HAS_CONNECTION). Null = this build cannot ask, so a session is
  /// never resumed (a stale one would fail with silence).
  final Future<bool> Function(String keyHex)? hasConnection;
  final DateTime Function() now;

  /// Where each successful status read is written for the dashboard sparklines (null in builds without a chat store).
  final RemoteStatsHistoryRepository? historyRepo;

  /// The new dashboard hides settings the repeater's firmware does not have (it reads its version once admin).
  final bool gateByFirmware;

  /// Auto refresh interval (never below two minutes in the app; tests shorten it).
  final Duration autoRefreshEvery;

  /// Uptime seen at the previous health check in this app run (to spot a restart in between).
  static final Map<String, int> _lastUptime = {};

  RepeaterAdminController({
    required this.session,
    required this.title,
    this.isRoom = false,
    this.regionPreset,
    this.nameForPrefix,
    this.fullKeyForPrefix,
    this.lastAdvertEpoch,
    this.vault,
    this.hasConnection,
    DateTime Function()? clock,
    this.historyRepo,
    this.gateByFirmware = false,
    this.autoRefreshEvery = const Duration(minutes: 2),
  }) : now = clock ?? DateTime.now {
    _act = session.activity.listen((v) {
      _airtime = v;
      notifyListeners();
    });
  }

  StreamSubscription<bool>? _act;
  bool _airtime = false;
  bool _disposed = false;

  /// "Using airtime": a request is on the air or waiting for its answer.
  bool get usingAirtime => _airtime;

  // ---- login
  AdminStage stage = AdminStage.login;
  String? loginError;
  bool rememberOffered = false;
  bool rememberOn = false;

  bool get isAdmin => session.isAdmin;

  // ---- data
  RepeaterSnapshot? snapshot;
  bool loadingOverview = false;
  String? overviewStep;
  Map<String, SettingValue> settings = {};
  bool loadingSettings = false;
  ({int done, int total})? settingsProgress;
  List<RepeaterNeighbour>? neighbours;
  bool loadingNeighbours = false;
  bool neighboursByStrength = false;
  List<AclEntry>? acl;
  bool loadingAcl = false;
  RepeaterRegions? regions;
  bool loadingRegions = false;
  ObserverStatus? observer;
  bool loadingObserver = false;
  List<HealthFinding> findings = const [];
  bool checkingHealth = false;
  String? healthStep;

  /// Messages per tab ('overview', 'settings', 'neighbours', 'regions', 'access').
  final Map<String, AdminNotice> notices = {};

  /// The last change made to each setting key in this visit (for "current -> new", undo and re-check).
  final Map<String, AppliedChange> lastApplied = {};

  void _notice(String tab, String? text, {bool error = true}) {
    if (text == null) {
      notices.remove(tab);
    } else {
      notices[tab] = AdminNotice(text, error: error);
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _auto?.cancel();
    unawaited(_act?.cancel());
    session.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------------ login

  Future<void> checkVault() async {
    final v = vault;
    if (v == null) return;
    rememberOffered = v.canRemember;
    rememberOn = await v.remembering();
    _changed();
  }

  /// The saved password for this repeater, if any (memory, or the secure store when remembering is on).
  Future<String?> savedPassword() async => vault?.recall(session.keyHex);

  Future<void> setRemember(bool on) async {
    await vault?.setRemember(on, knownKeys: [session.keyHex]);
    rememberOn = on;
    if (on) {
      final pw = await vault?.recall(session.keyHex);
      if (pw != null) await vault?.keep(session.keyHex, pw);
    }
    _changed();
  }

  /// What the last login attempt ended as (null before the first attempt and while one is running).
  LoginOutcome? loginOutcome;

  /// Role of the current session once logged in ("Signed in as Admin/Guest").
  bool get signedInAsGuest => session.loggedIn && !session.isAdmin;

  /// Set after an admin success with a factory password (or guest `hello`): the dashboard offers "Change it now".
  FactoryPassword? factoryPasswordInUse;

  /// Requests ahead of this login on the radio's remote queue, for the "radio is busy" state.
  int get queueAhead => session.queueAhead;
  bool get queueBusy => session.queueBusy;

  /// True when a session is still alive on the radio (resume: skip the login sheet).
  bool get resumed => stage == AdminStage.ready && _resumed;
  bool _resumed = false;
  int _loginSeq = 0;

  /// If this app run already logged in to this node and the radio still holds the connection, go straight to ready.
  /// Returns true when the session was resumed.
  Future<bool> resume() async {
    final known = AdminSessions.of(session.keyHex);
    final ask = hasConnection;
    if (known == null || ask == null || stage == AdminStage.ready) return false;
    bool held;
    try {
      held = await ask(session.keyHex);
    } catch (_) {
      held = false;
    }
    if (!held || _disposed) {
      if (!held) AdminSessions.drop(session.keyHex);
      return false;
    }
    session.adoptLogin(known);
    _resumed = true;
    stage = AdminStage.ready;
    _changed();
    unawaited(refreshOverview());
    return true;
  }

  /// Logs in. On success the password is kept for this run (and in the secure store only if remembering is on).
  Future<bool> login(String password, {bool guest = false}) async {
    stage = AdminStage.connecting;
    loginError = null;
    loginOutcome = null;
    _changed();
    final started = now();
    final seq = ++_loginSeq;
    try {
      final r = await session.login(password);
      if (seq != _loginSeq) {
        // cancelled while on the air: do not open the dashboard behind the person's back
        unawaited(session.logout());
        return false;
      }
      await vault?.keep(session.keyHex, password, guest: !r.isAdmin);
      factoryPasswordInUse = detectFactoryPassword(password);
      AdminSessions.set(session.keyHex, r);
      loginOutcome = LoginOutcome(r.isAdmin ? LoginKind.admin : LoginKind.guest);
      stage = AdminStage.ready;
      _changed();
      unawaited(refreshOverview());
      return true;
    } on AdminException catch (e) {
      if (seq != _loginSeq) return false;
      loginError = e.message;
      loginOutcome = classifyLoginError(e, waitedSecs: now().difference(started).inSeconds);
      stage = AdminStage.login;
      _changed();
      return false;
    }
  }

  /// "Log in as guest": the saved guest password, else the factory guest default. The result says which one it tried.
  Future<bool> loginAsGuest() async {
    final saved = await vault?.recall(session.keyHex, guest: true);
    return login(saved ?? factoryGuestPassword, guest: true);
  }

  void cancelLogin() {
    // the radio cannot recall a SEND_LOGIN already on the air; the sheet just stops waiting and the queue slot frees on timeout
    if (stage == AdminStage.connecting) {
      _loginSeq++;
      stage = AdminStage.login;
      loginOutcome = const LoginOutcome(LoginKind.cancelled);
      _changed();
    }
  }

  Future<void> logout() async {
    setAutoRefresh(false);
    statusAt = null;
    AdminSessions.drop(session.keyHex);
    await session.logout();
    stage = AdminStage.login;
    snapshot = null;
    settings = {};
    neighbours = null;
    acl = null;
    regions = null;
    observer = null;
    findings = const [];
    lastApplied.clear();
    _changed();
  }

  // ------------------------------------------------------------------ reads

  String _msg(Object e) => e is AdminException ? e.message : 'Something went wrong. Try again.';

  /// When the radio drops or the login is lost, go back to the login screen with the reason.
  bool _lostLink(Object e) {
    if (e is AdminException && (e.kind == AdminErrorKind.radioLost || e.kind == AdminErrorKind.notLoggedIn)) {
      stage = AdminStage.login;
      loginError = e.kind == AdminErrorKind.radioLost ? 'Your radio disconnected. Reconnect it, then log in again.' : e.message;
      return true;
    }
    return false;
  }

  /// Reads the status (and the firmware version once). [full] also reads telemetry, the clock and the identity (health check).
  Future<void> refreshOverview({bool full = false}) async {
    if (loadingOverview) return;
    loadingOverview = true;
    loadHistory();
    _notice('overview', null);
    _changed();
    try {
      final before = snapshot;
      final got = await session.readSnapshot(full: full, onStep: (s) {
        overviewStep = s;
        _changed();
      });
      // A light read (status only) keeps what earlier reads found: telemetry, the clock, name and board.
      final bi = before?.identity, gi = got.identity;
      snapshot = RepeaterSnapshot(
        stats: got.stats ?? before?.stats,
        telemetry: got.telemetry ?? before?.telemetry,
        identity: RepeaterIdentity(name: gi.name ?? bi?.name, role: gi.role ?? bi?.role, firmware: gi.firmware ?? bi?.firmware, board: gi.board ?? bi?.board),
        clock: got.clock ?? before?.clock,
        problems: got.problems,
      );
      final st = snapshot?.stats;
      if (st != null) _stamp(st);
      if (snapshot!.problems.isNotEmpty) _notice('overview', snapshot!.problems.join('\n'));
      _recomputeFindings();
    } catch (e) {
      if (!_lostLink(e)) _notice('overview', _msg(e));
    } finally {
      loadingOverview = false;
      overviewStep = null;
      _changed();
    }
  }

  // ------------------------------------------------------------------ dashboard: status, history, auto refresh

  /// When the last status read succeeded (null before the first).
  DateTime? statusAt;
  bool loadingStatus = false;

  /// The stored readings of the last 7 days (oldest first), for the sparklines.
  List<StatsPoint> history = const [];

  /// False while the app is in the background: auto refresh waits.
  bool foreground = true;

  void _stamp(RepeaterStats st) {
    statusAt = now();
    final repo = historyRepo;
    if (repo == null) return;
    try {
      repo.insert(
          session.keyHex,
          StatsPoint(
              tsMs: statusAt!.millisecondsSinceEpoch,
              batteryMv: st.battMilliVolts,
              noiseFloor: st.noiseFloorDbm,
              uptimeS: st.upTimeSecs,
              txAirS: st.airTimeSecs,
              rxAirS: st.rxAirTimeSecs,
              recv: st.packetsRecv,
              sent: st.packetsSent,
              lastRssi: st.lastRssiDbm,
              lastSnrX4: (st.lastSnrDb * 4).round(),
              errors: st.errEvents,
              queue: st.txQueueLen));
      loadHistory();
    } catch (_) {
      // history is a nicety; a database problem never breaks the dashboard
    }
  }

  void loadHistory() {
    final repo = historyRepo;
    if (repo == null) return;
    try {
      history = repo.recent(session.keyHex, nowMs: now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// Reads the status only (pull to refresh, the menu's Refresh, auto refresh). [background] marks auto refresh: when the radio is
  /// busy with anything else it is dropped at once, never queued.
  Future<void> refreshStatus({bool background = false}) async {
    if (loadingStatus || loadingOverview) return;
    loadingStatus = true;
    if (!background) _notice('overview', null);
    _changed();
    try {
      final st = await session.readStatus(background: background);
      final s = snapshot;
      snapshot = RepeaterSnapshot(stats: st, telemetry: s?.telemetry, identity: s?.identity ?? const RepeaterIdentity(), clock: s?.clock, problems: s?.problems ?? const []);
      _stamp(st);
      _recomputeFindings();
    } catch (e) {
      final quiet = e is AdminException && (e.kind == AdminErrorKind.busy || e.kind == AdminErrorKind.cancelled);
      if (!quiet && !_lostLink(e) && !background) _notice('overview', _msg(e));
    } finally {
      loadingStatus = false;
      _changed();
    }
  }

  /// Reads the telemetry block again (the Telemetry page).
  Future<void> refreshTelemetry() async {
    if (loadingTelemetry) return;
    loadingTelemetry = true;
    _notice('telemetry', null);
    _changed();
    try {
      final t = await session.readTelemetry();
      final s = snapshot;
      snapshot = RepeaterSnapshot(stats: s?.stats, telemetry: t, identity: s?.identity ?? const RepeaterIdentity(), clock: s?.clock, problems: s?.problems ?? const []);
    } catch (e) {
      if (!_lostLink(e)) _notice('telemetry', _msg(e));
    } finally {
      loadingTelemetry = false;
      _changed();
    }
  }

  bool loadingTelemetry = false;

  /// Auto refresh is OFF by default (airtime is shared). On, it asks every [autoRefreshEvery] (two minutes in the app), only while
  /// the app is in the foreground and the radio's request queue is idle.
  bool get autoRefresh => _auto != null;
  Timer? _auto;

  void setAutoRefresh(bool on) {
    _auto?.cancel();
    _auto = null;
    if (on) _auto = Timer.periodic(autoRefreshEvery, (_) => unawaited(autoTick()));
    _changed();
  }

  /// One auto refresh tick (public so tests can drive it without waiting).
  Future<void> autoTick() async {
    if (_disposed || stage != AdminStage.ready || !foreground || session.queueBusy || !session.queue.autoRefreshEnabled) return;
    await refreshStatus(background: true);
  }

  /// "Stay logged in": the login is kept when the dashboard closes (resumed within 10 minutes). Off by default.
  bool stayLoggedIn = false;

  Future<void> loadSettings({bool force = false}) async {
    if (loadingSettings || !session.isAdmin) return;
    // Skip only when every setting on the screen was read already (the health check reads a few, and that used to stop the
    // Settings page from ever reading the rest).
    if (!force && visibleSettings.every((d) => d.secret || d.getCommand == null || settings[d.key] != null)) return;
    loadingSettings = true;
    _notice('settings', null);
    _changed();
    try {
      // Only the settings this repeater's screen shows, in screen order, each shown the moment it is read.
      final only = [for (final d in visibleSettings) if (force || settings[d.key] == null) d];
      final got = await session.readSettings(
        only: only,
        onProgress: (d, t) {
          settingsProgress = (done: d, total: t);
          _changed();
        },
        onValue: (v) {
          settings = {...settings, v.def.key: v};
          _changed();
        },
        // three silent reads in a row: the repeater is gone for now; stop instead of waiting out every remaining setting
        giveUpAfterSilent: 3,
      );
      settings = {...settings, ...got};
      _recomputeFindings();
    } catch (e) {
      if (!_lostLink(e)) _notice('settings', _msg(e));
    } finally {
      loadingSettings = false;
      settingsProgress = null;
      _changed();
    }
  }

  /// A room server keeps identity and access settings; the radio and routing ones are the repeater's.
  bool _roomHas(SettingDef d) => d.group == SettingGroup.identity || d.group == SettingGroup.access || d.key == 'radio' || d.key == 'tx';

  /// Settings a screen shows for this node.
  List<SettingDef> get visibleSettings => [for (final d in repeaterSettings) if ((!isRoom || _roomHas(d)) && _hasFirmwareFor(d.key)) d];

  /// The first firmware version (major, minor) that has each setting (plan 5.3). Unknown keys exist everywhere.
  static const Map<String, (int, int)> settingMinFirmware = {
    'path.hash.mode': (1, 14),
    'loop.detect': (1, 14),
    'dutycycle': (1, 15),
    'owner.info': (1, 12),
  };

  /// The repeater's firmware (major, minor), or null while it is not known (only an admin reads it).
  (int, int)? get firmware => parseFirmwareVersion(snapshot?.identity.firmware);

  bool _hasFirmwareFor(String key) {
    if (!gateByFirmware) return true;
    final need = settingMinFirmware[key], have = firmware;
    if (need == null || have == null) return true;
    return have.$1 > need.$1 || (have.$1 == need.$1 && have.$2 >= need.$2);
  }

  /// Regions need firmware 1.10; shown when the version is not known.
  bool get hasRegions {
    final have = firmware;
    return !isRoom && (!gateByFirmware || have == null || have.$1 > 1 || have.$2 >= 10);
  }

  /// What this login lets the dashboard show.
  RemoteCaps get caps => RemoteCaps(isAdmin: session.isAdmin, fwLevel: session.firmwareLevel);

  /// Neighbours exist on repeaters (not rooms) whose protocol level is 2 or more; an unknown level shows them.
  bool get hasNeighbours => !isRoom && (session.firmwareLevel == null || session.firmwareLevel! >= 2);

  Future<void> loadNeighbours() async {
    if (loadingNeighbours) return;
    loadingNeighbours = true;
    _notice('neighbours', null);
    _changed();
    try {
      neighbours = await session.readNeighbours(order: neighboursByStrength ? 2 : 0);
      _recomputeFindings();
    } catch (e) {
      if (!_lostLink(e)) _notice('neighbours', _msg(e));
    } finally {
      loadingNeighbours = false;
      _changed();
    }
  }

  Future<void> setNeighbourOrder({required bool byStrength}) async {
    neighboursByStrength = byStrength;
    await loadNeighbours();
  }

  Future<void> loadAcl() async {
    if (loadingAcl || !session.isAdmin) return;
    loadingAcl = true;
    _notice('access', null);
    _changed();
    try {
      acl = await session.readAcl();
    } catch (e) {
      if (!_lostLink(e)) _notice('access', _msg(e));
    } finally {
      loadingAcl = false;
      _changed();
    }
  }

  Future<void> loadRegions() async {
    if (loadingRegions) return;
    loadingRegions = true;
    _notice('regions', null);
    _changed();
    try {
      if (session.isAdmin) {
        regions = await session.readRegions();
      } else {
        final names = await session.readRegionsAnon();
        regions = RepeaterRegions([for (final n in names) RepeaterRegionNode(n, 0, true)], null, null, truncated: true);
      }
    } catch (e) {
      if (!_lostLink(e)) _notice('regions', _msg(e));
    } finally {
      loadingRegions = false;
      _changed();
    }
  }

  Future<void> loadObserver() async {
    if (loadingObserver || !session.isAdmin) return;
    loadingObserver = true;
    _changed();
    try {
      observer = ObserverStatus.parse(await session.readObserverRaw());
      _recomputeFindings();
    } catch (e) {
      if (!_lostLink(e)) _notice('settings', _msg(e));
    } finally {
      loadingObserver = false;
      _changed();
    }
  }

  bool get isObserverBuild => snapshot?.identity.isObserverBuild ?? false;

  // ------------------------------------------------------------------ health

  /// The values the check reads from the settings.
  static const List<String> _healthKeys = ['radio', 'tx', 'flood.advert.interval', 'advert.interval', 'repeat', 'flood.max'];

  void _recomputeFindings() {
    final s = snapshot;
    final values = <String, String>{
      for (final e in settings.entries)
        if (e.value.ok && e.value.value != null) e.key: e.value.value!,
    };
    findings = evaluateHealth(HealthInput(
      stats: s?.stats,
      telemetry: s?.telemetry,
      clockSkewSecs: s?.clock?.skewSecs,
      settings: values,
      regionPreset: regionPreset,
      neighbourCount: neighbours?.length,
      observer: observer,
      isObserverBuild: isObserverBuild,
      boardLimits: session.boardLimits,
      previousUptimeSecs: _lastUptime[session.keyHex],
    ));
  }

  /// Reads whatever the check still needs (the few settings it looks at, the neighbour list, the observer uplink), then
  /// evaluates. Sends only reads.
  Future<void> runHealthCheck() async {
    if (checkingHealth) return;
    checkingHealth = true;
    _notice('overview', null);
    _changed();
    try {
      healthStep = 'Status';
      _changed();
      await refreshOverview(full: true);
      if (session.isAdmin) {
        healthStep = 'Settings';
        _changed();
        final missing = [for (final k in _healthKeys) if (settings[k] == null) settingFor(k)!];
        if (missing.isNotEmpty) {
          final got = await session.readSettings(only: missing);
          settings = {...settings, ...got};
        }
        healthStep = 'Neighbours';
        _changed();
        neighbours = await session.readNeighbours();
        if (isObserverBuild) {
          healthStep = 'Uplink';
          _changed();
          observer = ObserverStatus.parse(await session.readObserverRaw());
        }
      }
      _recomputeFindings();
      final up = snapshot?.stats?.upTimeSecs;
      if (up != null) _lastUptime[session.keyHex] = up;
    } catch (e) {
      if (!_lostLink(e)) _notice('overview', _msg(e));
    } finally {
      checkingHealth = false;
      healthStep = null;
      _changed();
    }
  }

  // ------------------------------------------------------------------ changes

  /// Checks a typed value and says what applying would do.
  Future<ChangePlan> plan(SettingDef def, String raw) => session.plan(def, raw);

  Future<AppliedChange> apply(ChangePlan plan, Confirmation c) async {
    final r = await session.apply(plan, c);
    _record(r);
    return r;
  }

  Future<AppliedChange> recheck(AppliedChange c) async {
    final r = await session.recheck(c);
    _record(r);
    return r;
  }

  void _record(AppliedChange r) {
    lastApplied[r.plan.def.key] = r;
    final d = r.plan.def;
    if (!d.secret && (r.outcome == ApplyOutcome.verified || r.outcome == ApplyOutcome.mismatch) && r.readBack != null) {
      settings = {...settings, d.key: SettingValue(d, ReadState.ok, r.readBack)};
    }
    if (r.outcome == ApplyOutcome.verified && d.key == 'name') {
      final s = snapshot;
      if (s != null) {
        snapshot = RepeaterSnapshot(
            stats: s.stats,
            telemetry: s.telemetry,
            identity: RepeaterIdentity(name: r.plan.next, role: s.identity.role, firmware: s.identity.firmware, board: s.identity.board),
            clock: s.clock,
            problems: s.problems);
      }
    }
    _recomputeFindings();
    _changed();
  }

  Future<ActionResult> syncClock() async {
    final r = await session.syncClock(Confirmation.yes);
    if (r.ok) {
      // `clock sync` sets the repeater's clock to the phone's: show that at once instead of asking again over the air.
      final e = now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final s = snapshot;
      snapshot = RepeaterSnapshot(stats: s?.stats, telemetry: s?.telemetry, identity: s?.identity ?? const RepeaterIdentity(), clock: ClockCheck(e, e), problems: s?.problems ?? const []);
      _recomputeFindings();
      _changed();
    }
    return r;
  }

  Future<ActionResult> sendAdvert({required bool flood}) => session.sendAdvert(flood: flood, confirmation: Confirmation.yes);

  Future<ActionResult> discoverNeighbours() => session.discoverNeighbours(Confirmation.yes);

  Future<ActionResult> reboot(String typed) async {
    final r = await session.reboot(Confirmation(acknowledged: true, typed: typed));
    _changed();
    return r;
  }

  // ---- regions / access (each returns the outcome for the screen to show)

  Future<AppliedChange> setDefaultRegion(String name) async {
    final r = await session.setDefaultRegion(name, known: regions!, confirmation: Confirmation.yes);
    if (r.outcome == ApplyOutcome.verified) unawaited(loadRegions());
    return r;
  }

  Future<AppliedChange> setRegionFlood(String name, {required bool allow, String typed = ''}) async {
    final r = await session.setRegionFlood(name, allow: allow, known: regions!, confirmation: Confirmation(acknowledged: true, typed: typed));
    unawaited(loadRegions());
    return r;
  }

  /// Proves a password by logging in again with it (a non-blank login proves the password). On success it replaces the saved one.
  Future<bool> testPassword(String password) async {
    final ok = await session.testPassword(password);
    if (ok) await vault?.keep(session.keyHex, password);
    _changed();
    return ok;
  }

  Future<AppliedChange> removeAcl(String prefixOrKey) async {
    final r = await session.removeAclEntry(prefixOrKey, confirmation: Confirmation.yes);
    unawaited(loadAcl());
    return r;
  }

  Future<AppliedChange> setAclRole(String fullKey, AclRole role, {String typed = ''}) async {
    final r = await session.setAclRole(fullKey, role, confirmation: Confirmation(acknowledged: true, typed: typed));
    unawaited(loadAcl());
    return r;
  }

  /// Display name of a key prefix from the radio's contacts.
  String? nameFor(String prefixHex) => nameForPrefix?.call(prefixHex);
}
