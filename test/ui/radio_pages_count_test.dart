// Keeps the radio pages short: Radio settings, the MeshSonar radio pages, My radios and claiming. Each page is counted the
// way it opens (test/support/page_count.dart), at phone size, against a limit a little above what it has now.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart' show AppState;
import 'package:meshsonar/core/api.dart' show SiteConfig, RegionInfo;
import 'package:meshsonar/core/app_foreground.dart';
import 'package:meshsonar/core/node_claim.dart';
import 'package:meshsonar/ui/app.dart' show AppScope;
import 'package:meshsonar/ui/claims/claim_radio_screen.dart';
import 'package:meshsonar/ui/claims/claim_repeater_screen.dart';
import 'package:meshsonar/ui/claims/claim_repeaters_screen.dart';
import 'package:meshsonar/ui/claims/my_radios_screen.dart';
import 'package:meshsonar/ui/msradio/ms_b_owner_screen.dart';
import 'package:meshsonar/ui/msradio/ms_radio_page.dart';
import 'package:meshsonar/ui/msradio/ms_sections.dart';
import 'package:meshsonar/ui/radio/radio_page.dart';
import 'package:meshsonar/ui/radios/observer_join_screen.dart';
import 'package:meshsonar/ui/settings/my_radios_section.dart';
import 'package:meshsonar/ui/theme.dart';
import 'package:meshsonar/ui/tools/tools_host.dart';

import '../support/page_count.dart';
import 'fakes.dart' show Harness;
import 'claims_ui_test.dart' as claims show open, pumpUntil, k;
import 'msradio/a_ms_radio_screens_test.dart' as ms show Rig, pumpHome;
import 'radio/radio_page_test.dart' as radio show rig, advanced, done, wait;

const Size _phone = Size(390, 844);

void _phoneSize(WidgetTester t) {
  t.view.physicalSize = _phone * 3;
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

Future<void> _within(WidgetTester t, String page, {required int controls, required int words}) async {
  final n = await countPage(t);
  expect(n.controls, lessThanOrEqualTo(controls), reason: '$page: controls');
  expect(n.words, lessThanOrEqualTo(words), reason: '$page: words');
}

/// The page on its own: in the whole app the other tabs' lists are in the tree too, and the count would scroll one of those.
Future<void> _alone(WidgetTester t, AppState s, Widget page) async {
  _phoneSize(t);
  await t.pumpWidget(AppScope(state: s, child: MaterialApp(theme: meshSonarTheme(Brightness.dark), home: page)));
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('Radio settings', (t) async {
    final r = radio.rig();
    final h = Harness(); // with the app around it, so the antenna is live
    await h.state.init();
    await _alone(t, h.state, ToolsHostScope(host: r.host, child: const RadioPage()));
    await radio.wait(t);
    await _within(t, 'Radio settings', controls: 19, words: 100);
    t.view.physicalSize = const Size(390 * 3, 3600 * 3);
    await t.pump();
    await radio.advanced(t);
    _phoneSize(t);
    await t.pump();
    await _within(t, 'Radio settings, Advanced open', controls: 27, words: 145);
    await radio.done(t);
  });

  group('MeshSonar radio', () {
    setUp(AppForeground.debugReset);
    testWidgets('the page, not paired', (t) async {
      final c = ms.Rig().make();
      await ms.pumpHome(t, MsRadioPage(controller: c), size: _phone);
      await _within(t, 'MeshSonar radio, not paired', controls: 1, words: 32);
    });
    testWidgets('the page, paired', (t) async {
      final c = await ms.Rig().paired(t);
      await ms.pumpHome(t, MsRadioPage(controller: c), size: _phone);
      await _within(t, 'MeshSonar radio, paired', controls: 7, words: 45);
    });
    const limits = <MsSection, (int, int)>{
      MsSection.pairing: (3, 22),
      MsSection.overview: (1, 40),
      MsSection.sharing: (7, 70),
      MsSection.log: (4, 72),
      MsSection.mapPack: (1, 52),
      MsSection.firmware: (8, 75),
      MsSection.screenSounds: (12, 74),
      MsSection.owner: (1, 40),
      MsSection.pairedApps: (2, 38),
    };
    for (final MapEntry(key: s, value: l) in limits.entries) {
      testWidgets(msSectionTitle(s), (t) async {
        final c = await ms.Rig().paired(t);
        final w = s == MsSection.owner ? MsBOwnerScreen(c: c, radioProofOffered: true, knownRadios: const []) : msSectionScreen(s, c)!;
        await ms.pumpHome(t, w, size: _phone);
        await _within(t, msSectionTitle(s), controls: l.$1, words: l.$2);
        await t.pumpWidget(const SizedBox());
      });
    }
  });

  group('My radios and claiming', () {
    testWidgets('Settings rows', (t) async {
      final h = await claims.open(t);
      await _alone(t, h.state, Scaffold(body: Builder(builder: (c) => ListView(children: myRadiosSectionRows(c)))));
      await _within(t, 'Settings > My radios', controls: 3, words: 30);
    });
    testWidgets('the list with two radios', (t) async {
      final h = await claims.open(t);
      h.client.siteConfigResult = const SiteConfig(
          region: RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com'), capabilities: {'nodeClaims', 'nodeClaimsLogin', 'radioProof', 'claimBatch'});
      await h.state.refreshSiteConfig();
      await h.state.refreshUploadSiteConfig(force: true);
      h.claims.claims.addAll([
        NodeClaim(pubkey: claims.k('b'), nodeType: ClaimNodeType.repeater, method: ClaimMethod.login, displayName: 'Hilltop', positionPublic: false, onMap: true),
        NodeClaim(pubkey: claims.k('c'), nodeType: ClaimNodeType.companion, method: ClaimMethod.signature, nodeName: 'My Companion', positionPublic: true),
      ]);
      await _alone(t, h.state, const MyRadiosScreen());
      await claims.pumpUntil(t, () => find.byKey(ValueKey('radio-${claims.k('b')}')).evaluate().isNotEmpty);
      await _within(t, 'My radios, two radios', controls: 7, words: 58);
    });
    for (final (name, screen, controls, words) in const [
      ('Claim my radio', ClaimRadioScreen(), 1, 48),
      ('Claim a repeater', ClaimRepeaterScreen(), 1, 45),
      ('Claim several repeaters', ClaimRepeatersScreen(), 1, 48),
      ('Run an observer', ObserverJoinScreen(), 3, 135),
    ]) {
      testWidgets(name, (t) async {
        final h = await claims.open(t);
        h.client.siteConfigResult = const SiteConfig(
            region: RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com'), capabilities: {'nodeClaims', 'nodeClaimsLogin', 'radioProof', 'claimBatch'});
        await h.state.refreshSiteConfig();
        await h.state.refreshUploadSiteConfig(force: true);
        await _alone(t, h.state, screen);
        await _within(t, name, controls: controls, words: words);
      });
    }
  });
}
