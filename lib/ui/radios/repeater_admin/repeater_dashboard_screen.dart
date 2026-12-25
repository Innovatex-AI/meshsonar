// One repeater's admin page, laid out like the official MeshCore app and MeshCore One: Status, then the repeater's sections
// (Telemetry, Neighbours, Command line, Settings, Regions, Passwords and access), its route, and the actions (Announce, Sync
// clock, Reboot).
//
// Airtime: nothing is asked of the repeater until the person taps something. The login answer already carries the repeater's
// clock; status, telemetry, neighbours and each settings group are asked for once, when the person taps Request status or opens
// that section, and again only on a refresh. No auto refresh, no background reads, no route searches the person did not start.
// The login is the one sheet from login_sheet.dart. Leaving the page logs out unless "Stay logged in" is on.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoButton, CupertinoPageRoute, CupertinoSliverRefreshControl;
import 'package:flutter/material.dart';

import '../../../core/units.dart' show Units;
import '../../../radio/default_passwords.dart';
import '../../../radio/has_connection.dart';
import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_wire.dart';
import '../../../radio/tools/device_settings.dart' show BatteryChemistry, batteryChemistryLabel;
import '../../app.dart' show AppScope;
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_access_view.dart';
import 'admin_common.dart';
import 'admin_console_view.dart';
import 'admin_controller.dart';
import 'admin_neighbours_view.dart';
import 'admin_regions_view.dart';
import 'admin_settings_view.dart';
import 'dashboard_widgets.dart';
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

class _RepeaterDashboardScreenState extends State<RepeaterDashboardScreen> with WidgetsBindingObserver {
  RepeaterAdminController get c => widget.controller;
  Timer? _tick;
  bool _sheetOpen = false;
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
    // Only redraws "Updated 2 min ago"; sends nothing.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && c.statusAt != null) setState(() {});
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
            Expanded(child: _page(context)),
            if (c.usingAirtime) SafeArea(top: false, child: _AirtimeLine(name: _name)),
          ]),
        );
      },
    );
  }

  String _subtitle() => [
        c.caps.isAdmin ? 'Admin' : 'Guest',
        _route ?? 'No route (floods)', // copy-ok: repeater admin route choice, as in the official MeshCore app
        if (c.snapshot?.identity.firmware case final fw?) fw.startsWith('v') ? fw : 'v$fw',
      ].join(' · ');

  Widget _page(BuildContext context) {
    final colors = AppColors.of(context);
    final admin = c.caps.isAdmin;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: CustomScrollView(
          key: const Key('dashboard-scroll'),
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            // Pull down = Request status (one request, the person's own gesture).
            CupertinoSliverRefreshControl(onRefresh: c.refreshStatus),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.xl),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  _hero(context),
                  if (c.notices['status'] != null) Padding(padding: const EdgeInsets.only(top: Gap.s), child: NoticeBanner(c.notices['status']!, bannerKey: const Key('status-notice'))),
                  if (admin && c.factoryPasswordInUse != null) _factoryCard(context),
                  _statusGroup(context),
                  InsetGroup(
                    groupKey: const Key('group-more'),
                    header: 'Repeater',
                    footer: admin ? null : 'Signed in as Guest. Settings and the command line need the admin password.',
                    rows: [
                      GroupRow(rowKey: const Key('row-telemetry'), title: 'Telemetry', onTap: () => _push('Telemetry', _TelemetryPage(controller: c))),
                      if (c.hasNeighbours)
                        GroupRow(
                            rowKey: const Key('row-neighbours'),
                            title: 'Neighbors',
                            value: c.neighbours == null ? null : '${c.neighbours!.length}',
                            onTap: () => _push('Neighbors', AdminNeighboursView(controller: c))),
                      if (admin) GroupRow(rowKey: const Key('row-console'), title: 'Command line', onTap: () => _push('Command line', AdminConsoleView(controller: c))),
                      if (admin) GroupRow(rowKey: const Key('row-settings'), title: 'Settings', onTap: _openSettings),
                      if (c.hasRegions) GroupRow(rowKey: const Key('row-regions'), title: 'Regions', onTap: () => _push('Regions', AdminRegionsView(controller: c))),
                      if (admin) GroupRow(rowKey: const Key('row-access'), title: 'Passwords and access', onTap: () => _push('Passwords and access', AdminAccessView(controller: c))),
                    ],
                  ),
                  InsetGroup(
                    groupKey: const Key('group-route'),
                    header: 'Route',
                    footer: _route == null
                        ? 'With no saved route each request floods. Your radio learns a route from the first answer.' // copy-ok: repeater admin route choice, as in the official MeshCore app
                        : 'Reset it if the repeater stops answering. The next request floods and your radio learns a new route.', // copy-ok: repeater admin route choice, as in the official MeshCore app
                    rows: [
                      GroupRow(rowKey: const Key('route-row'), valueKey: const Key('v-route'), title: 'Saved route', value: _route ?? 'None'),
                      if (widget.openRoute != null)
                        GroupRow(
                            rowKey: const Key('route-open'),
                            title: 'Find or set route',
                            onTap: () async {
                              await widget.openRoute!(context);
                              await _rereadRoute();
                            }),
                      if (_route != null && widget.resetRoute != null) GroupRow(rowKey: const Key('route-reset'), title: 'Reset route', action: true, onTap: _confirmResetRoute),
                    ],
                  ),
                  if (admin)
                    InsetGroup(
                      groupKey: const Key('group-manage'),
                      header: 'Actions',
                      rows: [
                        GroupRow(rowKey: const Key('act-advert-local'), title: 'Announce nearby', action: true, onTap: () => _advert(flood: false)),
                        GroupRow(rowKey: const Key('act-advert-flood'), title: 'Announce to the mesh', action: true, onTap: () => _advert(flood: true)),
                        GroupRow(rowKey: const Key('act-sync-clock'), title: 'Sync clock', action: true, onTap: _syncClock),
                        GroupRow(rowKey: const Key('dash-reboot'), title: 'Reboot repeater', action: true, actionColor: colors.danger, onTap: _reboot),
                      ],
                    ),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _push(String title, Widget body) {
    Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => _SubPage(title: title, child: body)));
  }

  void _openSettings() => _push('Settings', AdminSettingsView(controller: c));

  // ---- top card: the four numbers people look for first, from the last status read (nothing until they ask)

  Widget _hero(BuildContext context) {
    final colors = AppColors.of(context);
    final st = c.snapshot?.stats;
    final battery = c.snapshot?.telemetry?.voltageV ?? (st == null ? null : st.battMilliVolts / 1000);
    Widget fig(String key, String label, String value, String unit) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label.toUpperCase(), style: AppType.caption.copyWith(color: colors.textMuted, letterSpacing: 0.6)),
            const SizedBox(height: 2),
            Text.rich(
              TextSpan(children: [
                TextSpan(text: value, style: AppType.num(22).copyWith(color: colors.textPrimary)),
                if (unit.isNotEmpty) TextSpan(text: ' $unit', style: AppType.footnote.copyWith(color: colors.textMuted)),
              ]),
              key: Key('hero-$key'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ]),
        );
    final up = st == null ? null : uptimeText(st.upTimeSecs).split(' ');
    final airPct = st == null || st.upTimeSecs <= 0 ? null : st.airTimeSecs * 100 / st.upTimeSecs;
    final busy = c.loadingStatus;
    // Large text: one figure per line and the button under the line, so nothing runs off the right edge.
    final big = MediaQuery.textScalerOf(context).scale(17) / 17 >= 1.3;
    Widget pair(Widget a, Widget b) => big ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Row(children: [a]), const SizedBox(height: Gap.m), Row(children: [b])]) : Row(children: [a, b]);
    final updated = Text(
      busy ? 'Asking $_name…' : (c.statusAt == null ? 'Nothing asked yet' : updatedText(c.statusAt, c.now())),
      key: const Key('dash-updated'),
      style: AppType.footnote.copyWith(color: colors.textMuted),
    );
    final button = CupertinoButton(
      key: const Key('dash-request-status'),
      minimumSize: const Size(Hit.min, Hit.min),
      padding: const EdgeInsets.symmetric(horizontal: Gap.m),
      color: c.statusAt == null ? colors.accent : null,
      borderRadius: BorderRadius.circular(8),
      onPressed: busy ? null : c.refreshStatus,
      child: Text(c.statusAt == null ? 'Request status' : 'Refresh',
          style: AppType.subhead.copyWith(fontWeight: FontWeight.w600, color: c.statusAt == null ? colors.onAccent : colors.accent)),
    );
    return Container(
      key: const Key('dash-hero'),
      margin: const EdgeInsets.only(top: Gap.s),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, Gap.m),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border(left: BorderSide(color: colors.accent, width: 3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        pair(
          fig('battery', 'Battery', battery == null ? '—' : battery.toStringAsFixed(2), battery == null ? '' : 'V'),
          fig('uptime', 'Uptime', up == null ? '—' : up.first, up == null ? '' : up.skip(1).join(' ')),
        ),
        const SizedBox(height: Gap.m),
        pair(
          fig('noise', 'Noise floor', st == null ? '—' : '${st.noiseFloorDbm}', st == null ? '' : 'dBm'),
          fig('airtime', 'Airtime sending', airPct == null ? '—' : airPct.toStringAsFixed(1), airPct == null ? '' : '%'),
        ),
        const SizedBox(height: Gap.m),
        if (big) ...[
          Row(children: [Expanded(child: updated), if (busy) const CupertinoActivityIndicator(radius: 8)]),
          const SizedBox(height: Gap.s),
          Align(alignment: Alignment.centerLeft, child: button),
        ] else
          Row(children: [
            Expanded(child: updated),
            if (busy) const Padding(padding: EdgeInsets.only(right: Gap.s), child: CupertinoActivityIndicator(radius: 8)),
            button,
          ]),
      ]),
    );
  }

  Widget _factoryCard(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      key: const Key('factory-nag'),
      margin: const EdgeInsets.only(top: Gap.s),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: Color.alphaBlend(colors.warning.withValues(alpha: 0.14), colors.surface), borderRadius: BorderRadius.circular(12)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        AppSymbolIcon(AppSymbols.exclamationTriangle, color: colors.warning),
        const SizedBox(width: Gap.s),
        Expanded(child: Text(factoryPasswordWarning, style: AppType.subhead.copyWith(color: colors.textPrimary))),
        CupertinoButton(
          key: const Key('factory-nag-change'),
          minimumSize: const Size(Hit.min, Hit.min),
          padding: const EdgeInsets.only(left: Gap.s),
          onPressed: () => _push('Passwords and access', AdminAccessView(controller: c)),
          child: const Text('Change now'),
        ),
      ]),
    );
  }

  // ---- status list (the official app's Status page)

  Widget _statusGroup(BuildContext context) {
    final st = c.snapshot?.stats;
    const na = 'n/a';
    const dash = '—';
    String pct(int secs, bool has) => st == null || !has ? na : (st.upTimeSecs <= 0 ? na : '${(secs * 100 / st.upTimeSecs).toStringAsFixed(1)}%');
    String v(String Function(RepeaterStats s) f) => st == null ? dash : f(st);
    final rows = <Widget>[
      GroupRow(rowKey: const Key('status-clock'), valueKey: const Key('v-clock'), title: 'Repeater clock', value: _clockText()),
      if (st != null) ...[
        GroupRow(rowKey: const Key('status-airtime'), valueKey: const Key('v-airtime'), title: 'Airtime TX / RX', value: '${pct(st.airTimeSecs, true)} / ${pct(st.rxAirTimeSecs, st.hasRxAir)}'),
        GroupRow(
            rowKey: const Key('status-signal'),
            valueKey: const Key('v-signal'),
            title: 'Last signal',
            value: v((st) => '${st.lastRssiDbm} dBm${st.hasSnr ? ' · SNR ${st.lastSnrDb >= 0 ? '+' : ''}${st.lastSnrDb.toStringAsFixed(1)}' : ''}')),
        GroupRow(rowKey: const Key('status-packets'), valueKey: const Key('v-packets'), title: 'Packets', value: v((st) => '${groupedInt(st.packetsRecv)} recv · ${groupedInt(st.packetsSent)} sent')),
        GroupRow(rowKey: const Key('status-flood'), valueKey: const Key('v-flood'), title: 'Flood', value: v((st) => '${groupedInt(st.recvFlood)} recv · ${groupedInt(st.sentFlood)} sent')),
        GroupRow(rowKey: const Key('status-direct'), valueKey: const Key('v-direct'), title: 'Direct', value: v((st) => '${groupedInt(st.recvDirect)} recv · ${groupedInt(st.sentDirect)} sent')),
        GroupRow(rowKey: const Key('status-dups'), valueKey: const Key('v-dups'), title: 'Duplicates', value: v((st) => '${groupedInt(st.floodDups)} flood · ${groupedInt(st.directDups)} direct')),
        GroupRow(rowKey: const Key('status-queue'), valueKey: const Key('v-queue'), title: 'Waiting to send', value: v((st) => '${st.txQueueLen}')),
        GroupRow(
            rowKey: const Key('status-errors'),
            valueKey: const Key('v-errors'),
            title: 'Errors',
            value: v((st) => '${st.hasErrEvents ? groupedInt(st.errEvents) : na} radio · ${st.bytes >= 56 ? groupedInt(st.recvErrors) : na} bad packets')),
      ],
    ];
    return InsetGroup(
      groupKey: const Key('group-status'),
      header: 'Status',
      rows: rows,
    );
  }

  /// The repeater's clock against the phone's (from the login answer).
  String _clockText() {
    final ck = c.snapshot?.clock;
    if (ck == null) return '—';
    final off = ck.skewSecs.abs();
    if (off <= 2) return 'Right';
    final amount = off >= 86400 ? '${off ~/ 86400} d' : (off >= 3600 ? '${off ~/ 3600} h' : (off >= 120 ? '${off ~/ 60} min' : '$off s'));
    return '$amount ${ck.skewSecs > 0 ? 'ahead' : 'behind'}';
  }

  // ---- route

  Future<void> _confirmResetRoute() async {
    final go = await showAppActionSheet<bool>(
      context,
      title: 'Reset the route?',
      message: 'The next request floods the mesh, and your radio learns a new route from the answer.', // copy-ok: repeater admin route choice, as in the official MeshCore app
      actions: const [AppAction('Reset route', true, isDefault: true, key: Key('route-reset-confirm'))],
    );
    if (go != true || !mounted) return;
    try {
      await _resetRoute();
      if (mounted) showAppToast(context, 'Route reset. The next request floods.', kind: AppToastKind.success); // copy-ok: repeater admin route choice, as in the official MeshCore app
    } catch (_) {
      if (mounted) showAppToast(context, 'Your radio did not reset the route. Try again.', kind: AppToastKind.error);
    }
  }

  // ---- actions (the official app's Advert, Sync clock and Reboot buttons)

  Future<void> _advert({required bool flood}) async {
    final go = await showAppActionSheet<bool>(
      context,
      title: flood ? 'Announce to the whole mesh?' : 'Announce nearby?',
      message: flood
          ? 'Every repeater that passes it on uses airtime (about 0.35 s each). One every 30 seconds at most.'
          : 'Only radios that hear this repeater directly get it. One every 30 seconds at most.',
      actions: [AppAction('Send', true, isDefault: true, key: Key(flood ? 'act-advert-flood-confirm' : 'act-advert-local-confirm'))],
    );
    if (go != true || !mounted) return;
    try {
      final r = await c.sendAdvert(flood: flood);
      if (mounted) showAppToast(context, r.ok ? 'Announced.' : r.message, kind: r.ok ? AppToastKind.success : AppToastKind.error);
    } on AdminException catch (e) {
      if (mounted) showAppToast(context, e.message, kind: AppToastKind.error);
    }
  }

  Future<void> _syncClock() async {
    final go = await showAppActionSheet<bool>(
      context,
      title: 'Set the repeater\'s clock?',
      message: 'It is set to your radio\'s time. A repeater\'s clock can only move forward.',
      actions: const [AppAction('Sync clock', true, isDefault: true, key: Key('act-sync-clock-confirm'))],
    );
    if (go != true || !mounted) return;
    try {
      var r = await c.syncClock();
      if (!mounted) return;
      if (identical(r, RepeaterAdminSession.clockIsAhead)) {
        final back = await showAppActionSheet<bool>(
          context,
          title: 'Restart it to set the clock back?',
          message: 'Its clock is ahead, and a repeater only sets it back with a restart. It stops repeating for a few seconds. Then the clock is set to your radio\'s time.',
          actions: const [AppAction('Restart and set the clock', true, destructive: true, key: Key('act-clock-back-confirm'))],
        );
        if (back != true || !mounted) return;
        showAppToast(context, 'Restarting the repeater. This takes up to a minute and a half.');
        r = await c.setClockBack();
      }
      if (mounted) showAppToast(context, r.ok ? 'Clock set.' : r.message, kind: r.ok ? AppToastKind.success : AppToastKind.error);
    } on AdminException catch (e) {
      if (mounted) showAppToast(context, e.message, kind: AppToastKind.error);
    }
  }

  // ---- menu

  Future<void> _menu() async {
    final v = await showAppActionSheet<String>(
      context,
      actions: [
        AppAction('Stay logged in', 'stay', checked: c.stayLoggedIn, key: const Key('dash-stay')),
        const AppAction('Log out', 'logout', key: Key('admin-menu-logout')),
      ],
    );
    if (!mounted) return;
    switch (v) {
      case 'stay':
        c.stayLoggedIn = !c.stayLoggedIn;
        showAppToast(context, c.stayLoggedIn ? 'Staying logged in for ${RepeaterDashboardScreen.stayFor.inMinutes} minutes after you leave.' : 'You will be logged out when you leave.');
      case 'logout':
        await c.logout();
        if (mounted) Navigator.of(context).maybePop();
    }
  }

  Future<void> _reboot() => confirmAndReboot(context, c);
}

/// "Waiting for (name) to answer" while a request of this page is on the air.
class _AirtimeLine extends StatelessWidget {
  final String name;
  const _AirtimeLine({required this.name});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const Key('airtime-line'),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
        decoration: BoxDecoration(color: colors.surface, border: Border(top: BorderSide(color: colors.accent.withValues(alpha: 0.6), width: 1))),
        child: Row(children: [
          const CupertinoActivityIndicator(radius: 7),
          const SizedBox(width: Gap.s),
          Expanded(child: Text('Waiting for $name to answer…', style: AppType.footnote.copyWith(color: colors.textMuted))),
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

/// A pushed page around one of the section views.
class _SubPage extends StatelessWidget {
  final String title;
  final Widget child;
  const _SubPage({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: Key('subpage-${title.toLowerCase().replaceAll(' ', '-')}'),
      backgroundColor: AppColors.of(context).bg,
      appBar: AppBar(title: Text(title, overflow: TextOverflow.ellipsis)),
      body: SafeArea(top: false, child: child),
    );
  }
}

// ---------------------------------------------------------------------------------------------- telemetry

class _TelemetryPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const _TelemetryPage({required this.controller});

  @override
  State<_TelemetryPage> createState() => _TelemetryPageState();
}

class _TelemetryPageState extends State<_TelemetryPage> {
  RepeaterAdminController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    if (c.snapshot?.telemetry == null) WidgetsBinding.instance.addPostFrameCallback((_) => c.refreshTelemetry());
  }

  /// The reading with its unit (build 76: extra sensors showed a bare number).
  static String _value(LppValue v, Units units) => switch (v.type) {
        LppValue.typeVoltage => '${v.value.toStringAsFixed(2)} V',
        LppValue.typeTemperature => units.temperature(v.value),
        LppValue.typeHumidity => '${v.value.toStringAsFixed(0)} %',
        LppValue.typePressure => units.pressure(v.value),
        _ => v.value.toStringAsFixed(2),
      };

  static String _name(LppValue v) => switch (v.type) {
        LppValue.typeVoltage => 'Voltage',
        LppValue.typeTemperature => 'Temperature',
        LppValue.typeHumidity => 'Humidity',
        LppValue.typePressure => 'Pressure',
        _ => 'Sensor ${v.channel}',
      };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final colors = AppColors.of(context);
        final t = c.snapshot?.telemetry;
        final rows = <Widget>[];
        if (t != null) {
          if (t.voltageV != null) rows.add(GroupRow(title: 'Battery', value: '${t.voltageV!.toStringAsFixed(2)} V', valueKey: const Key('tele-battery')));
          if (t.temperatureC != null) rows.add(GroupRow(title: 'Temperature', value: AppScope.unitsOf(context).temperature(t.temperatureC!), valueKey: const Key('tele-temp')));
          var shownV = false, shownT = false;
          for (final v in t.values) {
            // the first battery and temperature of channel 1 are the rows above; with a sensor fitted, a second temperature is the board's own chip
            if (v.type == LppValue.typeVoltage && v.channel == 1 && !shownV) {
              shownV = true;
              continue;
            }
            if (v.type == LppValue.typeTemperature && v.channel == 1) {
              if (shownT) rows.add(GroupRow(title: 'Chip temperature', value: _value(v, AppScope.unitsOf(context))));
              shownT = true;
              continue;
            }
            rows.add(GroupRow(title: _name(v), value: _value(v, AppScope.unitsOf(context))));
          }
        }
        return CustomScrollView(
          key: const Key('telemetry-page'),
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            CupertinoSliverRefreshControl(onRefresh: c.refreshTelemetry),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.xl),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  if (c.notices['telemetry'] != null) NoticeBanner(c.notices['telemetry']!),
                  if (c.loadingTelemetry && t == null)
                    Padding(
                      padding: const EdgeInsets.all(Gap.xl),
                      child: Column(children: [
                        const CupertinoActivityIndicator(),
                        const SizedBox(height: Gap.s),
                        Text('Asking the repeater… up to 12 s', key: const Key('telemetry-loading'), style: AppType.footnote.copyWith(color: colors.textMuted)),
                      ]),
                    )
                  else if (rows.isEmpty)
                    // Build 76: a button that fixes it, not only "pull down".
                    Padding(
                      padding: const EdgeInsets.all(Gap.xl),
                      child: Column(children: [
                        Text('No readings yet.', style: AppType.body.copyWith(color: colors.textMuted)),
                        const SizedBox(height: Gap.m),
                        CupertinoButton.filled(key: const Key('telemetry-read'), minimumSize: const Size(Hit.min, Hit.min), onPressed: c.refreshTelemetry, child: const Text('Read now')),
                      ]),
                    )
                  else
                    InsetGroup(
                      header: 'Readings',
                      footer: c.caps.isAdmin ? null : 'Signed in as Guest. Guests see the battery and temperature.',
                      rows: rows,
                    ),
                  if (c.readings != null && c.isAdmin)
                    InsetGroup(
                      footer: c.readings!.sharing() ? 'Your readings show on this repeater\'s MeshSonar page.' : null,
                      rows: [
                        GroupRow(
                          rowKey: const Key('tele-battery-type'),
                          title: 'Battery type',
                          value: batteryChemistryLabel(c.batteryType),
                          onTap: () async {
                            final pick = await showAppActionSheet<BatteryChemistry>(context,
                                title: 'Battery type',
                                message: 'Sets when the battery counts as low.',
                                actions: [for (final b in BatteryChemistry.values) AppAction(batteryChemistryLabel(b), b, key: Key('tele-type-${b.name}'))]);
                            if (pick != null) await c.setBatteryType(pick);
                          },
                        ),
                      ],
                    ),
                ]),
              ),
            ),
          ],
        );
      },
    );
  }
}

