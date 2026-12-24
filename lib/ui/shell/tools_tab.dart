// The Tools tab (build 83, overhaul pass 1): everything you DO with MeshSonar besides chatting and the map, in one list
// with its own Navigator (the tab bar and mini drive bar stay in view, as on the Settings tab).
//
//   Network:     Network explorer (the Network tab), My repeaters, My observers (when the server offers radio proof)
//   Coverage:    Drives (history and reports), Planner (the Plan tab), Propagation Lab
//   Radio tools: Trace path, Discover nearby nodes, Discover regions, Announce, Rx log, Noise floor, Telemetry (the
//                official MeshCore names; this is the ONE list of them), Wardrive channel
//   Community:   MeshTrack, Leaderboard, Set up a repeater observer
//
// The Planner and the Network explorer are full-screen tabs of their own (AppTab.plan, AppTab.network); while one shows,
// the bar marks Tools and tapping Tools comes back here. Requests for a Tools item from anywhere go through
// ShellController.openMore (toolsItems).
import 'package:flutter/material.dart';

import '../account/leaderboard_screen.dart';
import '../account/person_observers_screen.dart';
import '../app.dart';
import '../my_repeaters/my_repeaters_screen.dart';
import '../radios/observer_join_screen.dart';
import '../sessions_screen.dart';
import '../settings/drives_section.dart' show uploadSetupNote;
import '../tools/adverts_screen.dart';
import '../tools/conditions_screen.dart';
import '../tools/discover_screen.dart';
import '../tools/noise_screen.dart';
import '../tools/rx_log_screen.dart';
import '../tools/telemetry_screen.dart';
import '../tools/trace_screen.dart';
import '../design/adaptive_tiles.dart';
import '../radio/radio_bar_button.dart';
import '../tools/regions_screen.dart';
import '../design/app_surfaces.dart' show showAppToast;
import '../../app/chat_wiring.dart';
import '../chat/system_traffic_screen.dart';
import '../meshtrack/group_sheet.dart' show showGroupSheet;
import '../meshtrack/meshtrack_binding.dart' show MeshTrackUi;
import '../meshtrack/meshtrack_copy.dart' show mtChatCardLine, mtChatCardTitle;

class ToolsTab extends StatefulWidget {
  const ToolsTab({super.key});
  @override
  State<ToolsTab> createState() => _ToolsTabState();
}

class _ToolsTabState extends State<ToolsTab> {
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
      shell?.toolsPageOpen = () => _nav.currentState?.canPop() ?? false;
    }
    if (shell == null) return;
    // Tapping the Tools tab again pops back to its list.
    if (shell.reselectCount != _seenReselect) {
      _seenReselect = shell.reselectCount;
      if (shell.tab == AppTab.tools) _nav.currentState?.popUntil((r) => r.isFirst);
    }
    final pending = shell.tab == AppTab.tools ? shell.takePendingTools() : null;
    if (pending != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _open(pending);
      });
    }
  }

  Widget _screenFor(MoreItem item) => switch (item) {
        MoreItem.drives => const SessionsScreen(),
        MoreItem.trace => const TraceScreen(),
        MoreItem.discover => const DiscoverScreen(),
        MoreItem.regions => const RegionsScreen(),
        MoreItem.adverts => const AdvertsScreen(),
        MoreItem.rxLog => const RxLogScreen(),
        MoreItem.noiseFloor => const NoiseScreen(),
        MoreItem.telemetry => const TelemetryScreen(),
        MoreItem.observerJoin => const ObserverJoinScreen(),
        MoreItem.observers => const PersonObserversScreen(),
        MoreItem.leaderboard => const LeaderboardScreen(),
        MoreItem.conditions => const ConditionsScreen(),
        _ => const SizedBox.shrink(),
      };

  void _open(MoreItem item) {
    final nav = _nav.currentState;
    if (nav == null) return;
    if (!toolsItems.contains(item)) {
      ShellScope.maybeRead(context)?.openMore(item);
      return;
    }
    // The Drives list reads from disk: refresh it whenever it is opened.
    if (item == MoreItem.drives) AppScope.read(context).refreshSessions();
    nav.popUntil((r) => r.isFirst);
    nav.push(MaterialPageRoute<void>(builder: (_) => _screenFor(item)));
  }

  @override
  Widget build(BuildContext context) {
    // Sheets and dialogs opened inside this Navigator size themselves from MediaQuery.size: give them this tab's area.
    return LayoutBuilder(
      builder: (context, box) => MediaQuery(
        data: MediaQuery.of(context).copyWith(size: Size(box.maxWidth, box.maxHeight)),
        // Android Back reaches this Navigator first while Tools is the visible tab.
        child: NavigatorPopHandler<Object?>(
          enabled: (ShellScope.maybeOf(context)?.tab ?? AppTab.tools) == AppTab.tools,
          onPopWithResult: (_) => _nav.currentState?.maybePop(),
          child: Navigator(
            key: _nav,
            onGenerateRoute: (settings) => MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => ToolsList(onOpen: _open),
            ),
          ),
        ),
      ),
    );
  }
}

/// The Tools list. Row keys: `tools-<item>` (`tools-planner`, `tools-network` for the two full-screen tabs).
class ToolsList extends StatelessWidget {
  final void Function(MoreItem) onOpen;
  const ToolsList({super.key, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final shell = ShellScope.maybeRead(context);
    Widget header(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, Gap.xs),
          child: Semantics(header: true, child: Text(text, style: t.textTheme.titleSmall?.copyWith(color: t.colorScheme.primary))),
        );
    Widget row(String key, IconData icon, String title, String subtitle, VoidCallback onTap) => AppListTile(
          key: Key('tools-$key'),
          minVerticalPadding: Gap.s,
          leading: Icon(icon),
          title: Text(title),
          subtitle: Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        );
    Widget item(MoreItem i, IconData icon, String title, String subtitle) => row(i.name, icon, title, subtitle, () => onOpen(i));
    return Scaffold(
      appBar: AppBar(title: const Text('Tools'), actions: const [RadioBarButton()]),
      body: SafeArea(
        top: false,
        child: ListView(
          key: const Key('tools-list'),
          children: [
            header('Network'),
            row('network', Icons.public, 'Network explorer', 'Live packets, nodes, observers and analytics',
                () => shell?.select(AppTab.network)),
            row('my-repeaters', Icons.cell_tower, 'My repeaters', 'Are your repeaters on air? Alerts when one goes quiet',
                () => MyRepeatersScreen.open(context)),
            if (s.radioProofCapable) item(MoreItem.observers, Icons.sensors, 'My observers', 'Your observers and radios'),
            header('Coverage'),
            item(MoreItem.drives, Icons.list_alt, 'Drives', uploadSetupNote(s) ?? 'Your saved drives and reports'),
            row('planner', Icons.architecture, 'Planner', 'Links, line of sight, coverage, where to drive next',
                () => shell?.select(AppTab.plan)),
            item(MoreItem.conditions, Icons.waves, 'Propagation Lab', 'Will radio reach further tonight?'),
            header('Radio tools'),
            // Said once for the whole group, so each row can keep saying what it does.
            if (!s.connected)
              Padding(
                key: const Key('tools-needs-radio'),
                padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xs),
                child: Text('Connect your radio to use these.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ),
            item(MoreItem.trace, Icons.route, 'Trace path', 'Signal at every hop of a route'),
            item(MoreItem.discover, Icons.radar, 'Discover nearby nodes', 'Repeaters your radio can reach directly'),
            item(MoreItem.regions, Icons.travel_explore, 'Discover regions', 'Which regions the repeaters around you serve'),
            item(MoreItem.adverts, Icons.campaign_outlined, 'Announce', 'Announce your radio, see who announced'),
            item(MoreItem.rxLog, Icons.receipt_long_outlined, 'Rx log', 'Every packet your radio hears'),
            item(MoreItem.noiseFloor, Icons.graphic_eq, 'Noise floor', 'Interference and airtime'),
            item(MoreItem.telemetry, Icons.thermostat_outlined, 'Telemetry', 'Battery and sensors of any node'),
            // The wardrive channel's traffic moved here from Chats (messaging plan r2, R10): it is not a chat.
            row('wardrive-traffic', Icons.podcasts, 'Wardrive channel', 'Pings your radio hears from other drivers', () => openWardriveTraffic(context)),
            header('Community'),
            // MeshTrack moved here from Chats (messaging plan r2, R9): friends on the map, their groups.
            if (MeshTrackUi.of(context) case final mt?)
              row('meshtrack', Icons.people_alt_outlined, mtChatCardTitle, mtChatCardLine(mt.service.state), () => showGroupSheet(context)),
            item(MoreItem.leaderboard, Icons.emoji_events_outlined, 'Leaderboard', 'Top drivers, here or everywhere'),
            item(MoreItem.observerJoin, Icons.visibility_outlined, observerJoinTitle, 'Send what your repeater hears to the map'),
            const SizedBox(height: Gap.xl),
          ],
        ),
      ),
    );
  }
}

/// Tools > Wardrive channel: the read-only traffic of this radio's wardrive channel, or a note when there is none yet.
void openWardriveTraffic(BuildContext context) {
  final chat = ChatWiring.controller.value;
  final id = chat?.radioId;
  final ch = chat == null || id == null ? null : chat.store.channels.systemChannels(id).where((c) => c.id != null).firstOrNull;
  if (chat == null || ch == null) {
    showAppToast(context, 'No wardrive channel on this radio yet. It is set up when you start a drive.');
    return;
  }
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => SystemTrafficScreen(controller: chat, channel: ch)));
}
