// The app shell: five tabs, rail on wide screens, tab memory, the mini drive bar and its states, text scale,
// semantics, the Chat seam and the Plan links.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart' show Settings;
import 'package:meshsonar/ui/map/legend_sheet.dart' show MapLegendSheet;
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/platform/accessibility_channel.dart';
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/design/anchored_sheet.dart' show MapPanelHostController;
import 'package:meshsonar/ui/design/app_symbols.dart';
import 'package:meshsonar/ui/drive_screen.dart';
import 'package:meshsonar/ui/onboarding/ui_prefs.dart';
import 'package:meshsonar/ui/shell/chat_tab_host.dart';
import 'package:meshsonar/ui/shell/mini_drive_bar.dart';
import 'package:meshsonar/ui/shell/shell_controller.dart';

import 'fakes.dart';
import 'toast_test_kit.dart';

/// Lets snackbars time out so no timers are left pending.
Future<void> drain(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 10));
  await tester.pump(const Duration(seconds: 1));
}

void phone(WidgetTester tester, {double scale = 1.0, double w = 390, double h = 844}) {
  tester.view.physicalSize = Size(w * 3, h * 3);
  tester.view.devicePixelRatio = 3.0;
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<Harness> startDriving(WidgetTester tester, {Harness? harness}) async {
  final h = harness ?? (Harness()..approveKey());
  await h.pumpApp(tester);
  await h.state.connectSimulator();
  await tester.pumpAndSettle();
  // The first connect opens the antenna sheet; the tests are about the shell, so close it.
  while ((find.byType(BottomSheet).evaluate().isNotEmpty || find.byKey(const Key('app-sheet')).evaluate().isNotEmpty)) {
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
  }
  await h.state.startDrive();
  await tester.pump(const Duration(milliseconds: 100));
  return h;
}

void main() {
  group('tabs', () {
    testWidgets('phone: five tabs in a bottom bar, each opens its screen', (tester) async {
      phone(tester);
      final h = Harness();
      await h.pumpApp(tester);
      expect(find.byKey(const Key('shell-tabs')), findsOneWidget);
      expect(find.byKey(const Key('shell-rail')), findsNothing);
      // Build 83 order, left to right, as in a MeshCore companion app: Chats | Contacts | Map | Tools | Settings.
      const labels = ['Chats', 'Contacts', 'Map', 'Tools', 'Settings'];
      for (final t in labels) {
        expect(find.descendant(of: find.byKey(const Key('shell-tabs')), matching: find.text(t)), findsOneWidget, reason: t);
      }
      final xs = [for (final t in labels) tester.getCenter(find.descendant(of: find.byKey(const Key('shell-tabs')), matching: find.text(t))).dx];
      expect(xs, [...xs]..sort(), reason: 'tab order');
      expect(AppTab.barTabs.map((t) => t.name).toList(), ['chat', 'contacts', 'drive', 'tools', 'more'], reason: 'saved names never change');
      // The harness restores a saved 'drive' tab.
      expect(find.byType(DriveScreen), findsOneWidget);
      await tapShellTab(tester, 'Chats');
      expect(find.byKey(const Key('chat-empty')), findsOneWidget);
      await tapShellTab(tester, 'Contacts');
      expect(ShellController.active!.tab, AppTab.contacts);
      await tapShellTab(tester, 'Tools');
      expect(find.byKey(const Key('tools-list')), findsOneWidget);
      await tester.tap(find.byKey(const Key('tools-network')));
      await settleLive(tester);
      expect(find.byKey(const Key('network-tab')), findsOneWidget);
      expect(ShellController.active!.tab.barTab, AppTab.tools, reason: 'Network explorer is a page of Tools');
      await tester.tap(find.byKey(const Key('network-back')));
      await settleLive(tester);
      await tester.tap(find.byKey(const Key('tools-planner')));
      await settleLive(tester);
      expect(find.byKey(const Key('planner')), findsOneWidget);
      await tester.tap(find.byKey(const Key('planner-back')));
      await settleLive(tester);
      expect(find.byKey(const Key('tools-list')), findsOneWidget);
      await tapShellTab(tester, 'Settings');
      expect(find.byKey(const Key('section-nav-radio')), findsOneWidget);
      await drain(tester);
    });

    testWidgets('the tab bar is 72 pt plus the bottom safe area: the status-bar inset never adds a blank band above the icons', (tester) async {
      phone(tester);
      tester.view.padding = const FakeViewPadding(top: 62 * 3, bottom: 34 * 3);
      tester.view.viewPadding = const FakeViewPadding(top: 62 * 3, bottom: 34 * 3);
      addTearDown(tester.view.reset);
      final dpr = tester.view.devicePixelRatio;
      final h = Harness();
      await h.pumpApp(tester);
      final bar = tester.getRect(find.byKey(const Key('shell-tabs')));
      final bottomInset = 34 * 3 / dpr;
      expect(bar.height, closeTo(72 + bottomInset, 0.5), reason: 'no top inset inside the bar');
      final first = tester.getRect(find.descendant(of: find.byKey(const Key('shell-tabs')), matching: find.byType(NavigationDestination)).first);
      expect(first.top, closeTo(bar.top, 0.5), reason: 'the destinations start at the top of the bar');
      await drain(tester);
    });

    testWidgets('iPad: a navigation rail instead of the bottom bar, same five tabs', (tester) async {
      phone(tester, w: 834, h: 1194);
      final h = Harness();
      await h.pumpApp(tester);
      expect(find.byKey(const Key('shell-rail')), findsOneWidget);
      expect(find.byKey(const Key('shell-tabs')), findsNothing);
      for (final t in ['Chats', 'Contacts', 'Map', 'Tools', 'Settings']) {
        expect(find.descendant(of: find.byKey(const Key('shell-rail')), matching: find.text(t)), findsOneWidget, reason: t);
      }
      await openSettingsTab(tester);
      expect(find.byKey(const Key('settings-list')), findsOneWidget);
      await drain(tester);
    });

    testWidgets('iPad: VoiceOver finds all five tabs from every tab', (tester) async {
      phone(tester, w: 834, h: 1194);
      final handle = tester.ensureSemantics();
      final h = Harness();
      await h.pumpApp(tester);
      for (final from in ['Tools', 'Settings', 'Contacts', 'Chats']) {
        await tapShellTab(tester, from);
        for (final t in ['Chats', 'Contacts', 'Map', 'Tools', 'Settings']) {
          expect(find.semantics.byLabel(RegExp('$t\nTab [1-5] of 5')), findsOne, reason: '$t from $from');
        }
      }
      handle.dispose();
      await drain(tester);
    });

    testWidgets('rotating between rail and bar keeps the screen you were on', (tester) async {
      phone(tester, w: 390, h: 844);
      final h = Harness();
      await h.pumpApp(tester);
      await openRadioTab(tester);
      expect(find.byKey(const Key('tool-radio')), findsOneWidget);
      tester.view.physicalSize = const Size(844 * 3, 390 * 3); // landscape: rail
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('shell-rail')), findsOneWidget);
      expect(find.byKey(const Key('tool-radio')), findsOneWidget);
      await drain(tester);
    });

    testWidgets('the last tab is remembered, by name', (tester) async {
      phone(tester);
      final h = Harness();
      final prefs = UiPrefs(seen: true);
      attachUiPrefs(h.state, prefs);
      await h.pumpApp(tester);
      await tapShellTab(tester, 'Plan');
      expect(prefs.lastTab, 'plan');
      // A new shell with the same prefs opens on Plan.
      final h2 = Harness();
      attachUiPrefs(h2.state, prefs);
      await h2.pumpApp(tester);
      expect(find.byKey(const Key('planner')), findsOneWidget);
      expect(prefs.toJson()['last_tab'], 'plan');
      await drain(tester);
    });

    test('old tab indexes land on the screen that now holds them', () {
      expect(LegacyTab.fromIndex(0).tab, AppTab.drive);
      expect(LegacyTab.fromIndex(1).tab, AppTab.network);
      expect(LegacyTab.fromIndex(1).network, NetworkSection.live);
      expect(LegacyTab.fromIndex(2).tab, AppTab.tools);
      expect(LegacyTab.fromIndex(2).more, MoreItem.drives);
      expect(LegacyTab.fromIndex(3).tab, AppTab.contacts);
      expect(LegacyTab.fromIndex(3).more, MoreItem.radio);
      expect(LegacyTab.fromIndex(4).more, MoreItem.settings);
      expect(LegacyTab.fromIndex(99).tab, AppTab.drive);
      expect(AppTab.byName('analyze'), AppTab.network, reason: 'a last tab saved before build 71 still restores');
      expect(AppTab.byName('network'), AppTab.network);
      expect(AppTab.byName('nope'), isNull);
    });

    test('a saved "map" (pre-rename) restores the Drive tab; new writes use "drive"', () async {
      expect(AppTab.byName('map'), AppTab.drive);
      expect(AppTab.byName('drive'), AppTab.drive);
      expect(AppTab.drive.name, 'drive');
      expect(AppTab.drive.label, 'Map', reason: 'build 83: the bar says Map; the saved name stays drive');
      final prefs = UiPrefs(seen: true);
      await prefs.setLastTab('map');
      expect(AppTab.byName(prefs.lastTab), AppTab.drive);
    });

    testWidgets('a stored lastTab "map" opens Drive, and the next tab change stores "drive"', (tester) async {
      phone(tester);
      final h = Harness();
      final prefs = UiPrefs(seen: true);
      await prefs.setLastTab('map');
      attachUiPrefs(h.state, prefs);
      await h.pumpApp(tester);
      expect(find.byType(DriveScreen), findsOneWidget);
      await tapShellTab(tester, 'Tools');
      await tapShellTab(tester, 'Map');
      expect(prefs.lastTab, 'drive');
      await drain(tester);
    });

    testWidgets('build 83: a fresh install opens Chats; a tab saved by an older build restores to the same tab by name', (tester) async {
      expect(ShellController().tab, AppTab.chat);
      phone(tester);
      final fresh = Harness();
      await fresh.pumpApp(tester, lastTab: null);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('chat-empty')), findsOneWidget, reason: 'fresh install: Chats');
      expect(find.byType(DriveScreen), findsNothing, reason: 'Drive is built but not shown');
      await drain(tester);
      // Build 70 saved the tab by name; its order was Chat, Drive, Network, Plan, More (indexes 0..4).
      const build70 = ['chat', 'drive', 'network', 'plan', 'more'];
      for (final name in build70) {
        expect(AppTab.byName(name)!.name, name, reason: 'restores by identity, not by index');
      }
      expect(AppTab.byName('analyze'), AppTab.network, reason: 'the pre-rename name');
      expect(AppTab.byName('map'), AppTab.drive);
      await tester.pumpWidget(const SizedBox());
      final saved = Harness();
      await saved.pumpApp(tester, lastTab: 'chat');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('chat-empty')), findsOneWidget, reason: "build 70's saved Chat tab opens Chat, though Chat moved from first to third");
      expect(find.byKey(const Key('network-tab')), findsNothing);
      await drain(tester);
    });

    test('ShellController.immersive: Drive only, cleared when the tab changes', () {
      final c = ShellController(initial: AppTab.drive);
      expect(c.tab, AppTab.drive);
      expect(c.immersive, isFalse);
      c.setImmersive(true);
      expect(c.immersive, isTrue);
      c.select(AppTab.plan);
      expect(c.immersive, isFalse);
      c.setImmersive(true); // not on Drive: ignored
      expect(c.immersive, isFalse);
      c.select(AppTab.drive);
      expect(c.immersive, isFalse, reason: 'leaving Drive cleared it');
      var n = 0;
      c.addListener(() => n++);
      c.setImmersive(true);
      c.setImmersive(true);
      expect(n, 1);
    });

    testWidgets('phone: immersive hides the tab bar and the mini bar; the Drive page runs behind a translucent bar', (tester) async {
      phone(tester);
      final h = Harness();
      await h.pumpApp(tester);
      final shell = ShellScope.maybeOf(tester.element(find.byType(DriveScreen)))!;
      expect(find.byKey(const Key('shell-tabs')), findsOneWidget);
      // Drive extends behind the bar: it spans the whole screen height (the bar overlays its bottom).
      expect(tester.getSize(find.byType(DriveScreen)).height, 844);
      shell.setImmersive(true);
      await tester.pump();
      expect(find.byKey(const Key('shell-tabs')), findsNothing);
      shell.setImmersive(false);
      await tester.pump();
      expect(find.byKey(const Key('shell-tabs')), findsOneWidget);
      // Other tabs stay above the bar, never under it.
      await tapShellTab(tester, 'Plan');
      final bar = tester.getRect(find.byKey(const Key('shell-tabs')));
      expect(tester.getRect(find.byKey(const Key('planner'))).bottom, lessThanOrEqualTo(bar.top + 0.5));
      await drain(tester);
    });

    testWidgets('the tab bar is blurred, opaque under Reduce Transparency, and the Drive icon is the car', (tester) async {
      phone(tester);
      final h = Harness();
      await h.pumpApp(tester);
      // Unknown platform answer (tests) = opaque.
      AccessibilitySignals.reduceTransparency = null;
      await tester.pump();
      expect(find.byKey(const Key('blur-bar-opaque')), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      AccessibilitySignals.reduceTransparency = false;
      addTearDown(() => AccessibilitySignals.reduceTransparency = null);
      await tapShellTab(tester, 'Tools');
      expect(find.byKey(const Key('blur-bar-blurred')), findsOneWidget);
      expect(find.ancestor(of: find.byKey(const Key('shell-tabs')), matching: find.byType(BackdropFilter)), findsOneWidget);
      AccessibilitySignals.reduceTransparency = true;
      await tapShellTab(tester, 'Chat');
      expect(find.byKey(const Key('blur-bar-opaque')), findsOneWidget);
      // Map is unselected here (Chats is open): the outline map; selected it is map.fill.
      // Every tab on the bar draws an AppSymbol (Cupertino on Apple platforms, release 0.38).
      expect(find.descendant(of: find.byKey(const Key('shell-tabs')), matching: find.byType(AppSymbolIcon)), findsNWidgets(AppTab.barTabs.length));
      final map = find.descendant(
          of: find.byKey(const Key('shell-tabs')),
          matching: find.byWidgetPredicate((w) => w is AppSymbolIcon && (w.symbol == AppSymbols.map || w.symbol == AppSymbols.mapFill)));
      expect(tester.widget<AppSymbolIcon>(map).symbol, AppSymbols.map);
      await tapShellTab(tester, 'Map');
      expect(tester.widget<AppSymbolIcon>(map).symbol, AppSymbols.mapFill);
      await drain(tester);
    });

    testWidgets('iPad: immersive hides the rail', (tester) async {
      phone(tester, w: 834, h: 1194);
      final h = Harness();
      await h.pumpApp(tester);
      final shell = ShellScope.maybeOf(tester.element(find.byType(DriveScreen)))!;
      expect(find.byKey(const Key('shell-rail')), findsOneWidget);
      shell.setImmersive(true);
      await tester.pump();
      expect(find.byKey(const Key('shell-rail')), findsNothing);
      shell.setImmersive(false);
      await tester.pump();
      expect(find.byKey(const Key('shell-rail')), findsOneWidget);
      await drain(tester);
    });

    testWidgets('HomeShell(legacyTab: 2) opens Tools › Drives, (legacyTab: 4) opens Settings', (tester) async {
      phone(tester);
      final h = Harness();
      await h.state.init();
      await tester.pumpWidget(AppScope(state: h.state, child: const MaterialApp(home: HomeShell(legacyTab: 2))));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('refresh-drives')), findsOneWidget);
      await tester.pumpWidget(AppScope(state: h.state, child: MaterialApp(home: HomeShell(key: UniqueKey(), legacyTab: 4))));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-list')), findsOneWidget);
      await drain(tester);
    });

    testWidgets('Drives and Network explorer are in Tools; Network explorer shows the region', (tester) async {
      phone(tester);
      final h = Harness();
      await h.pumpApp(tester);
      await openDrivesTab(tester);
      expect(find.byKey(const Key('refresh-drives')), findsOneWidget);
      await openRegionTab(tester);
      expect(find.byKey(const Key('region-title')), findsOneWidget);
      await drain(tester);
    });

    testWidgetsT('Settings: the radio, About and Help rows open something real', (tester) async {
      phone(tester);
      final h = Harness();
      await h.pumpApp(tester);
      await openSettingsTab(tester);
      await scrollSettingsUntil(tester, find.byKey(const Key('radio-settings-link')));
      await tester.tap(find.byKey(const Key('radio-settings-link')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('tool-radio')), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-section-radio')), findsOneWidget, reason: 'Back returns to Settings › Radio');
      await tapShellTab(tester, 'Settings'); // re-tap pops to the list
      expect(find.byKey(const Key('section-nav-radio')), findsOneWidget);
      await scrollSettingsUntil(tester, find.byKey(const Key('about')));
      await tester.tap(find.byKey(const Key('about')));
      await tester.pumpAndSettle();
      expect(find.text('About MeshSonar'), findsWidgets);
      await tapShellTab(tester, 'Settings');
      await scrollSettingsUntil(tester, find.byKey(const Key('help')));
      await tester.tap(find.byKey(const Key('help')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('more-legend')));
      await tester.pumpAndSettle();
      expect(find.byType(MapLegendSheet), findsOneWidget);
      await tester.tapAt(const Offset(2, 2));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('more-howItWorks')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('howitworks-list')), findsOneWidget);
      await tester.scrollUntilVisible(find.byKey(const Key('howitworks-tour')), 200);
      await tester.tap(find.byKey(const Key('howitworks-tour')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('onboarding')), findsOneWidget);
      expect(find.byKey(const Key('onboarding-connect')), findsNothing, reason: 'replay has no connect button');
      await tester.tap(find.byKey(const Key('onboarding-skip')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('howitworks-list')), findsOneWidget);
      await tapShellTab(tester, 'Settings'); // re-tap pops to the list
      expect(find.byKey(const Key('section-nav-radio')), findsOneWidget);
      ShellController.active!.openMore(MoreItem.privacy);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('settings-section-privacy')), findsOneWidget);
      await drain(tester);
    });
  });

  group('Chat tab', () {
    testWidgets('not connected: honest first-run state with a connect button', (tester) async {
      phone(tester);
      final h = Harness();
      await h.pumpApp(tester);
      await tapShellTab(tester, 'Chat');
      expect(find.text('Connect a radio to start chatting'), findsOneWidget);
      expect(find.text('Messages go out over your MeshCore radio.'), findsOneWidget);
      await tester.tap(find.text('Connect radio'));
      await tester.pumpAndSettle();
      expect(find.text('MeshCore-Truck'), findsOneWidget); // the connect screen
      await drain(tester);
    });

    testWidgets('connected, no chat services yet: says so and points to the Map', (tester) async {
      phone(tester);
      final h = Harness();
      await h.pumpApp(tester);
      await h.state.connectSimulator();
      await tester.pumpAndSettle();
      await tapShellTab(tester, 'Chat');
      expect(find.text('Chat is getting ready'), findsOneWidget);
      expect(find.text('Connect radio'), findsNothing);
      await tester.tap(find.text('Open Map'));
      await tester.pumpAndSettle();
      expect(find.byType(DriveScreen), findsOneWidget);
      await drain(tester);
    });

    testWidgets('a provider plugged into ChatTabHost shows one list (people and channels together) and the unread badge; its radio lists are at Contacts › Nodes', (tester) async {
      phone(tester);
      final h = Harness();
      ChatTabHost.provider.value = DebugFixtureChat();
      addTearDown(() => ChatTabHost.provider.value = null);
      await h.pumpApp(tester);
      expect(find.byKey(const Key('chat-badge')), findsOneWidget);
      await tapShellTab(tester, 'Chat');
      expect(find.byKey(const Key('chat-segments')), findsNothing, reason: 'one list since 1.0.22 (messaging plan r2)');
      expect(find.text('Fixture: Alex'), findsOneWidget);
      expect(find.text('Fixture: Public'), findsOneWidget);
      expect(find.byKey(const Key('segment-radio')), findsNothing, reason: 'the radio lists are Contacts › Nodes');
      await tapShellTab(tester, 'Contacts');
      await tester.tap(find.byKey(const Key('segment-nodes')));
      await tester.pumpAndSettle();
      expect(find.text('Fixture: North Ridge repeater'), findsOneWidget);
      await drain(tester);
    });
  });

  group('Plan tab', () {
    testWidgets('the Plan tab opens on the Planner: one map, the sheet and the four mode chips; no tool list, no browser', (tester) async {
      phone(tester);
      final h = Harness();
      await h.pumpApp(tester);
      await tapShellTab(tester, 'Plan');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('planner')), findsOneWidget);
      expect(find.byKey(const Key('planner-map')), findsOneWidget);
      expect(find.byKey(const Key('planner-sheet')), findsOneWidget);
      for (final id in const ['link', 'coverage', 'findSites', 'whereToDrive']) {
        expect(find.byKey(Key('planner-mode-$id')), findsOneWidget, reason: id);
      }
      for (final gone in const ['link', 'painter', 'planner', 'recommended', 'sites', 'scenarios', 'tracker', 'field']) {
        expect(find.byKey(Key('plan-$gone')), findsNothing, reason: '$gone: the old tool rows are gone');
      }
      expect(h.openedUrls, isEmpty, reason: 'the planner never opens the browser');
      expect(find.text('Plan on the website'), findsNothing);
      await drain(tester);
    });

    testWidgets('build 76: each mode says what it is for in one line', (tester) async {
      phone(tester);
      final h = Harness();
      await h.pumpApp(tester);
      await tapShellTab(tester, 'Plan');
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('drive-badge')), findsNothing, reason: 'no drive is recording');
      String what() => tester.widget<Text>(find.byKey(const Key('planner-mode-what'))).data!;
      expect(what(), 'Will these two radios hear each other?');
      for (final (id, line) in const [
        ('coverage', 'How far would a radio here reach?'),
        ('findSites', 'Where would a new repeater help most?'),
        ('whereToDrive', 'Where should I drive next?'),
      ]) {
        await tester.tap(find.byKey(Key('planner-mode-$id')));
        await tester.pump(const Duration(milliseconds: 400));
        expect(what(), line, reason: id);
      }
      await drain(tester);
    });
  });

  group('mini drive bar', () {
    testWidgets('no bar without a drive; with one it shows on every tab except Drive', (tester) async {
      phone(tester);
      final h = await startDriving(tester);
      expect(find.byKey(const Key('mini-drive-bar')), findsNothing, reason: 'Drive tab is the drive screen');
      for (final t in ['Chat', 'Network', 'Plan', 'More']) {
        await tapShellTab(tester, t);
        expect(find.byKey(const Key('mini-drive-bar')), findsOneWidget, reason: t);
      }
      await tapShellTab(tester, 'Drive');
      expect(find.byKey(const Key('mini-drive-bar')), findsNothing);
      await h.state.stopDrive();
      await tapShellTab(tester, 'Plan');
      expect(find.byKey(const Key('mini-drive-bar')), findsNothing, reason: 'drive over');
      await drain(tester);
    });

    testWidgets('shows the last ping result and elapsed time; tapping it opens the Drive tab', (tester) async {
      phone(tester);
      final h = await startDriving(tester);
      h.engines.single.emit(heardPing('p1', const [Echo(repeater: 'a1b2', snrDb: 6.5, hops: 1)]));
      await tester.pump(const Duration(milliseconds: 100));
      await tapShellTab(tester, 'Plan');
      expect(tester.widget<Text>(find.byKey(const Key('mini-bar-hero'))).data, '1 heard');
      // Build 76: a second line says what the drive is doing, and a red dot on the Drive tab says it is recording.
      // It never repeats the headline: the ping count and what the next ping waits for.
      final next = tester.widget<Text>(find.byKey(const Key('mini-bar-next'))).data!;
      expect(next, startsWith('1 ping · '));
      expect(next, isNot(contains('heard')), reason: 'line 1 already says "1 heard"');
      expect(find.byKey(const Key('drive-badge')), findsOneWidget);
      expect(tester.widget<Text>(find.byKey(const Key('mini-bar-elapsed'))).data, matches(RegExp(r'^\d+:\d\d$')));
      await tester.tap(find.byKey(const Key('mini-bar-open')));
      await settleLive(tester);
      expect(find.byType(DriveScreen), findsOneWidget);
      expect(find.byKey(const Key('mini-drive-bar')), findsNothing);
      await h.state.stopDrive();
      await drain(tester);
    });

    testWidgets('a silent ping reads "Heard nothing"', (tester) async {
      phone(tester);
      final h = await startDriving(tester);
      h.engines.single.emit(silentPing('p1'));
      await tester.pump(const Duration(milliseconds: 100));
      await tapShellTab(tester, 'Plan');
      expect(tester.widget<Text>(find.byKey(const Key('mini-bar-hero'))).data, 'Heard nothing');
      await h.state.stopDrive();
      await drain(tester);
    });

    testWidgets('Pause pings (state) stops the automatic pings (interval 0) and the bar shows the paused dot', (tester) async {
      phone(tester);
      final h = await startDriving(tester);
      final e = h.engines.single;
      await tapShellTab(tester, 'Plan');
      h.state.setPingsPaused(true);
      await tester.pump(const Duration(milliseconds: 100));
      expect(e.updates.last.intervalSec, 0);
      expect(miniBarSummary(h.state).waiting, 'Pings paused');
      expect(find.byIcon(Icons.pause_circle_outline_rounded), findsOneWidget);
      h.state.setPingsPaused(false);
      await tester.pump(const Duration(milliseconds: 100));
      expect(e.updates.last.intervalSec, Settings.pingStepSec, reason: 'back to the 15 s check/flood turns');
      await h.state.stopDrive();
      await drain(tester);
    });

    test('miniBarElapsed formats m:ss and h:mm:ss', () {
      expect(miniBarElapsed(const Duration(seconds: 7)), '0:07');
      expect(miniBarElapsed(const Duration(minutes: 18, seconds: 5)), '18:05');
      expect(miniBarElapsed(const Duration(hours: 1, minutes: 5, seconds: 7)), '1:05:07');
      expect(miniBarElapsed(const Duration(seconds: -3)), '0:00');
    });

    testWidgets('spoken sentence names repeaters heard on the last ping and the minutes driven', (tester) async {
      phone(tester);
      final h = await startDriving(tester);
      h.engines.single.emit(heardPing('p1', const [Echo(repeater: 'a1b2', snrDb: 6.5, hops: 1), Echo(repeater: 'c3d4', snrDb: 2, hops: 1)]));
      await tester.pump(const Duration(milliseconds: 100));
      expect(miniBarHero(h.state, elapsed: const Duration(minutes: 18)).spoken,
          'Drive in progress, 2 repeaters heard last ping, 18 minutes');
      expect(miniBarHero(h.state, elapsed: const Duration(seconds: 20)).spoken, endsWith('less than a minute'));
      await h.state.stopDrive();
      await drain(tester);
    });

    testWidgets('waiting text: next ping countdown, distance, GPS, listening, paused', (tester) async {
      phone(tester);
      final h = await startDriving(tester);
      final e = h.engines.single;
      String waiting() => miniBarSummary(h.state).waiting;
      final now = h.state.services.clock();
      e.setStatus(EngineStatus(EngineState.driving, nextPingAt: now.add(const Duration(seconds: 14)), waitingFor: PingWait.time));
      await tester.pump(const Duration(milliseconds: 50));
      expect(waiting(), 'Next ping 14 s');
      e.setStatus(const EngineStatus(EngineState.driving, waitingFor: PingWait.distance, metresToGo: 40));
      await tester.pump(const Duration(milliseconds: 50));
      expect(waiting(), startsWith('Move '));
      e.setStatus(const EngineStatus(EngineState.driving, waitingFor: PingWait.gps));
      await tester.pump(const Duration(milliseconds: 50));
      expect(waiting(), 'Waiting for GPS');
      e.setStatus(const EngineStatus(EngineState.pinging));
      await tester.pump(const Duration(milliseconds: 50));
      expect(waiting(), 'Listening for repeaters');
      e.setStatus(const EngineStatus(EngineState.error, message: 'Radio disconnected'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(waiting(), anyOf('Radio problem', 'Reconnecting…'));
      expect(miniBarSummary(h.state).problem, isTrue);
      e.setStatus(const EngineStatus(EngineState.driving));
      await tester.pump(const Duration(milliseconds: 50));
      await h.state.stopDrive();
      await drain(tester);
    });

    testWidgets('Stop asks first; Keep driving leaves the drive running; Stop drive ends it', (tester) async {
      phone(tester);
      final h = await startDriving(tester);
      await tapShellTab(tester, 'Network');
      await tester.tap(find.byKey(const Key('mini-bar-stop')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('stop-drive-dialog')), findsOneWidget);
      await tester.tap(find.byKey(const Key('stop-drive-keep')));
      await tester.pumpAndSettle();
      expect(h.state.driving, isTrue);
      await tester.tap(find.byKey(const Key('mini-bar-stop')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('stop-drive-confirm')));
      await tester.pumpAndSettle();
      expect(h.state.driving, isFalse);
      expect(find.byKey(const Key('mini-drive-bar')), findsNothing);
      await drain(tester);
    });

    testWidgets('bar is 56 pt, Stop is 44 pt, one spoken sentence plus a separate Stop button', (tester) async {
      phone(tester);
      final h = await startDriving(tester);
      await tapShellTab(tester, 'Plan');
      final stop = tester.getSize(find.byKey(const Key('mini-bar-stop')));
      expect(stop.width, greaterThanOrEqualTo(44));
      expect(stop.height, greaterThanOrEqualTo(44));
      expect(tester.getSize(find.byKey(const Key('mini-drive-bar'))).height, miniDriveBarHeight);
      expect(miniDriveBarHeight, 56);
      expect(find.byKey(const Key('mini-bar-pause')), findsNothing, reason: 'Pause lives in the Drive controls only');
      final handle = tester.ensureSemantics();
      final sem = tester.getSemantics(find.byKey(const Key('mini-bar-open')));
      expect(sem.label, startsWith('Drive in progress, '));
      expect(sem.label, contains('no pings yet'));
      expect(sem.hint, 'Opens the Map tab');
      expect(tester.getSemantics(find.byKey(const Key('mini-bar-stop'))).tooltip, 'Stop drive');
      expect(find.descendant(of: find.byKey(const Key('mini-bar-stop')), matching: find.text('Stop')), findsOneWidget, reason: 'build 76: Stop is a labelled button');
      handle.dispose();
      await h.state.stopDrive();
      await drain(tester);
    });

    for (final scale in [1.0, 2.5]) {
      for (final width in [320.0, 390.0, 834.0]) {
        testWidgets('${width.toInt()} dp wide at ${scale}x text: no overflow, bar stays compact', (tester) async {
          phone(tester, scale: scale, w: width, h: width > 700 ? 1194 : 760);
          final h = await startDriving(tester);
          h.engines.single.emit(heardPing('p1', const [Echo(repeater: 'a1b2', snrDb: 6.5, hops: 1)]));
          await tester.pump(const Duration(milliseconds: 100));
          await tapShellTab(tester, 'Plan');
          expect(tester.takeException(), isNull);
          final bar = tester.getSize(find.byKey(const Key('mini-drive-bar')));
          expect(bar.height, lessThanOrEqualTo(130), reason: 'a persistent bar must not swallow the screen');
          expect(find.byKey(const Key('mini-bar-stop')), findsOneWidget);
          await h.state.stopDrive();
          await drain(tester);
        });
      }
    }

    testWidgets('dark mode renders', (tester) async {
      phone(tester);
      tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
      addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
      final h = await startDriving(tester);
      await tapShellTab(tester, 'More');
      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('mini-drive-bar')), findsOneWidget);
      await h.state.stopDrive();
      await drain(tester);
    });
  });

  group('Android system Back', () {
    testWidgets('closes a Settings page, then goes to Chats, then may leave the app', (tester) async {
      phone(tester);
      final h = Harness();
      await h.pumpApp(tester);
      await openSettingsTab(tester);
      await tester.tap(find.byKey(const Key('section-nav-radio')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('section-nav-radio')), findsNothing, reason: 'Settings › Radio covers the list');

      await tester.binding.handlePopRoute(); // Android Back
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('section-nav-radio')), findsOneWidget, reason: 'back on the Settings list, still in the app');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      final bar = tester.widget<NavigationBar>(find.byKey(const Key('shell-tabs')));
      expect(bar.selectedIndex, AppTab.chat.barIndex, reason: 'Back on a tab root goes to Chats');
      expect(ShellController.active!.backLeavesApp, isTrue);
      await drain(tester);
    });

    test('ShellController: Back leaves the app only from Chats; a page open in Settings or Tools is left to that tab', () {
      final c = ShellController(initial: AppTab.drive);
      expect(c.backLeavesApp, isFalse);
      c.onSystemBack();
      expect(c.tab, AppTab.chat);
      expect(c.backLeavesApp, isTrue);
      final m = ShellController(initial: AppTab.more)..morePageOpen = () => true;
      m.onSystemBack();
      expect(m.tab, AppTab.more);
      m.morePageOpen = () => false;
      m.onSystemBack();
      expect(m.tab, AppTab.chat);
      final t = ShellController(initial: AppTab.tools)..toolsPageOpen = () => true;
      t.onSystemBack();
      expect(t.tab, AppTab.tools);
      // A panel open over the map (legend, layers, a tapped repeater) closes first; the next Back leaves the tab.
      final host = MapPanelHostController()..show(id: 'legend', builder: (_) => const SizedBox());
      final d = ShellController(initial: AppTab.drive)..closePanel[AppTab.drive] = host.back;
      d.onSystemBack();
      expect((d.tab, host.isOpen), (AppTab.drive, false));
      var inspector = true;
      host.closeInspector = () {
        final was = inspector;
        inspector = false;
        return was;
      };
      d.onSystemBack();
      expect((d.tab, inspector), (AppTab.drive, false));
      d.onSystemBack();
      expect(d.tab, AppTab.chat);
      // Network explorer and the Planner are pages of Tools: Back returns there.
      final n = ShellController(initial: AppTab.network);
      n.onSystemBack();
      expect(n.tab, AppTab.tools);
      final p = ShellController(initial: AppTab.plan);
      p.onSystemBack();
      expect(p.tab, AppTab.tools);
    });
  });
}
