// A repeater, as in the official MeshCore app: Repeater Login first, then Repeater Admin with Status, Command Line and Settings at the bottom.
// A guest gets Status and Guest Tools.
//
// Nothing is asked of the repeater until the person taps a refresh, because a repeater answers one request at a time and each one uses the
// mesh's airtime. The pages that show one thing only (neighbors, telemetry, access, regions) load it when they open, as that app does.
// Leaving the page logs out.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../../../radio/has_connection.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/tokens.dart';
import 'admin_commands_view.dart';
import 'admin_common.dart';
import 'admin_controller.dart';
import 'admin_settings_view.dart';
import 'admin_status_view.dart';
import 'repeater_login_view.dart';

class RepeaterDashboardScreen extends StatefulWidget {
  final RepeaterAdminController controller;
  final String keyHex;

  /// The screen disposes the controller (and with it the session) when it closes.
  final bool ownsController;

  /// The radio's saved path to this repeater ("Direct", "2 hops · Scooter › Ridge"); null when the radio has none (requests flood).
  final String? routeLine;

  /// Reads the path again from the radio's contact (local, no airtime): after a login, which can teach the radio a new one, and after a change.
  final Future<String?> Function()? readRoute;

  /// Forgets the radio's saved path (CMD_RESET_PATH), so the next request floods and the radio learns a new one from the answer.
  final Future<void> Function()? resetRoute;

  /// Saves "direct" as the radio's path; the reason when it could not.
  final Future<String?> Function()? goDirect;

  /// Opens Set path, and the contact's page; null without chat.
  final Future<void> Function(BuildContext context)? openRoute, openDetails;
  const RepeaterDashboardScreen(
      {super.key, required this.controller, required this.keyHex, this.ownsController = true, this.routeLine, this.readRoute, this.resetRoute, this.goDirect, this.openRoute, this.openDetails});

  @override
  State<RepeaterDashboardScreen> createState() => _RepeaterDashboardScreenState();
}

class _RepeaterDashboardScreenState extends State<RepeaterDashboardScreen> {
  RepeaterAdminController get c => widget.controller;
  final _commands = GlobalKey<AdminCommandsViewState>();
  int _tab = 0;
  bool _wasReady = false;
  late String? _route = widget.routeLine;

  @override
  void initState() {
    super.initState();
    _wasReady = c.stage == AdminStage.ready;
    c.addListener(_onController);
    unawaited(c.resume());
  }

  /// The radio dropped or the login ended while a page of this repeater was open: come back here, where the reason and the login are, instead of
  /// leaving the person on a page that can no longer do anything.
  void _onController() {
    final ready = c.stage == AdminStage.ready;
    final lost = _wasReady && !ready;
    _wasReady = ready;
    if (!lost) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || c.stage == AdminStage.ready) return;
      setState(() => _tab = 0);
      final here = ModalRoute.of(context);
      if (here != null && here.isActive && !here.isCurrent) Navigator.of(context).popUntil((r) => r == here);
    });
  }

  Future<void> _rereadRoute() async {
    try {
      final line = await widget.readRoute?.call();
      if (mounted && widget.readRoute != null) setState(() => _route = line);
    } catch (_) {
      // The line shows the path as it was.
    }
  }

  @override
  void dispose() {
    c.removeListener(_onController);
    if (widget.ownsController) {
      if (c.session.loggedIn) {
        AdminSessions.drop(widget.keyHex);
        unawaited(c.session.logout());
      }
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final colors = AppColors.of(context);
          if (c.stage != AdminStage.ready) {
            return Scaffold(
              key: const Key('repeater-dashboard'),
              backgroundColor: colors.bg,
              appBar: AppBar(toolbarHeight: 60, title: AdminTitle(c.isRoom ? 'Room login' : 'Repeater login', c.title), actions: _menu(login: true)),
              body: SafeArea(
                child: RepeaterLoginView(controller: c, path: _route, goDirect: widget.goDirect, forgetPath: widget.resetRoute, onDone: _rereadRoute),
              ),
            );
          }
          final admin = c.caps.isAdmin;
          final tabs = [
            ('status', 'Status', AppSymbols.infoCircle),
            if (admin) ('console', 'Command line', AppSymbols.terminal),
            admin ? ('settings', 'Settings', AppSymbols.gear) : ('guest', 'Guest tools', AppSymbols.wrench),
          ];
          final tab = _tab.clamp(0, tabs.length - 1);
          return Scaffold(
            key: const Key('repeater-dashboard'),
            backgroundColor: colors.bg,
            appBar: AppBar(
              toolbarHeight: 60,
              title: AdminTitle(admin ? (c.isRoom ? 'Room admin' : 'Repeater admin') : (c.isRoom ? 'Room status' : 'Repeater status'), c.name,
                  controller: tab == 0 && c.snapshot?.stats == null || admin && tab == 1 ? null : c),
              actions: admin && tab == 1 ? _commandMenu() : _menu(login: false),
            ),
            // All stay built, so what a tab shows (and the line typed under Command line) is there on the way back.
            body: Column(children: [
              if (c.radioDown)
                AdminBanner(
                  'Your radio disconnected.',
                  key: const Key('radio-down'),
                  kind: BannerKind.warning,
                  action: c.connectRadio == null
                      ? null
                      : CupertinoButton(
                          key: const Key('radio-connect'),
                          minimumSize: const Size(Hit.min, Hit.min),
                          padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                          onPressed: () => c.connectRadio!(context),
                          child: const Text('Connect'),
                        ),
                ),
              Expanded(
                key: const Key('admin-tab-pages'),
                child: IndexedStack(index: tab, children: [
                  AdminStatusView(controller: c),
                  if (admin) AdminCommandsView(key: _commands, controller: c),
                  admin ? AdminSettingsView(controller: c) : GuestToolsView(controller: c),
                ]),
              ),
            ]),
            bottomNavigationBar: AdminTabs(
              key: const Key('admin-tabs'),
              index: tab,
              tabs: tabs,
              onPick: (i) {
                FocusManager.instance.primaryFocus?.unfocus();
                setState(() => _tab = i);
              },
            ),
          );
        },
      );

  // ---- menus

  List<Widget> _menu({required bool login}) {
    final actions = [
      if (login && widget.openDetails != null) const AppAction('Details', 'details', symbol: AppSymbols.person, key: Key('menu-details')),
      if (login && widget.openRoute != null) const AppAction('Set path', 'set', symbol: AppSymbols.route, key: Key('menu-set-path')),
      if (widget.resetRoute != null) const AppAction('Reset path', 'reset', symbol: AppSymbols.xmark, key: Key('menu-reset-path')),
    ];
    return [if (actions.isNotEmpty) AdminMenu(actions: actions, onSelected: _picked)];
  }

  List<Widget> _commandMenu() => [
        AdminMenu(actions: const [
          AppAction('Command help', 'help', symbol: AppSymbols.questionCircle, key: Key('menu-help')),
          AppAction('Delete command history', 'clear', symbol: AppSymbols.trash, destructive: true, key: Key('menu-clear')),
        ], onSelected: (v) => v == 'help' ? _commands.currentState?.help() : _commands.currentState?.clear()),
      ];

  Future<void> _picked(String v) async {
    switch (v) {
      case 'details':
        await widget.openDetails!(context);
        await _rereadRoute();
      case 'set':
        await widget.openRoute!(context);
        await _rereadRoute();
      case 'reset':
        try {
          await widget.resetRoute!();
          if (!mounted) return;
          setState(() => _route = null);
          showAppToast(context, 'Path reset. The next request floods.', kind: AppToastKind.success);
        } catch (_) {
          if (mounted) showAppToast(context, 'Your radio did not reset the path. Try again.', kind: AppToastKind.error);
        }
    }
  }
}
