// Android: the drive's numbers in its own notification. The id and channel are geolocator_android's, which has no public name for
// them: this fails when an update of the package changes them.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/platform/drive_live_activity.dart';

void main() {
  test('what the notification says', () {
    const s = DriveActivityState(pings: 12, heard: 9, repeaters: 1, distance: '3.2 mi', status: '');
    expect(NotificationDriveActivity.text(s), '9 of 12 pings heard · 1 repeater · 3.2 mi');
  });

  test('the id and channel are the location service\'s', () {
    final packages = jsonDecode(File('.dart_tool/package_config.json').readAsStringSync())['packages'] as List;
    final root = Uri.parse((packages.firstWhere((p) => (p as Map)['name'] == 'geolocator_android') as Map)['rootUri'] as String);
    final java = File.fromUri(Uri.parse('$root/android/src/main/java/com/baseflow/geolocator/GeolocatorLocationService.java')).readAsStringSync();
    expect(java, contains('ONGOING_NOTIFICATION_ID = ${NotificationDriveActivity.notificationId};'));
    expect(java, contains('CHANNEL_ID = "${NotificationDriveActivity.channelId}";'));
  });
}
