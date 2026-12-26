// Status checks of the person's own repeaters (My repeaters, Andy 2026-12-24): "Check all" now, or once a day when they turn that on.
//
// One check is one STATUS_REQ through the person's own radio, to a repeater they claimed: battery, uptime, "it answered". When it answers, one
// telemetry request follows for the temperature (the status has none), never repeated: silence there costs the temperature, not the check. A repeater knows its
// admins by key, so no login is needed first; only when it stays silent and the password is on the phone, one login and one more request follow.
// By hand, a repeater with no saved route, or silent along it, then gets one normal MeshCore flood request, as after the official app's Reset path:
// the radio learns the route from the answer, and with no answer the old route goes back. What never happens here: a contact added, a setting
// written, or anything asked of a repeater the person did not claim (Find route asks the one it was opened for).
//
// Once a day: only while the app is in front, the radio is connected and no drive runs; only along saved routes, never a flood, no route changed;
// not one read in the last 24 hours, whoever read it on this phone; after [maxMisses] silent days it stops asking until a check by hand is answered.
// Batteries go the way of every reading (lib/app/repeater_readings.dart, "Share with MeshSonar").
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../radio/claim_radio.dart' show RemoteLogin;
import '../radio/inbound.dart' show RadioContact;
import '../radio/repeater_admin.dart';
import '../radio/repeater_wire.dart' show RepeaterStats;

/// Why a repeater has no figures from its last check.
enum CheckOutcome {
  answered,

  /// Asked, and nothing came back.
  noAnswer,

  /// No saved route (the once-a-day check, which never floods).
  noRoute,

  /// The radio does not hold it as a contact: not asked, because that would add one.
  notContact,

  /// This radio has to sign in first: the password on the phone is no longer right, or there is none and it never answered this radio.
  signIn,
}

class RepeaterCheck {
  final DateTime at;
  final CheckOutcome outcome;
  final double? volts;
  final int? uptimeSecs;

  /// The board's own temperature, or its sensor's; null when it did not say.
  final double? tempC;

  /// Silent checks in a row.
  final int misses;
  const RepeaterCheck(this.at, this.outcome, {this.volts, this.uptimeSecs, this.tempC, this.misses = 0});

  Map<String, Object?> toJson() => {
        'at': at.toUtc().toIso8601String(),
        'outcome': outcome.name,
        if (volts != null) 'volts': volts,
        if (uptimeSecs != null) 'uptime': uptimeSecs,
        if (tempC != null) 'temp': tempC,
        if (misses > 0) 'misses': misses,
      };

  static RepeaterCheck? tryParse(Object? j) {
    if (j is! Map) return null;
    final at = j['at'] is String ? DateTime.tryParse(j['at'] as String) : null;
    final o = CheckOutcome.values.where((v) => v.name == j['outcome']).firstOrNull;
    if (at == null || o == null) return null;
    final v = j['volts'], u = j['uptime'], m = j['misses'], t = j['temp'];
    return RepeaterCheck(at.toUtc(), o, volts: v is num ? v.toDouble() : null, uptimeSecs: u is int ? u : null, tempC: t is num ? t.toDouble() : null, misses: m is int ? m : 0);
  }
}

/// The connected radio as a check needs it; null when there is none that can ask repeaters.
abstract class CheckRadio {
  /// The radio's own contacts (a read over Bluetooth, no airtime).
  Future<List<RadioContact>> contacts();

  /// One attempt per request ([RepeaterAdminSession.readRetries] 0), on the radio's shared request queue.
  RepeaterAdminSession session(RadioContact c);

  /// The admin password if the phone has it. [ask] false = never prompts (Face ID): null instead.
  Future<String?> password(String keyHex, {required bool ask});

  /// RESET_PATH: the next request floods.
  Future<void> resetRoute(String keyHex);

  /// Puts the route of [before] back, unless the radio has learned one since.
  Future<void> restoreRoute(RadioContact before);
}

typedef _Answer = ({RepeaterStats stats, double? tempC});

class RepeaterChecks extends ChangeNotifier {
  final CheckRadio? Function() radio;

  /// The repeaters and rooms the person claimed (64 hex, lower case).
  final Set<String> Function() owned;

  /// The app is in front and no drive runs.
  final bool Function() idle;

  /// A battery or temperature was read: lib/app/repeater_readings.dart.
  final void Function(String keyHex, DateTime at, double? volts, double? tempC) onReading;
  final DateTime Function() clock;
  final Future<void> Function(Duration) delay;
  final math.Random _random;

  /// Null = memory only (tests).
  final File? file;

  RepeaterChecks({
    required this.radio,
    required this.owned,
    required this.idle,
    required this.onReading,
    required this.clock,
    this.file,
    Future<void> Function(Duration)? delay,
    math.Random? random,
  })  : delay = delay ?? ((d) => Future<void>.delayed(d)),
        _random = random ?? math.Random() {
    _load();
  }

  static const Duration every = Duration(hours: 24);

  /// Between two repeaters, so the channel is free for others in between.
  static const Duration gap = Duration(seconds: 4);
  static const int maxMisses = 3;
  static const Duration _tickEvery = Duration(minutes: 10);

  final Map<String, RepeaterCheck> _last = {};
  bool _daily = false;
  Timer? _timer;
  bool _started = false, _stop = false, _disposed = false;
  String? _checking;
  int _done = 0, _total = 0;

  bool get daily => _daily;
  bool get running => _total > 0;

  /// The repeater being asked now, or null.
  String? get checking => _checking;
  int get done => _done;
  int get total => _total;
  RepeaterCheck? lastOf(String keyHex) => _last[keyHex.toLowerCase()];

  /// A radio that can ask repeaters is connected.
  bool get ready => radio() != null;

  /// The once-a-day check gave up on this one until it answers a check by hand.
  bool gaveUp(String keyHex) => _daily && (lastOf(keyHex)?.misses ?? 0) >= maxMisses;

  /// From the app's start: keeps the once-a-day check going while the switch is on.
  void start() {
    _started = true;
    _arm();
  }

  void _arm() {
    _timer?.cancel();
    _timer = _started && _daily && !_disposed ? Timer.periodic(_tickEvery, (_) => unawaited(runDaily())) : null;
  }

  Future<void> setDaily(bool on) async {
    _daily = on;
    _save();
    _arm();
    notifyListeners();
    if (on) await runDaily();
  }

  /// "Check all": every claimed repeater, near or far, in turn.
  Future<void> checkAll() => _run(owned(), byHand: true);

  /// Find route's last step: one flood request to [keyHex], so the radio learns the route from the answer.
  Future<CheckOutcome> learnRoute(String keyHex) async {
    final k = keyHex.toLowerCase();
    final r = radio();
    if (r == null || running) return CheckOutcome.noAnswer;
    try {
      final c = [for (final c in await r.contacts()) if (c.publicKeyHex.toLowerCase() == k) c].firstOrNull;
      if (c == null) return CheckOutcome.notContact;
      final (o, a) = await _flood(r, c, temperature: false);
      if (a != null && owned().contains(k)) _answered(k, a);
      return o;
    } catch (_) {
      return CheckOutcome.noAnswer;
    }
  }

  /// Stops after the repeater being asked now.
  void stop() {
    _stop = true;
  }

  /// Asks the ones that are due, if this is a good moment. Called every ten minutes and when the switch goes on.
  @visibleForTesting
  Future<void> runDaily() async {
    if (!_daily || running || !idle() || radio() == null) return;
    final now = clock().toUtc();
    final due = {
      for (final k in owned())
        if (_due(_last[k], now)) k,
    };
    if (due.isNotEmpty) await _run(due, byHand: false);
  }

  static bool _due(RepeaterCheck? c, DateTime now) =>
      c == null || (c.misses < maxMisses && (c.outcome == CheckOutcome.noRoute || now.difference(c.at) >= every));

  /// Another part of the app read this repeater (its Status or Telemetry page): no need to ask it again today.
  void noteReading(String keyHex, DateTime at, double? volts, double? tempC) {
    final k = keyHex.toLowerCase();
    if (running || !owned().contains(k) || (_last[k]?.at.isAfter(at) ?? false)) return;
    _last[k] = RepeaterCheck(at.toUtc(), CheckOutcome.answered, volts: volts, uptimeSecs: _last[k]?.uptimeSecs, tempC: tempC);
    _save();
    notifyListeners();
  }

  Future<void> _run(Set<String> keys, {required bool byHand}) async {
    if (running || keys.isEmpty) return;
    final r = radio();
    if (r == null) return;
    _stop = false;
    _done = 0;
    _total = keys.length;
    notifyListeners();
    try {
      // Two phones of one owner should not start in the same second.
      if (!byHand) await delay(Duration(seconds: 5 + _random.nextInt(115)));
      final byKey = {for (final c in await r.contacts()) c.publicKeyHex.toLowerCase(): c};
      var asked = false;
      for (final k in keys) {
        if (_stop || _disposed || radio() == null || (!byHand && !(_daily && idle()))) break;
        // Before the pause between two repeaters, so the name and the number on the card always belong together.
        _checking = k;
        notifyListeners();
        final c = byKey[k];
        if (c == null || (!byHand && !c.pathKnown)) {
          // A daily run says nothing about what it may not ask: the row keeps its last check.
          if (byHand) _put(k, RepeaterCheck(clock().toUtc(), CheckOutcome.notContact, misses: _last[k]?.misses ?? 0));
        } else {
          if (asked) await delay(gap);
          asked = true;
          if (!await _ask(r, c, byHand: byHand)) break;
        }
        _done++;
        notifyListeners();
      }
    } catch (_) {
      // The radio went away while its contacts were read: the rows keep their last checks.
    } finally {
      _checking = null;
      _done = _total = 0;
      if (!_disposed) notifyListeners();
    }
  }

  /// False = stop the run: the radio is gone, or busy with something the person asked for.
  Future<bool> _ask(CheckRadio r, RadioContact c, {required bool byHand}) async {
    final k = c.publicKeyHex.toLowerCase();
    if (!c.pathKnown) return _askFlood(r, c);
    final s = r.session(c);
    try {
      s.adoptLogin(const RemoteLogin(isAdmin: false)); // the repeater knows this radio's key from an earlier login
      try {
        _answered(k, await _read(s, background: !byHand));
        return true;
      } on AdminException catch (e) {
        if (e.kind != AdminErrorKind.silent) return _failed(k, e);
      }
      final pw = await r.password(k, ask: byHand);
      if (pw != null) {
        try {
          await s.login(pw);
          _answered(k, await _read(s, background: !byHand));
          return true;
        } on AdminException catch (e) {
          if (!byHand || e.kind != AdminErrorKind.silent) return _failed(k, e);
        }
      }
      if (byHand) return await _askFlood(r, c);
      _miss(k, _known(k) ? CheckOutcome.noAnswer : CheckOutcome.signIn);
      return true;
    } on AdminException catch (e) {
      return _failed(k, e);
    } finally {
      s.dispose();
    }
  }

  Future<bool> _askFlood(CheckRadio r, RadioContact c) async {
    final k = c.publicKeyHex.toLowerCase();
    try {
      final (o, a) = await _flood(r, c);
      a == null ? _miss(k, o) : _answered(k, a);
      return true;
    } on AdminException catch (e) {
      return _failed(k, e);
    }
  }

  /// One flood request: a login when the password is on the phone, else a status request if the repeater knows this radio. The status that follows a
  /// login goes along the route the radio just learned. The old route is put back when nothing was learned.
  Future<(CheckOutcome, _Answer?)> _flood(CheckRadio r, RadioContact c, {bool temperature = true}) async {
    final k = c.publicKeyHex.toLowerCase();
    final pw = await r.password(k, ask: true);
    if (pw == null && !_known(k) && owned().contains(k)) return (CheckOutcome.signIn, null);
    final s = r.session(c);
    try {
      if (c.pathKnown) await r.resetRoute(k);
      if (pw != null) {
        await s.login(pw);
      } else {
        s.adoptLogin(const RemoteLogin(isAdmin: false));
      }
      return (CheckOutcome.answered, await _read(s, temperature: temperature));
    } on AdminException catch (e) {
      if (e.kind == AdminErrorKind.silent) return await _alongLearned(r, k, temperature: temperature);
      if (e.kind == AdminErrorKind.wrongPassword) return (CheckOutcome.signIn, null);
      rethrow;
    } finally {
      s.dispose();
      if (c.pathKnown) await r.restoreRoute(c);
    }
  }

  /// The answer to a flood can come after the wait is over. The radio has learned the route from it then, so ask once along it.
  Future<(CheckOutcome, _Answer?)> _alongLearned(CheckRadio r, String k, {required bool temperature}) async {
    final c = [for (final c in await r.contacts()) if (c.publicKeyHex.toLowerCase() == k) c].firstOrNull;
    if (c == null || !c.pathKnown) return (CheckOutcome.noAnswer, null);
    final s = r.session(c);
    try {
      s.adoptLogin(const RemoteLogin(isAdmin: false));
      return (CheckOutcome.answered, await _read(s, temperature: temperature));
    } on AdminException catch (e) {
      if (e.kind == AdminErrorKind.silent) return (CheckOutcome.noAnswer, null);
      rethrow;
    } finally {
      s.dispose();
    }
  }

  bool _failed(String k, AdminException e) {
    switch (e.kind) {
      case AdminErrorKind.radioLost:
      case AdminErrorKind.busy:
      case AdminErrorKind.cancelled:
        return false;
      case AdminErrorKind.wrongPassword:
        _miss(k, CheckOutcome.signIn);
        return true;
      default:
        _miss(k);
        return true;
    }
  }

  /// The status, then the temperature. Only the status decides whether it answered.
  Future<_Answer> _read(RepeaterAdminSession s, {bool background = false, bool temperature = true}) async {
    final st = await s.readStatus(background: background);
    if (!temperature || _stop) return (stats: st, tempC: null);
    try {
      return (stats: st, tempC: (await s.readTelemetry(background: background)).temperatureC);
    } on AdminException {
      return (stats: st, tempC: null);
    }
  }

  void _answered(String k, _Answer a) {
    final st = a.stats;
    final at = clock().toUtc();
    final v = st.battMilliVolts >= 1000 ? st.battMilliVolts / 1000 : null; // a board that cannot measure answers 0
    if (v != null || a.tempC != null) onReading(k, at, v, a.tempC);
    _put(k, RepeaterCheck(at, CheckOutcome.answered, volts: v, uptimeSecs: st.upTimeSecs, tempC: a.tempC));
  }

  /// It answered this phone before.
  bool _known(String k) => switch (_last[k]?.outcome) { CheckOutcome.answered || CheckOutcome.noAnswer => true, _ => false };

  void _miss(String k, [CheckOutcome o = CheckOutcome.noAnswer]) => _put(k, RepeaterCheck(clock().toUtc(), o, misses: (_last[k]?.misses ?? 0) + 1));

  void _put(String k, RepeaterCheck c) {
    _last[k] = c;
    _save();
  }

  void _load() {
    final f = file;
    if (f == null) return;
    try {
      if (!f.existsSync()) return;
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map) return;
      _daily = j['daily'] == true;
      final l = j['last'];
      if (l is Map) {
        l.forEach((k, v) {
          final c = RepeaterCheck.tryParse(v);
          if (k is String && c != null) _last[k] = c;
        });
      }
    } catch (_) {
      // A damaged file costs the old checks, never the screen.
    }
  }

  void _save() {
    final f = file;
    if (f == null) return;
    try {
      f.parent.createSync(recursive: true);
      final tmp = File('${f.path}.tmp')
        ..writeAsStringSync(jsonEncode({
          'daily': _daily,
          'last': {for (final e in _last.entries) e.key: e.value.toJson()},
        }));
      tmp.renameSync(f.path);
    } catch (_) {
      // A full disk loses the old checks, never the screen.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
