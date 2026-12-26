// Status: who you are logged in as, and what the repeater measures. Asked for with a button, in the official MeshCore app's order and words.
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../../../core/time_format.dart' as tf;
import '../../../radio/default_passwords.dart';
import '../../../radio/repeater_settings.dart' show settingFor;
import '../../../radio/tools/device_settings.dart' show estimateBatteryPercent;
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';
import 'admin_tool_pages.dart';

/// "84% / 4.01 V".
String batteryText(RepeaterAdminController c, int millivolts) => '${estimateBatteryPercent(millivolts, chemistry: c.batteryType)}% / ${(millivolts / 1000).toStringAsFixed(2)} V';

class AdminStatusView extends StatelessWidget {
  final RepeaterAdminController controller;
  const AdminStatusView({super.key, required this.controller});

  RepeaterAdminController get c => controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final rows = _rows(context);
          return Column(key: const Key('admin-status'), children: [
            if (!c.radioDown)
              c.isAdmin
                  ? const AdminBanner('You are logged in as an admin', key: Key('role-admin'), kind: BannerKind.good)
                  : const AdminBanner('You are logged in as a guest', key: Key('role-guest')),
            if (c.isAdmin && c.factoryPasswordInUse != null)
              AdminBanner(
                factoryPasswordWarning,
                key: const Key('factory-nag'),
                kind: BannerKind.warning,
                action: CupertinoButton(
                  key: const Key('factory-nag-change'),
                  minimumSize: const Size(Hit.min, Hit.min),
                  padding: const EdgeInsets.symmetric(horizontal: Gap.s),
                  onPressed: () => openAdminPage<void>(context, ChangePasswordPage(controller: c, def: settingFor('password')!)),
                  child: const Text('Change'),
                ),
              ),
            Expanded(child: PageColumn(child: rows == null ? _ask() : _list(context, rows))),
          ]);
        },
      );

  Widget _ask() {
    final failed = c.notices['status'];
    return AdminEmpty(
      symbol: AppSymbols.infoCircle,
      title: failed == null || c.loadingStatus ? (c.isRoom ? 'Room status' : 'Repeater status') : 'Status unavailable',
      text: failed?.text ?? 'To keep mesh traffic low, status is only requested when you ask for it.',
      button: failed == null ? 'Request status' : 'Retry',
      buttonKey: const Key('request-status'),
      onTap: c.refreshStatus,
      busy: c.loadingStatus,
      waiting: c.waitingLine,
    );
  }

  Widget _list(BuildContext context, List<(String, String, String)> rows) {
    final colors = AppColors.of(context), failed = c.notices['status'];
    return Stack(children: [
      RefreshIndicator(
        onRefresh: c.refreshStatus,
        child: ListView(key: const Key('status-list'), padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, 88), children: [
          if (failed != null) Text(failed.text, key: const Key('status-problem'), style: AppType.footnote.copyWith(color: colors.danger)),
          for (final (id, title, value) in rows)
            Container(
              key: Key('status-$id'),
              padding: const EdgeInsets.symmetric(vertical: Gap.s),
              child: Row(children: [
                Expanded(
                  child: MergeSemantics(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(title, style: AppType.body.copyWith(color: colors.textPrimary)),
                      Text(value, key: Key('v-$id'), style: AppType.num(15, weight: FontWeight.w400).copyWith(color: colors.textMuted)),
                    ]),
                  ),
                ),
                if (id == 'clock')
                  AdminIcon(
                    key: const Key('clock-help'),
                    symbol: AppSymbols.questionCircle,
                    label: 'About this clock',
                    onTap: () => showAppToast(context, 'The ${c.kind}\'s clock when you logged in. Log in again to read it again.', duration: const Duration(seconds: 5)),
                  ),
              ]),
            ),
        ]),
      ),
      Positioned(
        right: Layout.screenMargin,
        bottom: Layout.screenMargin,
        child: Material(
          color: colors.accent,
          borderRadius: BorderRadius.circular(16),
          child: SizedBox(
            width: 56,
            height: 56,
            child: IconTheme.merge(data: IconThemeData(color: colors.onAccent), child: RefreshIcon(controller: c, id: 'status', what: 'status', onRefresh: c.refreshStatus)),
          ),
        ),
      ),
    ]);
  }

  /// The rows, or null before the first answer.
  List<(String, String, String)>? _rows(BuildContext context) {
    final st = c.snapshot?.stats, ck = c.snapshot?.clock;
    if (st == null) return null;
    String split(int flood, int direct, [int? total]) => '${total == null ? '' : 'Total: ${groupedInt(total)}, '}Flood: ${groupedInt(flood)}, Direct: ${groupedInt(direct)}';
    final flags = [
      for (final (bit, word) in const [(0, 'ERR_EVENT_FULL'), (1, 'CAD_TIMEOUT'), (2, 'STARTRX_TIMEOUT')])
        if (st.errEvents & (1 << bit) != 0) word,
    ];
    return [
      ('battery', 'Battery', batteryText(c, st.battMilliVolts)),
      if (ck != null)
        ('clock', 'Clock at login', '${tf.dateTime(DateTime.fromMillisecondsSinceEpoch(ck.repeaterEpoch * 1000, isUtc: true))}${ck.isRight ? '' : ' (${clockText(ck)})'}'),
      ('uptime', 'Uptime', uptimeText(st.upTimeSecs)),
      ('airtime', 'Total airtime', 'TX: ${uptimeText(st.airTimeSecs)}${st.hasRxAir ? '\nRX: ${uptimeText(st.rxAirTimeSecs)}' : ''}'),
      ('rssi', 'Last RSSI', '${st.lastRssiDbm} dBm'),
      if (st.hasSnr) ('snr', 'Last SNR', '${st.lastSnrDb} dB'),
      ('noise', 'Noise floor', '${st.noiseFloorDbm} dBm'),
      ('sent', 'Packets sent', split(st.sentFlood, st.sentDirect, st.packetsSent)),
      ('received', 'Packets received', split(st.recvFlood, st.recvDirect, st.packetsRecv)),
      ('dups', 'Duplicate packets seen', split(st.floodDups, st.directDups)),
      if (st.bytes >= 56) ('bad', 'Received packet errors', groupedInt(st.recvErrors)),
      ('queue', 'Queue length', 'TX queue: ${st.txQueueLen}'),
      if (st.hasErrEvents) ('debug', 'Debug flags', '${st.errEvents}${flags.isEmpty ? '' : ' (${flags.join(', ')})'}'),
    ];
  }
}
