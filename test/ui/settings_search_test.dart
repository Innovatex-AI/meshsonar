// Settings search, collapsible sections, every section rendering, 2.0x text at 320 dp, and the wide two-pane layout.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/settings/settings_index.dart';
import 'package:meshsonar/ui/settings/settings_kit.dart';
import 'package:meshsonar/ui/settings/settings_pages.dart';

import 'fakes.dart';
import 'settings_test_kit.dart';

const _region = RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com');
const _preset = RadioPreset(name: 'MeshCore US Recommended', freqMhz: 910.525, bwKhz: 62.5, sf: 7, cr: 5);

Future<Harness> openSettings(WidgetTester tester, {bool key = true, bool site = true}) async {
  final h = Harness();
  if (key) h.approveKey();
  await h.state.init();
  if (site) {
    h.client.siteConfigResult = const SiteConfig(region: _region, radioPreset: _preset);
    await h.state.refreshSiteConfig();
  }
  await tester.pumpWidget(MeshSonarApp(state: h.state));
  await tester.pump();
  await openSettingsTab(tester);
  return h;
}

SettingsAnchors anchors(WidgetTester tester) => tester.widget<SettingsAnchors>(find.byType(SettingsAnchors));

Future<void> search(WidgetTester tester, String q) async {
  await scrollSettingsUntil(tester, find.byKey(const Key('settings-search')), step: -300);
  await tester.enterText(find.byKey(const Key('settings-search')), q);
  await tester.pumpAndSettle();
}

void main() {
  group('searchSettings', () {
    test('ids are unique and every entry names a real section', () {
      final ids = settingsEntries.map((e) => e.id).toList();
      expect(ids.toSet().length, ids.length);
      for (final e in settingsEntries) {
        expect(settingsSections.any((s) => s.id == e.section), isTrue, reason: e.id);
        expect(e.summary.trim(), isNotEmpty, reason: '${e.id} needs its one-line explanation');
        if (e.page != null) expect(settingsPage(e.page!).section, e.section, reason: '${e.id}: its page is in its section');
      }
      expect(settingsSections.length, lessThanOrEqualTo(8), reason: 'Andy, build 76: at most 8 sections');
      expect(settingsPages.map((p) => p.id).toSet().length, settingsPages.length);
    });

    test('pre-76 section ids, page ids and row ids all resolve to a place (deep links keep working)', () {
      for (final old in ['driver', 'region', 'wardriving', 'radio', 'my-radios-section', 'meshtrack', 'battery', 'display', 'maps', 'privacy', 'observer', 'notifications', 'drives', 'storage', 'diagnostics', 'about-section']) {
        final t = resolveSettingsTarget(old);
        expect(t, isNotNull, reason: old);
        expect(settingsSections.any((s) => s.id == t!.section), isTrue, reason: old);
        expect(sectionInfo(old).id, t!.section);
      }
      expect(resolveSettingsTarget('observer')!.page, 'observer');
      expect(resolveSettingsTarget('my-radios-section')!.page, 'claims');
      expect(resolveSettingsTarget('battery')!.page, 'battery');
      expect(resolveSettingsTarget('drives')!.page, 'uploads');
      final r = resolveSettingsTarget('sync-every')!;
      expect((r.section, r.page, r.anchor), ('wardriving', 'uploads', 'sync-every'));
      // The two rows that were merged into another keep their id as a second anchor on it.
      expect(resolveSettingsTarget('observer-share')!.anchor, 'observer-share');
      expect(settingsEntry('observer-share').id, 'telemetry-toggle');
      expect(settingsEntry('privacy-zones-website').id, 'privacy-zones');
      expect(resolveSettingsTarget('nope'), isNull);
    });

    test('nothing of the removed features is left in the index', () {
      for (final e in settingsEntries) {
        final text = '${e.id} ${e.title} ${e.summary} ${e.keywords.join(' ')}'.toLowerCase();
        for (final gone in ['offline map', 'map pack', 'simple basemap', 'basemap', 'passenger']) {
          expect(text, isNot(contains(gone)), reason: e.id);
        }
      }
    });

    test('matches titles, explanations, keywords and section names; title hits first', () {
      expect(searchSettings('').isEmpty, isTrue);
      expect(searchSettings('   ').isEmpty, isTrue);
      expect(searchSettings('zzqx'), isEmpty);
      expect(searchSettings('units').first.id, 'units-tile');
      expect(searchSettings('MILES').map((e) => e.id), contains('units-tile'), reason: 'case-insensitive keyword');
      expect(searchSettings('upload').first.id, 'auto-sync');
      expect(searchSettings('privacy zones').first.id, 'privacy-zones');
      expect(searchSettings('opt out').map((e) => e.id), contains('telemetry-toggle'));
      expect(searchSettings('storage & diagnostics').map((e) => e.id), contains('diagnostics-log'), reason: 'section name');
      // Build 76: a row is still found by the name of the section it used to be in, and by its page's name.
      expect(searchSettings('data & storage').map((e) => e.id), contains('storage-drives'), reason: 'old section name');
      expect(searchSettings('drives & uploads').map((e) => e.id), contains('sync-every'), reason: 'old section name');
      expect(searchSettings('wardriving').map((e) => e.id), containsAll(['channel', 'ping-airtime']), reason: 'old section name');
      expect(searchSettings('advanced battery settings').map((e) => e.id), contains('battery-gps'), reason: 'page name');
      for (final e in settingsEntries) {
        expect(e.was, isNotNull, reason: '${e.id} keeps the name of its pre-76 section');
        expect(searchSettings(e.was!).map((x) => x.id), contains(e.id), reason: '${e.id} by "${e.was}"');
      }
      expect(searchSettings('bug').map((e) => e.id), contains('report-problem'));
    });

    test('build 77: old words still find the renamed, moved and removed rows', () {
      List<String> ids(String q) => searchSettings(q).map((e) => e.id).toList();
      expect(ids('radio details'), contains('region-preset'));
      expect(ids('check my radio'), contains('region-preset'));
      expect(settingsEntry('radio-tab').title, 'Region preset', reason: 'the old Compare page id lands on the preset row');
      // App overhaul (Dec 13): the radio's own settings have one home, Radio settings, found by any of the old names.
      for (final q in ['device settings', 'set up my radio', 'bluetooth pin', 'factory reset', 'auto add', 'backup', 'antenna', 'repeat mode', 'tx power']) {
        expect(ids(q), contains('radio-settings'), reason: q);
      }
      expect(ids('confirm delivery twice'), contains('delivery-confirm-twice'));
      expect(ids('radio preset'), contains('region-preset'), reason: 'Server (advanced) no longer repeats it');
      expect(resolveSettingsTarget('site-radio-preset')!.section, 'radio');
      expect(ids('heard list hold'), contains('heard-hold'));
      expect(settingsEntry('heard-hold').title, 'Keep repeaters lit');
      expect(settingsEntry('heard-hold').page, 'driving-advanced');
      expect(settingsEntry('channel').page, 'driving-advanced');
      expect(ids('advanced'), containsAll(['listen-window', 'map-health-overlay']), reason: 'the pages were both "Advanced"');
      expect(settingsPage('driving-advanced').title, 'Advanced ping settings');
      expect(settingsPage('diagnostics-advanced').title, 'Tester tools');
      expect(ids('observer and mqtt feeds'), contains('observer-status'));
      expect(ids('show message text'), contains('notif-previews'));
      expect(ids('sharing status and other sites'), contains('observer-status'));
      expect(ids('what is shared'), contains('collect-motion-toggle'));
      expect(ids('what alerts you'), contains('notif-new-nodes'));
      expect(ids('low power mode'), contains('battery-low-power'));
      expect(settingsEntry('battery-low-power').title, 'Follow the phone\'s low power mode');
      expect(settingsEntry('map-health-overlay').title, 'Map health overlay');
      expect(ids('upload during the drive'), contains('auto-sync'));
      expect(ids('upload at end of drive'), contains('auto-sync'));
      expect(settingsEntry('sync-during-drive').id, 'auto-sync');
      expect(ids('chat settings'), contains('chat-quick-replies'));
      // Removed in 1.0.22 (messaging plan r2, Q6): no row, and no search result pretending to be one.
      for (final gone in ['chat-return-sends', 'chat-autofocus', 'chat-photos-autoload']) {
        expect(settingsEntries.where((e) => e.id == gone), isEmpty, reason: gone);
        expect(settingsEntryAliases.containsKey(gone), isFalse, reason: gone);
      }
      expect(ids('quick replies').first, 'chat-quick-replies');
      expect(ids('vibrate on taps'), contains('ui-haptics'), reason: 'it was the Haptics switch: one row');
      expect(settingsEntry('chat-haptics').id, 'ui-haptics');
      expect(ids('retries'), containsAll(['delivery-direct', 'delivery-flood']));
      expect(ids('flood fallback').first, 'delivery-fallback', reason: 'the Fall back to flood switch is back (messaging plan r2, slice 3)');
      expect(ids('message log').first, 'message-log');
      expect(ids('devices and keys'), contains('account-key')); // build 129: the key rows moved to Account › Advanced
      expect(sectionInfo('notifications').title, 'Messages');
      expect(ids('notifications'), contains('notif-enabled'), reason: 'the old section name');
      // The welcome tour row is gone from Settings; search still finds it, and it says where it is now.
      final tour = searchSettings('welcome tour');
      expect(tour.map((e) => e.id), contains('show-intro'));
      expect(settingsEntry('show-intro').where, 'Help & about > Help');
      expect(settingsEntry('show-intro').title, 'Show the intro again');
    });

    testWidgets('rows that are not on screen are never offered', (tester) async {
      final h = await openSettings(tester, key: false, site: false);
      final ids = searchSettings('erase', state: h.state).map((e) => e.id);
      expect(ids, isNot(contains('telemetry-erase-now')), reason: 'no key, no erase row');
      expect(searchSettings('preset', state: h.state).map((e) => e.id), isNot(contains('site-radio-preset')));
    });
  });

  testWidgets('every available entry has its row: on its section page, or on a page of it (so a result can always jump to it)',
      (tester) async {
    useTallScreen(tester);
    final h = await openSettings(tester);
    final avail = settingsEntries.where((e) => e.isAvailable(h.state)).toList();
    var firstLevel = 0;
    for (final sec in settingsSections) {
      expect(find.byKey(Key('section-nav-${sec.id}')), findsOneWidget, reason: sec.id);
      await tester.tap(find.byKey(Key('section-nav-${sec.id}')));
      await tester.pumpAndSettle();
      final a = anchors(tester);
      for (final e in avail.where((e) => e.section == sec.id && e.page == null && e.elsewhere == null)) {
        expect(a.keys[e.id]?.currentContext, isNotNull, reason: '${e.id} has no SettingsAnchor in section ${sec.id}');
      }
      for (final alias in settingsEntryAliases.keys.where((k) => settingsEntry(k).page == null && settingsEntry(k).section == sec.id)) {
        expect(a.keys[alias]?.currentContext, isNotNull, reason: 'the merged row $alias keeps its anchor');
      }
      firstLevel += settingsSectionRows(tester.element(find.byKey(Key('section-${sec.id}'))), sec.id).length;
      for (final p in settingsPages.where((p) => p.section == sec.id && p.isAvailable(h.state))) {
        await openSettingsPageRow(tester, p.id);
        final pa = anchors(tester);
        for (final e in avail.where((e) => e.page == p.id)) {
          expect(pa.keys[e.id]?.currentContext, isNotNull, reason: '${e.id} has no SettingsAnchor on the page ${p.id}');
        }
        expect(tester.takeException(), isNull, reason: p.id);
        await closeSettingsPage(tester);
      }
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    expect(firstLevel, lessThanOrEqualTo(50), reason: 'the section pages stay short (about 95 rows were on one page before build 76)');
  });

  testWidgets('typing filters to results; a section result opens its section at the row and tints it',
      (tester) async {
    useTallScreen(tester);
    await openSettings(tester);
    await search(tester, 'wardriving mode');
    expect(find.byKey(const Key('settings-search-results')), findsOneWidget);
    expect(find.byKey(const Key('section-nav-driver')), findsNothing, reason: 'the sections are replaced by the results');
    await tester.tap(find.byKey(const Key('search-result-send-pings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-search-results')), findsNothing);
    expect(find.byKey(const Key('settings-section-wardriving')), findsOneWidget);
    expect(find.byKey(const Key('send-pings')).hitTestable(), findsOneWidget, reason: 'scrolled into view');
    expect(anchors(tester).highlighted, 'send-pings');
    expect(tester.widget<TextField>(find.byKey(const Key('settings-search'), skipOffstage: false)).controller!.text, isEmpty);
  });

  testWidgets('a result on a page opens that page with the row tinted; Back returns to the row that opens the page',
      (tester) async {
    useTallScreen(tester);
    await openSettings(tester);
    await search(tester, 'upload interval');
    expect(find.textContaining('Driving > Uploads'), findsWidgets, reason: 'the result says where the row is');
    await tester.tap(find.byKey(const Key('search-result-sync-every')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings-page-uploads')), findsOneWidget);
    expect(find.byKey(const Key('sync-every')).hitTestable(), findsOneWidget);
    expect(anchors(tester).highlighted, 'sync-every');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('page-uploads')).hitTestable(), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('settings-search'), skipOffstage: false)).controller!.text, isEmpty);
  });

  testWidgets('a link that names a pre-76 section still lands: Observer and Claimed radios open their page', (tester) async {
    useTallScreen(tester);
    final h = Harness()..approveKey();
    await h.pumpApp(tester);
    // The More tab's own links still pass the pre-76 ids (lib/ui/shell/more_tab.dart).
    for (final (item, page, row) in [(MoreItem.observer, 'observer', 'observer-status'), (MoreItem.myRadios, 'claims', 'my-radios')]) {
      ShellController.active!.openMore(item);
      await tester.pumpAndSettle();
      expect(find.byKey(Key('settings-page-$page')), findsOneWidget, reason: '$item');
      expect(find.byKey(Key(row)), findsOneWidget, reason: '$item');
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(Key('page-$page')).hitTestable(), findsOneWidget, reason: 'Back shows the row the page opens from');
    }
    ShellController.active!.openMore(MoreItem.notifications);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('notif-state')).hitTestable(), findsOneWidget);
    ShellController.active!.openMore(MoreItem.wardriving);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('send-pings')).hitTestable(), findsOneWidget);
  });

  testWidgets('Share with MeshSonar is one switch in Settings, with both of its old keys', (tester) async {
    useTallScreen(tester);
    await openSettings(tester);
    await showSetting(tester, 'telemetry-toggle');
    expect(find.byKey(const Key('telemetry-toggle')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('observer-share-toggle')), matching: find.byKey(const Key('telemetry-toggle'))), findsOneWidget);
    expect(find.text('Share with MeshSonar'), findsOneWidget);
    await openSettingsPageRow(tester, 'observer');
    expect(find.text('Share with MeshSonar'), findsNothing, reason: 'not repeated on the Observer page');
    await openSettingsPageRow(tester, 'sharing');
    expect(find.byKey(const Key('telemetry-toggle')), findsNothing, reason: 'not repeated on Drive data');
  });

  testWidgets('no match says so and suggests words; clearing brings the sections back', (tester) async {
    useTallScreen(tester);
    await openSettings(tester);
    await search(tester, 'qqqzzz');
    expect(find.textContaining('No setting matches "qqqzzz"'), findsOneWidget);
    await tester.tap(find.byKey(const Key('settings-search-clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('section-nav-driver')), findsOneWidget);
  });

  for (final (label, size, dpr) in [('phone 320 dp', const Size(960, 1920), 3.0), ('phone 390 dp', const Size(1170, 2532), 3.0)]) {
    testWidgets('2.0x text on a $label: every section and the search results render without overflow',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = dpr;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await openSettings(tester);
      expect(tester.takeException(), isNull, reason: 'the list of sections');
      for (final sec in settingsSections) {
        await tester.ensureVisible(find.byKey(Key('section-nav-${sec.id}')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(Key('section-nav-${sec.id}')));
        await tester.pumpAndSettle();
        // Walk to the end of the section so every row has been laid out on screen.
        await tester.drag(settingsList, const Offset(0, -6000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: sec.id);
        // Every page one level down, top to bottom, at the same text size.
        for (final p in settingsPages.where((p) => p.section == sec.id && find.byKey(Key('page-${p.id}')).evaluate().isNotEmpty)) {
          await openSettingsPageRow(tester, p.id);
          await tester.drag(settingsList, const Offset(0, -6000));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: 'page ${p.id}');
          await closeSettingsPage(tester);
        }
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      await search(tester, 'upload');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('search-result-auto-sync')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('wide screen (iPad landscape): sections on the left, one section on the right; search jumps across',
      (tester) async {
    tester.view.physicalSize = const Size(2388, 1668);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);
    await openSettings(tester);
    expect(find.byKey(const Key('settings-section-pane')), findsOneWidget);
    final pane = find.descendant(of: find.byKey(const Key('settings-section-pane')), matching: find.byType(Scrollable)).first;
    for (final s in settingsSections) {
      await tester.scrollUntilVisible(find.byKey(Key('section-nav-${s.id}')), 80, scrollable: pane);
      expect(find.byKey(Key('section-nav-${s.id}')), findsOneWidget);
    }
    await tester.scrollUntilVisible(find.byKey(const Key('settings-search')), -80, scrollable: pane);
    expect(find.byKey(const Key('section-radio')), findsOneWidget, reason: 'build 83: Radio is the first section');
    expect(find.byKey(const Key('section-wardriving')), findsNothing, reason: 'one section at a time');
    await tester.tap(find.byKey(const Key('section-nav-privacy')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('telemetry-toggle')).hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('section-toggle-privacy')), findsNothing, reason: 'nothing to fold in the detail pane');

    await tester.enterText(find.byKey(const Key('settings-search')), 'wardriving mode');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('search-result-send-pings')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('section-wardriving')), findsOneWidget);
    expect(find.byKey(const Key('send-pings')).hitTestable(), findsOneWidget);
    expect(tester.widget<ListTile>(find.byKey(const Key('section-nav-wardriving'))).selected, isTrue);
  });
}

