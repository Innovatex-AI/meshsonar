// Keeps iPhone location running for a whole drive, screen off included.
//
// The drive's position stream is stopped and started again whenever its settings change (parked, radio lost: lib/core/drive_gps_tuning.dart).
// With location set to "While Using the App" iOS refuses a start from the background, so a car that stood for three minutes with the
// screen off lost its position stream, iOS then froze the app, and the drive recorded nothing until the app was opened again (Dec 24 2026).
// The hold is a second, coarse location session (ios/Runner/AppDelegate.swift, DriveLocationHold) that starts with the drive and stays on
// until it ends: the app counts as using location the whole time, so the stream may restart at will. Not iOS: no-op.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

abstract class DriveLocationHold {
  static const _c = MethodChannel('app.meshsonar/drive_location');
  static int _holders = 0;

  static Future<void> _send(String method) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    try {
      await _c.invokeMethod<void>(method);
    } on MissingPluginException {
      // tests, or a build without the native side
    } on PlatformException {
      // the stream itself still runs
    }
  }

  /// Call before the drive's stream starts. Counted: the session runs until every [release].
  static Future<void> take() async {
    if (++_holders == 1) await _send('hold');
  }

  static Future<void> release() async {
    if (_holders == 0) return;
    if (--_holders == 0) await _send('release');
  }
}
