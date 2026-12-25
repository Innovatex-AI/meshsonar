// One repeater's admin page, with the official MeshCore app's three tabs: Status (what the repeater measures: status, telemetry,
// neighbors), Settings (what it is set to, and the actions) and Commands. A guest has Status only.
//
// Nothing is asked of the repeater until the person taps a Pull button. Each thing has its own (pull_card.dart), because a
// repeater answers one request at a time and each one uses the mesh's airtime. The login answer already carries its clock.
// The login is the one sheet from login_sheet.dart. Leaving the page logs out unless "Stay logged in" is on.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoButton, CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';

import '../../../radio/has_connection.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_commands_view.dart';
import 'admin_controller.dart';
import 'admin_settings_view.dart';
import 'admin_status_view.dart';
import 'login_sheet.dart';

class RepeaterDashboardScreen extends StatefulWidget {
  final RepeaterAdminController controller;
  final String keyHex;

  /// The screen disposes the controller (and with it the session) when it closes.
  final bool ownsController;

  /// The radio's saved route to this repeater ("Direct", "2 hops · 5a › c3"); null when the radio has none (requests flood).
  final String? routeLine;

  /// Reads the route again from the radio's contact (local, no airtime): after a login (a flood login teaches the radio a route)
  /// and after a reset.
  final Future<String?> Function()? readRoute;

  /// Forgets the radio's saved route (CMD_RESET_PATH), so the next request floods and the radio learns a new route from the answer.
  final Future<void> Function()? resetRoute;

  /// Opens the Route screen (Find route, Set route); null without chat.
  final Future<void> Function(BuildContext context)? openRoute;
  const RepeaterDashboardScreen({super.key, required this.controller, required this.keyHex, this.ownsController = true, this.routeLine, this.readRoute, this.resetRoute, this.openRoute});

  /// How long a login is kept after leaving with "Stay logged in" on.
  static Duration stayFor = const Duration(minutes: 10);
  static final Map<String, Timer> _stayTimers = {};

  @override
  State<RepeaterDashboardScreen> createState() => _RepeaterDashboardScreenState();
}

enum _Tab {
  status('Status'),
  settings('Settings'),
  console('Commands');

  final String label;
  const _Tab(this.label);
}

class _RepeaterDashboardScreenState extends State<RepeaterDashboardScreen> with WidgetsBindingObserver {
  RepeaterAdminController get c => widget.controller;
  Timer? _tick;
  bool _sheetOpen = false;
  _Tab _tab = _Tab.status;
  late String? _route = widget.routeLine;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RepeaterDashboardScreen._stayTimers.remove(widget.keyHex)?.cancel();
    c.checkVault();
    _wasReady = c.stage == AdminStage.ready;
    c.addListener(_onController);
    WidgetsBinding.instance.addPostFrameCallback((_) => _openLogin(auto: true));
    // Only redraws "Pulled 2 min ago"; sends nothing.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && c.pulledAt.isNotEmpty) setState(() {});
    });
  }

  bool _wasReady = false;

  /// The radio dropped or the login ended while a page of this repeater was open: come back here, where the reason and the
  /// Log in button are, instead of leaving the person on a page that can no longer do anything.
  void _onController() {
    final ready = c.stage == AdminStage.ready;
    final lost = _wasReady && !ready;
    _wasReady = ready;
    if (!lost) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || c.stage == AdminStage.ready) return;
      final here = ModalRoute.of(context);
      if (here != null && here.isActive && !here.isCurrent) Navigator.of(context).popUntil((r) => r == here);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => c.foreground = state == AppLifecycleState.resumed;

  Future<void> _resetRoute() async {
    final r = widget.resetRoute;
    if (r == null) return;
    await r();
    if (mounted) setState(() => _route = null);
  }

  Future<void> _rereadRoute() async {
    final r = widget.readRoute;
    if (r == null) return;
    try {
      final line = await r();
      if (mounted) setState(() => _route = line);
    } catch (_) {}
  }

  Future<void> _openLogin({bool auto = false}) async {
    if (!mounted || _sheetOpen || c.stage == AdminStage.ready) return;
    _sheetOpen = true;
    try {
      if (auto && await c.resume()) return;
      if (!mounted) return;
      final model = LoginSheetModel.forAdmin(c, routeLine: _route, resetRoute: widget.resetRoute == null ? null : _resetRoute);
      final o = await showLoginSheet(context, model: model);
      model.dispose();
      if (o != null) unawaited(_rereadRoute());
      if (o == null && auto && mounted && c.stage != AdminStage.ready) Navigator.of(context).maybePop();
    } finally {
      _sheetOpen = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    c.removeListener(_onController);
    if (widget.ownsController) {
      final session = c.session;
      if (session.loggedIn) {
        if (c.stayLoggedIn) {
          // kept for a while so coming back resumes without the password
          final key = widget.keyHex;
          RepeaterDashboardScreen._stayTimers[key]?.cancel();
          RepeaterDashboardScreen._stayTimers[key] = Timer(RepeaterDashboardScreen.stayFor, () {
            RepeaterDashboardScreen._stayTimers.remove(key);
            AdminSessions.drop(key);
            unawaited(session.logout());
          });
        } else {
          AdminSessions.drop(widget.keyHex);
          unawaited(session.logout());
        }
      }
      c.dispose();
    }
    super.dispose();
  }

  String get _name => c.snapshot?.identity.name ?? c.title;

  // ------------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final ready = c.stage == AdminStage.ready;
        if (!ready) {
          return Scaffold(
            key: const Key('repeater-dashboard'),
            appBar: AppBar(title: Text(_name, overflow: TextOverflow.ellipsis)),
            body: SafeArea(child: _LoginPlaceholder(controller: c, onLogin: _openLogin)),
          );
        }
        final colors = AppColors.of(context);
        return Scaffold(
          key: const Key('repeater-dashboard'),
          backgroundColor: colors.bg,
          appBar: AppBar(
            toolbarHeight: 64,
            title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_name, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.headline),
              Text(_subtitle(), key: const Key('dash-subtitle'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.footnote.copyWith(color: colors.textMuted)),
            ]),
            actions: [
              IconButton(
                key: const Key('admin-menu'),
                tooltip: 'More',
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                icon: const AppSymbolIcon(AppSymbols.ellipsisCircle),
                onPressed: _menu,
              ),
            ],
          ),
          body: Column(children: [
            if (c.caps.isAdmin) _tabs(),
            Expanded(
              child: c.caps.isAdmin
                  // All three stay built, so what a tab shows (and the line typed under Commands) is there on the way back.
                  ? IndexedStack(index: _tab.index, children: [AdminStatusView(controller: c), AdminSettingsView(controller: c), AdminCommandsView(controller: c)])
                  : AdminStatusView(controller: c),
            ),
            // A pull shows on its own card; this is for what has none: an announce, a clock set, a reboot, a saved setting.
            if (c.usingAirtime && !c.pulling && !c.commandRunning) SafeArea(top: false, child: _AirtimeLine(text: c.waitingLine ?? 'Waiting for $_name to answer…')),
          ]),
        );
      },
    );
  }

  String _subtitle() => [
        c.caps.isAdmin ? 'Admin' : 'Guest',
        _route ?? 'No path (floods)', // copy-ok: repeater admin route choice, as in the official MeshCore app
        if (c.snapshot?.identity.firmware case final fw?) (fw.startsWith('v') ? fw : 'v$fw').split(' (').first, // the build date is under Settings › Firmware
      ].join(' · ');

  Widget _tabs() => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, Gap.xs),
            child: SizedBox(
              width: double.infinity,
              child: CupertinoSlidingSegmentedControl<_Tab>(
                key: const Key('admin-tabs'),
                groupValue: _tab,
                children: {
                  for (final t in _Tab.values)
                    t: Container(
                      key: Key('tab-${t.name}'),
                      constraints: BoxConstraints(minHeight: Hit.of(context)),
                      padding: const EdgeInsets.symmetric(horizontal: Gap.xs),
                      alignment: Alignment.center,
                      child: FittedBox(fit: BoxFit.scaleDown, child: Text(t.label)),
                    ),
                },
                onValueChanged: (t) {
                  if (t == null) return;
                  FocusManager.instance.primaryFocus?.unfocus();
                  setState(() => _tab = t);
                },
              ),
            ),
          ),
        ),
      );

  // ---- route

  Future<void> _confirmResetRoute() async {
    final go = await showAppActionSheet<bool>(
      context,
      title: 'Reset the path?',
      message: 'The next request floods the mesh, and your radio learns a new path from the answer.', // copy-ok: repeater admin route choice, as in the official MeshCore app
      actions: const [AppAction('Reset path', true, isDefault: true, key: Key('route-reset-confirm'))],
    );
    if (go != true || !mounted) return;
    try {
      await _resetRoute();
      if (mounted) showAppToast(context, 'Path reset. The next request floods.', kind: AppToastKind.success); // copy-ok: repeater admin route choice, as in the official MeshCore app
    } catch (_) {
      if (mounted) showAppToast(context, 'Your radio did not reset the path. Try again.', kind: AppToastKind.error);
    }
  }

  // ---- menu

  Future<void> _menu() async {
    final v = await showAppActionSheet<String>(
      context,
      title: 'Path: ${_route ?? 'none, so requests flood'}', // copy-ok: repeater admin route choice, as in the official MeshCore app
      actions: [
        if (widget.openRoute != null) const AppAction('Find or set path', 'route', key: Key('route-open')),
        if (_route != null && widget.resetRoute != null) const AppAction('Reset path', 'reset', key: Key('route-reset')),
        AppAction('Stay logged in', 'stay', checked: c.stayLoggedIn, key: const Key('dash-stay')),
        const AppAction('Log out', 'logout', key: Key('admin-menu-logout')),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'route':
        await widget.openRoute!(context);
        await _rereadRoute();
      case 'reset':
        await _confirmResetRoute();
      case 'stay':
        c.stayLoggedIn = !c.stayLoggedIn;
        showAppToast(context, c.stayLoggedIn ? 'Staying logged in for ${RepeaterDashboardScreen.stayFor.inMinutes} minutes after you leave.' : 'You will be logged out when you leave.');
      case 'logout':
        await c.logout();
        if (mounted) Navigator.of(context).maybePop();
    }
  }
}

/// "Waiting for (name) to answer" while a request of this page is on the air.
class _AirtimeLine extends StatelessWidget {
  final String text;
  const _AirtimeLine({required this.text});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Semantics(
      child: Container(
        key: const Key('airtime-line'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
        decoration: BoxDecoration(color: colors.surface, border: Border(top: BorderSide(color: colors.accent.withValues(alpha: 0.6), width: 1))),
        child: Row(children: [
          const CupertinoActivityIndicator(radius: 7),
          const SizedBox(width: Gap.s),
          Expanded(child: Text(text, style: AppType.footnote.copyWith(color: colors.textMuted))),
        ]),
      ),
    );
  }
}

/// Behind the login sheet: the node's name, the last problem, and a button to open the sheet again.
class _LoginPlaceholder extends StatelessWidget {
  final RepeaterAdminController controller;
  final Future<void> Function({bool auto}) onLogin;
  const _LoginPlaceholder({required this.controller, required this.onLogin});

  @override
  Widget build(BuildContext context) {
    return Center(
      key: const Key('admin-login-placeholder'),
      child: Padding(
        padding: const EdgeInsets.all(Gap.l),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(controller.title, style: AppType.title2, textAlign: TextAlign.center),
          if (controller.loginError != null) Padding(padding: const EdgeInsets.only(top: Gap.s), child: Text(controller.loginError!, textAlign: TextAlign.center)),
          const SizedBox(height: Gap.l),
          CupertinoButton.filled(key: const Key('admin-open-login'), onPressed: () => onLogin(), child: const Text('Log in')),
        ]),
      ),
    );
  }
}
