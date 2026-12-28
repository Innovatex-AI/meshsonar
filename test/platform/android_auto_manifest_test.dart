// Google Play refused the app on Dec 28 2026 because its manifest declared Android Auto ("Category not permitted"). The declaration must not
// come back, and the phone's own notification actions stay.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no manifest or resource declares Android Auto', () {
    final files = [
      for (final f in Directory('android/app/src').listSync(recursive: true))
        if (f is File && f.path.endsWith('.xml')) f
    ];
    expect(files.where((f) => f.path.endsWith('AndroidManifest.xml')), isNotEmpty);
    for (final f in files) {
      final s = f.readAsStringSync();
      expect(s, isNot(contains('android:name="com.google.android.gms.car.')), reason: f.path);
      expect(s, isNot(contains('<automotiveApp')), reason: f.path);
    }
  });

  test('Reply and Mark as read still run from the notification without opening the app', () {
    final plugin = File('lib/platform/local_notifications_plugin.dart').readAsStringSync();
    expect(plugin, contains('SemanticAction.reply'));
    expect(plugin, contains('SemanticAction.markAsRead'));
    expect(File('android/app/src/main/AndroidManifest.xml').readAsStringSync(), contains('ActionBroadcastReceiver'));
  });
}
