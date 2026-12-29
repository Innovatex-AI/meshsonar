// The claim screens: Settings > Claimed radios, Claim my radio, Claim a repeater, the repeater sheet button and the
// "Owned by you" chip, with a fake server and a scripted radio. Also large text and dark mode, and the promise copy.
import 'dart:io' show SocketException;

import 'dart:typed_data';

import 'package:flutter/material.dart' hide Radio;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:meshsonar/app/app_state.dart' show RadioKind;
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/claim_flow.dart';
import 'package:meshsonar/core/map_off.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/core/node_claim.dart';
import 'package:meshsonar/core/v1/favourites_store.dart' show FavouriteKind;
import 'package:meshsonar/core/v1/nodes_api.dart' show NodesApi, nodesApiFactory;
import 'package:meshsonar/core/region_lookup.dart' show RegionIndexEntry;
import 'package:meshsonar/radio/claim_radio.dart';
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/claims/claim_radio_screen.dart';
import 'package:meshsonar/ui/claims/claim_repeater_screen.dart';
import 'package:meshsonar/ui/claims/claim_widgets.dart';
import 'package:meshsonar/ui/claims/my_radios_screen.dart';
import 'package:meshsonar/ui/map/layers/repeater_map_source.dart' show RepeaterPoint, RepeaterPointSource, kNetworkLayerId;
import 'package:meshsonar/ui/map/sheets/repeater_sheet.dart';
import 'package:meshsonar/ui/network/network_context.dart' show networkFavourites;
import 'package:meshsonar/ui/settings/account_section.dart' show CreateKeyScreen;
import 'package:meshsonar/radio/protocol.dart' show RepeaterStatus;
import 'package:meshsonar/ui/widgets.dart' show ErrorBanner;

import 'fakes.dart';
import 'settings_test_kit.dart';

String k(String c) => c * 64;
const _region = RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com');
const _caps = SiteConfig(region: _region, capabilities: {'nodeClaims', 'nodeClaimsLogin'});

class ClaimsClient extends FakeCmatClient {
  ClaimsClient(super.baseUrl);
  final List<NodeClaim> claims = [];
  final List<Map<String, Object?>> patches = [];
  final List<String> released = [];
  bool observerHears = true;
  CmatException? startError;
  String lastKey = '';
  int starts = 0;

  @override
  Future<ClaimChallenge> claimStart(String driverKey, String pubkey, ClaimKind kind) async {
    starts++;
    if (startError != null) throw startError!;
    lastKey = pubkey;
    final exp = DateTime.utc(2026, 10, 16, 18, 15);
    return switch (kind) {
      ClaimKind.sign => ClaimChallenge(id: 'c1', kind: kind, message: Uint8List.fromList([1, 2, 3]), expiresAt: exp),
      ClaimKind.login => ClaimChallenge(id: 'c3', kind: kind, expiresAt: exp),
      ClaimKind.advert => ClaimChallenge(id: 'c2', kind: kind, code: 'MS7K12', expiresAt: exp),
    };
  }

  @override
  Future<NodeClaim> claimCompleteLogin(String driverKey, String challengeId,
      {required bool isAdmin, int? firmwareLevel, required DateTime loginAt, required String radioPubKey}) async {
    final c = NodeClaim(pubkey: lastKey, nodeType: ClaimNodeType.repeater, method: ClaimMethod.login);
    claims.add(c);
    return c;
  }

  @override
  Future<NodeClaim> claimComplete(String driverKey, String challengeId, String signatureHex) async {
    final c = NodeClaim(pubkey: lastKey, nodeType: ClaimNodeType.companion, method: ClaimMethod.signature, displayName: null);
    claims.add(c);
    return c;
  }

  @override
  Future<ClaimStatus> claimStatus(String driverKey, String challengeId) async {
    if (!observerHears) return const ClaimStatus(state: ClaimState.pending);
    final c = NodeClaim(pubkey: lastKey, nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert);
    if (!claims.any((x) => x.pubkey == c.pubkey)) claims.add(c);
    return ClaimStatus(state: ClaimState.verified, claim: c);
  }

  @override
  Future<List<NodeClaim>> myRadios(String driverKey) async => List.of(claims);

  @override
  Future<void> releaseClaim(String driverKey, String pubkey) async {
    released.add(pubkey);
    claims.removeWhere((c) => c.pubkey == pubkey);
  }

  @override
  Future<NodeClaim> updateClaim(String driverKey, String pubkey, Map<String, Object?> changes) async {
    patches.add(changes);
    final i = claims.indexWhere((c) => c.pubkey == pubkey);
    final c = claims[i];
    return claims[i] = NodeClaim(
      pubkey: c.pubkey,
      nodeType: c.nodeType,
      method: c.method,
      displayName: changes.containsKey('displayName') ? changes['displayName'] as String? : c.displayName,
      positionPublic: changes.containsKey('positionPublic') ? changes['positionPublic'] as bool? : c.positionPublic,
      notes: changes.containsKey('notes') ? changes['notes'] as String? : c.notes,
      nodeName: c.nodeName,
      onMap: changes.containsKey('onMap') ? changes['onMap'] as bool? : c.onMap,
      offMap: changes['onMap'] == false ? const OffMap(reason: 'removed', by: 'owner') : (changes['onMap'] == true ? null : c.offMap),
    );
  }
}

class ScriptedLink extends FakeLink implements ClaimRadio {
  ScriptedLink(super.info);
  String name = 'Hilltop';
  bool admin = true;
  bool silent = false;

  /// After the first `advert`, the repeater stops answering (so the name restore fails).
  bool goQuietAfterAdvert = false;
  bool _quiet = false;
  final List<String> log = [];

  @override
  String? get selfPublicKey => info.publicKey.toLowerCase();
  @override
  Future<Uint8List> sign(Uint8List data) async => Uint8List(64);
  @override
  Future<void> ensureContact(String pubkeyHex, {required int nodeType, String name = ''}) async {}
  @override
  Future<RemoteLogin> login(String pubkeyHex, String password, {Duration? timeout}) async {
    log.add('login:$password');
    if (silent) throw const ClaimRadioException(ClaimRadioError.silent, 'no answer');
    return RemoteLogin(isAdmin: admin);
  }

  @override
  Future<void> logout(String pubkeyHex) async {}
  @override
  Future<String> runCli(String pubkeyHex, String command, {Duration? timeout}) async {
    log.add(command);
    if (_quiet) throw const ClaimRadioException(ClaimRadioError.silent, 'quiet');
    if (command == 'get name') return '> $name';
    if (command.startsWith('set name ')) {
      name = command.substring(9);
      return 'OK';
    }
    if (command == 'advert') {
      if (goQuietAfterAdvert) _quiet = true;
      return 'OK - Advert sent';
    }
    return 'Unknown command';
  }

  @override
  Future<RepeaterStatus?> status(String pubkeyHex, {Duration? timeout}) async => null;
}

class ClaimsHarness extends Harness {
  ScriptedLink? link;
  ClaimsHarness({super.antennaProfile});

  @override
  FakeCmatClient newClient(Uri u) => ClaimsClient(u);
  ClaimsClient get claims => client as ClaimsClient;

  ClaimsHarness withLink() {
    selfInfo = SelfInfo(
        publicKey: k('A'),
        name: 'Truck Radio',
        radio: const Radio(freqMhz: 910.525, bwKhz: 62.5, sf: 7, cr: 5, txDbm: 22),
        firmware: 'v1.9.0');
    linkMaker = (info) => link = ScriptedLink(info);
    return this;
  }
}

Future<ClaimsHarness> open(WidgetTester tester,
    {bool caps = true, bool key = true, bool radio = true, List<RepeaterRef> repeaters = const []}) async {
  useTallScreen(tester);
  final h = ClaimsHarness()..withLink();
  if (key) h.approveKey();
  await h.state.init();
  h.state.claimTiming = const ClaimTiming(
      poll: Duration(milliseconds: 1), nameHold: Duration(milliseconds: 50), latePoll: Duration(milliseconds: 1), restoreBackoff: [Duration.zero, Duration(milliseconds: 1)]);
  if (caps) {
    h.client.siteConfigResult = _caps;
    await h.state.refreshSiteConfig();
    await h.state.refreshUploadSiteConfig(force: true);
  }
  if (repeaters.isNotEmpty) {
    h.client.repeaterList = repeaters;
    h.client.regionsIndexResult = const [RegionIndexEntry(code: 'CMH', slug: 'cmh', name: 'Columbus, US', url: 'https://cmh.meshsonar.com', bbox: [-83.5, 39.75, -82.45, 40.65])];
    await h.state.refreshRegionIndex();
    await h.state.setViewingRegion('CMH');
    await h.state.refreshRepeaters();
  }
  if (radio) {
    await h.state.connectSimulator();
    expect(h.state.radioKind, RadioKind.simulator);
  }
  await tester.pumpWidget(MeshSonarApp(state: h.state));
  await tester.pump();
  return h;
}

Future<void> openScreen(WidgetTester tester, Widget screen) async {
  final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
  nav.push(MaterialPageRoute<void>(builder: (_) => screen));
  await tester.pumpAndSettle();
}

/// Opens the Manage sheet of a radio on My radios.
Future<void> manage(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(ValueKey('edit-$key')));
  await tester.tap(find.byKey(ValueKey('edit-$key')));
  await tester.pumpAndSettle();
}

Future<void> pumpUntil(WidgetTester tester, bool Function() done, {int rounds = 200}) async {
  for (var i = 0; i < rounds && !done(); i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  group('Settings › Claimed radios section', () {
    testWidgets('without the server capability every row says why it cannot be used', (tester) async {
      await open(tester, caps: false);
      await openSettingsTab(tester);
      await showSetting(tester, 'my-radios');
      expect(find.text('This server does not offer radio claims yet.'), findsNWidgets(3));
      expect(tester.widget<ListTile>(find.byKey(const Key('my-radios'))).onTap, isNull);
    });

    testWidgets('no key: one note and one "Create my key" button, not three rows that each say it (build 77)', (tester) async {
      final h = await open(tester, key: false);
      await openSettingsTab(tester);
      await showSetting(tester, 'claims-need-key');
      expect(find.byKey(const Key('claims-need-key')), findsOneWidget);
      expect(find.text('Set this phone up first.'), findsOneWidget);
      expect(find.textContaining('driver key'), findsNothing, reason: 'build 129: no key jargon');
      for (final k in ['my-radios', 'claim-my-radio', 'claim-repeater']) {
        expect(find.byKey(Key(k)), findsNothing, reason: '$k is folded into the note');
      }
      // Build 129: the button sets this phone up in place (no form to fill in).
      final calls = h.client.requestCalls;
      await tester.tap(find.byKey(const Key('set-up-phone')));
      await tester.pumpAndSettle();
      expect(h.client.requestCalls, greaterThan(calls));
      expect(find.byType(CreateKeyScreen), findsNothing);
    });

    testWidgets('no key and no server: the button says why it did not work', (tester) async {
      final h = await open(tester, key: false);
      h.client.requestError = const SocketException('offline');
      await openSettingsTab(tester);
      await showSetting(tester, 'claims-need-key');
      await tester.tap(find.byKey(const Key('set-up-phone')));
      await tester.pumpAndSettle();
      expect(find.descendant(of: find.byKey(const Key('claims-need-key')), matching: find.byType(ErrorBanner)), findsOneWidget);
    });

    testWidgets('capability + approved key: rows open the screens; Claim my radio needs a connected radio', (tester) async {
      await open(tester, radio: false);
      await openSettingsTab(tester);
      await showSetting(tester, 'page-claims');
      await tester.tap(find.byKey(const Key('page-claims')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('my-radios-screen')), findsOneWidget, reason: 'one page: the list with its claim buttons');
      expect(find.byKey(const Key('my-radios-claim-radio')), findsOneWidget);
      expect(find.byKey(const Key('my-radios-empty')), findsOneWidget);
      expect(find.textContaining('never affects'), findsNothing, reason: 'that promise belongs to the repeater screens');
      expect(find.byKey(const Key('my-radios-intro')), findsOneWidget);
    });
  });

  group('Claimed radios screen', () {
    testWidgets('lists claims with type, how it was verified, position state; website link opens /me/radios', (tester) async {
      final h = await open(tester);
      h.claims.claims.addAll([
        NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert, displayName: 'Hilltop', positionPublic: false),
        NodeClaim(pubkey: k('c'), nodeType: ClaimNodeType.companion, method: ClaimMethod.signature, nodeName: 'My Companion', positionPublic: true),
      ]);
      await openScreen(tester, const MyRadiosScreen());
      await pumpUntil(tester, () => find.byKey(ValueKey('radio-${k('b')}')).evaluate().isNotEmpty);
      expect(find.text('Hilltop'), findsOneWidget);
      expect(find.text('Verified by an observer hearing the code'), findsOneWidget);
      expect(find.text('Verified by the radio\'s signature'), findsOneWidget);
      expect(find.text('Position hidden'), findsOneWidget);
      expect(find.text('Position shown'), findsOneWidget);
      await tester.tap(find.byKey(const Key('my-radios-website')));
      await tester.pump();
      expect(h.openedUrls.single.path, '/me/radios');
    });

    testWidgets('an observer claim shows its health and battery (deaf, low)', (tester) async {
      final h = await open(tester);
      h.claims.claims.add(NodeClaim(
        pubkey: k('d'),
        nodeType: ClaimNodeType.observer,
        method: ClaimMethod.signature,
        displayName: 'Roof observer',
        health: const ObserverHealth(state: 'deaf', batteryMv: 3300, batteryLow: true, batteryTrend: 'falling'),
      ));
      await openScreen(tester, const MyRadiosScreen());
      await pumpUntil(tester, () => find.byKey(ValueKey('radio-${k('d')}')).evaluate().isNotEmpty);
      expect(find.textContaining('Deaf: reporting'), findsOneWidget);
      expect(find.text('Battery 3.30 V (low), falling'), findsOneWidget);
    });

    testWidgets('edit: only the changed fields are sent; null clears', (tester) async {
      final h = await open(tester);
      h.claims.claims.add(NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert, displayName: 'Hilltop', notes: 'old'));
      await openScreen(tester, const MyRadiosScreen());
      await pumpUntil(tester, () => find.byKey(ValueKey('edit-${k('b')}')).evaluate().isNotEmpty);
      await tester.tap(find.byKey(ValueKey('edit-${k('b')}')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('edit-radio-name')), 'North ridge');
      await tester.enterText(find.byKey(const Key('edit-radio-notes')), '');
      expect(find.text('To move it, set the position on the repeater'), findsOneWidget);
      await tester.tap(find.byKey(const Key('manage-hidden')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('edit-radio-save')));
      await tester.tap(find.byKey(const Key('edit-radio-save')));
      await tester.pumpAndSettle();
      expect(h.claims.patches.single, {'displayName': 'North ridge', 'notes': null, 'positionPublic': false});
      expect(find.text('North ridge'), findsOneWidget);
      expect(find.text('Position hidden'), findsOneWidget);
      // On again sends true: the server refuses an empty answer, which the old third choice "Default" sent.
      await tester.tap(find.byKey(ValueKey('edit-${k('b')}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('manage-shown')));
      await tester.pump();
      await tester.ensureVisible(find.byKey(const Key('edit-radio-save')));
      await tester.tap(find.byKey(const Key('edit-radio-save')));
      await tester.pumpAndSettle();
      expect(h.claims.patches.last, {'positionPublic': true});
      expect(find.text('Position shown'), findsOneWidget);
    });

    testWidgets('a repeater: the sheet shows where it says it is, and no map once Hidden is picked', (tester) async {
      final asked = <String>[];
      nodesApiFactory = (b) => NodesApi(b, client: MockClient((r) async {
            asked.add(r.url.path);
            return http.Response('{"data":{"key":"${k('b')}","name":"Hilltop","role":"repeater","position":{"lat":40.1,"lon":-83.0}},"meta":{"apiVersion":"1.0","generatedAt":"2026-12-07T06:00:00.000Z","dataAt":null,"status":{"state":"ready","reason":null}}}', 200, headers: {'content-type': 'application/json'});
          }));
      addTearDown(() => nodesApiFactory = (b) => NodesApi(b));
      final h = await open(tester);
      h.claims.claims.add(NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert, displayName: 'Hilltop', onMap: true));
      await openScreen(tester, const MyRadiosScreen());
      await pumpUntil(tester, () => find.byKey(ValueKey('edit-${k('b')}')).evaluate().isNotEmpty);
      await tester.tap(find.byKey(ValueKey('edit-${k('b')}')));
      await tester.pumpAndSettle();
      expect(asked, ['/v1/nodes/${k('b')}']);
      expect(find.byKey(const Key('manage-spot')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('manage-hidden')));
      await tester.tap(find.byKey(const Key('manage-hidden')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('manage-spot')), findsNothing);
    });

    testWidgets('an observer: Remove from maps asks first, says nothing is deleted, sends onMap false, then offers Put back on maps', (tester) async {
      final h = await open(tester);
      h.claims.claims.add(NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.observer, method: ClaimMethod.advert, displayName: 'Hilltop', onMap: true));
      h.claims.claims.add(NodeClaim(pubkey: k('c'), nodeType: ClaimNodeType.companion, method: ClaimMethod.signature, nodeName: 'Pocket', onMap: true));
      await openScreen(tester, const MyRadiosScreen());
      await pumpUntil(tester, () => find.byKey(ValueKey('radio-${k('b')}')).evaluate().isNotEmpty);
      await manage(tester, k('c'));
      expect(find.byKey(ValueKey('remove-${k('c')}')), findsOneWidget);
      expect(find.byKey(ValueKey('remove-from-maps-${k('c')}')), findsNothing); // a companion is never on the repeater maps
      Navigator.of(tester.element(find.byKey(const Key('edit-radio-sheet')))).pop();
      await tester.pumpAndSettle();
      await manage(tester, k('b'));
      await tester.ensureVisible(find.byKey(ValueKey('remove-from-maps-${k('b')}')));
      await tester.tap(find.byKey(ValueKey('remove-from-maps-${k('b')}')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Nothing is deleted'), findsOneWidget);
      await tester.tap(find.byKey(const Key('remove-from-maps-confirm')));
      await tester.pumpAndSettle();
      expect(h.claims.patches.single, {'onMap': false});
      expect(find.text('Not on the maps: you removed it. MeshSonar still records it.'), findsOneWidget);
      await tester.ensureVisible(find.byKey(ValueKey('put-back-on-maps-${k('b')}')));
      await tester.tap(find.byKey(ValueKey('put-back-on-maps-${k('b')}')));
      await tester.pumpAndSettle();
      expect(h.claims.patches.last, {'onMap': true});
      expect(find.byKey(ValueKey('remove-from-maps-${k('b')}')), findsOneWidget);
    });

    testWidgets('a repeater: Take down at once, then Put back; one an admin took down has no button', (tester) async {
      final h = await open(tester);
      h.claims.claims.add(NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert, displayName: 'Hilltop', onMap: true));
      h.claims.claims.add(NodeClaim(
          pubkey: k('d'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert, displayName: 'Old tower', onMap: false, offMap: const OffMap(reason: 'removed', by: 'super_admin')));
      await openScreen(tester, const MyRadiosScreen());
      await pumpUntil(tester, () => find.byKey(ValueKey('radio-${k('b')}')).evaluate().isNotEmpty);
      await manage(tester, k('b'));
      await tester.ensureVisible(find.byKey(ValueKey('take-down-${k('b')}')));
      await tester.tap(find.byKey(ValueKey('take-down-${k('b')}')));
      await tester.pumpAndSettle();
      expect(h.claims.patches.single, {'onMap': false});
      expect(find.text('Taken down. It returns when its advert is heard.'), findsOneWidget); // the card behind the sheet
      await tester.ensureVisible(find.byKey(ValueKey('put-back-${k('b')}')));
      await tester.tap(find.byKey(ValueKey('put-back-${k('b')}')));
      await tester.pumpAndSettle();
      expect(h.claims.patches.last, {'onMap': true});
      Navigator.of(tester.element(find.byKey(const Key('edit-radio-sheet')))).pop();
      await tester.pumpAndSettle();
      await manage(tester, k('d'));
      expect(find.text('Taken down by an admin'), findsOneWidget);
      expect(find.byKey(ValueKey('put-back-${k('d')}')), findsNothing);
      expect(find.byKey(ValueKey('take-down-${k('d')}')), findsNothing);
    });

    testWidgets('a radio with no recent traffic says so and has no Put back button (it comes back when heard)', (tester) async {
      final h = await open(tester);
      h.claims.claims.add(NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert, displayName: 'Hilltop', onMap: false, offMap: const OffMap(reason: 'stale', days: 14)));
      await openScreen(tester, const MyRadiosScreen());
      await pumpUntil(tester, () => find.byKey(ValueKey('off-map-${k('b')}')).evaluate().isNotEmpty);
      expect(find.text('Off the maps. No traffic or observation for 14 days.'), findsOneWidget);
      await manage(tester, k('b'));
      expect(find.byKey(ValueKey('put-back-on-maps-${k('b')}')), findsNothing);
      expect(find.byKey(ValueKey('remove-from-maps-${k('b')}')), findsNothing);
    });

    testWidgets('ended claims sit in a collapsed Past radios section with the reason; they are not "owned"', (tester) async {
      final h = await open(tester);
      h.claims.claims.addAll([
        NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert, displayName: 'Hilltop'),
        NodeClaim(pubkey: k('c'), displayName: 'Old one', ended: true, endReason: ClaimEndReason.replaced, releasedAt: DateTime.utc(2026, 10, 20)),
        NodeClaim(pubkey: k('d'), displayName: 'Dropped', ended: true, endReason: ClaimEndReason.released),
        NodeClaim(pubkey: k('e'), displayName: 'Pulled', ended: true, endReason: ClaimEndReason.moderator),
      ]);
      await openScreen(tester, const MyRadiosScreen());
      await pumpUntil(tester, () => find.byKey(const Key('past-radios')).evaluate().isNotEmpty);
      expect(find.text('Hilltop'), findsOneWidget);
      expect(find.text('Old one'), findsNothing, reason: 'collapsed');
      expect(find.text('Past radios (3)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('past-radios')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Another owner proved control'), findsOneWidget);
      expect(find.text('You removed it'), findsOneWidget);
      expect(find.text('Removed by a moderator'), findsOneWidget);
      expect(find.byKey(ValueKey('remove-${k('c')}')), findsNothing);
      expect(h.state.ownsRadio(k('c')), isFalse);
      expect(h.state.ownsRadio(k('b')), isTrue);
    });

    testWidgets('a repeater you already own: the claim screen says so and asks for no password', (tester) async {
      final h = await open(tester);
      h.claims.claims.add(NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert));
      await h.state.claims.refresh();
      await openScreen(tester, ClaimRepeaterScreen(initialKey: k('b'), initialName: 'Hilltop'));
      await tester.enterText(find.byKey(const Key('claim-password')), 'x');
      await tester.pump();
      expect(find.byKey(const Key('claim-already-yours')), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('claim-start'))).onPressed, isNull);
    });

    testWidgets('Remove on the card: asks first, says the data keeps counting, then removes the radio', (tester) async {
      final h = await open(tester);
      h.claims.claims.add(NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert, displayName: 'Hilltop'));
      await openScreen(tester, const MyRadiosScreen());
      await pumpUntil(tester, () => find.byKey(ValueKey('radio-${k('b')}')).evaluate().isNotEmpty);
      final stars = networkFavourites(tester.element(find.byType(MyRadiosScreen)));
      await tester.runAsync(() => stars.toggleFavourite(FavouriteKind.node, k('b')));
      await tester.ensureVisible(find.byKey(ValueKey('remove-${k('b')}')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('remove-${k('b')}')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Its data stays'), findsOneWidget);
      expect(find.textContaining('My radios and My repeaters'), findsOneWidget);
      await tester.tap(find.byKey(const Key('remove-radio-confirm')));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(h.claims.released, [k('b')]);
      expect(stars.favouriteNodeKeys, isEmpty, reason: 'its star would keep it in My repeaters');
      expect(find.byKey(ValueKey('radio-${k('b')}')), findsNothing);
    });

    testWidgets('a name restore still owed is shown with the exact commands', (tester) async {
      final h = await open(tester);
      await h.state.claims.store.put(PendingRestore(pubkey: k('b'), originalName: 'Hilltop', since: DateTime.utc(2026, 10, 16)));
      await openScreen(tester, const MyRadiosScreen());
      await pumpUntil(tester, () => find.byKey(ValueKey('pending-${k('b')}')).evaluate().isNotEmpty);
      expect(find.textContaining('set name Hilltop'), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('restore-dismiss-${k('b')}')));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('pending-${k('b')}')), findsNothing);
    });
  });

  group('Claim my radio', () {
    testWidgets('a phone that is not set up: both claim pages offer to set it up in place of the claim button', (tester) async {
      final h = await open(tester, key: false);
      await openScreen(tester, const ClaimRadioScreen());
      expect(find.byKey(const Key('claim-radio-start')), findsNothing);
      expect(find.text('Set this phone up first.'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('set-up-phone'))).onPressed, isNotNull);
      await openScreen(tester, ClaimRepeaterScreen(initialKey: 'ab' * 32, initialName: 'Ridge'));
      await tester.scrollUntilVisible(find.byKey(const Key('set-up-phone')), 200, scrollable: find.byType(Scrollable).last);
      expect(find.byKey(const Key('claim-start')), findsNothing);
      expect(find.byKey(const Key('claim-why-not')), findsNothing);
      await tester.tap(find.byKey(const Key('set-up-phone')));
      await tester.pump();
      expect(h.state.keyBusy || h.state.hasKey || h.state.keySetupError != null, isTrue, reason: 'the button set the phone up');
    });

    testWidgets('no radio: button disabled with the reason', (tester) async {
      await open(tester, radio: false);
      await openScreen(tester, const ClaimRadioScreen());
      expect(find.byKey(const Key('claim-radio-needs-radio')), findsOneWidget);
      expect(find.byKey(const Key('claim-radio-connect')), findsOneWidget, reason: 'build 76: a Connect button, not directions to another tab');
      expect(tester.widget<FilledButton>(find.byKey(const Key('claim-radio-start'))).onPressed, isNull);
      expect(find.text('Needs a connected radio.'), findsOneWidget);
    });

    testWidgets('connected radio: claim it, see the result, it shows in Claimed radios; the promise is on the screen', (tester) async {
      final h = await open(tester);
      await openScreen(tester, const ClaimRadioScreen());
      expect(find.text('Truck Radio'), findsOneWidget);
      expect(find.byKey(const Key('claim-never-gates')), findsOneWidget);
      await tester.tap(find.byKey(const Key('claim-radio-start')));
      await pumpUntil(tester, () => find.byKey(const Key('claim-result-title')).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('This radio is yours'), findsOneWidget);
      expect(h.claims.claims.single.pubkey, k('a'));
      expect(h.state.ownsRadio(k('A')), isTrue);
      await tester.tap(find.byKey(const Key('claim-done')));
      await tester.pumpAndSettle();
    });

    testWidgets('the server refuses (409): said in words, with Try again', (tester) async {
      final h = await open(tester);
      h.claims.startError = const CmatException('x', status: 409);
      await openScreen(tester, const ClaimRadioScreen());
      await tester.tap(find.byKey(const Key('claim-radio-start')));
      await pumpUntil(tester, () => find.byKey(const Key('claim-result-title')).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('The server said no'), findsOneWidget);
      expect(find.byKey(const Key('claim-try-again')), findsOneWidget);
    });
  });

  group('Claim a repeater', () {
    final repeaters = [RepeaterRef(key: k('b'), name: 'Hilltop Repeater', lat: 40, lon: -83)];

    testWidgets('setup: needs a radio, a repeater and a password; password is hidden and capped at 15', (tester) async {
      await open(tester, radio: false, repeaters: repeaters);
      await openScreen(tester, const ClaimRepeaterScreen());
      expect(find.byKey(const Key('claim-needs-radio')), findsOneWidget);
      expect(find.byKey(const Key('claim-repeater-connect')), findsOneWidget);
      final pw = tester.widget<TextField>(find.byKey(const Key('claim-password')));
      expect(pw.obscureText, isTrue);
      expect(pw.maxLength, 15);
      expect(tester.widget<FilledButton>(find.byKey(const Key('claim-start'))).onPressed, isNull);
      await tester.scrollUntilVisible(find.byKey(const Key('claim-why-not')), 200, scrollable: find.byType(Scrollable).first);
      expect(find.text('Needs a connected radio.'), findsOneWidget);
    });

    testWidgets('pick from your repeaters by name, or paste a key (with a clear error for a bad one)', (tester) async {
      await open(tester, repeaters: repeaters);
      await openScreen(tester, const ClaimRepeaterScreen());
      await tester.enterText(find.byKey(const Key('claim-search')), 'hill');
      await tester.pump();
      await tester.tap(find.byKey(ValueKey('claim-pick-${k('b')}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('claim-picked')), findsOneWidget);
      expect(find.text('Hilltop Repeater'), findsOneWidget);
      await tester.tap(find.byKey(const Key('claim-change')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('claim-paste')), 'nope');
      await tester.pump();
      expect(find.textContaining('64 letters and digits'), findsOneWidget);
      await tester.enterText(find.byKey(const Key('claim-paste')), '  ${k('C').toUpperCase()}  ');
      await tester.pump();
      expect(find.byKey(const Key('claim-picked')), findsOneWidget);
      expect(find.text(k('c')), findsOneWidget);
    });

    testWidgets('full claim from the sheet: log in, "The repeater is yours", NOTHING sent to the repeater, password gone', (tester) async {
      final h = await open(tester, repeaters: repeaters);
      await openScreen(tester, ClaimRepeaterScreen(initialKey: k('b'), initialName: 'Hilltop'));
      await tester.enterText(find.byKey(const Key('claim-password')), 'hunter2-admin');
      await tester.pump();
      await tester.tap(find.byKey(const Key('claim-start')));
      await pumpUntil(tester, () => find.byKey(const Key('claim-result-title')).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('The repeater is yours'), findsOneWidget);
      expect(h.link!.name, 'Hilltop');
      expect(h.link!.log, ['login:hunter2-admin'], reason: 'only a login: no get/set name, no announce');
      expect(h.state.ownsRadio(k('b')), isTrue);
      expect(find.text('hunter2-admin'), findsNothing);
      await tester.tap(find.byKey(const Key('claim-done')));
      await tester.pumpAndSettle();
    });

    testWidgets('guest password: says it is not the admin password and offers Try again', (tester) async {
      final h = await open(tester, repeaters: repeaters);
      h.link!.admin = false;
      await openScreen(tester, ClaimRepeaterScreen(initialKey: k('b'), initialName: 'Hilltop'));
      await tester.enterText(find.byKey(const Key('claim-password')), 'guest');
      await tester.pump();
      await tester.tap(find.byKey(const Key('claim-start')));
      await pumpUntil(tester, () => find.byKey(const Key('claim-result-title')).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('Not the admin password'), findsOneWidget);
      expect(find.byKey(const Key('claim-try-again')), findsOneWidget);
      expect(h.link!.name, 'Hilltop');
    });

    testWidgets('no answer: out of range or a wrong password, in plain words', (tester) async {
      final h = await open(tester, repeaters: repeaters);
      h.link!.silent = true;
      await openScreen(tester, ClaimRepeaterScreen(initialKey: k('b'), initialName: 'Hilltop'));
      await tester.enterText(find.byKey(const Key('claim-password')), 'x');
      await tester.pump();
      await tester.tap(find.byKey(const Key('claim-start')));
      await pumpUntil(tester, () => find.byKey(const Key('claim-result-title')).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(find.text('No answer from the repeater'), findsOneWidget);
      expect(find.textContaining('out of range'), findsOneWidget);
    });

  });

  group('repeater sheet', () {
    RepeaterPoint point({bool room = false, String key = ''}) => RepeaterPoint(
        layerId: kNetworkLayerId, source: RepeaterPointSource.global, key: key.isEmpty ? k('b') : key, name: 'Hilltop', isRoom: room, lat: 40, lon: -83, band: 0);

    Future<void> sheet(WidgetTester tester, RepeaterPoint p) async {
      await openScreen(tester, Scaffold(body: RepeaterSheet(point: p, dismissOnOpen: false)));
    }

    testWidgets('"Claim this repeater" shows with the capability and opens the claim screen with that repeater chosen', (tester) async {
      await open(tester);
      await sheet(tester, point());
      expect(find.byKey(const Key('claim-this-repeater')), findsOneWidget);
      expect(tester.getSize(find.byKey(const Key('claim-this-repeater'))).height, greaterThanOrEqualTo(48));
      await tester.tap(find.byKey(const Key('claim-this-repeater')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('claim-picked')), findsOneWidget);
      expect(find.text('Hilltop'), findsOneWidget);
    });

    testWidgets('hidden without the capability, without an approved key, and for room servers', (tester) async {
      await open(tester, caps: false);
      await sheet(tester, point());
      expect(find.byKey(const Key('claim-this-repeater')), findsNothing);
    });

    testWidgets('a room server has no claim button', (tester) async {
      await open(tester);
      await sheet(tester, point(room: true));
      expect(find.byKey(const Key('claim-this-repeater')), findsNothing);
    });

    testWidgets('a repeater you own shows "Owned by you" instead', (tester) async {
      final h = await open(tester);
      h.claims.claims.add(NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert));
      await h.state.claims.refresh();
      await sheet(tester, point());
      expect(find.byKey(const Key('owned-by-you')), findsOneWidget);
      expect(find.byKey(const Key('claim-this-repeater')), findsNothing);
      expect(find.bySemanticsLabel('Owned by you'), findsOneWidget);
    });
  });

  group('look and feel', () {
    for (final dark in [false, true]) {
      testWidgets('2.0x text, ${dark ? 'dark' : 'light'} mode: claim screens lay out without overflow', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2.0;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        if (dark) {
          tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
          addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
        }
        tester.view.physicalSize = const Size(750, 1334); // 375 x 667 dp
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);
        final h = await open(tester, repeaters: [RepeaterRef(key: k('b'), name: 'Hilltop Repeater', lat: 40, lon: -83)]);
        h.claims.claims.add(NodeClaim(pubkey: k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.advert, displayName: 'Hilltop with a rather long name', notes: 'notes notes notes'));
        for (final screen in <Widget>[
          const MyRadiosScreen(),
          const ClaimRadioScreen(),
          ClaimRepeaterScreen(initialKey: k('b'), initialName: 'Hilltop Repeater'),
        ]) {
          await openScreen(tester, screen);
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: screen.runtimeType.toString());
          tester.state<NavigatorState>(find.byType(Navigator).first).pop();
          await tester.pumpAndSettle();
        }
      });
    }

    test('the disclosure says everything the lead asked for', () {
      expect(claimDisclosure, contains('Nothing on your repeater is changed'));
      expect(claimDisclosure, contains('We never see or store your admin password'));
      expect(claimDisclosure, contains('only lets you manage this radio'));
      expect(claimDisclosure, contains('never affects whether its data counts'));
    });
  });
}
