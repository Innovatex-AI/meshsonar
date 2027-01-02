// The state behind the repeater admin screens. One controller per repeater screen: it owns the [RepeaterAdminSession], the
// last thing read for each section, and the changes made in this visit. Screens read it and call it; they
// never talk to the radio. Passwords arrive here as the person types them, go to the session's login and (only when the
// person chose "Remember passwords on this phone") the vault - nowhere else.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show BuildContext;

import '../../../app/repeater_readings.dart';
import '../../../radio/tools/device_settings.dart' show BatteryChemistry;
import '../../../chat/db/stats_history_repository.dart';
import '../../../core/api.dart' show RadioPreset;
import '../../../core/time_format.dart' show relativeDuration;
import '../../../radio/caps.dart';
import '../../../radio/admin_password_vault.dart';
import '../../../radio/has_connection.dart';
import '../../../radio/default_passwords.dart';
import '../../../radio/login_outcome.dart';
import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_commands.dart' show tidyCommand;
import '../../../radio/repeater_cli.dart' show ReplyKind, parseReply, redactCommand;
import '../../../radio/repeater_health.dart' show ObserverStatus;
import '../../../radio/repeater_push.dart';
import '../../../radio/repeater_settings.dart';
import '../../../radio/repeater_wire.dart';

enum AdminStage { login, connecting, ready }

/// A line of the "what happened" list on a tab.
class AdminNotice {
  final String text;
  final bool error;
  const AdminNotice(this.text, {this.error = false});
}

enum NeighbourOrder {
  newest('Newest to oldest'),
  oldest('Oldest to newest'),
  strongest('Strongest to weakest'),
  weakest('Weakest to strongest');

  final String label;
  const NeighbourOrder(this.label);
}

enum CommandLineKind { sent, reply, problem }

/// One line under Commands.
class CommandLine {
  final String text;
  final CommandLineKind kind;
  final DateTime at;
  const CommandLine(this.text, this.kind, this.at);
}

/// Where a neighbor is and which page is its, as far as the phone knows.
typedef KnownPlace = ({String? key, double? lat, double? lon});

class RepeaterAdminController extends ChangeNotifier {
  final RepeaterAdminSession session;

  /// What the screen calls the repeater until the repeater says its own name.
  final String title;
  final bool isRoom;

  /// What the sentences call it.
  String get kind => isRoom ? 'room' : 'repeater';

  /// This region's radio preset (to compare); null when the region has none.
  final RadioPreset? regionPreset;

  /// Contact lookups on the phone's radio: name for a key prefix (hex), and the full key for a prefix (null if unknown or
  /// ambiguous).
  final String? Function(String prefixHex)? nameForPrefix;
  final String? Function(String prefixHex)? fullKeyForPrefix;

  /// Position and full key for a key prefix, from the radio's contacts and the network's list.
  final KnownPlace Function(String prefixHex)? placeForPrefix;

  /// The people on the phone's radio, to give access to.
  final List<({String key, String name})> people;

  /// Puts the repeater's new identity in the contacts, after its key was changed.
  final Future<void> Function(String keyHex, String name)? addContact;

  /// Texts exchanged with this repeater that an older app version kept as a chat, oldest first. They belong under Commands.
  final List<CommandLine> earlier;

  /// Epoch seconds of the last advert the phone's radio heard from this repeater (contact `lastAdvert`), or 0 / null.
  final int? lastAdvertEpoch;
  final AdminPasswordVault? vault;

  /// Asks the radio whether it still holds a login to this node (HAS_CONNECTION). Null = this build cannot ask, so a session is
  /// never resumed (a stale one would fail with silence).
  final Future<bool> Function(String keyHex)? hasConnection;
  final DateTime Function() now;

  /// Where each successful status read is written for the dashboard sparklines (null in builds without a chat store).
  final RemoteStatsHistoryRepository? historyRepo;

  /// Each battery / temperature answer goes here (shown on the repeater's MeshSonar page), and the battery type its owner picked. Null in a test host.
  final RepeaterReadings? readings;

  /// The new dashboard hides settings the repeater's firmware does not have (it reads its version once admin).
  final bool gateByFirmware;

  RepeaterAdminController({
    required this.session,
    required this.title,
    this.isRoom = false,
    this.regionPreset,
    this.nameForPrefix,
    this.fullKeyForPrefix,
    this.placeForPrefix,
    this.people = const [],
    this.addContact,
    this.earlier = const [],
    this.lastAdvertEpoch,
    this.vault,
    this.hasConnection,
    DateTime Function()? clock,
    this.historyRepo,
    this.readings,
    this.gateByFirmware = false,
    this.radioChanges,
    this.connectRadio,
  }) : now = clock ?? DateTime.now {
    _act = session.activity.listen((v) {
      _airtime = v;
      notifyListeners();
    });
    session.onTry = _onTry;
    radioDown = !session.radio.isConnected;
    radioChanges?.addListener(_onRadio);
  }

  /// Tells that the radio may have dropped or come back; null in a preview.
  final Listenable? radioChanges;

  /// Opens the app's Radios page.
  final void Function(BuildContext context)? connectRadio;

  /// The radio is not connected. The login on the repeater outlives that, so the page goes on by itself when the radio is back.
  bool radioDown = false;

  void _onRadio() {
    final down = !session.radio.isConnected;
    if (_disposed || down == radioDown) return;
    radioDown = down;
    _changed();
  }

  static const radioLost = 'Your radio disconnected. Reconnect it, then log in again.';

  StreamSubscription<bool>? _act;
  bool _airtime = false;
  Timer? _second;
  DateTime? _askedAt;

  /// Redraws the seconds while a request is out.
  void _onTry() {
    if (session.currentTry == null) {
      _second?.cancel();
      _second = null;
      _askedAt = null;
    } else {
      _askedAt ??= now();
      _second ??= Timer.periodic(const Duration(seconds: 1), (_) => _changed());
    }
    _changed();
  }

  /// What the repeater page says while it waits: "Try 2 of 3, finding a new path… 14 s".
  String? get waitingLine {
    final t = session.currentTry, at = _askedAt;
    if (t == null || at == null) return null;
    final s = now().difference(at).inSeconds;
    final what = t.number == 1 ? null : 'Try ${t.number} of ${t.of}${t.findingPath ? ', finding a new path' : ''}';
    return '${what ?? 'Waiting for an answer'}…${s > 0 ? ' $s s' : ''}';
  }
  bool _disposed = false;

  /// [waitingLine] once the wait is longer than usual, for the pages where a spinner alone could look stuck.
  String? get slowLine => _askedAt != null && now().difference(_askedAt!).inSeconds >= 5 ? waitingLine : null;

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
  Map<String, SettingValue> settings = {};
  List<RepeaterNeighbour>? neighbours;
  NeighbourOrder neighbourOrder = NeighbourOrder.newest;
  List<AclEntry>? acl;
  RepeaterRegions? regions;

  /// Name, firmware and owner note, as a guest may read them (one request).
  OwnerInfo? about;
  ObserverStatus? observer;

  /// Why the last pull of a section failed, by pull id ('status', 'telemetry', 'neighbours', 'radio', 'regions', 'access', ...).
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
    radioChanges?.removeListener(_onRadio);
    unawaited(_act?.cancel());
    _second?.cancel();
    session
      ..onTry = null
      ..cancelRequest(_left);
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
    session.adoptLogin(known, password: AdminSessions.passwordOf(session.keyHex));
    final ck = session.loginClock;
    if (ck != null && snapshot?.clock == null) _setSnapshot(clock: ck);
    _resumed = true;
    stage = AdminStage.ready;
    _changed();
    // Nothing is asked of the repeater on resume (official MeshCore app since v1.20, MeshCore One): the person taps Request status.
    return true;
  }

  /// Logs in. On success the password is kept for this run (and in the secure store only if remembering is on).
  /// [once]: only along the path the radio has now.
  Future<bool> login(String password, {bool once = false}) async {
    stage = AdminStage.connecting;
    loginError = null;
    loginOutcome = null;
    _changed();
    final started = now();
    final seq = ++_loginSeq;
    try {
      final r = await session.login(password, once: once);
      if (seq != _loginSeq) {
        // cancelled while on the air: do not open the dashboard behind the person's back
        unawaited(session.logout());
        return false;
      }
      await vault?.keep(session.keyHex, password, guest: !r.isAdmin);
      factoryPasswordInUse = r.isAdmin ? detectFactoryPassword(password) : null;
      AdminSessions.set(session.keyHex, r, password: password, at: now(), radioKey: session.selfKey);
      loginOutcome = LoginOutcome(r.isAdmin ? LoginKind.admin : LoginKind.guest);
      // The clock comes free with the login reply; nothing else is asked until the person taps something (official app v1.20:
      // "status no longer fetched automatically after login, to save airtime"; MeshCore One does the same).
      final ck = session.loginClock;
      if (ck != null) snapshot = RepeaterSnapshot(stats: null, telemetry: null, identity: const RepeaterIdentity(), clock: ck, problems: const []);
      stage = AdminStage.ready;
      _changed();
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

  void cancelLogin() {
    // the radio cannot recall a SEND_LOGIN already on the air; the app stops waiting and sends no further try
    if (stage == AdminStage.connecting) {
      _loginSeq++;
      session.cancelRequest();
      stage = AdminStage.login;
      loginOutcome = const LoginOutcome(LoginKind.cancelled);
      _changed();
    }
  }

  Future<void> logout() async {
    _endPulls();
    AdminSessions.drop(session.keyHex);
    await session.logout();
    stage = AdminStage.login;
    snapshot = null;
    settings = {};
    neighbours = null;
    acl = null;
    push = null;
    pushMissing = false;
    regions = null;
    regionsUnsaved = false;
    defaultRegion = null;
    about = null;
    observer = null;
    lastApplied.clear();
    _changed();
  }

  // ------------------------------------------------------------------ reads
  //
  // Every read below is a pull: it runs only because the person tapped its Pull button (or changed something it lists). Nothing
  // is asked of the repeater on login, when a page opens, on a timer or in the background, as in the official MeshCore app.
  // The repeater answers one request at a time, so pulls tapped while one is running wait their turn, in the order tapped.

  /// The pulls asked for and not finished: the first is running, the rest wait.
  final List<String> _pulls = [];
  final Map<String, Future<void>> _running = {};
  Future<void> _tail = Future.value();

  /// Goes up when the login ends: what still waits, or answers late, belongs to the old login and is dropped.
  int _visit = 0;

  /// When each pull last succeeded, by id.
  final Map<String, DateTime> pulledAt = {};

  bool isPending(String id) => _pulls.contains(id);
  bool isPulling(String id) => _pulls.isNotEmpty && _pulls.first == id;
  bool get pulling => _pulls.isNotEmpty;

  /// Marks the run of each pull that is still wanted.
  final Map<String, Object> _wanted = {};

  /// Stops a pull: the one on the air stops waiting, one in line leaves it.
  void cancelPull(String id) {
    if (!isPending(id)) return;
    final running = isPulling(id);
    _wanted.remove(id);
    _pulls.remove(id);
    _running.remove(id);
    if (running) session.cancelRequest();
    _changed();
  }

  /// Runs [read] when it is its turn, then [store] with the answer. A second tap while it runs or waits does nothing more.
  Future<void> _pull<T>(String id, Future<T> Function() read, void Function(T value) store) {
    final already = _running[id];
    if (already != null) return already;
    _pulls.add(id);
    final run_ = _wanted[id] = Object();
    bool wanted() => identical(_wanted[id], run_);
    _notice(id, null);
    _changed();
    final visit = _visit;
    final before = _tail;
    Future<void> run() async {
      await before;
      try {
        if (_disposed || visit != _visit || !wanted() || stage != AdminStage.ready) return;
        _changed();
        final v = await read();
        if (_disposed || visit != _visit || !wanted()) return;
        store(v);
        pulledAt[id] = now();
      } catch (e) {
        final quiet = e is AdminException && e.kind == AdminErrorKind.cancelled;
        if (!quiet && visit == _visit && wanted() && !_lostLink(e)) _notice(id, _msg(e));
      } finally {
        if (visit == _visit && wanted()) {
          _wanted.remove(id);
          _pulls.remove(id);
          _running.remove(id);
        }
        _changed();
      }
    }

    return _tail = _running[id] = run();
  }

  static const _left = 'No answer yet when you left the page.';

  void _endPulls() {
    _visit++;
    session.cancelRequest(_left);
    _wanted.clear();
    _pulls.clear();
    _running.clear();
    pulledAt.clear();
    notices.clear();
  }

  String _msg(Object e) => e is AdminException ? e.message : 'Something went wrong. Try again.';

  /// When the radio drops or the login is lost, go back to the login screen with the reason.
  bool _lostLink(Object e) {
    if (e is AdminException && (e.kind == AdminErrorKind.radioLost || e.kind == AdminErrorKind.notLoggedIn)) {
      _endPulls();
      stage = AdminStage.login;
      radioDown = !session.radio.isConnected;
      loginError = e.kind == AdminErrorKind.radioLost ? radioLost : e.message;
      return true;
    }
    return false;
  }

  void _setSnapshot({RepeaterStats? stats, RepeaterTelemetry? telemetry, RepeaterIdentity? identity, ClockCheck? clock}) {
    final s = snapshot;
    snapshot = RepeaterSnapshot(
      stats: stats ?? s?.stats,
      telemetry: telemetry ?? s?.telemetry,
      identity: identity ?? s?.identity ?? const RepeaterIdentity(),
      clock: clock ?? s?.clock,
      problems: s?.problems ?? const [],
    );
  }

  /// When the last status read succeeded (null before the first).
  DateTime? get statusAt => pulledAt['status'];
  bool get loadingStatus => isPending('status');

  /// The stored readings of the last 7 days (oldest first). Kept on the phone only; no screen reads it any more.
  List<StatsPoint> history = const [];

  /// False while the app is in the background.
  bool foreground = true;

  void _stamp(RepeaterStats st, DateTime at) {
    final repo = historyRepo;
    if (repo == null) return;
    try {
      repo.insert(
          session.keyHex,
          StatsPoint(
              tsMs: at.millisecondsSinceEpoch,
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
      // history is a nicety; a database problem never breaks the page
    }
  }

  void loadHistory() {
    final repo = historyRepo;
    if (repo == null) return;
    try {
      history = repo.recent(session.keyHex, nowMs: now().millisecondsSinceEpoch);
    } catch (_) {}
  }

  /// The Status card: one GET_STATUS request (guests may ask too).
  Future<void> refreshStatus() => _pull('status', session.readStatus, (st) {
        final at = now();
        _setSnapshot(stats: st);
        _stamp(st, at);
        unawaited(readings?.add(session.keyHex, at, volts: st.battMilliVolts / 1000));
      });

  /// The Telemetry card: one telemetry request.
  Future<void> refreshTelemetry() => _pull('telemetry', session.readTelemetry, (t) {
        _setSnapshot(telemetry: t);
        unawaited(readings?.add(session.keyHex, now(), volts: t.voltageV, tempC: t.temperatureC));
      });

  bool get loadingTelemetry => isPending('telemetry');
  DateTime? get telemetryAt => pulledAt['telemetry'];

  BatteryChemistry get batteryType => readings?.typeOf(session.keyHex) ?? BatteryChemistry.liIon;

  Future<void> setBatteryType(BatteryChemistry type) async {
    final t = snapshot?.telemetry, at = telemetryAt;
    final sent = readings?.setType(session.keyHex, type, last: t == null || at == null ? null : (at: at, volts: t.voltageV, tempC: t.temperatureC));
    _changed();
    await sent;
  }


  // ---- settings: one pull per setting (the official app reads per screen, never all)

  /// Settings that are read together.
  static const Map<String, List<String>> settingSections = {
    'position': ['lat', 'lon'],
  };

  /// Settings with a place of their own on the Settings tab or one of its pages; the rest are under More settings.
  static const Set<String> _placed = {'name', 'owner.info', 'radio', 'lat', 'lon', 'advert.interval', 'flood.advert.interval', 'path.hash.mode', 'repeat'};

  /// The settings of one section, in screen order; 'advanced' is every setting without a section of its own. Secrets are never
  /// read, and the read-only switch of a room is under Passwords and access.
  List<SettingDef> section(String id) {
    final readable = [
      for (final d in visibleSettings)
        if (!d.secret && d.getCommand != null && d.group != SettingGroup.access) d,
    ];
    if (id == 'advanced') {
      return [for (final d in readable) if (!_placed.contains(d.key)) d];
    }
    return [for (final d in readable) if (settingSections[id]!.contains(d.key)) d];
  }

  /// Pull on a section: reads each of its settings, showing each as it arrives.
  Future<void> loadSection(String id) => _pull(
      id,
      () => session.readSettings(
            only: section(id),
            onValue: (v) {
              settings = {...settings, v.def.key: v};
              _changed();
            },
            // each read has had all its tries by then: stop instead of waiting out the rest
            giveUpAfterSilent: 1,
          ),
      (_) {});

  /// Pull on one setting (Advanced, or one that did not answer).
  Future<void> loadSetting(SettingDef d) async {
    if (!session.isAdmin || d.secret || d.getCommand == null) return;
    await _pull('setting:${d.key}', () => session.readSetting(d), (v) {
      settings = {...settings, d.key: v};
      if (v.state == ReadState.silent) throw const AdminException(AdminErrorKind.silent, 'No answer. It may be off, busy or out of reach.');
      if (v.state == ReadState.unsupported) throw const AdminException(AdminErrorKind.refused, 'Its firmware does not have this.');
      if (v.state == ReadState.error) throw const AdminException(AdminErrorKind.radio, 'Its answer could not be read.');
    });
  }

  /// The repeater's firmware version line (`ver`).
  Future<void> loadFirmware() => _pull('firmware', session.readFirmware, (fw) {
        final i = snapshot?.identity;
        _setSnapshot(identity: RepeaterIdentity(name: i?.name, role: i?.role, firmware: fw ?? i?.firmware, board: i?.board));
        if (fw == null) throw const AdminException(AdminErrorKind.silent, 'No answer. Try again.');
      });

  /// What a guest may read about the repeater: name, firmware, owner note.
  Future<void> loadAbout() => _pull('about', session.readOwner, (o) => about = o);

  /// A room server keeps identity and access settings; the radio and routing ones are the repeater's.
  bool _roomHas(SettingDef d) => d.group == SettingGroup.identity || d.group == SettingGroup.access || d.key == 'radio' || d.key == 'tx';

  /// Settings a screen shows for this node.
  List<SettingDef> get visibleSettings => [
        for (final d in repeaterSettings)
          if ((!isRoom || _roomHas(d)) && _hasFirmwareFor(d.key) && !(d.key == 'af' && !_oldDutyCycle)) d,
      ];

  /// The airtime factor and the duty cycle are one setting: `af` is what firmware before 1.15 calls it, shown under the
  /// duty cycle once the repeater says that it does not have that one.
  bool get _oldDutyCycle => !gateByFirmware || !_hasFirmwareFor('dutycycle') || settings['dutycycle']?.state == ReadState.unsupported;

  /// The first firmware version (major, minor) that has each setting. Unknown keys exist everywhere.
  static const Map<String, (int, int)> settingMinFirmware = {
    'path.hash.mode': (1, 14),
    'loop.detect': (1, 14),
    'dutycycle': (1, 15),
    'owner.info': (1, 12),
    'advert.loc': (1, 19),
    'ro.password': (1, 19),
  };

  /// The repeater's firmware (major, minor), or null while it is not known (read only when the person asks).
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

  /// What this login lets the page show.
  RemoteCaps get caps => RemoteCaps(isAdmin: session.isAdmin, fwLevel: session.firmwareLevel);

  /// Neighbours exist on repeaters (not rooms) whose protocol level is 2 or more; an unknown level shows them.
  bool get hasNeighbours => !isRoom && (session.firmwareLevel == null || session.firmwareLevel! >= 2);

  /// The Neighbors card. Newest / Strongest only sorts what is already on the phone.
  Future<void> loadNeighbours() => _pull('neighbours', () => session.readNeighbours(order: 0), (l) => neighbours = l);

  /// Takes one repeater off its neighbor list; it comes back when it is heard again.
  Future<ConsoleResult> removeNeighbour(RepeaterNeighbour n) async {
    final r = await session.console('neighbor.remove ${n.prefixHex}', confirmed: true);
    if (r is ConsoleReply && parseReply(r.text).kind != ReplyKind.error && parseReply(r.text).kind != ReplyKind.unsupported) {
      neighbours = [for (final x in neighbours ?? const <RepeaterNeighbour>[]) if (x.prefixHex != n.prefixHex) x];
      _changed();
    } else if (r is ConsoleRefused && r.sent) {
      // Only the answer may be lost: the list must show what the repeater has now.
      try {
        final now = await session.readNeighbours(order: 0);
        neighbours = now;
        _changed();
        return now.any((x) => x.prefixHex == n.prefixHex) ? const ConsoleRefused('No answer, and it is still on the list. Try again.', sent: true) : const ConsoleReply('OK');
      } on AdminException {
        return r;
      }
    }
    return r;
  }

  bool get loadingNeighbours => isPending('neighbours');

  /// Takes every repeater off its neighbor list, one command each. How many it confirmed.
  Future<int> removeAllNeighbours() async {
    var n = 0;
    for (final x in [...?neighbours]) {
      final r = await removeNeighbour(x);
      if (r is ConsoleRefused) break;
      n++;
    }
    return n;
  }

  /// The neighbour list in the chosen order.
  List<RepeaterNeighbour>? get sortedNeighbours {
    final l = neighbours;
    if (l == null) return null;
    return [...l]..sort((a, b) => switch (neighbourOrder) {
          NeighbourOrder.newest => a.secondsAgo.compareTo(b.secondsAgo),
          NeighbourOrder.oldest => b.secondsAgo.compareTo(a.secondsAgo),
          NeighbourOrder.strongest => b.snrDb.compareTo(a.snrDb),
          NeighbourOrder.weakest => a.snrDb.compareTo(b.snrDb),
        });
  }

  void setNeighbourOrder(NeighbourOrder order) {
    neighbourOrder = order;
    _changed();
  }

  Future<void> loadAcl() async {
    if (!session.isAdmin) return;
    await _pull('access', session.readAcl, (l) => acl = l);
  }

  bool get loadingAcl => isPending('access');

  Future<void> loadRegions() => _pull('regions', () async {
        if (session.isAdmin) {
          return session.readRegions(onNodes: (r) {
            if (_disposed || regions != null) return;
            regions = r;
            _changed();
          });
        }
        final names = await session.readRegionsAnon();
        return RepeaterRegions([for (final n in names) RepeaterRegionNode(n, 0, true)], null, truncated: true);
      }, (r) {
        regions = r;
        regionsUnsaved = false;
      });
  bool get loadingRegions => isPending('regions');

  /// Regions were changed and the repeater forgets that at a reboot until they are saved.
  bool regionsUnsaved = false;

  Future<ActionResult> editRegion(RegionEdit edit, [String name = '']) => _keepReason('regions', () => _editRegionNow(edit, name));

  Future<ActionResult> _editRegionNow(RegionEdit edit, String name) async {
    final had = regions, nodes = had?.nodes ?? const <RepeaterRegionNode>[];
    void show(List<RepeaterRegionNode> now, bool truncated) {
      regions = RepeaterRegions(now, had?.defaultScope, truncated: truncated);
      regionsUnsaved = edit != RegionEdit.save;
      _changed();
    }

    try {
      final r = await session.editRegion(edit, name);
      if (r.ok) {
        show(
            switch (edit) {
              RegionEdit.put => [for (final n in nodes) if (n.name != name) n, RepeaterRegionNode(name, 1, true)],
              RegionEdit.remove => [for (final n in nodes) if (n.name != name) n],
              RegionEdit.allowFlood || RegionEdit.denyFlood => [for (final n in nodes) n.name == name ? RepeaterRegionNode(n.name, n.depth, edit == RegionEdit.allowFlood) : n],
              RegionEdit.save => nodes,
            },
            had?.truncated ?? false);
      }
      return r;
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) rethrow;
      if (edit == RegionEdit.save) return const ActionResult(false, 'No answer. Save again to be sure.');
      // Only the answer may be lost: the list must show what the repeater has now.
      final (now, truncated) = await session.readRegionNodes();
      final node = now.where((n) => n.name == name).firstOrNull;
      final done = switch (edit) {
        RegionEdit.put => node != null,
        RegionEdit.remove => node == null,
        RegionEdit.allowFlood => node?.floodAllowed == true,
        _ => node?.floodAllowed == false,
      };
      if (!done) return const ActionResult(false, 'No answer, and nothing changed. Try again.');
      show(now, truncated);
      return const ActionResult(true, 'OK');
    }
  }

  /// The region its own adverts carry, once read or set; '' = none.
  String? defaultRegion;

  Future<void> loadDefaultRegion() => _pull('default-region', session.readDefaultRegion, (v) => defaultRegion = v ?? '');

  Future<ActionResult> setDefaultRegion(String name) => _keepReason('default-region', () => _setDefaultRegionNow(name));

  Future<ActionResult> _setDefaultRegionNow(String name) async {
    final r = await session.writeDefaultRegion(name);
    if (r.ok) {
      defaultRegion = name;
      final had = regions;
      if (had != null) {
        // It makes the region when it has none by that name.
        final nodes = [...had.nodes, if (name.isNotEmpty && !had.nodes.any((n) => n.name == name)) RepeaterRegionNode(name, 1, true)];
        regions = RepeaterRegions(nodes, name.isEmpty ? null : name, truncated: had.truncated);
      }
      _changed();
    }
    return r;
  }

  /// Its stats push settings, once read; [pushMissing] when its firmware does not know them.
  PushSettings? push;
  bool pushMissing = false;
  bool get loadingPush => isPending('push');

  Future<String> _pushLine(String command) async {
    switch (await session.console(command)) {
      case ConsoleReply(:final text):
        return text;
      case ConsoleRefused(:final reason, :final sent):
        throw AdminException(sent ? AdminErrorKind.silent : AdminErrorKind.refused, reason);
      case ConsoleAsk(:final consequence):
        throw AdminException(AdminErrorKind.refused, consequence);
    }
  }

  Future<void> loadPush() async {
    if (!session.isAdmin) return;
    await _pull('push', () => _pushLine('get push'), (t) {
      push = PushSettings.parse(t);
      pushMissing = push == null;
    });
  }

  /// Sends what changed, one command at a time. Each answer is the whole state, so what was taken is kept when a later one fails.
  Future<ActionResult> savePush(PushSettings next, {String hops = ''}) => _keepReason('push', () async {
        final from = push;
        if (from == null) return const ActionResult(false, 'Load its settings first.');
        for (final line in from.changesTo(next, hops: hops)) {
          final t = await _pushLine(line), now = PushSettings.parse(t);
          if (now == null) return ActionResult(false, 'The $kind refused it: $t');
          push = now;
          _changed();
        }
        return const ActionResult(true, 'Saved.');
      });

  Future<ActionResult> sendPushNow() => _keepReason('push', () async {
        final t = await _pushLine('push now');
        if (t.startsWith('OK')) return const ActionResult(true, 'Sending its stats.');
        return ActionResult(
            false,
            t.contains('10 minutes')
                ? 'It sent them in the last 10 minutes. Try again later.'
                : (t.contains('clock') ? 'Its clock is not set. Sync it first.' : 'The $kind refused it: $t'));
      });

  Future<void> loadObserver() async {
    if (!session.isAdmin) return;
    await _pull('observer', session.readObserverRaw, (raw) => observer = ObserverStatus.parse(raw));
  }

  bool get isObserverBuild => snapshot?.identity.isObserverBuild ?? false;

  /// Its position as last read or set in this visit; null when not read, or never set.
  KnownPlace? get position {
    final lat = double.tryParse(settings['lat']?.value ?? ''), lon = double.tryParse(settings['lon']?.value ?? '');
    return lat == null || lon == null || (lat == 0 && lon == 0) ? null : (key: session.keyHex, lat: lat, lon: lon);
  }

  // ------------------------------------------------------------------ commands

  /// What was sent and answered in this app run, by repeater, so it is still there after a second login.
  static final Map<String, List<CommandLine>> _commandLogs = {};
  List<CommandLine> get commandLog => _commandLogs[session.keyHex] ??= [];

  bool commandRunning = false;

  /// The repeaters whose [earlier] texts were cleared off the page in this app run.
  static final Set<String> _earlierCleared = {};
  List<CommandLine> get earlierLines => _earlierCleared.contains(session.keyHex) ? const [] : earlier;

  void clearCommandLog() {
    commandLog.clear();
    _earlierCleared.add(session.keyHex);
    _changed();
  }

  /// The last command never went out, so the page puts it back in the line to correct or send again.
  bool commandUnsent = false;

  /// Sends a typed command and logs it, then its answer. Returns the question to ask first when it needs one and is not [confirmed].
  Future<String?> runCommand(String line, {bool confirmed = false}) async {
    if (commandRunning) return null;
    final c = tidyCommand(line);
    void log(String text, CommandLineKind kind) {
      commandLog.add(CommandLine(text, kind, now()));
      if (commandLog.length > 200) commandLog.removeAt(0);
    }

    final visit = _visit;
    commandUnsent = false;
    final first = session.consoleCheck(c, confirmed: confirmed);
    if (first is ConsoleAsk) return first.consequence;
    log(redactCommand(c), CommandLineKind.sent);
    commandRunning = true;
    _changed();
    try {
      final r = first ?? await session.console(c, confirmed: confirmed);
      switch (r) {
        case ConsoleReply(:final text):
          await _tookEffect(c, text);
          final secret = text.startsWith('password now:');
          log(text.isEmpty ? 'No text in the answer.' : (secret ? 'Password changed.' : _readable(text)), CommandLineKind.reply);
        case ConsoleRefused(:final reason, :final sent):
          commandUnsent = !sent;
          log(reason, CommandLineKind.problem);
        case ConsoleAsk():
      }
    } catch (e) {
      commandUnsent = true;
      if (visit == _visit) log(_msg(e), CommandLineKind.problem);
    } finally {
      commandRunning = false;
      _changed();
    }
    return null;
  }

  /// An answer as people read it: without the "> " a repeater puts before a value, and its neighbors by name with how long ago and how strong
  /// (it sends KEY:SECONDS:SNR×4).
  String _readable(String text) {
    final t = text.startsWith('> ') ? text.substring(2) : text;
    return t.split('\n').map((l) {
      final m = RegExp(r'^([0-9A-Fa-f]{8}):(\d+):(-?\d+)$').firstMatch(l.trim());
      if (m == null) return l;
      final snr = int.parse(m[3]!) / 4;
      return '${nameFor(m[1]!.toLowerCase()) ?? m[1]} · heard ${relativeDuration(Duration(seconds: int.parse(m[2]!)))} · ${snr >= 0 ? '+' : ''}${snr.toStringAsFixed(1)} dB';
    }).join('\n');
  }

  /// A change made by command shows on the other tabs too, and a new admin password is the one the next login uses.
  Future<void> _tookEffect(String command, String reply) async {
    if (command.startsWith('password ') && reply.startsWith('password now:')) {
      final pw = command.substring('password '.length);
      session.passwordChanged(pw);
      await vault?.keep(session.keyHex, pw);
      factoryPasswordInUse = detectFactoryPassword(pw);
      return;
    }
    final set = RegExp(r'^set (\S+) (.+)$').firstMatch(command);
    final d = set == null ? null : settingFor(set[1]!);
    if (d == null || d.secret || !parseReply(reply).isOk) return;
    settings = {...settings, d.key: SettingValue(d, ReadState.ok, d.normalize(set![2]!))};
  }

  // ------------------------------------------------------------------ changes

  /// Checks a typed value and says what applying would do.
  Future<ChangePlan> plan(SettingDef def, String raw, {bool read = true}) {
    final v = settings[def.key];
    return session.plan(def, raw, known: v != null && v.ok ? v.value : null, read: read);
  }

  /// The check mark beside a setting: sends it as it stands and says how it went. Nothing is asked first.
  /// Runs a save. When it failed, the reason stays at [id] until it is read or saved again, because the field still shows what was typed.
  /// [check]: how the person finds out what the repeater has when the radio dropped before the answer.
  Future<ActionResult> _keepReason(String id, Future<ActionResult> Function() run, {String check = 'Refresh to see what it has.'}) async {
    final visit = _visit;
    _notice(id, null);
    ActionResult r;
    try {
      r = await run();
    } on AdminException catch (e) {
      r = ActionResult(false, e.kind == AdminErrorKind.radioLost ? 'Your radio disconnected before the $kind answered. $check' : e.message);
    }
    if (!r.ok && !_disposed && visit == _visit) _notice(id, r.message);
    _changed();
    return r;
  }

  Future<ActionResult> save(SettingDef def, String raw) => _keepReason('setting:${def.key}', () => _saveNow(def, raw),
      check: def.secret ? 'It has the old password or the new one.' : 'Refresh to see what it has.');

  Future<ActionResult> _saveNow(SettingDef def, String raw) async {
    final p = await plan(def, raw, read: false);
    final r = await apply(p, Confirmation(acknowledged: true, typed: p.typedPhrase ?? ''));
    return switch (r.outcome) {
      ApplyOutcome.verified => ActionResult(true, session.pendingReboot.contains(def.key) ? 'Saved. Reboot it to use the change.' : 'Saved.'),
      // A password cannot be read, and the same one twice does no harm.
      ApplyOutcome.unverified when def.secret => const ActionResult(false, 'No answer. It has the old password or the new one. Save again to be sure.'),
      ApplyOutcome.unverified => const ActionResult(false, 'It did not confirm the change. Refresh to see what it has.'),
      ApplyOutcome.notApplied => const ActionResult(false, 'No answer, and nothing changed. Try again.'),
      ApplyOutcome.rejected => ActionResult(false, 'The $kind refused it: ${r.replyText ?? 'error'}'),
      ApplyOutcome.mismatch => ActionResult(false, 'The $kind reports a different value. Refresh to see it.'),
    };
  }

  Future<AppliedChange> apply(ChangePlan plan, Confirmation c) async {
    final r = await session.apply(plan, c);
    if (plan.def.key == 'password' && r.outcome == ApplyOutcome.verified) {
      // The next login must use the new password, not the one just replaced.
      session.passwordChanged(plan.next);
      await vault?.keep(session.keyHex, plan.next);
      factoryPasswordInUse = detectFactoryPassword(plan.next);
    }
    _record(r);
    return r;
  }

  /// Latitude, then longitude: MeshCore has one command for each. Stops at the first the repeater did not confirm, and says why.
  Future<ActionResult> setPosition(double lat, double lon) => _keepReason('position', () async {
    final why = await _setPositionNow(lat, lon);
    return ActionResult(why == null, why ?? 'Position saved. Others see it after the next advert.');
  }, check: 'Get the position from the repeater to see what it has.');

  Future<String?> _setPositionNow(double lat, double lon) async {
    for (final (key, v) in [('lat', lat), ('lon', lon)]) {
      final p = await plan(settingFor(key)!, v.toStringAsFixed(5), read: false);
      if (p.noChange) continue;
      final r = await apply(p, Confirmation.yes);
      if (r.outcome != ApplyOutcome.verified) {
        return key == 'lat' ? 'The repeater did not confirm it. Get the position from the repeater to see what it has.' : 'Only the latitude was confirmed. Set the longitude again.';
      }
    }
    return null;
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
    _changed();
  }

  Future<ActionResult> syncClock() => _clockSet(session.syncClock(Confirmation.yes));

  /// For a clock that is ahead: a restart that clears it, then the sync.
  Future<ActionResult> setClockBack() => _clockSet(session.setClockBack(const Confirmation(acknowledged: true, typed: 'REBOOT')));

  Future<ActionResult> _clockSet(Future<ActionResult> done) async {
    final r = await done;
    if (r.ok) {
      // `clock sync` sets the repeater's clock to the phone's: show that at once instead of asking again over the air.
      final e = now().toUtc().millisecondsSinceEpoch ~/ 1000;
      final s = snapshot;
      snapshot = RepeaterSnapshot(stats: s?.stats, telemetry: s?.telemetry, identity: s?.identity ?? const RepeaterIdentity(), clock: ClockCheck(e, e), problems: s?.problems ?? const []);
      _changed();
    }
    return r;
  }

  Future<ActionResult> sendAdvert({required bool flood}) => session.sendAdvert(flood: flood, confirmation: Confirmation.yes);

  Future<ActionResult> discoverNeighbours() => session.discoverNeighbours(Confirmation.yes);

  Future<ActionResult> setIdentity(String privateKeyHex) =>
      _keepReason('identity', () => session.setIdentity(privateKeyHex), check: 'It may have the new key now. Keep the keys and save again to be sure.');

  Future<ActionResult> reboot(String typed) async {
    final r = await session.reboot(Confirmation(acknowledged: true, typed: typed));
    _changed();
    return r;
  }

  // ---- access (each returns the outcome for the screen to show)

  Future<AppliedChange> setAclRole(String keyOrPrefix, AclRole role) async {
    final r = role == AclRole.guest
        ? await session.removeAclEntry(keyOrPrefix, known: acl, confirmation: Confirmation.yes)
        : await session.setAclRole(keyOrPrefix, role, known: acl, confirmation: const Confirmation(acknowledged: true, typed: 'GRANT ADMIN'));
    if (r.outcome == ApplyOutcome.verified) {
      final p = keyOrPrefix.toLowerCase().substring(0, 12), l = acl ?? const <AclEntry>[];
      final entry = role == AclRole.guest ? null : AclEntry(p, role);
      acl = [for (final e in l) if (e.prefixHex != p) e else ?entry, if (!l.any((e) => e.prefixHex == p)) ?entry];
      _changed();
    }
    return r;
  }

  /// Its key was changed: after the reboot it is a new contact, so that one is made now.
  void identityChanged(String publicKeyHex) => unawaited(addContact?.call(publicKeyHex, name).catchError((Object _) {}));

  /// It restarted with a new key: nothing answers at this one anymore, so the pages close and the login says where it went.
  void oldKeyGone() {
    _endPulls();
    stage = AdminStage.login;
    loginError = 'It has a new key now. Log in from its new contact.';
    _changed();
  }

  /// What the pages call the repeater.
  String get name => snapshot?.identity.name ?? (settings['name']?.value?.isNotEmpty == true ? settings['name']!.value! : title);

  /// Display name of a key prefix from the radio's contacts.
  String? nameFor(String prefixHex) => nameForPrefix?.call(prefixHex);
}
