// RepeaterAdminSession: remote administration of ONE repeater (or room server) through the phone's own radio, over the
// RadioSession login. Free, for the owner; the admin password is typed by the person, goes only into the radio's login frame
// and is never stored, logged or returned by anything in this file.
//
// Rules this layer enforces (research: meshsonar-infra/docs/planning/repeater-observer-live-research-2026-11-01.md):
//  - Silence is the only failure signal, so every call has a timeout and a clear "no answer" error.
//  - Reads are idempotent: retried (twice) on silence. Writes are NEVER retried: after a write the setting is read back and
//    the outcome is verified / rejected / not applied / mismatch / unverified. "Unknown" is never left on screen: the
//    person can re-check.
//  - Every write is built from a typed [SettingDef] (never from free text), needs a [Confirmation] that matches the danger
//    level, remembers the previous value for an undo, and is rate limited.
//  - Binary requests (status, telemetry, neighbours, access list, anonymous clock/regions) are used wherever they exist:
//    they have no 160-character cap and do not touch the CLI replay rule.
//  - Only one request is outstanding at a time (the companion keeps a single pending slot per kind).
// Pure Dart.
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'claim_radio.dart';
import 'crypto.dart' show toHex;
import 'protocol.dart' show AdvType, maxLoginPasswordBytes;
import 'repeater_cli.dart';
import 'repeater_commands.dart';
import 'repeater_radio.dart';
import 'repeater_settings.dart';
import 'remote_request_queue.dart';
import 'repeater_wire.dart';
import 'command_queue.dart' show CommandPriority;

// ------------------------------------------------------------------ errors

enum AdminErrorKind {
  /// Not logged in (or the login was a guest login and this needs an admin).
  notAdmin,
  notLoggedIn,

  /// No answer in time. For a login this can also be a wrong password on firmware that stays silent, which is why the UI lists it
  /// as one cause and never states which.
  silent,

  /// The repeater answered a login with PUSH 0x86: it heard us and did not accept the password. Different from [silent].
  wrongPassword,

  /// The radio link is gone.
  radioLost,

  /// The radio said no (contact table full, firmware too old).
  radio,

  /// The command or value was refused before anything was sent (invalid, blocked, wrong confirmation).
  refused,

  /// Sent too much too fast; try again after [AdminException.retryAfter].
  rateLimited,

  /// An auto refresh was not started because the radio is busy with another remote request (it is dropped, not queued).
  busy,

  /// The request was cancelled (by the person, or the queue closed) before or while it ran.
  cancelled,
}

class AdminException implements Exception {
  final AdminErrorKind kind;
  final String message;
  final Duration? retryAfter;
  const AdminException(this.kind, this.message, {this.retryAfter});
  @override
  String toString() => 'AdminException(${kind.name}): $message';
}

/// The text the companion link puts on a login the repeater answered with PUSH 0x86 (companion_link.dart `login`).
const String loginRefusedMessage = 'the repeater refused the login';

AdminException _fromRadio(ClaimRadioException e) => switch (e.kind) {
      ClaimRadioError.silent => AdminException(AdminErrorKind.silent, e.message),
      ClaimRadioError.notConnected => AdminException(AdminErrorKind.radioLost, 'Your radio is not connected.'),
      ClaimRadioError.noContact => AdminException(AdminErrorKind.radio, 'Your radio could not add this repeater to its contacts (${e.message}).'),
      ClaimRadioError.unsupported => AdminException(AdminErrorKind.radio, 'This radio firmware cannot do that (${e.message}).'),
      ClaimRadioError.radio => AdminException(AdminErrorKind.radio, e.message),
    };

// ------------------------------------------------------------------ limits and log

class AdminLimits {
  /// CLI commands allowed in [cliWindow].
  final int cliMax;
  final Duration cliWindow;

  /// Anonymous requests allowed in [anonWindow]. The repeater itself answers 4 per 180 s to EVERYONE; we keep one in hand.
  final int anonMax;
  final Duration anonWindow;

  /// Least time between two writes.
  final Duration writeGap;
  final Duration advertCooldown;
  final Duration discoverCooldown;

  /// A read that hits the limit waits up to this long instead of failing.
  final Duration maxAutoWait;
  const AdminLimits({
    this.cliMax = 45,
    this.cliWindow = const Duration(seconds: 60),
    this.anonMax = 3,
    this.anonWindow = const Duration(seconds: 180),
    this.writeGap = const Duration(seconds: 2),
    this.advertCooldown = const Duration(seconds: 30),
    this.discoverCooldown = const Duration(seconds: 120),
    this.maxAutoWait = const Duration(seconds: 20),
  });
}

enum AdminLogKind { sent, reply, note, error }

class AdminLogEntry {
  final DateTime at;
  final AdminLogKind kind;

  /// Already redacted: secrets are replaced before an entry exists.
  final String text;
  const AdminLogEntry(this.at, this.kind, this.text);
  @override
  String toString() => '${at.toIso8601String()} ${kind.name} $text';
}

/// One try of a request: "Try 2 of 3".
class AdminTry {
  final int number, of;
  final DateTime since;

  /// A login by flood is under way, to learn a path that works.
  final bool findingPath;
  const AdminTry(this.number, this.of, this.since, {this.findingPath = false});
}

// ------------------------------------------------------------------ results

class RepeaterIdentity {
  final String? name;
  final String? role;
  final String? firmware;
  final String? board;
  const RepeaterIdentity({this.name, this.role, this.firmware, this.board});
  bool get isObserverBuild => (firmware ?? '').contains('-observer-');
}

class ClockCheck {
  final int repeaterEpoch;
  final int phoneEpoch;

  /// How long the answer took. The repeater read its clock somewhere in that time, and over several hops it can be ten seconds or more.
  final int waitSecs;
  const ClockCheck(this.repeaterEpoch, this.phoneEpoch, {this.waitSecs = 0});

  /// Repeater minus phone, seconds (positive = the repeater is ahead), as far as the wait for the answer does not explain it.
  int get skewSecs {
    final d = repeaterEpoch - phoneEpoch;
    return d >= 0 ? d : (d + waitSecs).clamp(d, 0);
  }

  bool get isRight => skewSecs.abs() <= 2;
}

class RepeaterSnapshot {
  final RepeaterStats? stats;
  final RepeaterTelemetry? telemetry;
  final RepeaterIdentity identity;
  final ClockCheck? clock;
  final List<String> problems;
  const RepeaterSnapshot({this.stats, this.telemetry, this.identity = const RepeaterIdentity(), this.clock, this.problems = const []});
}

enum ReadState { ok, unsupported, silent, error }

class SettingValue {
  final SettingDef def;
  final ReadState state;

  /// The value without the `> ` marker; null unless [state] is ok. For a secret setting this is never filled.
  final String? value;
  const SettingValue(this.def, this.state, [this.value]);
  bool get ok => state == ReadState.ok;
}

class ChangePlan {
  final SettingDef def;
  final String? current;
  final String next;
  final bool noChange;
  final String consequence;
  final List<String> warnings;
  final String? typedPhrase;

  /// The settings from the repeater's own region, if the plan came from one (kept for undo).
  const ChangePlan(this.def, this.current, this.next, this.noChange, this.consequence, this.warnings, this.typedPhrase);

  Danger get danger => def.danger;
  TakesEffect get effect => def.effect;

  /// What the confirm step must collect.
  bool get needsTyped => typedPhrase != null;

  @override
  String toString() => 'ChangePlan(${def.key}${def.secret ? '' : ': $current -> $next'})';
}

enum ApplyOutcome {
  /// Written and read back equal.
  verified,

  /// The repeater said no (an Error reply). Nothing changed.
  rejected,

  /// The repeater still has the old value: the write probably never arrived. Safe to try again by hand.
  notApplied,

  /// Read back something that is neither the old nor the new value.
  mismatch,

  /// Could not read it back (no answer). Tap re-check.
  unverified,
}

class AppliedChange {
  final ChangePlan plan;
  final ApplyOutcome outcome;

  /// What the read-back returned (never for a secret).
  final String? readBack;

  /// What the repeater answered to the write, redacted.
  final String? replyText;
  final bool replyLost;
  final DateTime at;
  const AppliedChange(this.plan, this.outcome, this.readBack, this.replyText, this.replyLost, this.at);

  bool get needsReboot => plan.effect == TakesEffect.afterReboot && outcome != ApplyOutcome.rejected && outcome != ApplyOutcome.notApplied;

  /// The previous value can be written back.
  bool get canUndo => !plan.def.secret && plan.current != null && !plan.noChange && outcome != ApplyOutcome.rejected && outcome != ApplyOutcome.notApplied;
}

class RepeaterRegionNode {
  final String name;
  final int depth;
  final bool floodAllowed;
  const RepeaterRegionNode(this.name, this.depth, this.floodAllowed);
}

class RepeaterRegions {
  final List<RepeaterRegionNode> nodes;
  final String? defaultScope;

  /// The tree answer was cut at 160 characters; [nodes] came from the allowed / denied lists instead (no hierarchy).
  final bool truncated;
  const RepeaterRegions(this.nodes, this.defaultScope, {this.truncated = false});
  bool has(String name) => nodes.any((n) => n.name == name);
}

enum RegionEdit {
  put('put'),
  remove('remove'),
  allowFlood('allowf'),
  denyFlood('denyf'),
  save('save');

  final String word;
  const RegionEdit(this.word);
}

class ActionResult {
  final bool ok;
  final String message;
  const ActionResult(this.ok, this.message);
}

/// What typing into the console produced.
sealed class ConsoleResult {
  const ConsoleResult();
}

class ConsoleReply extends ConsoleResult {
  final String text;
  const ConsoleReply(this.text);
}

class ConsoleRefused extends ConsoleResult {
  final String reason;

  /// True when it did go out and no answer came: the repeater may have run it.
  final bool sent;
  const ConsoleRefused(this.reason, {this.sent = false});
}

/// To confirm first: [consequence] says why. Send it with `console(command, confirmed: true)`.
class ConsoleAsk extends ConsoleResult {
  final String command;
  final String consequence;
  const ConsoleAsk(this.command, this.consequence);
}

// ------------------------------------------------------------------ the session

class RepeaterAdminSession {
  final RepeaterAdminRadio _radio;

  /// The link that is up now. A radio that drops and comes back has a new one, and the page of a repeater stays open through that.
  final RepeaterAdminRadio Function()? _liveRadio;

  RepeaterAdminRadio get radio => _liveRadio?.call() ?? _radio;

  /// The repeater's public key, 64 hex.
  final String keyHex;
  final int nodeType;
  final String contactName;
  final AdminLimits limits;
  final DateTime Function() _clock;
  final Future<void> Function(Duration) _delay;
  final int readRetries;

  /// Forgets the path the radio saved, so the next request floods and the radio learns a new path from the answer. Null: every
  /// try goes the same way, and a login is sent once.
  final Future<void> Function()? forgetRoute;

  /// Every request to the repeater goes through this queue (one in flight per radio). A session made without one gets its own;
  /// the app passes the radio's shared queue (RadioSessionManager.remoteQueue) so a status refresh and a login to different
  /// nodes never overlap.
  final RemoteRequestQueue _queue;

  RepeaterAdminSession({
    required this._radio,
    this._liveRadio,
    required String keyHex,
    this.nodeType = AdvType.repeater,
    this.contactName = '',
    this.limits = const AdminLimits(),
    DateTime Function()? clock,
    Future<void> Function(Duration)? delay,
    this.readRetries = 2,
    this.forgetRoute,
    RemoteRequestQueue? queue,
  })  : _queue = queue ?? RemoteRequestQueue(),
        keyHex = keyHex.toLowerCase(),
        _clock = clock ?? DateTime.now,
        _delay = delay ?? ((d) => Future<void>.delayed(d));

  // ---- state
  bool _loggedIn = false;
  bool _isAdmin = false;
  int? _firmwareLevel;
  BoardLimits _board = const BoardLimits(22);
  String? _boardName;
  int _tag = 0;
  final List<AdminLogEntry> _log = [];
  final List<DateTime> _cliTimes = [];
  final List<DateTime> _anonTimes = [];
  DateTime? _lastWrite;
  final Map<String, DateTime> _lastAction = {};
  final Set<String> _pendingReboot = {};
  int _outstanding = 0;
  final _activity = StreamController<bool>.broadcast();
  int _commandsSent = 0;

  bool get loggedIn => _loggedIn;

  /// The password of this login, in memory only and gone with the logout: a silent repeater may need a second login ([_findPath]).
  String? _password;

  AdminTry? _try;

  /// The request on the air and how many tries it has had; null while nothing is asked.
  AdminTry? get currentTry => _try;

  /// Called when [currentTry] changes.
  void Function()? onTry;

  /// The admin password was changed: the next login uses the new one.
  void passwordChanged(String password) => _password = password;

  Completer<Never>? _stop;

  /// Stops waiting for the request on the air. What was sent stays sent; a late answer is ignored. [why] is what the
  /// person reads: only their own Cancel says "Canceled."
  void cancelRequest([String why = 'Canceled.']) {
    final s = _stop;
    if (s != null && !s.isCompleted) s.completeError(AdminException(AdminErrorKind.cancelled, why));
  }

  void _setTry(AdminTry? t) {
    _try = t;
    onTry?.call();
  }

  ClockCheck? _loginClock;

  /// The repeater's clock as it stood in its login answer, against the phone's clock then (null on old firmware, or before a
  /// login). Free: no request.
  ClockCheck? get loginClock => _loginClock;

  /// [asked]: when the login went out.
  ClockCheck? _clockFromLogin(RemoteLogin r, [DateTime? asked]) {
    final e = r.serverEpoch;
    if (e == null || e < 1577836800) return null; // 0 or a repeater that never had its clock set reads as 1970: no clock to show
    final at = _clock();
    return ClockCheck(e, at.toUtc().millisecondsSinceEpoch ~/ 1000, waitSecs: asked == null ? 0 : at.difference(asked).inSeconds);
  }

  /// Requests that run before this repeater's login on the radio's remote queue (0 = free, or the login itself is the one on
  /// the air). For the login sheet's "radio is busy" state. It used to count every request in the queue, the login itself
  /// included, so every login showed "The radio is busy with another request (waiting 1 of 2)" for its whole wait.
  int get queueAhead => _queue.aheadOf(keyHex, RemoteKind.login);
  bool get queueBusy => _queue.busy;

  /// The radio-wide remote request queue (the dashboard's strip and "What the radio is doing" sheet read it).
  RemoteRequestQueue get queue => _queue;

  /// The login was an admin login; CLI, ACL and every write need this.
  bool get isAdmin => _loggedIn && _isAdmin;
  int? get firmwareLevel => _firmwareLevel;
  int get commandsSent => _commandsSent;
  List<AdminLogEntry> get log => List.unmodifiable(_log);
  BoardLimits get boardLimits => _board;

  /// Settings saved that only take effect after a reboot.
  Set<String> get pendingReboot => Set.unmodifiable(_pendingReboot);

  /// True while a request is on the air or waiting for its answer ("Using airtime").
  bool get usingAirtime => _outstanding > 0;
  Stream<bool> get activity => _activity.stream;

  /// The person's own radio key (64 hex), if known; the Access screen never lets you remove it.
  String? get selfKey => radio.selfPublicKey;

  /// Safe summary for state dumps: no passwords, no replies.
  Map<String, Object?> debugState() => {
        'key': keyHex.substring(0, 12),
        'loggedIn': _loggedIn,
        'isAdmin': _isAdmin,
        'commands': _commandsSent,
        'pendingReboot': _pendingReboot.toList(),
      };

  @override
  String toString() => 'RepeaterAdminSession(${keyHex.substring(0, 12)}, loggedIn: $_loggedIn, admin: $_isAdmin)';

  void _note(AdminLogKind k, String text) {
    _log.add(AdminLogEntry(_clock(), k, text));
    if (_log.length > 400) _log.removeRange(0, _log.length - 400);
  }

  // ---- serialisation: every request goes through the radio-wide remote request queue (one in flight)
  Future<T> _exclusive<T>(Future<T> Function() job, {RemoteKind kind = RemoteKind.cli, int priority = CommandPriority.admin}) async {
    try {
      return await _queue.submit<T>(
        kind: kind,
        target: keyHex,
        priority: priority,
        isNoReply: (e) => e is AdminException && e.kind == AdminErrorKind.silent,
        isRefused: (e) => e is AdminException && e.kind != AdminErrorKind.radioLost,
        run: (ctx) async {
          _outstanding++;
          final stop = _stop = Completer<Never>();
          stop.future.ignore();
          if (_outstanding == 1 && !_activity.isClosed) _activity.add(true);
          try {
            return await job();
          } finally {
            _outstanding--;
            _stop = null;
            _setTry(null);
            if (_outstanding == 0 && !_activity.isClosed) _activity.add(false);
          }
        },
      );
    } on RemoteRequestAborted catch (e) {
      throw e.state == RemoteState.dropped
          ? const AdminException(AdminErrorKind.busy, 'The radio is busy with another request.')
          : const AdminException(AdminErrorKind.cancelled, 'The request was canceled.');
    }
  }

  /// [send], or the end of it when the person cancels.
  Future<T> _orStop<T>(Future<T> Function() send) {
    final stop = _stop;
    if (stop == null) return send();
    if (stop.isCompleted) return stop.future;
    final f = send()..ignore();
    return Future.any([f, stop.future]);
  }

  /// Sends a read until it is answered, at most [readRetries] + 1 times. Never for a command that changes something.
  ///
  /// MeshCore keeps two paths, ours to the repeater and the repeater's back to us, and either can stop working. A flood reaches
  /// the repeater, but it answers a command along its own stored path, and only a flood LOGIN makes it forget that one
  /// (simple_repeater MyMesh.cpp, handleLoginReq). So after the first silence the path is found again with a login, then the read
  /// is repeated; the last try floods. MeshCore One repairs a silent repeater the same way.
  ///
  /// An answer to an earlier try still counts, whenever it comes: a slow repeater is not asked again for what it already sent.
  Future<T> _tries<T extends Object>(int tries, Future<T> Function() send) async {
    final answered = Completer<T>()..future.ignore();
    final late = <LateAnswer>[];

    Future<T> run() async {
      for (var i = 0; i < tries; i++) {
        if (i > 0 && forgetRoute != null) {
          i == 1 && _password != null && _loggedIn ? await _findPath(tries) : await _flood();
        }
        if (answered.isCompleted) return answered.future;
        _setTry(AdminTry(i + 1, tries, _sentAt = _clock()));
        _patience = i == 0 ? _slowest : null;
        try {
          final v = await _orStop(send);
          _tookFor(_sentAt);
          return v;
        } on ClaimRadioException catch (e) {
          final last = _fromRadio(e);
          _note(AdminLogKind.error, 'try ${i + 1}: ${last.kind.name}');
          if (last.kind != AdminErrorKind.silent) throw last;
          if (e is SilentRadioException && i + 1 < tries) {
            final l = e.listen(), sent = _sentAt;
            late.add(l);
            l.value.then((v) {
              if (answered.isCompleted) return;
              _tookFor(sent);
              _note(AdminLogKind.reply, 'answer to try ${i + 1}, late');
              answered.complete(v as T);
            }, onError: (_) {});
          }
        }
      }
      throw AdminException(AdminErrorKind.silent, tries == 1 ? 'No answer. It may still have worked.' : 'No answer after $tries tries. It may be off, busy or out of reach.');
    }

    try {
      return await Future.any([run(), answered.future]);
    } finally {
      for (final l in late) {
        l.cancel();
      }
    }
  }

  /// How long the first try waits when the last answer was slow, so a repeater that needs 15 seconds is not sent a login each time.
  Duration? _slowest;
  Duration? _patience;
  DateTime _sentAt = DateTime(0);

  void _tookFor(DateTime sent) {
    final s = _clock().difference(sent).inSeconds * 2;
    _slowest = s > 10 ? Duration(seconds: s.clamp(20, 40)) : null;
  }

  Future<void> _flood() async {
    try {
      await forgetRoute?.call();
    } catch (_) {
      // The try still goes out, along the old path.
    }
  }

  /// A login by flood: both sides forget their old path and learn the new one from it. No answer is no failure here; the read is
  /// tried again either way.
  Future<void> _findPath(int tries) async {
    _setTry(AdminTry(2, tries, _clock(), findingPath: true));
    await _flood();
    _note(AdminLogKind.sent, 'login (new path)');
    try {
      await _orStop(() => radio.login(keyHex, _password!));
      // The radio still sends its half of the new path to the repeater.
      await _orStop(() => _delay(const Duration(seconds: 2)));
    } on ClaimRadioException catch (e) {
      final ex = _fromRadio(e);
      if (ex.kind != AdminErrorKind.silent) throw ex;
    }
  }

  // ---- budgets
  Duration? _budget(List<DateTime> times, int max, Duration window) {
    final now = _clock();
    times.removeWhere((t) => now.difference(t) >= window);
    if (times.length < max) return null;
    return window - now.difference(times.first);
  }

  Future<void> _takeCli() async {
    var wait = _budget(_cliTimes, limits.cliMax, limits.cliWindow);
    if (wait != null) {
      if (wait > limits.maxAutoWait) {
        throw AdminException(AdminErrorKind.rateLimited, 'Too many commands for this repeater. Try again in ${wait.inSeconds + 1} s.', retryAfter: wait);
      }
      await _delay(wait);
      wait = _budget(_cliTimes, limits.cliMax, limits.cliWindow);
    }
    _cliTimes.add(_sentAt = _clock());
  }

  void _takeAnon() {
    final wait = _budget(_anonTimes, limits.anonMax, limits.anonWindow);
    if (wait != null) {
      throw AdminException(AdminErrorKind.rateLimited,
          'A repeater answers only 4 no-login requests per 3 minutes to everybody together. Try again in ${wait.inSeconds + 1} s.',
          retryAfter: wait);
    }
    _anonTimes.add(_clock());
  }

  void _requireAdmin() {
    if (!_loggedIn) throw const AdminException(AdminErrorKind.notLoggedIn, 'Log in first.');
    if (!_isAdmin) throw const AdminException(AdminErrorKind.notAdmin, 'This needs the admin password. You are logged in as a guest.');
  }

  // ---- login

  /// Logs in. A blank password is the guest login: a repeater lets guests in without one until its owner sets a guest password, and it lets
  /// in the radios on its access list with the role they have there. Passwords over 15 bytes are refused because the radio would cut them and
  /// they could never match. [once] sends it one time along the path the radio has now, without looking for another path.
  Future<RemoteLogin> login(String password, {Duration? timeout, bool once = false}) async {
    if (utf8Length(password) > maxLoginPasswordBytes) {
      throw const AdminException(AdminErrorKind.refused, 'Repeater passwords from a radio are at most 15 characters.');
    }
    return _exclusive(() async {
      _note(AdminLogKind.sent, 'login');
      try {
        await _ensureContactNow();
        final r = await _loginTries(password, timeout, once: once);
        _loggedIn = true;
        _password = password;
        _isAdmin = r.isAdmin;
        _firmwareLevel = r.firmwareLevel;
        _loginClock = _clockFromLogin(r, _try?.since);
        _note(AdminLogKind.reply, r.isAdmin ? 'login ok (admin)' : 'login ok (guest)');
        return r;
      } on ClaimRadioException catch (e) {
        _loggedIn = false;
        _isAdmin = false;
        _note(AdminLogKind.error, 'login failed: ${e.kind.name}');
        if (e.kind == ClaimRadioError.silent) {
          throw const AdminException(AdminErrorKind.silent,
              'No answer. A wrong password, a repeater out of reach and a busy repeater all look the same from here.');
        }
        if (e.kind == ClaimRadioError.radio && e.message == loginRefusedMessage) {
          throw const AdminException(AdminErrorKind.wrongPassword, 'That password was not accepted.');
        }
        throw _fromRadio(e);
      }
    }, kind: RemoteKind.login);
  }

  /// The saved path first; when nothing comes back, once more by flood, which finds a new path. A wrong password is silent on most firmware,
  /// so it costs the same two tries.
  Future<RemoteLogin> _loginTries(String password, Duration? timeout, {bool once = false}) async {
    final tries = forgetRoute == null || once ? 1 : 2;
    for (var i = 1;; i++) {
      if (i > 1) await _flood();
      _setTry(AdminTry(i, tries, _clock(), findingPath: i > 1));
      try {
        return await _orStop(() => radio.login(keyHex, password, timeout: timeout));
      } on ClaimRadioException catch (e) {
        if (e.kind != ClaimRadioError.silent || i == tries) rethrow;
      }
    }
  }

  /// Takes over a login this app run already made and the radio still holds (HAS_CONNECTION): no SEND_LOGIN. [password]: as it was given then, for
  /// [_findPath].
  void adoptLogin(RemoteLogin l, {String? password}) {
    _password = password ?? _password;
    _loggedIn = true;
    _isAdmin = l.isAdmin;
    _firmwareLevel = l.firmwareLevel;
    _loginClock ??= _clockFromLogin(l);
    _note(AdminLogKind.note, 'resumed session (${l.isAdmin ? 'admin' : 'guest'})');
  }

  Future<void> logout() async {
    _loggedIn = false;
    _isAdmin = false;
    _password = null;
    await radio.logout(keyHex);
    _note(AdminLogKind.note, 'logged out');
  }

  void dispose() {
    unawaited(_activity.close());
  }

  bool _contactReady = false;

  /// The radio must hold the repeater as a contact before any request (anonymous requests need no login, but do need this).
  Future<void> _ensureContact() => _contactReady ? Future<void>.value() : _exclusive(_ensureContactNow, kind: RemoteKind.contact);

  Future<void> _ensureContactNow() async {
    if (_contactReady) return;
    try {
      await radio.ensureContact(keyHex, nodeType: nodeType, name: contactName);
      _contactReady = true;
    } on ClaimRadioException catch (e) {
      throw _fromRadio(e);
    }
  }

  // ---- CLI primitive

  String _nextTag() {
    _tag = (_tag + 1) % 100;
    return _tag.toString().padLeft(2, '0');
  }

  /// One CLI call: rate limited, tagged, redacted in the log. [idempotent] calls are retried on silence; writes never.
  /// Returns the reply text (raw; the caller decides what may be shown).
  Future<String> _cli(String command, {bool idempotent = false, Duration? timeout}) {
    _requireAdmin();
    return _exclusive(
      () => _tries(idempotent ? readRetries + 1 : 1, () async {
        await _takeCli();
        _commandsSent++;
        _note(AdminLogKind.sent, redactCommand(command));
        final reply = await radio.runTaggedCli(keyHex, _nextTag(), command, timeout: timeout ?? _patience);
        _note(AdminLogKind.reply, redactReply(command, reply));
        return reply;
      }),
      kind: RemoteKind.cli,
    );
  }

  // ------------------------------------------------------------------ reads

  Future<Uint8List> _binary(Future<Uint8List> Function() send, String what, {RemoteKind kind = RemoteKind.anon, int priority = CommandPriority.admin}) {
    return _exclusive(
      () => _tries(readRetries + 1, () async {
        _commandsSent++;
        _note(AdminLogKind.sent, what);
        final d = await send();
        _note(AdminLogKind.reply, '$what: ${d.length} bytes');
        return d;
      }),
      kind: kind,
      priority: priority,
    );
  }

  /// STATUS_REQ: works for guests too.
  ///
  /// [background] marks an auto refresh: if the radio is busy with anything else the call throws [AdminErrorKind.busy] at once
  /// (it is dropped, never queued).
  Future<RepeaterStats> readStatus({Duration? timeout, bool background = false}) async {
    if (!_loggedIn) throw const AdminException(AdminErrorKind.notLoggedIn, 'Log in first.');
    final b = await _binary(() => radio.statusBytes(keyHex, timeout: timeout ?? _patience), 'status',
        kind: RemoteKind.status, priority: background ? CommandPriority.background : CommandPriority.admin);
    final s = RepeaterStats.parse(b);
    if (s == null) throw const AdminException(AdminErrorKind.radio, 'The repeater sent a status block this version does not understand.');
    return s;
  }

  Future<RepeaterTelemetry> readTelemetry({Duration? timeout, bool background = false}) async {
    if (!_loggedIn) throw const AdminException(AdminErrorKind.notLoggedIn, 'Log in first.');
    final b = await _binary(() => radio.telemetryRequest(keyHex, timeout: timeout ?? _patience), 'telemetry',
        kind: RemoteKind.telemetry, priority: background ? CommandPriority.background : CommandPriority.admin);
    return RepeaterTelemetry.parse(b);
  }

  /// The repeater's clock WITHOUT a login (anonymous request; 4 per 180 s shared by every client, direct route only).
  Future<AnonClock> readClockAnon({Duration? timeout}) async {
    await _ensureContact();
    _takeAnon();
    final b = await _binary(() => radio.anonRequest(keyHex, anonBasicRequest, timeout: timeout ?? _patience), 'anonymous clock');
    final c = AnonClock.parse(b);
    if (c == null) throw const AdminException(AdminErrorKind.radio, 'The repeater sent a clock this version does not understand.');
    return c;
  }

  Future<List<String>> readRegionsAnon({Duration? timeout}) async {
    await _ensureContact();
    _takeAnon();
    final b = await _binary(() => radio.anonRequest(keyHex, anonRegionsRequest, timeout: timeout ?? _patience), 'anonymous regions');
    return parseAnonRegions(b);
  }

  Future<OwnerInfo> readOwner() async {
    if (!_loggedIn) throw const AdminException(AdminErrorKind.notLoggedIn, 'Log in first.');
    final b = await _binary(() => radio.binaryRequest(keyHex, ownerRequest, timeout: _patience), 'owner info', kind: RemoteKind.ownerInfo);
    return OwnerInfo.parse(b);
  }

  /// The repeater's clock against the phone's. Uses the anonymous request when its budget allows (no airtime for CLI), else
  /// the `clock` command.
  Future<ClockCheck> readClock() async {
    final before = _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
    try {
      final c = await readClockAnon();
      final after = _clock().toUtc().millisecondsSinceEpoch ~/ 1000;
      return ClockCheck(c.epochSecs, after, waitSecs: after - before);
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.rateLimited && e.kind != AdminErrorKind.silent) rethrow;
      if (!isAdmin) rethrow;
    }
    final asked = _clock();
    final reply = await _cli('clock', idempotent: true);
    final epoch = parseClockReply(reply);
    if (epoch == null) throw const AdminException(AdminErrorKind.radio, 'The repeater\'s clock answer could not be read.');
    final at = _clock();
    return ClockCheck(epoch, at.toUtc().millisecondsSinceEpoch ~/ 1000, waitSecs: at.difference(asked).inSeconds);
  }

  String? _firmwareText;

  /// The firmware version (`ver`), read once per session: one CLI request, no retry.
  Future<String?> readFirmware() async {
    _requireAdmin();
    return _firmwareText ??= await _readText('ver');
  }

  /// The answer to one read command, or null when the firmware lacks it or nothing came.
  Future<String?> _readText(String command) async {
    try {
      final r = parseReply(await _cli(command, idempotent: true));
      return r.kind == ReplyKind.unsupported || r.kind == ReplyKind.error ? null : r.text;
    } on AdminException catch (e) {
      if (e.kind == AdminErrorKind.silent) return null;
      rethrow;
    }
  }

  /// The board decides how much TX power can be set.
  Future<String?> _readBoard() async {
    final board = await _readText('board');
    if (board != null) {
      _boardName = board;
      _board = BoardLimits.forBoard(board);
    }
    return board;
  }

  Future<RepeaterIdentity> readIdentity() async {
    _requireAdmin();
    final ver = await readFirmware(), board = await _readBoard();
    final name = await _readText('get name'), role = await _readText('get role');
    return RepeaterIdentity(name: name, role: role, firmware: ver, board: board);
  }

  /// What the dashboard shows, one request at a time; a part that fails is left out and named in `problems`. By default only
  /// the status (and, once, the firmware version); [full] (the health check) also reads telemetry, the clock and the identity.
  Future<RepeaterSnapshot> readSnapshot({void Function(String step)? onStep, bool full = false}) async {
    final problems = <String>[];
    RepeaterStats? stats;
    RepeaterTelemetry? tel;
    var id = const RepeaterIdentity();
    ClockCheck? clock;

    Future<void> part(String label, Future<void> Function() f) async {
      onStep?.call(label);
      try {
        await f();
      } on AdminException catch (e) {
        if (e.kind == AdminErrorKind.radioLost || e.kind == AdminErrorKind.notLoggedIn) rethrow;
        problems.add('$label: ${e.message}');
      }
    }

    await part('Status', () async => stats = await readStatus());
    if (!full) {
      // What the official MeshCore app does after a login: the status, nothing else. The clock comes from the login answer and
      // the firmware version is one `ver`. Telemetry, neighbours and settings are read when their page opens. (This used to
      // send up to 24 requests in a row, each retried twice, and held the radio for minutes after every login.)
      clock = loginClock;
      if (isAdmin && _firmwareText == null) await part('Firmware', () async => await readFirmware());
      id = RepeaterIdentity(firmware: _firmwareText);
      return RepeaterSnapshot(stats: stats, identity: id, clock: clock, problems: problems);
    }
    await part('Telemetry', () async => tel = await readTelemetry());
    await part('Clock', () async => clock = await readClock());
    if (isAdmin) {
      await part('Name and firmware', () async => id = await readIdentity());
    }
    return RepeaterSnapshot(stats: stats, telemetry: tel, identity: id, clock: clock, problems: problems);
  }

  /// Neighbours, newest heard first, paged until the repeater's total or 4 pages.
  Future<List<RepeaterNeighbour>> readNeighbours({int order = 0}) async {
    if (!_loggedIn) throw const AdminException(AdminErrorKind.notLoggedIn, 'Log in first.');
    final out = <RepeaterNeighbour>[];
    var total = 0;
    for (var page = 0; page < 4; page++) {
      final req = neighboursRequest(count: 8, offset: out.length, order: order, random: [page + 1, 7, 7, 7]);
      final b = await _binary(() => radio.binaryRequest(keyHex, req, timeout: _patience), 'neighbours', kind: RemoteKind.neighbours);
      final p = NeighbourPage.parse(b);
      if (p == null) throw const AdminException(AdminErrorKind.radio, 'The neighbor list could not be read.');
      total = p.total;
      out.addAll(p.entries);
      if (p.entries.isEmpty || out.length >= total) break;
    }
    return out;
  }

  /// The access list (admin only; a guest gets silence from the repeater, so this refuses first).
  Future<List<AclEntry>> readAcl() async {
    _requireAdmin();
    final b = await _binary(() => radio.binaryRequest(keyHex, accessListRequest, timeout: _patience), 'access list', kind: RemoteKind.acl);
    return parseAclList(b);
  }

  /// One setting's current value. Secrets are not read here.
  Future<SettingValue> readSetting(SettingDef def) async {
    final cmd = def.getCommand;
    if (def.secret || cmd == null) return SettingValue(def, ReadState.unsupported);
    try {
      final r = parseReply(await _cli(cmd, idempotent: true));
      return switch (r.kind) {
        ReplyKind.value => SettingValue(def, ReadState.ok, r.text),
        ReplyKind.unsupported => SettingValue(def, ReadState.unsupported),
        _ => SettingValue(def, ReadState.error),
      };
    } on AdminException catch (e) {
      if (e.kind == AdminErrorKind.silent) return SettingValue(def, ReadState.silent);
      rethrow;
    }
  }

  /// Reads the settings of [groups] (all non-secret ones). [onProgress] gets (done, total).
  /// [onValue] gets each value as soon as it is read, so a screen can show it at once instead of after the last one.
  Future<Map<String, SettingValue>> readSettings(
      {Iterable<SettingDef>? only, void Function(int done, int total)? onProgress, void Function(SettingValue v)? onValue, int giveUpAfterSilent = 0}) async {
    final defs = [for (final d in (only ?? repeaterSettings)) if (!d.secret && d.getCommand != null) d];
    final out = <String, SettingValue>{};
    var silentRun = 0;
    for (var i = 0; i < defs.length; i++) {
      onProgress?.call(i, defs.length);
      final v = out[defs[i].key] = await readSetting(defs[i]);
      onValue?.call(v);
      silentRun = v.state == ReadState.silent ? silentRun + 1 : 0;
      if (giveUpAfterSilent > 0 && silentRun >= giveUpAfterSilent) {
        throw const AdminException(AdminErrorKind.silent, 'The repeater stopped answering. Try again.');
      }
    }
    onProgress?.call(defs.length, defs.length);
    return out;
  }

  /// Whether a read-only password is set on the repeater: null when its firmware has none (before MeshCore 1.19) or it did
  /// not answer. The password itself is never kept, shown or logged.
  Future<bool?> hasReadOnlyPassword() async {
    _requireAdmin();
    final v = await _readBackValue(settingFor('ro.password')!, secret: true);
    return v?.isNotEmpty;
  }

  /// The region tree, then the default region. The tree answer is cut at 160 characters; when it is, the allowed and denied lists are used.
  /// [onNodes] gets the regions as soon as they are known: on a slow link the default region can take another minute.
  Future<RepeaterRegions> readRegions({void Function(RepeaterRegions r)? onNodes}) async {
    _requireAdmin();
    final (nodes, truncated) = await readRegionNodes();
    onNodes?.call(RepeaterRegions(nodes, null, truncated: truncated));
    return RepeaterRegions(nodes, _regionValue(await _cli('region default', idempotent: true), 'default scope is '), truncated: truncated);
  }

  /// The regions alone, without the default one.
  Future<(List<RepeaterRegionNode>, bool truncated)> readRegionNodes() async {
    _requireAdmin();
    final tree = await _cli('region', idempotent: true);
    if (_lacks(tree)) throw _noRegions;
    if (tree.length < 150) return (parseRegionTree(tree), false); // replies are cut near 160 characters, tag included
    final list = await _cli('region list allowed', idempotent: true);
    // No list on this firmware: the regions that came whole.
    if (_lacks(list)) return (parseRegionTree(tree.substring(0, math.max(0, tree.lastIndexOf('\n')))), true);
    final allowed = parseReply(list).text;
    final denied = parseReply(await _cli('region list denied', idempotent: true)).text;
    return (
      [
        for (final n in _names(allowed)) RepeaterRegionNode(n, 0, true),
        for (final n in _names(denied)) RepeaterRegionNode(n, 0, false),
      ],
      true
    );
  }

  static List<String> _names(String list) => list == '-none-' ? const [] : [for (final n in list.split(',')) if (n.trim().isNotEmpty) n.trim()];

  static bool _lacks(String reply) => const {ReplyKind.unsupported, ReplyKind.error}.contains(parseReply(reply).kind);
  static const _noRegions = AdminException(AdminErrorKind.refused, 'Its firmware does not have this.');

  static String? _regionValue(String reply, String marker) {
    final i = reply.indexOf(marker);
    if (i < 0) return null;
    final v = reply.substring(i + marker.length).trim();
    return v == '<null>' ? null : v;
  }

  // ------------------------------------------------------------------ settings: plan, apply, verify, undo

  /// Checks [rawValue] against the setting's rules, reads the current value, and says what applying would do. Sends nothing
  /// that changes anything.
  /// [known] is the value already read in this visit: it is used instead of asking the repeater again.
  /// With [read] false an unknown current value is not asked for.
  Future<ChangePlan> plan(SettingDef def, String rawValue, {String? known, bool read = true}) async {
    _requireAdmin();
    if (_boardName == null && def.key == 'tx') {
      try {
        await _readBoard();
      } on AdminException catch (_) {}
    }
    final bad = def.validate(rawValue, _board);
    if (bad != null) throw AdminException(AdminErrorKind.refused, bad);
    final next = def.normalize(rawValue);
    String? current;
    if (known != null) {
      current = known;
    } else if (read && !def.secret && def.getCommand != null) {
      final v = await readSetting(def);
      current = v.value;
    }
    final same = current != null && def.matches(current, next);
    return ChangePlan(def, current, next, same, def.consequence(current, next), def.warnings(current, next, _board), def.typedPhrase(current, next));
  }

  static String? _confirmProblem(ChangePlan p, Confirmation c) {
    if (!c.acknowledged) return 'Confirm first.';
    final phrase = p.typedPhrase;
    if (phrase != null && c.typed.trim() != phrase) return 'Type $phrase exactly to go on.';
    return null;
  }

  /// Sends the change, reads it back and reports. Never retried: a lost reply is answered by a read-back, not a resend.
  Future<AppliedChange> apply(ChangePlan plan, Confirmation confirmation) async {
    _requireAdmin();
    final def = plan.def;
    assert(def.danger != Danger.bricking || plan.typedPhrase != null, 'a bricking setting must have a typed phrase');
    final problem = _confirmProblem(plan, confirmation);
    if (problem != null) throw AdminException(AdminErrorKind.refused, problem);
    final cmd = def.command(plan.next);
    final verdict = classifyCommand(cmd);
    if (!(verdict.kind == CliKind.write || (def.key == 'password' && cmd.startsWith('password ')))) {
      throw AdminException(AdminErrorKind.refused, verdict.reason);
    }
    if (def.key != 'password' && settingFor(verdict.settingKey ?? '') == null) {
      throw const AdminException(AdminErrorKind.refused, 'That setting is not one MeshSonar can change.');
    }
    // write gap
    final last = _lastWrite;
    if (last != null) {
      final since = _clock().difference(last);
      if (since < limits.writeGap) await _delay(limits.writeGap - since);
    }
    _lastWrite = _clock();

    String? reply;
    var lost = false;
    try {
      reply = await _cli(cmd, idempotent: false);
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) rethrow;
      lost = true;
    }
    final shown = reply == null ? null : redactReply(cmd, reply);
    final parsed = reply == null ? null : parseReply(reply);
    if (parsed != null && (parsed.kind == ReplyKind.error || parsed.kind == ReplyKind.unsupported)) {
      return AppliedChange(plan, ApplyOutcome.rejected, null, shown, false, _clock());
    }
    final result = await _verify(plan, replyText: reply, replyLost: lost, shown: shown);
    if (def.effect == TakesEffect.afterReboot && result.outcome != ApplyOutcome.rejected && result.outcome != ApplyOutcome.notApplied) {
      _pendingReboot.add(def.key);
    }
    return result;
  }

  Future<AppliedChange> _verify(ChangePlan plan, {String? replyText, required bool replyLost, String? shown}) async {
    final def = plan.def;
    final now = _clock();
    // admin password: the repeater echoes it back in its reply; compare there, and tell the person to test it with a login
    if (def.key == 'password') {
      if (replyText != null && replyText.contains('password now: ')) {
        final echoed = replyText.substring(replyText.indexOf('password now: ') + 'password now: '.length).trim();
        return AppliedChange(plan, echoed == plan.next ? ApplyOutcome.verified : ApplyOutcome.mismatch, null, shown, replyLost, now);
      }
      return AppliedChange(plan, ApplyOutcome.unverified, null, shown, replyLost, now);
    }
    final got = await _readBackValue(def, secret: def.secret);
    if (got == null) return AppliedChange(plan, ApplyOutcome.unverified, null, shown, replyLost, now);
    if (def.matches(got, plan.next)) {
      return AppliedChange(plan, ApplyOutcome.verified, def.secret ? null : got, shown, replyLost, now);
    }
    final prev = plan.current;
    if (prev != null && def.matches(got, prev)) {
      return AppliedChange(plan, replyLost ? ApplyOutcome.notApplied : ApplyOutcome.mismatch, got, shown, replyLost, now);
    }
    return AppliedChange(plan, ApplyOutcome.mismatch, def.secret ? null : got, shown, replyLost, now);
  }

  /// Reads a value back (idempotent, retried). For a secret the value is only compared by the caller, never kept or logged
  /// (the log redacts `get guest.password`).
  Future<String?> _readBackValue(SettingDef def, {bool secret = false}) async {
    final cmd = def.getCommand;
    if (cmd == null) return null;
    try {
      final r = parseReply(await _cli(cmd, idempotent: true));
      return r.kind == ReplyKind.value ? r.text : null;
    } on AdminException catch (e) {
      if (e.kind == AdminErrorKind.silent) return null;
      rethrow;
    }
  }

  /// "Could not verify: tap to re-check": reads the setting again and reports.
  Future<AppliedChange> recheck(AppliedChange c) async {
    _requireAdmin();
    if (c.plan.def.key == 'password') {
      return AppliedChange(c.plan, c.outcome, null, c.replyText, c.replyLost, _clock());
    }
    final v = await _verify(c.plan, replyText: null, replyLost: c.replyLost, shown: c.replyText);
    return v;
  }

  /// Puts the previous value back. Goes through [plan] and [apply] again, so it is confirmed, read back and verified like
  /// any change. Throws when there is nothing to put back.
  Future<ChangePlan> planUndo(AppliedChange c) {
    if (!c.canUndo) throw const AdminException(AdminErrorKind.refused, 'There is no earlier value to put back.');
    return plan(c.plan.def, c.plan.current!);
  }

  // ------------------------------------------------------------------ actions

  Duration? _cooldown(String name, Duration d) {
    final last = _lastAction[name];
    if (last == null) return null;
    final left = d - _clock().difference(last);
    return left > Duration.zero ? left : null;
  }

  Future<ActionResult> _action(String cmd, String cooldownName, Duration cooldown, Confirmation c) async {
    _requireAdmin();
    if (!c.acknowledged) throw const AdminException(AdminErrorKind.refused, 'Confirm first.');
    final wait = _cooldown(cooldownName, cooldown);
    if (wait != null) {
      throw AdminException(AdminErrorKind.rateLimited, 'Wait ${wait.inSeconds + 1} s before sending that again.', retryAfter: wait);
    }
    _lastAction[cooldownName] = _clock();
    try {
      final r = parseReply(await _cli(cmd));
      return ActionResult(r.kind != ReplyKind.error && r.kind != ReplyKind.unsupported, r.text);
    } on AdminException catch (e) {
      if (e.kind == AdminErrorKind.silent) {
        return const ActionResult(false, 'No answer. It may still have been sent: check before sending again.');
      }
      rethrow;
    }
  }

  /// A flood advert (about 0.35 s of airtime on every repeater that passes it on) or a zero-hop one (direct neighbours only).
  Future<ActionResult> sendAdvert({required bool flood, required Confirmation confirmation}) =>
      _action(flood ? 'advert' : 'advert.zerohop', flood ? 'advert' : 'advert.zerohop', limits.advertCooldown, confirmation);

  /// Asks the repeater to look for neighbors; it fills its table for about 60 s. Limit: 4 per 2 minutes.
  Future<ActionResult> discoverNeighbours(Confirmation confirmation) =>
      _action('discover.neighbors', 'discover', limits.discoverCooldown, confirmation);

  /// `clock sync`: the repeater sets its clock to this radio's clock plus 1 s, only if that is forward. A repeater that is
  /// AHEAD stays ahead (the firmware never goes backwards).
  Future<ActionResult> syncClock(Confirmation confirmation) async {
    final r = await _action('clock sync', 'clock', const Duration(seconds: 10), confirmation);
    if (r.message.contains('cannot go backwards')) {
      return clockIsAhead;
    }
    return r;
  }

  /// What [syncClock] answers for a clock that is ahead; [setClockBack] is the way out.
  static const clockIsAhead = ActionResult(false, 'Its clock is ahead of your radio\'s, and it never sets its clock backwards.');

  /// A clock that is ahead: `clkreboot` restarts the repeater with an old date (May 2024 in the official firmware), and from
  /// there the clock goes forward to your radio's time. Until the second step its announces look old, so both are done here.
  Future<ActionResult> setClockBack(Confirmation confirmation) async {
    final before = (await readStatus()).upTimeSecs;
    await reboot(confirmation, clearClock: true);
    if (await waitForReturn(uptimeBeforeSecs: before) == null) {
      return const ActionResult(false, 'It has not come back yet. Log in again in a minute and tap "Sync clock".');
    }
    _lastAction.remove('clock'); // the refused sync a moment ago does not hold this one up
    return syncClock(confirmation);
  }

  /// Reboots the repeater. It is silent about it. Typed confirmation. Afterwards [waitForReturn] says when it came back.
  /// [clearClock]: with `clkreboot`, see [setClockBack].
  Future<ActionResult> reboot(Confirmation confirmation, {bool clearClock = false}) async {
    final command = clearClock ? 'clkreboot' : 'reboot';
    _requireAdmin();
    if (!confirmation.acknowledged || confirmation.typed.trim() != 'REBOOT') {
      throw const AdminException(AdminErrorKind.refused, 'Type REBOOT exactly to go on.');
    }
    await _exclusive(() async {
      await _takeCli();
      _commandsSent++;
      _note(AdminLogKind.sent, command);
      try {
        await radio.runTaggedCli(keyHex, _nextTag(), command, timeout: const Duration(seconds: 3));
      } on ClaimRadioException {
        // the repeater does not answer a reboot
      }
    });
    _pendingReboot.clear();
    return const ActionResult(true, 'Reboot sent. It is off the air for a few seconds.');
  }

  /// Polls the status until the repeater answers with an uptime shorter than [uptimeBefore] (it restarted). Null if it did
  /// not come back in [attempts] x [every].
  Future<Duration?> waitForReturn({required int uptimeBeforeSecs, int attempts = 8, Duration every = const Duration(seconds: 10)}) async {
    final start = _clock();
    for (var i = 0; i < attempts; i++) {
      await _delay(every);
      try {
        final s = await readStatus(timeout: const Duration(seconds: 6));
        if (s.upTimeSecs < uptimeBeforeSecs) return _clock().difference(start);
      } on AdminException {
        // still down
      }
    }
    return null;
  }

  // ------------------------------------------------------------------ regions (typed, read back)

  /// Sets the default flood scope to an EXISTING region. `region default <name>` creates a region when the name is not
  /// found, so a typo would add one: the name must be in [known] (from [readRegions]).
  Future<AppliedChange> setDefaultRegion(String name, {required RepeaterRegions known, required Confirmation confirmation}) async {
    _requireAdmin();
    if (!known.has(name) && name != '<null>') throw AdminException(AdminErrorKind.refused, '"$name" is not a region on this repeater.');
    _checkRegionName(name);
    if (!confirmation.acknowledged) throw const AdminException(AdminErrorKind.refused, 'Confirm first.');
    final before = known.defaultScope ?? '<null>';
    String? reply;
    var lost = false;
    try {
      reply = await _cli('region default $name');
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) rethrow;
      lost = true;
    }
    final parsed = reply == null ? null : parseReply(reply);
    final def = _regionDef;
    final plan = ChangePlan(def, before, name, before == name, 'Sets the default flood scope to $name.', const [], null);
    if (parsed != null && parsed.kind == ReplyKind.error) return AppliedChange(plan, ApplyOutcome.rejected, null, reply, false, _clock());
    String? now;
    try {
      now = _regionValue(await _cli('region default', idempotent: true), 'default scope is ') ?? '<null>';
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) rethrow;
    }
    final outcome = now == null
        ? ApplyOutcome.unverified
        : now == name
            ? ApplyOutcome.verified
            : now == before
                ? (lost ? ApplyOutcome.notApplied : ApplyOutcome.mismatch)
                : ApplyOutcome.mismatch;
    return AppliedChange(plan, outcome, now, reply, lost, _clock());
  }

  /// Allows or denies flooding for one existing region, then saves. `denyf *` (everything) needs the typed phrase DENY ALL.
  Future<AppliedChange> setRegionFlood(String name, {required bool allow, required RepeaterRegions known, required Confirmation confirmation}) async {
    _requireAdmin();
    if (!known.has(name)) throw AdminException(AdminErrorKind.refused, '"$name" is not a region on this repeater.');
    _checkRegionName(name);
    final deny = !allow;
    final phrase = (deny && name == '*') ? 'DENY ALL' : null;
    if (!confirmation.acknowledged || (phrase != null && confirmation.typed.trim() != phrase)) {
      throw AdminException(AdminErrorKind.refused, phrase == null ? 'Confirm first.' : 'Type $phrase exactly to go on.');
    }
    final was = known.nodes.firstWhere((n) => n.name == name).floodAllowed;
    final cmd = 'region ${allow ? 'allowf' : 'denyf'} $name';
    String? reply;
    var lost = false;
    try {
      reply = await _cli(cmd);
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) rethrow;
      lost = true;
    }
    final plan = ChangePlan(_regionDef, was ? 'allowed' : 'denied', allow ? 'allowed' : 'denied', was == allow,
        '${allow ? 'Allows' : 'Stops'} flood packets for region $name.', const [], phrase);
    if (reply != null && parseReply(reply).kind == ReplyKind.error) return AppliedChange(plan, ApplyOutcome.rejected, null, reply, false, _clock());
    // save, then read back
    try {
      await _cli('region save');
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) rethrow;
    }
    bool? now;
    try {
      final r = await _cli('region get $name', idempotent: true);
      now = r.trimRight().endsWith(' F');
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) rethrow;
    }
    final outcome = now == null
        ? ApplyOutcome.unverified
        : now == allow
            ? ApplyOutcome.verified
            : (lost ? ApplyOutcome.notApplied : ApplyOutcome.mismatch);
    return AppliedChange(plan, outcome, now == null ? null : (now ? 'allowed' : 'denied'), reply, lost, _clock());
  }

  /// Adds a region, removes one, allows or denies its flood packets, or keeps the changes across a reboot. One command, one answer; the changes
  /// are lost at a reboot until [RegionEdit.save].
  Future<ActionResult> editRegion(RegionEdit edit, [String name = '']) async {
    _requireAdmin();
    if (edit != RegionEdit.save) _checkRegionName(name);
    final r = parseReply(await _cli('region ${edit.word}${name.isEmpty ? '' : ' $name'}'));
    return ActionResult(r.isOk, r.text);
  }

  /// The region its own adverts and floods carry; null when it has none.
  Future<String?> readDefaultRegion() async {
    _requireAdmin();
    final reply = await _cli('region default', idempotent: true);
    if (_lacks(reply)) throw _noRegions;
    return _regionValue(reply, 'default scope is ');
  }

  /// Sets it, or clears it when [name] is empty. A repeater adds a region it does not have yet.
  Future<ActionResult> writeDefaultRegion(String name) async {
    _requireAdmin();
    if (name.isNotEmpty) _checkRegionName(name);
    final r = parseReply(await _cli('region default ${name.isEmpty ? '<null>' : name}'));
    return ActionResult(r.kind != ReplyKind.error && r.kind != ReplyKind.unsupported, r.text);
  }

  /// Gives the repeater a new identity: [privateKeyHex] is the expanded private key, 128 hex. Used after a reboot. The key is never logged.
  Future<ActionResult> setIdentity(String privateKeyHex) async {
    _requireAdmin();
    if (!RegExp(r'^[0-9a-fA-F]{128}$').hasMatch(privateKeyHex)) throw const AdminException(AdminErrorKind.refused, 'That is not a private key.');
    final String reply;
    try {
      reply = await _cli('set prv.key $privateKeyHex');
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) rethrow;
      return const ActionResult(false, 'No answer. It may have the new key now. Keep the keys and save again to be sure.');
    }
    final r = parseReply(reply);
    final ok = r.isOk;
    if (ok) _pendingReboot.add('prv.key');
    return ActionResult(ok, ok ? 'Reboot to use the new key.' : 'It did not accept that key.');
  }

  void _checkRegionName(String n) {
    if (n.isEmpty || n.contains(' ') || RegExp(r'[\x00-\x1f|]').hasMatch(n) || n.length > 30) {
      throw const AdminException(AdminErrorKind.refused, 'That is not a region name.');
    }
  }

  static final SettingDef _regionDef = SettingDef.regionPlaceholder();

  // ------------------------------------------------------------------ access list edits

  /// Removes an entry (`setperm <key> 0`). A prefix is enough to remove. Never the key this radio logged in with. [known] is the list as read
  /// in this visit: it is used instead of asking for it again before the change.
  Future<AppliedChange> removeAclEntry(String keyOrPrefixHex, {required Confirmation confirmation, List<AclEntry>? known}) =>
      _setPerm(keyOrPrefixHex, AclRole.guest, confirmation, known);

  /// Sets a role. Anything but removal needs the FULL 64-hex key (a partial key works only for removal).
  Future<AppliedChange> setAclRole(String fullKeyHex, AclRole role, {required Confirmation confirmation, List<AclEntry>? known}) =>
      _setPerm(fullKeyHex, role, confirmation, known);

  Future<AppliedChange> _setPerm(String hex, AclRole role, Confirmation c, List<AclEntry>? known) async {
    _requireAdmin();
    final k = hex.toLowerCase();
    if (!RegExp(r'^[0-9a-f]+$').hasMatch(k) || k.length < 12 || k.length > 64 || k.length.isOdd) {
      throw const AdminException(AdminErrorKind.refused, 'That is not a key.');
    }
    if (role != AclRole.guest && k.length != 64) {
      throw const AdminException(AdminErrorKind.refused, 'Changing a role needs the full key. Only removal works with a partial key.');
    }
    final self = selfKey?.toLowerCase();
    if (self != null && (self.startsWith(k) || k.startsWith(self.substring(0, math.min(12, self.length))))) {
      throw const AdminException(AdminErrorKind.refused, 'This is your own radio. Removing or changing it would lock you out.');
    }
    final phrase = role == AclRole.admin ? 'GRANT ADMIN' : null;
    if (!c.acknowledged || (phrase != null && c.typed.trim() != phrase)) {
      throw AdminException(AdminErrorKind.refused, phrase == null ? 'Confirm first.' : 'Type $phrase exactly to go on.');
    }
    final before = known ?? await readAcl();
    final prefix = k.substring(0, 12);
    final had = before.where((e) => e.prefixHex == prefix).map((e) => e.role).cast<AclRole?>().firstWhere((_) => true, orElse: () => null);
    String? reply;
    var lost = false;
    try {
      reply = await _cli('setperm $k ${role.value}');
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) rethrow;
      lost = true;
    }
    final plan = ChangePlan(_aclDef, had?.label ?? 'none', role == AclRole.guest ? 'removed' : role.label, false,
        role == AclRole.guest ? 'Removes ${prefix.substring(0, 8)}... from the access list.' : 'Gives ${prefix.substring(0, 8)}... the role ${role.label}.', const [], phrase);
    if (reply != null && parseReply(reply).kind == ReplyKind.error) return AppliedChange(plan, ApplyOutcome.rejected, null, reply, false, _clock());
    List<AclEntry>? after;
    try {
      after = await readAcl();
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) rethrow;
    }
    if (after == null) return AppliedChange(plan, ApplyOutcome.unverified, null, reply, lost, _clock());
    final now = after.where((e) => e.prefixHex == prefix).map((e) => e.role).cast<AclRole?>().firstWhere((_) => true, orElse: () => null);
    final ok = role == AclRole.guest ? now == null : now == role;
    return AppliedChange(plan, ok ? ApplyOutcome.verified : (lost && now == had ? ApplyOutcome.notApplied : ApplyOutcome.mismatch),
        now?.label ?? 'none', reply, lost, _clock());
  }

  static final SettingDef _aclDef = SettingDef.accessPlaceholder();

  // ------------------------------------------------------------------ console

  /// What stops [line] before it is sent: a mistake in it, or a question to ask first. Null when it can go out.
  ConsoleResult? consoleCheck(String line, {bool confirmed = false}) {
    final c = tidyCommand(line);
    final problem = commandProblem(c);
    if (problem != null) return ConsoleRefused(problem);
    final set = RegExp(r'^set (\S+) (.+)$').firstMatch(c);
    final wrong = set == null ? null : settingFor(set[1]!)?.validate(set[2]!, _board);
    if (wrong != null) return ConsoleRefused(wrong);
    final warning = commandWarning(c);
    if (warning != null && !confirmed) return ConsoleAsk(c, warning);
    return null;
  }

  /// A line typed under Commands, sent as typed, as in the official app. What cannot work over the air or has a wrong value is
  /// refused with the reason. A command with a [commandWarning] comes back as a [ConsoleAsk]; with [confirmed] it is sent.
  Future<ConsoleResult> console(String line, {bool confirmed = false}) async {
    final c = tidyCommand(line);
    final first = consoleCheck(c, confirmed: confirmed);
    if (first != null) return first;
    try {
      return ConsoleReply(await _cli(c, idempotent: isReadCommand(c)));
    } on AdminException catch (e) {
      if (e.kind != AdminErrorKind.silent) return ConsoleRefused(e.message, sent: e.kind == AdminErrorKind.cancelled);
      if (isSilentCommand(c)) return const ConsoleReply('Sent. It does not answer this one.');
      return ConsoleRefused(isReadCommand(c) ? e.message : 'No answer. It may still have worked: read it back before you send it again.', sent: true);
    }
  }

  // ------------------------------------------------------------------ observer (read only)

  /// Read-only uplink status of an observer build: `get mqtt.status`, `mqtt.stats`, per-slot diagnostics, memory. Only
  /// status commands are sent (never a password, token or username). Server URLs are shown with any credentials removed.
  Future<Map<String, String>> readObserverRaw({void Function(int done, int total)? onProgress}) async {
    _requireAdmin();
    final cmds = [
      'get mqtt.status', 'get mqtt.stats', 'get mqtt.iata', 'get mqtt.origin', 'memory', 'get mqtt.ntp.diag',
      for (var i = 1; i <= 6; i++) ...['get mqtt$i.diag', 'get mqtt$i.preset', 'get mqtt$i.server'],
    ];
    final out = <String, String>{};
    for (var i = 0; i < cmds.length; i++) {
      onProgress?.call(i, cmds.length);
      final c = cmds[i];
      try {
        final r = parseReply(await _cli(c, idempotent: true));
        out[c] = c.endsWith('.server') ? redactUrl(r.text) : r.text;
      } on AdminException catch (e) {
        if (e.kind != AdminErrorKind.silent) rethrow;
      }
    }
    onProgress?.call(cmds.length, cmds.length);
    return out;
  }
}

/// A server URL without `user:password@`.
String redactUrl(String url) => url.replaceFirstMapped(RegExp(r'^([a-z][a-z0-9+.-]*://)[^/@\s]*@'), (m) => '${m[1]}');

/// Parses the `region` dump: one region per line, indented one space per level, `^` after the home region's name, ` F` at
/// the end when flooding is allowed (RegionMap::printChildRegions).
List<RepeaterRegionNode> parseRegionTree(String dump) {
  final out = <RepeaterRegionNode>[];
  for (final raw in dump.split('\n')) {
    if (raw.trim().isEmpty) continue;
    var depth = 0;
    while (depth < raw.length && raw[depth] == ' ') {
      depth++;
    }
    final body = raw.trim();
    final allowed = body.endsWith(' F');
    var name = (allowed ? body.substring(0, body.length - 2) : body).trim();
    if (name.endsWith('^')) name = name.substring(0, name.length - 1);
    if (name.isEmpty) continue;
    out.add(RepeaterRegionNode(name, depth, allowed));
  }
  return out;
}

/// Hex of a key for display of the first [n] bytes.
String keyPrefixHex(Uint8List key, [int n = 6]) => toHex(key.take(n).toList());
