// Links on Android: the manifest must let in the links Dart handles (AppState.offerLink), the same website paths as the
// iPhone, and nothing that lets a web page start a drive or announce the radio.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/network_inbox.dart';
import 'package:meshsonar/app/plan_inbox.dart';
import 'package:meshsonar/chat/mesh_links.dart';
import 'package:meshsonar/core/network_request.dart';
import 'package:meshsonar/platform/local_notifications.dart' show androidNotificationIcon;

void main() {
  final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
  final filters = [
    for (final m in RegExp(r'<intent-filter[^>]*>(.*?)</intent-filter>', dotAll: true).allMatches(manifest))
      if (m.group(1)!.contains('android.intent.action.VIEW')) m.group(1)!,
  ];
  Iterable<String> values(String f, String k) => RegExp('android:$k="([^"]+)"').allMatches(f).map((m) => m.group(1)!);
  String filter(String scheme) => filters.singleWhere((f) => values(f, 'scheme').contains(scheme));

  test('app_links gets the links, in the one running copy of the app', () {
    expect(manifest, contains('android:name="flutter_deeplinking_enabled" android:value="false"'));
    expect(manifest, contains('android:launchMode="singleTask"'));
    for (final f in filters) {
      expect(f, allOf(contains('category.BROWSABLE'), contains('category.DEFAULT')));
    }
  });

  test('meshsonar:// lets in plans and Network views only', () {
    expect(values(filter('meshsonar'), 'host'), ['plan', 'network']);
    expect(PlanInbox().offer(Uri.parse('meshsonar://plan#abc')), isTrue);
    expect(NetworkInbox().offer(Uri.parse('meshsonar://network/packets')), isTrue);
  });

  test('meshcore:// lets in contact and channel links, as MeshLinks writes them', () {
    final hosts = values(filter('meshcore'), 'host');
    expect(hosts, ['contact', 'channel']);
    expect(Uri.parse(MeshLinks.encodeContact(name: 'Bob', publicKey: 'ab' * 32)).host, 'contact');
    expect(Uri.parse(MeshLinks.encodeChannel(name: 'Club', secret: List.filled(16, 1))).host, 'channel');
  });

  test('every website path the manifest takes opens something in the app', () {
    final f = filter('https');
    expect(values(f, 'host'), ['meshsonar.com', '*.meshsonar.com']);
    final key = 'ab' * 32;
    final claimed = RegExp(r'android:(path|pathPrefix|pathPattern)="([^"]+)"').allMatches(f).map((m) => (m[1]!, m[2]!)).toList();
    expect(claimed.length, greaterThan(20));
    for (final (kind, path) in claimed) {
      final example = switch (path) {
        '/packets/' => '/packets/0011223344556677',
        '/nodes/' || '/repeaters/' => '$path$key',
        '/channels/' => '/channels/public',
        '/analytics/' => '/analytics/topology',
        '/tools/' => '/tools/trace',
        _ when kind == 'pathPattern' => path.contains(':') ? '/observers/okimesh:abc' : '/observers/$key',
        _ => path,
      };
      final u = Uri.parse('https://cmh.meshsonar.com$example');
      expect(PlanInbox().offer(u) || NetworkInbox().offer(u), isTrue, reason: '$kind $path');
    }
  });

  test('the observer set-up pages stay in the browser', () {
    for (final p in ['setup', 'join']) {
      expect(NetworkRequest.parse(Uri.parse('https://meshsonar.com/observers/$p')), isNull);
    }
  });

  test('fingerprint prompt: a FragmentActivity, the permission, an AppCompat theme', () {
    expect(File('android/app/src/main/kotlin/com/meshsonar/app/MainActivity.kt').readAsStringSync(), contains('class MainActivity : FlutterFragmentActivity()'));
    expect(manifest, contains('android.permission.USE_BIOMETRIC'));
    for (final d in ['values', 'values-night']) {
      expect(File('android/app/src/main/res/$d/styles.xml').readAsStringSync(), contains('Theme.AppCompat'));
    }
  });

  test('icon shortcuts: Start drive and Chats, by the links the app acts on', () {
    expect(manifest, contains('android:name="android.app.shortcuts" android:resource="@xml/shortcuts"'));
    final shortcuts = File('android/app/src/main/res/xml/shortcuts.xml').readAsStringSync();
    expect(values(shortcuts, 'data'), ['meshsonar://drive/start', 'meshsonar://chats']);
    for (final i in values(shortcuts, 'icon')) {
      expect(File('android/app/src/main/res/${i.substring(1)}.xml').existsSync(), isTrue, reason: i);
    }
  });

  test('the notification icon exists and the resource shrinker keeps it', () {
    expect(File('android/app/src/main/res/drawable/$androidNotificationIcon.xml').existsSync(), isTrue);
    expect(File('android/app/src/main/res/raw/keep.xml').readAsStringSync(), contains('@drawable/$androidNotificationIcon'));
  });

  test('the address lookup of Find sites has a handler on both phones', () {
    expect(File('android/app/src/main/kotlin/com/meshsonar/app/GeocoderChannel.kt').readAsStringSync(), contains('"app.meshsonar/geocoder"'));
    expect(File('android/app/src/main/kotlin/com/meshsonar/app/MainActivity.kt').readAsStringSync(), contains('GeocoderChannel.register('));
    expect(File('ios/Runner/GeocoderChannel.swift').readAsStringSync(), contains('"app.meshsonar/geocoder"'));
  });
}
