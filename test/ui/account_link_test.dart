// Account rebuild (Dec 20 2026): the Account card says where this phone stands and links it to a website account in one
// step (email on the phone, then meshsonar.com/me/devices?link=<id> links it once signed in). The connect screen tells a
// new user the PIN before the phone asks, and says how to switch radios.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/driver_account.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/connect_screen.dart';
import 'package:meshsonar/ui/settings/account_card.dart';

import 'fakes.dart';

class LinkClient extends FakeCmatClient {
  LinkClient(super.baseUrl);
  bool linked = false;
  @override
  Future<DriverDevices> driverDevices(String driverKey) async => DriverDevices(
        driver: const AccountDevice(id: 'd1', display: 'KD8XYZ', status: DriverKeyStatus.approved, keyHint: '1234', revealable: true),
        linked: linked,
        devices: const [],
        mmKeys: const [],
      );
}

class LinkHarness extends Harness {
  @override
  FakeCmatClient newClient(Uri u) => LinkClient(u);
  LinkClient get lc => state.client as LinkClient;
}

Future<LinkHarness> open(WidgetTester tester, {bool linked = false, bool key = true}) async {
  useTallScreen(tester);
  final h = LinkHarness();
  if (key) h.approveKey();
  await h.state.init();
  h.lc.linked = linked;
  await tester.pumpWidget(MeshSonarApp(state: h.state));
  await tester.pump();
  Navigator.of(tester.element(find.byType(Scaffold).first)).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(body: ListView(children: const [AccountCard()]))));
  await tester.pumpAndSettle();
  return h;
}

void main() {
  testWidgets('a ready phone not on an account: says so and offers Link to my account', (tester) async {
    await open(tester);
    expect(tester.widget<Text>(find.byKey(const Key('account-status'))).data, 'Ready: drives upload as KD8XYZ');
    expect(find.byKey(const Key('account-not-linked')), findsOneWidget);
    expect(find.byKey(const Key('account-link')), findsOneWidget);
    expect(find.byKey(const Key('account-linked')), findsNothing);
    expect(find.textContaining('driver key'), findsNothing, reason: 'no jargon on the card');
  });

  testWidgets('a linked phone: says Linked and opens My phones on the website', (tester) async {
    final h = await open(tester, linked: true);
    expect(find.byKey(const Key('account-linked')), findsOneWidget);
    expect(find.byKey(const Key('account-link')), findsNothing);
    await tester.tap(find.byKey(const Key('account-open-web')));
    await tester.pump();
    expect(h.openedUrls.last.path, '/me/devices');
  });

  testWidgets('Link to my account: email on the phone, the website opens with this phone, then Linked', (tester) async {
    final h = await open(tester);
    await tester.tap(find.byKey(const Key('account-link')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('link-account-page')), findsOneWidget);
    // A bad email is caught before anything is sent.
    await tester.enterText(find.byKey(const Key('link-email')), 'not-an-email');
    await tester.tap(find.byKey(const Key('link-go')));
    await tester.pumpAndSettle();
    expect(h.lc.linkedEmails, isEmpty);
    expect(h.openedUrls, isEmpty);
    await tester.enterText(find.byKey(const Key('link-email')), 'driver@example.com');
    await tester.tap(find.byKey(const Key('link-go')));
    await tester.pumpAndSettle();
    expect(h.lc.linkedEmails, ['driver@example.com']);
    expect(h.openedUrls.last.path, '/me/devices');
    expect(h.openedUrls.last.queryParameters['link'], 'd1', reason: 'the website links this phone by itself');
    expect(find.byKey(const Key('link-waiting')), findsOneWidget);
    // Signed in on the website: Check now says Linked.
    h.lc.linked = true;
    await tester.tap(find.byKey(const Key('link-check')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('link-done')), findsOneWidget);
    expect(find.text('This phone and its drives now show under My phones on meshsonar.com.'), findsOneWidget);
  });

  testWidgets('connect screen: a new user is told the PIN before the phone asks', (tester) async {
    useTallScreen(tester);
    final h = Harness();
    await h.state.init();
    await tester.pumpWidget(MeshSonarApp(state: h.state));
    await tester.pump();
    Navigator.of(tester.element(find.byType(Scaffold).first)).push(MaterialPageRoute<void>(builder: (_) => const ConnectScreen()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Connect a radio'), findsOneWidget);
    expect(tester.widget<Text>(find.descendant(of: find.byKey(const Key('connect-pin-tip')), matching: find.byType(Text))).data, connectPinTip);
    expect(connectPinTip, contains('123456'));
    await tester.pump(const Duration(seconds: 16));
  });
}
