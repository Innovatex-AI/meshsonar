// LaunchReconnect: after the system closed the app (jetsam) and it started again, or when it comes back to the front with
// the link gone, connect to the starred saved radio (saved_radios_store.dart), without the person doing anything.
//
//  * Settings > Radio > Auto-connect ([mode]) decides when: On = at launch and on every return to the front (default);
//    Off = never by itself. On also reconnects when the link drops by itself while the app runs ([onDropped], build 90). The Reconnect button (reason 'button') is the person asking, so it runs in every mode.
//    Mid-drive reconnect is AppState's own loop and is not affected.
//  * Build 77 (round 5 R1): a radio connected any other way (by hand, from the connect screen) ends the "Could not reach"
//    state at once ([radioConnected]), and the person can [dismiss] it.
//  * Starts within about a second of launch; tries with growing waits (1, 3, 6, 10, 15, 20, 30, 30 s: about two minutes)
//    then says so ("Could not reach"). It does NOT stop there (Andy, 2026-12-20: the radio keeps storing messages while the
//    phone is away, and the app must pull them when the radio is back): while auto-connect is On it keeps trying once every
//    [watchEvery] (60 s) until the radio answers, the person disconnects or picks another radio, or switches auto-connect
//    Off. Before this a radio that came back after two minutes was never re-read until the app was opened again. The
//    person can always press Reconnect.
//  * Does nothing when no radio is saved, when the person disconnected or handed the radio over on purpose (the store holds
//    auto-connect until the next connect), when a radio is already connected, or when [blocked] says so.
//  * [state] and [statusText] are what the Chat tab shows: "Reconnecting to <radio>…".
//  * It uses the app's normal connect path ([connect] = AppState.connect), so every other state (antenna prompt, claims,
//    chat session binding) behaves as after a manual connect.
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import '../core/app_foreground.dart';
import '../core/front_timeout.dart';
import '../radio/radio_api.dart';
import 'alert_prefs.dart';
import 'ble_lifecycle_log.dart';
import 'saved_radios_store.dart';

enum LaunchReconnectState { idle, waiting, connecting, connected, gaveUp }

/// How the car's Connect ended ([LaunchReconnect.askedFor]).
enum AskedConnect { connected, noAnswer, stillTrying, noRadio }

class LaunchReconnect extends ChangeNotifier {
  final SavedRadiosStore store;
  final Future<bool> Function(RadioDevice device) connect;
  final bool Function() isConnected;
  final bool Function() blocked;

  /// Settings > Radio > Auto-connect, read at the moment it matters.
  final AutoConnectMode Function() mode;
  final BleLifecycleLog? log;

  /// Wait before try n (1-based). Tests replace it.
  final Duration Function(int attempt) delay;

  /// Waits [d]. Tests replace it with an instant one.
  final Future<void> Function(Duration d) wait;
  final int maxAttempts;

  LaunchReconnect({
    required this.store,
    required this.connect,
    required this.isConnected,
    this.blocked = _never,
    this.mode = _always,
    this.log,
    this.delay = defaultDelay,
    Future<void> Function(Duration d)? wait,
    this.maxAttempts = 8,
    this.watchEvery = const Duration(seconds: 60),
    bool? holdInBackground,
  })  : holdInBackground = holdInBackground ?? Platform.isIOS,
        wait = wait ?? ((d) => frontDelay(d, endInBackground: holdInBackground ?? Platform.isIOS));

  /// iOS stops the app soon after it leaves the front. A connect request made before that stays open and wakes the app when
  /// the radio is back (front_timeout.dart), so a waiting try is made at once.
  final bool holdInBackground;
  void _onFront(bool front) {
    if (!front) unawaited(_watchTick());
  }


  /// After the quick tries gave up: one more try this often while auto-connect is On ([_watchTick]).
  final Duration watchEvery;
  Timer? _watch;
  bool _watchBusy = false;

  /// True while the slow "keep trying" loop runs after the quick tries gave up.
  bool get watching => _watch != null;

  DateTime? _restartUntil;

  /// The person restarted the radio from the app, so its link drops now and comes back within [within]: the app connects
  /// again by itself then, also with auto-connect Off.
  void radioRestarts({Duration within = const Duration(minutes: 2)}) => _restartUntil = DateTime.now().add(within);

  /// A restart ordered from the app is under way.
  bool get restartExpected => _restartUntil != null && DateTime.now().isBefore(_restartUntil!);

  static bool _never() => false;
  static AutoConnectMode _always() => AutoConnectMode.always;
  static Duration defaultDelay(int n) => Duration(seconds: const [1, 3, 6, 10, 15, 20, 30, 30][(n - 1).clamp(0, 7)]);

  LaunchReconnectState _state = LaunchReconnectState.idle;
  SavedRadio? _radio;
  int _attempt = 0;
  bool _cancel = false;

  /// The person disconnected (or picked another radio) since the last connect: a drop that follows is theirs, not the
  /// radio's. Set by [cancel], cleared by [radioConnected]. The saved-radios hold is written a moment later (async), so
  /// [onDropped] cannot rely on it alone.
  bool _released = false;
  Future<void>? _running;

  LaunchReconnectState get state => _state;
  int get attempt => _attempt;
  String? get radioName => _radio?.displayName;
  bool get active => _state == LaunchReconnectState.waiting || _state == LaunchReconnectState.connecting;

  /// "Reconnecting to Radio X…" while it works, a plain sentence when it gave up, null otherwise.
  String? get statusText => switch (_state) {
        LaunchReconnectState.waiting || LaunchReconnectState.connecting => 'Reconnecting to ${_radio?.displayName ?? 'your radio'}…',
        LaunchReconnectState.gaveUp =>
          'Could not reach ${_radio?.displayName ?? 'your radio'}. Is it on, nearby, and not connected to another app?',
        _ => null,
      };

  void _set(LaunchReconnectState s) {
    if (_state == s) return;
    _state = s;
    notifyListeners();
  }

  /// Starts (or joins) the retry loop. Returns when it connected, gave up or was cancelled. [reason] 'launch' needs a mode
  /// that connects at launch, 'foreground' needs Always; anything else (the Reconnect button) is the person asking.
  Future<void> run({String reason = 'launch'}) => _running ??= _run(reason).whenComplete(() => _running = null);

  static bool _isAsked(String reason) => reason == 'button' || reason == 'carplay';

  /// Ends the wait before the next try.
  Completer<void>? _hurry;

  /// The car's Connect: one try now, and an answer within [answerIn], since the car waits 20 s for it. The tries go on after
  /// that. A try already open is waited for, never cut short: on an iPhone it may be the one that wakes the app.
  Future<AskedConnect> askedFor({Duration answerIn = const Duration(seconds: 15)}) async {
    if (isConnected()) return AskedConnect.connected;
    if (!store.loaded) await store.load();
    final target = store.askedTarget;
    if (target == null) return AskedConnect.noRadio;
    _radio = target;
    final out = Completer<AskedConnect>();
    void done(AskedConnect r) {
      if (!out.isCompleted) out.complete(r);
    }

    final before = _failed;
    void look() {
      if (isConnected()) {
        done(AskedConnect.connected);
      } else if (_failed > before) {
        done(AskedConnect.noAnswer);
      }
    }

    addListener(look);
    final limit = Timer(answerIn, () => done(isConnected() ? AskedConnect.connected : AskedConnect.stillTrying));
    final hurry = _hurry;
    if (_running != null && hurry != null && !hurry.isCompleted) hurry.complete();
    if (_running == null && !_watchBusy && blocked()) {
      log?.add('reconnect', 'asked for: another connect is open');
    } else if (!_watchBusy) {
      unawaited(run(reason: 'carplay').whenComplete(look));
    }
    final r = await out.future;
    limit.cancel();
    removeListener(look);
    return r;
  }

  /// Tries that ended without the radio, since the app started.
  int _failed = 0;
  void _tryFailed() {
    _failed++;
    notifyListeners();
  }

  Future<void> _run(String reason) async {
    _cancel = false;
    final m = mode();
    final ordered = restartExpected;
    _restartUntil = null;
    if (ordered) {
      log?.add('reconnect', 'the radio restarts: connects again when it is back');
    } else if ((reason == 'launch' && !m.atLaunch) || ((reason == 'foreground' || reason == 'dropped') && !m.onForeground)) {
      log?.add('reconnect', 'skip ($reason): auto-connect ${m.label}');
      return;
    }
    if (!store.loaded) await store.load();
    if (_isAsked(reason) && store.askedTarget != null) {
      // Before build 179 a press after a disconnect on purpose did nothing at all, and the car said the radio did not answer.
      _released = false;
      if (store.autoConnectHeld) await store.releaseHold();
    }
    final radio = store.autoConnectTarget;
    if (radio == null) {
      log?.add('reconnect', store.autoConnectHeld ? 'skip ($reason): released on purpose' : 'skip ($reason): no saved radio');
      return;
    }
    if (isConnected()) {
      _set(LaunchReconnectState.connected);
      return;
    }
    if (blocked()) {
      log?.add('reconnect', 'skip ($reason): blocked');
      return;
    }
    _radio = radio;
    _attempt = 0;
    log?.add('reconnect', 'start ($reason) radio="${radio.displayName}"');
    while (_attempt < maxAttempts && !_cancel) {
      _attempt++;
      _set(LaunchReconnectState.waiting);
      await Future.any([wait(delay(_attempt)), (_hurry = Completer<void>()).future]);
      if (_cancel) break;
      if (isConnected()) {
        _set(LaunchReconnectState.connected);
        log?.add('reconnect', 'connected by someone else');
        return;
      }
      if (blocked()) break;
      _set(LaunchReconnectState.connecting);
      log?.add('reconnect', 'try $_attempt');
      bool ok;
      try {
        ok = await connect(radio.device);
      } catch (e) {
        ok = false;
        log?.add('reconnect', 'try $_attempt error ${e.runtimeType}');
      }
      if (ok) {
        _set(LaunchReconnectState.connected);
        log?.add('reconnect', 'connected after $_attempt ${_attempt == 1 ? 'try' : 'tries'}');
        return;
      }
      _tryFailed();
    }
    if (_cancel || blocked()) {
      _set(LaunchReconnectState.idle);
      log?.add('reconnect', 'stopped');
      return;
    }
    _set(LaunchReconnectState.gaveUp);
    log?.add('reconnect', 'gave up after $_attempt tries');
    _startWatch();
  }

  void _startWatch() {
    if (!mode().onForeground || _released) return;
    _stopWatch();
    if (holdInBackground) AppForeground.addListener(_onFront);
    _watch = Timer.periodic(watchEvery, (_) => unawaited(_watchTick()));
    log?.add('reconnect', 'keeps trying every ${watchEvery.inSeconds} s');
  }

  void _stopWatch() {
    _watch?.cancel();
    _watch = null;
    AppForeground.removeListener(_onFront);
  }

  /// One slow try. Skipped while a quick loop or a manual connect runs, or the drive's own reconnect ([blocked]).
  Future<void> _watchTick() async {
    if (_watchBusy || _running != null) return;
    if (_cancel || _released || !mode().onForeground) {
      _stopWatch();
      return;
    }
    if (isConnected()) {
      _stopWatch();
      return;
    }
    if (blocked()) return;
    final radio = store.autoConnectTarget;
    if (radio == null) {
      _stopWatch();
      return;
    }
    _watchBusy = true;
    bool ok;
    try {
      ok = await connect(radio.device);
    } catch (_) {
      ok = false;
    } finally {
      _watchBusy = false;
    }
    if (!ok) return _tryFailed();
    _stopWatch();
    _radio = radio;
    _set(LaunchReconnectState.connected);
    log?.add('reconnect', 'connected: the radio is back');
  }

  /// A radio is connected (by this loop, by hand, by the drive's own reconnect): nothing is left to say. A "Could not
  /// reach" line goes at once; a loop still waiting ends at its next check.
  void radioConnected() {
    _released = false;
    _stopWatch();
    if (_state == LaunchReconnectState.gaveUp) {
      log?.add('reconnect', 'cleared: a radio is connected');
      _set(LaunchReconnectState.idle);
    } else {
      notifyListeners(); // the car may be waiting for it ([askedFor])
    }
  }

  /// The person closed the "Could not reach" line (the slow tries go on: the line only goes away). Reconnect stays one tap
  /// away on the Drive tab and in More > Radio.
  void dismiss() {
    if (_state != LaunchReconnectState.gaveUp) return;
    log?.add('reconnect', 'dismissed');
    _set(LaunchReconnectState.idle);
  }

  /// The person did something that decides it (disconnected, picked another radio): stop.
  void cancel() {
    _cancel = true;
    _released = true;
    _restartUntil = null;
    _stopWatch();
    _set(LaunchReconnectState.idle); // the Dock's Cancel must show at once, not after the current wait ends
  }

  /// Settings > Radio > Auto-connect changed. Off stops a running loop and clears a "Could not reach" line, so the strip never
  /// nags about a connect the person switched off.
  void modeChanged() {
    if (mode() != AutoConnectMode.off) return;
    _cancel = true;
    _stopWatch();
    if (!active) _set(LaunchReconnectState.idle);
  }

  /// The link dropped by itself while the app runs (walked out of range, the radio rebooted or its battery sagged). A
  /// standard companion app reconnects then without being asked; before build 90 this app waited for the next return to
  /// the front. Same rules as [onForeground]: mode Always, not when released on purpose (the store holds auto-connect),
  /// not while a drive's own reconnect or a manual connect runs ([blocked]).
  Future<void> onDropped() async {
    if (_released || !(mode().onForeground || restartExpected)) return;
    if (_running != null || isConnected()) return;
    if (_state == LaunchReconnectState.connected) _set(LaunchReconnectState.idle);
    _stopWatch(); // a fresh quick loop; it starts the slow one again if it gives up
    await run(reason: 'dropped');
  }

  /// The app came to the front. If the link is gone, we are not already trying and the mode is Always, try again.
  Future<void> onForeground() async {
    if (!(mode().onForeground || restartExpected && !isConnected())) return;
    if (_running != null || _watchBusy || isConnected()) return; // a try made in the background goes on
    if (_state == LaunchReconnectState.connected) _set(LaunchReconnectState.idle);
    _stopWatch();
    await run(reason: 'foreground');
  }

  @override
  void dispose() {
    _stopWatch();
    super.dispose();
  }
}
