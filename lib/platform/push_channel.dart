// My repeaters alerts on this phone, channel "app.meshsonar/push". iPhone: Apple push (PushChannel in ios/Runner/AppDelegate.swift).
// Android has no push: the phone asks the server for its alerts about every 15 minutes, also with the app closed
// (android/app/src/main/kotlin/com/meshsonar/app/RepeaterAlerts.kt).
//   register   -> {token: hex, env: "production" | "sandbox"} or null (permission refused, no network). Android makes its own token.
//   watch {url} / unwatch (Android only) -> starts or stops asking [url] for alerts
//   status     -> "authorized" | "denied" | "notDetermined" | "provisional"
//   takeLaunchTap -> {key, event} of an alert tapped while the app was closed (once), else null
// Calls from native: "tap" {key, event} when an alert is tapped while the app runs.
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef PushToken = ({String token, String env});
typedef PushTap = ({String key, String event});

class PushChannel {
  PushChannel._();
  static final PushChannel instance = PushChannel._();

  static const MethodChannel _ch = MethodChannel('app.meshsonar/push');

  /// Tests replace this.
  @visibleForTesting
  static bool Function() isSupported = () => !kIsWeb && (Platform.isIOS || Platform.isAndroid);
  bool get supported => isSupported();

  /// The phone fetches its alerts itself ([watch]) instead of getting them pushed.
  @visibleForTesting
  static bool Function() isFetching = () => !kIsWeb && Platform.isAndroid;
  bool get fetches => isFetching();

  final StreamController<PushTap> _taps = StreamController<PushTap>.broadcast();
  bool _listening = false;

  /// Alerts the person tapped (app running). [takeLaunchTap] covers a tap that opened the app.
  Stream<PushTap> get taps {
    if (!_listening && supported) {
      _listening = true;
      _ch.setMethodCallHandler((call) async {
        if (call.method == 'tap') {
          final t = _tapOf(call.arguments);
          if (t != null && _fresh(t)) _taps.add(t);
        }
        return null;
      });
    }
    return _taps.stream;
  }

  PushTap? _lastTap;
  DateTime? _lastTapAt;

  /// The tap that opens a closed app can arrive twice, once by "tap" and once by [takeLaunchTap]: the page opens once.
  bool _fresh(PushTap t) {
    final now = DateTime.now(), at = _lastTapAt;
    final again = t == _lastTap && at != null && now.difference(at).abs() < const Duration(seconds: 10);
    _lastTap = t;
    _lastTapAt = now;
    return !again;
  }

  static PushTap? _tapOf(Object? a) {
    if (a is! Map) return null;
    final key = a['key'], event = a['event'];
    if (key is! String || !RegExp(r'^[0-9a-f]{64}$').hasMatch(key)) return null;
    return (key: key, event: event is String ? event : 'quiet');
  }

  /// Starts asking [url] for this phone's alerts; null stops it. Nothing to do on iPhone.
  Future<void> watch(Uri? url) async {
    if (!fetches) return;
    try {
      await (url == null ? _ch.invokeMethod<void>('unwatch') : _ch.invokeMethod<void>('watch', {'url': '$url'}));
    } on PlatformException catch (e) {
      debugPrint('repeater alerts: $e');
    } on MissingPluginException {
      return;
    }
  }

  /// Asks for notification permission (if not decided yet) and this phone's token.
  Future<PushToken?> register() async {
    if (!supported) return null;
    try {
      final r = await _ch.invokeMethod<Map<Object?, Object?>>('register').timeout(const Duration(seconds: 30));
      final token = r?['token'], env = r?['env'];
      if (token is! String || !RegExp(r'^[0-9a-f]{64,200}$').hasMatch(token)) return null;
      return (token: token, env: env == 'sandbox' ? 'sandbox' : 'production');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  Future<String> status() async {
    if (!supported) return 'unsupported';
    try {
      return await _ch.invokeMethod<String>('status') ?? 'notDetermined';
    } on PlatformException {
      return 'notDetermined';
    } on MissingPluginException {
      return 'unsupported';
    }
  }

  Future<PushTap?> takeLaunchTap() async {
    if (!supported) return null;
    try {
      final t = _tapOf(await _ch.invokeMethod<Object?>('takeLaunchTap'));
      return t != null && _fresh(t) ? t : null;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
