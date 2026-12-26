// AlertsRuntime: builds and connects the pieces of M3 "Alerts" and is the one object the UI looks up
// (AlertsHost.runtime). Nothing here is created at launch in a way that asks the person anything: the notification plugin
// is initialised without a permission prompt.
//
//   main.dart:         final alerts = await AlertsRuntime.createReal(); AlertsHost.runtime.value = alerts; alerts.bindApp(state);
//   chat wiring (2A):  AlertsHost.runtime.value?.bindChat(chatService);   // once the ChatService exists
//
// What bindApp does: saves the Bluetooth radio on connect (saved radios list) and holds auto-connect on a deliberate
// disconnect; logs the link's lifecycle for the S1 test matrix; hooks the radio's drain count to the queue warning;
// arms/disarms the iOS wake keeper (experiment) and the Android foreground service; reconnects to the starred saved radio
// shortly after launch, as Settings > Radio > Auto-connect allows.
import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/model.dart' show PingKind;
import '../app/app_state.dart';
import '../chat/chat_service.dart';
import '../platform/background_limits.dart';
import '../platform/background_link_service.dart';
import '../platform/car_messaging.dart';
import '../platform/ios_wake_keeper.dart';
import '../platform/local_notifications.dart';
import '../platform/local_notifications_plugin.dart';
import '../radio/radio_api.dart';
import '../radio/radio_session_impl.dart';
import 'alert_coordinator.dart';
import 'alert_prefs.dart';
import 'ble_lifecycle_log.dart';
import 'launch_reconnect.dart';
import 'radio_battery_watch.dart';
import 'radio_queue_watch.dart';
import 'saved_radios_store.dart';

class AlertsHost {
  AlertsHost._();

  /// An inert runtime (memory only, no notifications) until main.dart replaces it with the real one, so screens and widget
  /// tests always have something to show. Screens still cope with null.
  static final ValueNotifier<AlertsRuntime?> runtime = ValueNotifier<AlertsRuntime?>(AlertsRuntime.inert());
}

class AlertsRuntime with WidgetsBindingObserver {
  final AlertPrefs prefs;
  final AlertCoordinator coordinator;
  final BleLifecycleLog log;
  final RadioQueueWatch queue;
  final SavedRadiosStore savedRadios;
  final IosWakeKeeper keeper;
  final BackgroundLinkService backgroundLink;

  /// Android: the phone may put the app to sleep and drop the radio (the "Keep your radio connected" notice).
  final BackgroundLimits limits = BackgroundLimits();

  /// One notice per discharge when the connected radio's own battery is low.
  late final RadioBatteryWatch battery = RadioBatteryWatch(
    notified: () => prefs.lowBatteryRadios,
    setNotified: prefs.setLowBatteryRadios,
    alert: (name, percent, mv) =>
        prefs.radioBattery ? coordinator.notice(NoticeKind.radioBattery, 'Radio battery low', '$name is at about $percent% (${(mv / 1000).toStringAsFixed(2)} V).') : Future.value(),
  );
  Timer? _batteryTimer;

  /// How often the battery is read while a radio is connected, also with nothing on screen that reads it. Null: only when
  /// something else reads it (tests).
  final Duration? batteryEvery;

  /// Set by [bindApp].
  LaunchReconnect? reconnect;

  AlertsRuntime({
    required this.prefs,
    required this.coordinator,
    required this.log,
    required this.queue,
    required this.savedRadios,
    this.keeper = const NoWakeKeeper(),
    this.backgroundLink = const NoBackgroundLinkService(),
    this.batteryEvery,
  });

  AppState? _app;
  StreamSubscription<LinkRadioSession?>? _sessions;
  StreamSubscription<dynamic>? _inbound;
  StreamSubscription<dynamic>? _links;
  bool _wasConnected = false;
  bool _observing = false;

  /// Memory-only runtime with no real notifications. The default of [AlertsHost.runtime].
  factory AlertsRuntime.inert() {
    final prefs = AlertPrefs();
    return AlertsRuntime(
      prefs: prefs,
      coordinator: AlertCoordinator(notifications: const UnavailableLocalNotifications(), prefs: prefs),
      log: BleLifecycleLog(),
      queue: RadioQueueWatch(),
      savedRadios: SavedRadiosStore(),
    );
  }

  /// Real objects for the app. Files live next to the other app data.
  static Future<AlertsRuntime> createReal() async {
    Directory base;
    try {
      base = await getApplicationSupportDirectory();
    } catch (_) {
      base = await getApplicationDocumentsDirectory();
    }
    final root = Directory(p.join(base.path, 'meshsonar'));
    await root.create(recursive: true);
    final prefs = AlertPrefs(File(p.join(root.path, 'alert_prefs.json')));
    await prefs.load();
    final log = BleLifecycleLog(file: File(p.join(root.path, 'ble_lifecycle.log')));
    await log.load();
    final notifications = PluginLocalNotifications();
    final rt = AlertsRuntime(
      prefs: prefs,
      coordinator: AlertCoordinator(notifications: notifications, prefs: prefs),
      log: log,
      queue: RadioQueueWatch(),
      savedRadios: SavedRadiosStore(
        file: File(p.join(root.path, 'saved_radios.json')),
        legacyFile: File(p.join(root.path, 'last_radio.json')),
      ),
      keeper: Platform.isIOS ? MethodChannelIosWakeKeeper() : const NoWakeKeeper(),
      backgroundLink: Platform.isAndroid ? AndroidBackgroundLinkService() : const NoBackgroundLinkService(),
      batteryEvery: const Duration(minutes: 10),
    );
    await rt.savedRadios.load();
    await rt.start();
    // Siri messaging and the CarPlay chat list (iPhone only; the iPhone side answers nothing until the app's engine runs).
    if (Platform.isIOS) CarMessaging(rt.coordinator).start();
    return rt;
  }

  /// Initialises the notification plugin (no prompt) and starts logging lifecycle changes.
  Future<void> start() async {
    // A relaunch by the system happens with the app NOT in front: the first lines then say bg, which is how the test matrix
    // tells "started by iOS" from "opened by the person".
    AppLifecycleState? life;
    try {
      life = WidgetsBinding.instance.lifecycleState;
    } catch (_) {}
    final fg = life == null || life == AppLifecycleState.resumed;
    log.setForeground(fg);
    coordinator.setForeground(fg);
    log.add('launch', 'process started, lifecycle=${life?.name ?? 'unknown'}');
    // A notification plugin that fails to start (a platform without its settings, a plugin error) must not take the saved
    // radios and the auto-connect down with it: they need no notifications.
    try {
      await coordinator.init();
    } catch (e) {
      log.add('launch', 'notifications did not start: ${e.runtimeType}');
    }
    if (!_observing) {
      try {
        WidgetsBinding.instance.addObserver(this);
        _observing = true;
      } catch (_) {}
    }
    if (coordinator.pendingOpen.value != null) log.add('notify', 'app launched by a notification tap');
    final report = await keeper.report();
    if (report.launchedByRestore) log.add('keeper', 'this process was started by iOS state restoration');
    for (final l in report.lines) {
      log.add('keeper', l);
    }
    if (report.lines.isNotEmpty) await keeper.clearReport();
    unawaited(limits.refresh());
  }

  void bindChat(ChatService chat) => coordinator.attachChat(chat);

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    log.setForeground(fg);
    coordinator.setForeground(fg);
    log.add('lifecycle', state.name);
    if (!fg) return;
    unawaited(reconnect?.onForeground());
    unawaited(limits.refresh()); // back from the phone's battery settings
    // Android refuses to start the service from the background: a radio that connected there gets it now.
    final app = _app;
    if (app != null && app.connected && !backgroundLink.running) _keepAlive(app.radioKind, app.selfInfo?.name);
  }

  /// The radio and the drive in the numbers CarPlay's Drive tab and Siri say. Pings are the ones this phone sent, as on the drive
  /// panel ([AppState.txPingCount]).
  static Map<String, Object?> driveStatus(AppState app) => {
      'connected': app.connected,
      'radio': app.selfInfo?.name,
      'driving': app.driving,
      'pings': app.txPingCount, // sent, not what was only overheard
      'heard': app.heardCount,
      // CarPlay Drive tab (build 102): how long, the heard share and the last ping in words.
      'heardPercent': app.heardPercent,
      'startedAtMs': app.driving ? app.currentSession?.startedAt.millisecondsSinceEpoch : null,
      ...() {
        final last = app.driving ? app.drivePings.where((p) => p.kind == PingKind.tx).lastOrNull : null;
        if (last == null) return const <String, Object?>{};
        double? best;
        for (final e in last.echoes) {
          final snr = e.snrDb;
          if (snr != null && (best == null || snr > best)) best = snr;
        }
        return <String, Object?>{
          'lastPingAtMs': last.ts.millisecondsSinceEpoch,
          'lastPingRepeaters': {for (final e in last.echoes) e.repeater}.length,
          'lastPingBestSnr': best,
        };
      }(),
    };

  /// Connects the pieces to the app. Call once after `state.init()` started.
  void bindApp(AppState app) {
    _app = app;
    // The car's Radio tab and Siri's drive status (lib/platform/car_messaging.dart `status`).
    CarMessaging.status = () => driveStatus(app);
    app.onRadioConnected = _onConnected;
    app.onRadioReleased = _onReleased;
    app.onRadioRestarts = (within) => reconnect?.radioRestarts(within: within);
    app.onRadioBattery = _onBattery;
    app.addListener(_onApp);
    _sessions = app.radioSessions.sessions.listen(_onSession);
    _links = app.radioSessions.linkStates.listen((s) => log.add('link', s.name));
    reconnect = LaunchReconnect(
      store: savedRadios,
      connect: (d) => app.connect(d, RadioKind.bluetooth),
      isConnected: () => app.connected,
      blocked: () => app.driving || app.connecting || app.reconnecting,
      mode: () => prefs.autoConnect,
      log: log,
    );
  }

  /// Call right after `AppState.init()`: tries the starred saved radio (first try after one second, so the Bluetooth stack has
  /// powered on).
  void startLaunchReconnect() => unawaited(reconnect?.run(reason: 'launch'));

  String? _lastRadioName;

  /// The Bluetooth radio on the link now, so the end of the connection can be noted with it.
  String? _lastBleId;

  void _onApp() {
    final c = _app?.connected ?? false;
    if (c == _wasConnected) return;
    _wasConnected = c;
    if (!c) {
      log.add('link', 'app sees the radio gone');
      final was = _lastBleId;
      _lastBleId = null;
      if (was != null) unawaited(savedRadios.recordGone(was));
      // Not released on purpose (that holds auto-connect, and _onReleased cancels a loop started here): try to get it back.
      unawaited(reconnect?.onDropped());
      // In the background: Settings > Notifications > Radio disconnected (a person releasing it does that on screen).
      unawaited(coordinator.linkLost(_lastRadioName));
      _batteryTimer?.cancel();
      battery.disconnected();
      // The service stays up only while something is trying to get the radio back.
      if (prefs.autoConnect.onForeground || (reconnect?.active ?? false) || (_app?.driving ?? false)) {
        unawaited(backgroundLink.update(radioName: _lastRadioName ?? 'your radio', connected: false));
      } else {
        unawaited(backgroundLink.stop());
      }
    } else {
      _lastRadioName = _app?.selfInfo?.name;
      unawaited(backgroundLink.update(radioName: _lastRadioName ?? 'your radio', connected: true)); // a mid-drive reconnect
      _batteryTimer?.cancel();
      final every = batteryEvery;
      if (every != null) _batteryTimer = Timer.periodic(every, (_) => unawaited(_app?.readRadioBattery()));
    }
    // Connected by any path (build 77, round 5 R1): the strip's "Could not reach" goes away.
    if (c) reconnect?.radioConnected();
  }

  /// The Android service that keeps the link alive in the background; the simulator needs none.
  void _keepAlive(RadioKind kind, String? name) {
    if (!backgroundLink.supported) return;
    if (kind == RadioKind.bluetooth) {
      unawaited(backgroundLink.start(radioName: name ?? 'your radio'));
    } else if (backgroundLink.running) {
      unawaited(backgroundLink.stop());
    }
  }

  void _onBattery(int mv) {
    final app = _app, me = app?.selfInfo;
    if (app == null || me == null || app.radioKind != RadioKind.bluetooth) return;
    if (battery.reading(radioKey: me.publicKey.toLowerCase(), name: me.name, mv: mv)) {
      // The first low reading can be the dip while the radio transmits: ask once more before saying anything.
      _batteryConfirm?.cancel();
      _batteryConfirm = Timer(const Duration(minutes: 1), () => unawaited(_app?.readRadioBattery()));
    }
  }

  Timer? _batteryConfirm;

  void _onConnected(RadioDevice device, RadioKind kind, SelfInfo info) {
    _keepAlive(kind, info.name);
    if (kind != RadioKind.bluetooth) return;
    log.add('connect', 'connected to "${info.name}"');
    _lastBleId = device.id;
    String? model;
    try {
      model = _app?.radioSessions.session?.companionDetails?.model;
    } catch (_) {}
    unawaited(savedRadios.recordConnect(id: device.id, name: info.name, publicKeyHex: info.publicKey, model: model));
    if (prefs.iosWakeKeeper) unawaited(keeper.arm(device.id));
  }

  void _onReleased() {
    log.add('connect', 'released by the person (no automatic reconnect)');
    reconnect?.cancel();
    unawaited(savedRadios.holdAutoConnect());
    unawaited(keeper.disarm());
    unawaited(backgroundLink.stop());
  }

  void _onSession(LinkRadioSession? s) {
    unawaited(_inbound?.cancel());
    _inbound = null;
    if (s == null) return;
    queue.capacity = RadioQueueWatch.sizeOf(s.selfInfo?.firmware);
    s.onQueueDrained = (n) {
      log.add('drain', '$n message frame${n == 1 ? '' : 's'} taken from the radio queue');
      queue.onDrained(n);
    };
    s.onChannelData = (type, bytes) => log.add('drain', 'channel data from another app read past (type $type, $bytes bytes)');
    _inbound = s.inbound.listen((_) => log.add('inbound', 'message persisted'));
  }

  /// Settings > Radio > Auto-connect.
  Future<void> setAutoConnect(AutoConnectMode m) async {
    await prefs.setAutoConnect(m);
    reconnect?.modeChanged();
    // Nothing looks for a dropped radio any more: no "Looking for" notification either.
    final app = _app;
    if (m == AutoConnectMode.off && app != null && !app.connected && !app.driving) unawaited(backgroundLink.stop());
    log.add('reconnect', 'auto-connect set to ${m.label}');
  }

  /// The Diagnostics switch for the iOS wake keeper experiment.
  Future<void> setIosWakeKeeper(bool on) async {
    await prefs.setIosWakeKeeper(on);
    final id = _app?.device?.id ?? savedRadios.autoConnectTarget?.id;
    if (on && id != null && (_app?.connected ?? false)) {
      await keeper.arm(id);
    } else if (!on) {
      await keeper.disarm();
    }
    log.add('keeper', on ? 'experiment switched on' : 'experiment switched off');
  }

  void dispose() {
    if (_observing) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
    }
    _app
      ?..removeListener(_onApp)
      ..onRadioConnected = null
      ..onRadioReleased = null
      ..onRadioBattery = null;
    _batteryTimer?.cancel();
    _batteryConfirm?.cancel();
    unawaited(_sessions?.cancel());
    unawaited(_links?.cancel());
    unawaited(_inbound?.cancel());
    coordinator.dispose();
  }
}
