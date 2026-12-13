// Android Auto shows MeshSonar's message notifications only while the manifest declares the "notification" car use.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('manifest declares Android Auto messaging and the descriptor exists', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:name="com.google.android.gms.car.application"'));
    expect(manifest, contains('android:resource="@xml/automotive_app_desc"'));
    final desc = File('android/app/src/main/res/xml/automotive_app_desc.xml').readAsStringSync();
    expect(desc, contains('<uses name="notification" />'));
    // Android Auto needs Reply and Mark as read actions that run without opening the app.
    final plugin = File('lib/platform/local_notifications_plugin.dart').readAsStringSync();
    expect(plugin, contains('SemanticAction.reply'));
    expect(plugin, contains('SemanticAction.markAsRead'));
    expect(manifest, contains('ActionBroadcastReceiver'));
  });
}
