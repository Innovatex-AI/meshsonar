// The Settings tab (was More until build 83). It has its own Navigator, so Settings' pages, Help and About open inside
// the tab and the tab bar and mini drive bar stay in view. Its root is the Settings list itself (settings_screen.dart).
//
// Build 83 (overhaul pass 1): the More list is gone. What it held now lives where a MeshCore companion keeps it:
//   Drives, Leaderboard, Observers, Set up a repeater observer and the radio tools -> the Tools tab (tools_tab.dart)
//   the radio's repeaters, rooms and sensors (More > Radio) -> Contacts > Nodes
//   Set up my radio, Device settings, the MeshSonar radio -> Settings > Radio
//   Help and About -> Settings > About
// Every MoreItem still opens its screen: ShellController.openMore sends it to the right tab.

import 'package:flutter/material.dart';


import '../about_screen.dart';
import '../app.dart';
import '../info/method_screens.dart';
import '../map/legend_sheet.dart' show showMapLegend;
import '../onboarding/onboarding_screen.dart';
import '../radio/device_settings_screen.dart';
import '../radios/radio_setup/radio_setup_screen.dart';
import '../settings_screen.dart';
import '../account/devices_screen.dart';
import '../account/reports_history_screen.dart';
import 'more_help_screen.dart';
import '../design/adaptive_tiles.dart';

class MoreTab extends StatefulWidget {
  const MoreTab({super.key});
  @override
  State<MoreTab> createState() => _MoreTabState();
}

class _MoreTabState extends State<MoreTab> {
  final _nav = GlobalKey<NavigatorState>();
  int _seenReselect = 0;
  ShellController? _shell;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = ShellScope.maybeOf(context);
    if (!identical(shell, _shell)) {
      _shell = shell;
      _seenReselect = shell?.reselectCount ?? 0;
      shell?.morePageOpen = () => _nav.currentState?.canPop() ?? false;
    }
    if (shell == null) return;
    // Tapping the More tab again pops back to its list.
    if (shell.reselectCount != _seenReselect) {
      _seenReselect = shell.reselectCount;
      if (shell.tab == AppTab.more) _nav.currentState?.popUntil((r) => r.isFirst);
    }
    final pending = shell.tab == AppTab.more ? shell.takePendingMore() : null;
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _open(pending);
      });
    }
  }

  Widget _screenFor(MoreItem item) => switch (item) {
        MoreItem.radioSettings => const DeviceSettingsScreen(),
        MoreItem.help => MoreHelpScreen(onOpen: (i) => _open(i, keep: true)),
        MoreItem.about => const AboutScreen(),
        MoreItem.radioSetup => const RadioSetupScreen(),
        MoreItem.method => const MethodScreen(),
        MoreItem.devices => const DevicesScreen(),
        MoreItem.myReports => const ReportsHistoryScreen(),
        _ => const SizedBox.shrink(),
      };

  /// Opens [item] over the Settings list. [keep] leaves the page it was opened from (Help) underneath, so Back
  /// returns there. Items that live on another tab go there.
  void _open(MoreItem item, {bool keep = false}) {
    final nav = _nav.currentState;
    if (nav == null) return;
    if (toolsItems.contains(item) || item == MoreItem.radio || item == MoreItem.repeaters) {
      ShellScope.maybeRead(context)?.openMore(item);
      return;
    }
    // Items that are a place in Settings open its section page (and its page) over the Settings list.
    final place = switch (item) {
      MoreItem.myRadios => 'my-radios-section',
      MoreItem.wardriving => 'wardriving',
      MoreItem.notifications || MoreItem.chat => 'notifications', // Settings > Messages since build 77
      MoreItem.privacy => 'privacy',
      MoreItem.observer => 'observer',
      _ => null,
    };
    if (place != null) {
      nav.popUntil((r) => r.isFirst);
      openSettingsTarget(nav, place);
      return;
    }
    switch (item) {
      case MoreItem.settings:
        nav.popUntil((r) => r.isFirst);
      case MoreItem.legend:
        showMapLegend(nav.context);
      case MoreItem.howItWorks:
        nav.push(MaterialPageRoute<void>(
          builder: (ctx) => HowItWorksScreen(
            onReplayTour: () => Navigator.of(ctx).push(MaterialPageRoute<void>(
              builder: (c2) => OnboardingScreen(replay: true, onFinish: (_) => Navigator.of(c2).pop()),
            )),
          ),
        ));
      default:
        if (!keep) nav.popUntil((r) => r.isFirst);
        nav.push(MaterialPageRoute<void>(builder: (_) => _screenFor(item)));
    }
  }

  @override
  Widget build(BuildContext context) {
    // Sheets and dialogs opened from inside this Navigator size themselves from MediaQuery.size: give them the size of
    // this tab's area (not the whole screen), or a "80% of the screen" sheet would run under the tab bar.
    return LayoutBuilder(
      builder: (context, box) => MediaQuery(
        data: MediaQuery.of(context).copyWith(size: Size(box.maxWidth, box.maxHeight)),
        // Android Back must reach this Navigator first, or it skips past it and closes the app (seen on the emulator,
        // 2026-11-28). Only while More is the visible tab: the other tabs stay built behind it.
        child: NavigatorPopHandler<Object?>(
          enabled: (ShellScope.maybeOf(context)?.tab ?? AppTab.more) == AppTab.more,
          onPopWithResult: (_) => _nav.currentState?.maybePop(),
          child: Navigator(
            key: _nav,
            onGenerateRoute: (settings) => MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => const SettingsScreen(),
            ),
          ),
        ),
      ),
    );
  }
}

/// One row of a menu page (Help): icon, title, one line, chevron. Key `more-<item name>`.
class MoreRow extends StatelessWidget {
  final MoreItem item;
  final IconData icon;
  final String title, subtitle;
  final void Function(MoreItem) onOpen;
  const MoreRow(this.item, this.icon, this.title, this.subtitle, {super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) => AppListTile(
        key: Key('more-${item.name}'),
        minVerticalPadding: Gap.s,
        leading: Icon(icon),
        title: Text(title),
        // One line: the More pages are menus, not paragraphs (build 76). Large text may take a second line.
        subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => onOpen(item),
      );
}
