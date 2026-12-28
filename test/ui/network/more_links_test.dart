// Where every old More row lives now (build 83): tools in the Tools tab, the radio's own network in Contacts > Nodes,
// settings rows in Settings, Help under Settings > About. Nothing that was reachable before is unreachable now (the
// reachability test below walks every entry the old More list had).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/account/devices_screen.dart';
import 'package:meshsonar/app/chat_controller.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/ui/about_screen.dart';
import 'package:meshsonar/ui/chat/chat_tab_provider.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart';
import 'package:meshsonar/ui/design/app_widgets.dart' show MemoryTipStore, appTipStore;
import 'package:meshsonar/ui/shell/chat_tab.dart';
import 'package:meshsonar/ui/shell/chat_tab_host.dart';
import 'package:meshsonar/ui/info/method_screens.dart';
import 'package:meshsonar/ui/radio/radio_page.dart';
import 'package:meshsonar/ui/settings/settings_pages.dart' show SettingsPageScreen;
import 'package:meshsonar/ui/shell/shell_controller.dart';

import '../chat/chat_kit.dart';
import '../fakes.dart';

class _Sink extends SwitchableSink {
  @override
  bool get canSend => true;
}

/// Where each moved entry is reachable now: the tool id its screen shows, via Contacts > Nodes > Tools.
const movedToNetworkTools = <String, (String toolsKey, String screenKey)>{
  'trace': ('tools-trace', 'tool-trace'),
  'discover': ('tools-discover', 'tool-discover'),
  'adverts': ('tools-adverts', 'tool-adverts'),
  'rxLog': ('tools-rxlog', 'tool-rx-log'),
};

void main() {
  late ChatKit kit;
  late ChatTabProviderImpl provider;
  late Harness h;

  setUp(() {
    kit = ChatKit();
    h = Harness();
    RedesignedChatTabState.resetSession();
    appTipStore = MemoryTipStore();
    final controller = ChatController(
      store: kit.store,
      service: kit.service,
      sink: _Sink(),
      wardriveChannelName: () => '#wardriving',
      now: () => DateTime.fromMillisecondsSinceEpoch(kit.clockMs),
    );
    ChatWiring.controller.value = controller;
    provider = ChatTabProviderImpl(controller);
    ChatTabHost.provider.value = provider;
  });
  tearDown(() {
    ChatTabHost.provider.value = null;
    ChatWiring.controller.value = null;
    provider.dispose();
    kit.dispose();
    dismissAppToast();
  });

  Future<void> openApp(WidgetTester tester) async {
    useTallScreen(tester);
    await h.pumpApp(tester);
  }

  testWidgets('Tools holds the tools once; the radio and settings rows are not in it', (tester) async {
    await openApp(tester);
    await tapShellTab(tester, 'Tools');
    final scroller = find.descendant(of: find.byKey(const Key('tools-list')), matching: find.byType(Scrollable)).first;
    for (final k in ['tools-my-repeaters', 'tools-drives', 'tools-planner', 'tools-network', 'tools-trace', 'tools-discover', 'tools-adverts', 'tools-rxLog', 'tools-noiseFloor', 'tools-telemetry']) {
      await tester.scrollUntilVisible(find.byKey(Key(k)), 200, scrollable: scroller);
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
    }
    for (final k in ['tools-radio', 'tools-repeaters', 'tools-radioSetup', 'tools-settings', 'more-radio', 'more-list']) {
      expect(find.byKey(Key(k)), findsNothing, reason: k);
    }
  });

  testWidgets('Contacts › Nodes shows the radio card and its lists (More › Radio until build 83)', (tester) async {
    await openApp(tester);
    ShellController.active!.openMore(MoreItem.radio);
    await settleLive(tester);
    expect(ShellController.active!.tab, AppTab.contacts);
    expect(find.byKey(const Key('network-subtitle')), findsOneWidget);
    expect(find.byKey(const Key('network-radio-card')), findsOneWidget);
    // Chats is one list since 1.0.22 (messaging plan r2): no Radio segment, no Channels segment.
    await tapShellTab(tester, 'Chats');
    await settleLive(tester);
    expect(find.byKey(const Key('segment-radio')), findsNothing);
    expect(find.byKey(const Key('segment-channels')), findsNothing);
  });

  testWidgets('reachability: every entry the old More list had is still reachable', (tester) async {
    await openApp(tester);
    final shell = ShellController.active!;

    Future<void> home(AppTab tab) async {
      shell.select(tab); // tapping the open tab again returns it to its first page
      await settleLive(tester);
    }

    // Tools rows: each opens its page inside the Tools tab.
    for (final item in [MoreItem.drives, MoreItem.trace, MoreItem.discover, MoreItem.adverts, MoreItem.rxLog, MoreItem.noiseFloor, MoreItem.telemetry, MoreItem.leaderboard, MoreItem.observerJoin]) {
      shell.openMore(item);
      await settleLive(tester);
      expect(shell.tab, AppTab.tools, reason: item.name);
      expect(find.byKey(const Key('tools-list')), findsNothing, reason: '${item.name}: a page is open over the list');
      await home(AppTab.tools);
      expect(find.byKey(const Key('tools-list')), findsOneWidget, reason: '${item.name}: back to the list');
    }

    // Settings pages.
    shell.openMore(MoreItem.devices);
    await tester.pumpAndSettle();
    expect(find.byType(DevicesScreen), findsOneWidget, reason: 'devices is still reachable');
    await home(AppTab.more);
    shell.openMore(MoreItem.about);
    await tester.pumpAndSettle();
    expect(find.byType(AboutScreen), findsOneWidget);
    await home(AppTab.more);
    shell.openMore(MoreItem.radioSettings);
    await tester.pumpAndSettle();
    expect(find.byType(RadioPage), findsOneWidget, reason: '"Open radio settings" opens Radio settings');
    await home(AppTab.more);

    // Help (Settings > About > Help).
    shell.openMore(MoreItem.help);
    await tester.pumpAndSettle();
    for (final k in ['more-myReports', 'more-legend', 'more-howItWorks', 'more-method', 'more-report', 'more-privacy-policy']) {
      // The User guide row made the list longer than this screen: its last rows are built when they scroll in.
      await tester.scrollUntilVisible(find.byKey(Key(k)), 80, scrollable: find.descendant(of: find.byKey(const Key('more-help-list')), matching: find.byType(Scrollable)).first);
      expect(find.byKey(Key(k)), findsOneWidget, reason: '$k is under Help');
    }
    await tester.scrollUntilVisible(find.byKey(const Key('more-method')), -80, scrollable: find.descendant(of: find.byKey(const Key('more-help-list')), matching: find.byType(Scrollable)).first);
    await tester.tap(find.byKey(const Key('more-method')));
    await tester.pumpAndSettle();
    expect(find.byType(MethodScreen), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('more-help-list')), findsOneWidget, reason: 'Back returns to Help');
    await home(AppTab.more);

    // Settings places: the MoreItem opens the section page, and the page on top of it where it is one.
    const landsOn = <MoreItem, (String section, String? page)>{
      MoreItem.myRadios: ('driver', 'claims'),
      MoreItem.wardriving: ('wardriving', null),
      MoreItem.notifications: ('notifications', null),
      MoreItem.privacy: ('privacy', null),
      MoreItem.observer: ('privacy', 'observer'),
    };
    for (final MapEntry(key: item, value: (section, page)) in landsOn.entries) {
      shell.openMore(item);
      await tester.pumpAndSettle();
      expect(shell.tab, AppTab.more, reason: item.name);
      if (page == null) {
        expect(find.byKey(Key('settings-section-$section')), findsOneWidget, reason: item.name);
        expect(find.byType(SettingsPageScreen), findsNothing, reason: item.name);
      } else {
        expect(find.byKey(Key('settings-page-$page')), findsOneWidget, reason: item.name);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byKey(Key('settings-section-$section')), findsOneWidget, reason: '${item.name}: Back lands in the section');
        expect(find.byKey(Key('page-$page')), findsOneWidget, reason: '${item.name}: at the row that opens the page');
      }
      await home(AppTab.more);
      expect(find.byKey(const Key('section-nav-radio')), findsOneWidget, reason: '${item.name}: Settings is back at its list');
    }

    // The radio's network: Contacts > Nodes, with the four radio tools in its Tools menu.
    shell.openMore(MoreItem.repeaters);
    await settleLive(tester);
    expect(shell.tab, AppTab.contacts);
    expect(find.byKey(const Key('network-radio-card')), findsOneWidget);
    for (final e in movedToNetworkTools.entries) {
      await tester.tap(find.byKey(const Key('network-tools')));
      await tester.pumpAndSettle();
      expect(find.byKey(Key(e.value.$1)), findsOneWidget, reason: '${e.key} is in the Tools menu');
      await tester.tap(find.byKey(Key(e.value.$1)));
      await tester.pumpAndSettle();
      expect(find.byKey(Key(e.value.$2)), findsOneWidget, reason: '${e.key} opens its screen');
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });
}
