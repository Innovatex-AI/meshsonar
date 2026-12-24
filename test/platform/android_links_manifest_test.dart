// Links that open the app on Android: every meshsonar.com path the manifest claims must be one the app has a screen for, and the
// fingerprint prompt and the notifications have what Android needs.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/plan_inbox.dart';
import 'package:meshsonar/core/network_request.dart';

void main() {
  final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
  final activity = File('android/app/src/main/kotlin/com/meshsonar/app/MainActivity.kt').readAsStringSync();
  final key = 'ab' * 32;

  test('the claimed paths open a screen', () {
    expect(manifest, contains('android:autoVerify="true"'));
    expect(manifest, contains('<data android:scheme="meshsonar" />'));
    final claimed = RegExp(r'android:(path|pathPrefix|pathPattern)="([^"]+)"').allMatches(manifest).map((m) => (m[1]!, m[2]!)).toList();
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
      expect(isPlanLink(u) || NetworkRequest.parse(u) != null, isTrue, reason: '$kind $path');
    }
  });

  test('the observer set-up pages stay in the browser', () {
    for (final p in ['setup', 'join']) {
      expect(NetworkRequest.parse(Uri.parse('https://meshsonar.com/observers/$p')), isNull);
    }
  });

  test('fingerprint prompt: a FragmentActivity, the permission, an AppCompat theme', () {
    expect(activity, contains('class MainActivity : FlutterFragmentActivity()'));
    expect(manifest, contains('android.permission.USE_BIOMETRIC'));
    for (final d in ['values', 'values-night']) {
      expect(File('android/app/src/main/res/$d/styles.xml').readAsStringSync(), contains('Theme.AppCompat'));
    }
  });

  test('notifications use the one-colour icon', () {
    expect(File('android/app/src/main/res/drawable/ic_stat_meshsonar.xml').existsSync(), isTrue);
    expect(File('lib/platform/local_notifications_plugin.dart').readAsStringSync(), isNot(contains('@mipmap/ic_launcher')));
  });
}
