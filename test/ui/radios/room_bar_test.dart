// The bottom of a room thread (messaging plan r2, 4.7): the login bar and its sheet, the silent login with a saved
// password, the view-only bar, and the keep-alive (every 90 s while on screen; two misses log the room out; skipped while
// the radio only reaches the room by flood).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/room_sessions.dart';
import 'package:meshsonar/radio/claim_radio.dart';
import 'package:meshsonar/radio/login_outcome.dart';
import 'package:meshsonar/radio/repeater_wire.dart' show roomKeepAliveRequest;
import 'package:meshsonar/ui/design/drive_guard.dart';
import 'package:meshsonar/ui/radios/repeater_admin/login_sheet.dart';
import 'package:meshsonar/ui/radios/rooms/room_bar.dart';
import 'package:meshsonar/ui/theme.dart';

const key = 'cd12' '00000000000000000000000000000000000000000000000000000000ab';

void main() {
  late RoomSessions rooms;
  setUp(() {
    rooms = RoomSessions();
    DriveGuard.instance.reset();
  });

  LoginSheetModel roomModel() => LoginSheetModel(
        title: 'Valley Room',
        keyHex: key,
        isRoom: true,
        attempt: (pw, {required guest, required route}) async {
          if (pw == 'wrong') return const LoginOutcome(LoginKind.wrongPassword);
          rooms.set(key, const RemoteLogin(isAdmin: false, aclPermissions: 2));
          return const LoginOutcome(LoginKind.guest);
        },
      );

  Widget app(Widget child) => MaterialApp(theme: meshSonarTheme(Brightness.light).copyWith(platform: TargetPlatform.iOS), home: Scaffold(body: Align(alignment: Alignment.bottomCenter, child: child)));

  Widget bottom({Future<RemoteLogin?> Function()? autoJoin, Future<void> Function(int)? keepAlive, bool route = true, LoginSheetModel Function(BuildContext)? model}) => RoomBottom(
        keyHex: key,
        name: 'Valley Room',
        rooms: rooms,
        composer: (_) => const Text('COMPOSER', key: Key('fake-composer')),
        newestPostSecs: () => 1765000000,
        routeKnown: () => route,
        modelBuilder: model ?? (autoJoin == null ? (_) => roomModel() : null),
        autoJoin: autoJoin,
        keepAlive: keepAlive,
      );

  testWidgets('not logged in: the bar opens the login sheet; a wrong password keeps it; the right one shows the composer', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(app(bottom()));
    expect(find.byKey(const Key('room-bottom-login')), findsOneWidget);
    expect(find.byKey(const Key('fake-composer')), findsNothing);
    await t.tap(find.byKey(const Key('room-bottom-tap')));
    await t.pump(const Duration(milliseconds: 700));
    await t.pump(const Duration(milliseconds: 700));
    expect(find.byKey(const Key('login-sheet')), findsOneWidget);
    await t.enterText(find.byKey(const Key('login-password')), 'wrong');
    await t.pump();
    await t.tap(find.byKey(const Key('login-go')));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('login-wrong')), findsOneWidget);
    expect(rooms.isLoggedIn(key), isFalse);
    await t.enterText(find.byKey(const Key('login-password')), 'roompw');
    await t.pump();
    await t.tap(find.byKey(const Key('login-go')));
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    await t.pump(const Duration(milliseconds: 700));
    expect(find.byKey(const Key('login-sheet')), findsNothing, reason: 'the sheet closes on success');
    expect(find.byKey(const Key('fake-composer')), findsOneWidget);
  });

  testWidgets('a saved password logs in by itself when the room opens', (t) async {
    final done = Completer<RemoteLogin?>();
    await t.pumpWidget(app(bottom(autoJoin: () => done.future)));
    await t.pump();
    expect(find.byKey(const Key('room-bottom-auto')), findsOneWidget);
    expect(find.text('Logging in with your saved password…'), findsOneWidget);
    done.complete(const RemoteLogin(isAdmin: false, aclPermissions: 2));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('fake-composer')), findsOneWidget);
  });

  testWidgets('nothing saved, or the silent login fails: the login bar', (t) async {
    await t.pumpWidget(app(bottom(autoJoin: () async => throw StateError('no answer'))));
    await t.pump();
    await t.pump();
    expect(find.byKey(const Key('room-bottom-login')), findsOneWidget);
  });

  testWidgets('a guest login is view only: the bar, no composer', (t) async {
    rooms.set(key, const RemoteLogin(isAdmin: false, aclPermissions: 1));
    await t.pumpWidget(app(bottom()));
    expect(find.byKey(const Key('room-bottom-viewonly')), findsOneWidget);
    expect(find.byKey(const Key('fake-composer')), findsNothing);
  });

  testWidgets('keep-alive every 90 s with the newest post time; two misses in a row log the room out', (t) async {
    rooms.set(key, const RemoteLogin(isAdmin: false, aclPermissions: 2));
    final sent = <int>[];
    var fail = false;
    await t.pumpWidget(app(bottom(keepAlive: (since) async {
      sent.add(since);
      if (fail) throw const ClaimRadioException(ClaimRadioError.silent, 'no');
    })));
    await t.pump(const Duration(seconds: 89));
    expect(sent, isEmpty);
    await t.pump(const Duration(seconds: 1));
    expect(sent, [1765000000]);
    fail = true;
    await t.pump(const Duration(seconds: 90));
    expect(rooms.isLoggedIn(key), isTrue, reason: 'one miss is not enough');
    await t.pump(const Duration(seconds: 90));
    await t.pump();
    expect(rooms.isLoggedIn(key), isFalse);
    expect(find.byKey(const Key('room-bottom-login')), findsOneWidget);
    final n = sent.length;
    await t.pump(const Duration(seconds: 200));
    expect(sent.length, n, reason: 'no keep-alive while logged out');
  });

  testWidgets('no keep-alive while the radio only reaches the room by flood', (t) async {
    rooms.set(key, const RemoteLogin(isAdmin: false, aclPermissions: 2));
    final sent = <int>[];
    await t.pumpWidget(app(bottom(route: false, keepAlive: (since) async => sent.add(since))));
    await t.pump(const Duration(seconds: 200));
    expect(sent, isEmpty);
    expect(rooms.isLoggedIn(key), isTrue);
  });

  test('the keep-alive request: type 0x02 and the time little endian', () {
    expect(roomKeepAliveRequest(0x01020304), [0x02, 0x04, 0x03, 0x02, 0x01]);
  });
}
