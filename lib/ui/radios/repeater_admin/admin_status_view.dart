// The Status tab: what the repeater measures. Three cards, each with its own Pull: Status, Telemetry and Neighbors. A guest has
// this page only, with About (name, firmware, owner note) and the region names a guest may read.
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../../../core/units.dart' show Units;
import '../../../radio/default_passwords.dart';
import '../../../radio/repeater_admin.dart' show RepeaterRegionNode;
import '../../../radio/repeater_wire.dart';
import '../../../radio/tools/device_settings.dart' show BatteryChemistry, batteryChemistryLabel;
import '../../app.dart' show AppScope;
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import '../../repeaters/network_maps.dart' show RepeaterNetworkMaps;
import 'admin_access_view.dart';
import 'admin_common.dart';
import 'admin_controller.dart';
import 'admin_neighbours_view.dart';
import 'dashboard_widgets.dart';
import 'pull_card.dart';

/// Replaced in tests: the maps load from the network.
@visibleForTesting
Widget Function(RepeaterAdminController c) networkMapsBuilder = defaultNetworkMaps;

Widget defaultNetworkMaps(RepeaterAdminController c) {
  final at = c.position ?? c.placeForPrefix?.call(c.session.keyHex);
  return RepeaterNetworkMaps(nodeKey: c.session.keyHex, name: c.snapshot?.identity.name ?? c.title, lat: at?.lat, lon: at?.lon, showNeighbours: c.sortedNeighbours?.isNotEmpty != true);
}

class AdminStatusView extends StatelessWidget {
  final RepeaterAdminController controller;
  const AdminStatusView({super.key, required this.controller});

  RepeaterAdminController get c => controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final guest = !c.caps.isAdmin;
        return AdminPageList(listKey: const Key('admin-status'), children: [
          if (!guest && c.factoryPasswordInUse != null) _factoryCard(context),
          PullCard(controller: c, id: 'status', title: 'Status', hint: 'Battery, uptime, airtime, signal, packets', onPull: c.refreshStatus, rows: _status()),
          PullCard(
            controller: c,
            id: 'telemetry',
            title: 'Telemetry',
            hint: 'Battery, temperature and other sensors',
            onPull: c.refreshTelemetry,
            rows: _telemetry(context),
            footer: c.snapshot?.telemetry != null && c.readings != null && c.readings!.sharing() ? 'Your readings show on this repeater\'s MeshSonar page.' : null,
          ),
          if (c.hasNeighbours) AdminNeighboursCard(controller: c),
          // From the network, there before any Pull. Once the repeater reported its own neighbors, their map is on that card.
          Padding(
            key: const Key('status-network'),
            padding: const EdgeInsets.only(top: Gap.m),
            child: networkMapsBuilder(c),
          ),
          if (guest) ...[
            PullCard(controller: c, id: 'about', title: 'About', hint: 'Name, firmware and owner note', onPull: c.loadAbout, rows: _about()),
            if (c.hasRegions)
              PullCard(controller: c, id: 'regions', title: 'Regions', hint: 'The areas it passes messages on for', onPull: c.loadRegions, rows: [
                if (c.regions != null && c.regions!.nodes.isEmpty) const GroupRow(title: 'None'),
                for (final n in c.regions?.nodes ?? const <RepeaterRegionNode>[]) GroupRow(rowKey: Key('region-${n.name}'), title: n.name == '*' ? 'Everything' : n.name),
              ]),
            const Padding(
              padding: EdgeInsets.fromLTRB(Gap.l, Gap.l, Gap.l, 0),
              child: _Muted('You are logged in as a guest. Settings and commands need the admin password.'),
            ),
          ],
        ]);
      },
    );
  }

  Widget _factoryCard(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      key: const Key('factory-nag'),
      margin: const EdgeInsets.only(top: Gap.m),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: Color.alphaBlend(colors.warning.withValues(alpha: 0.14), colors.surface), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        AppSymbolIcon(AppSymbols.exclamationTriangle, color: colors.warning),
        const SizedBox(width: Gap.s),
        Expanded(child: Text(factoryPasswordWarning, style: AppType.subhead.copyWith(color: colors.textPrimary))),
        CupertinoButton(
          key: const Key('factory-nag-change'),
          minimumSize: const Size(Hit.min, Hit.min),
          padding: const EdgeInsets.only(left: Gap.s),
          onPressed: () => openAdminPage(context, 'Passwords and access', AdminAccessView(controller: c)),
          child: const Text('Change now'),
        ),
      ]),
    );
  }

  // ---- status, in the official app's order

  List<Widget> _status() {
    final st = c.snapshot?.stats;
    if (st == null) return const [];
    String pct(int secs) => st.upTimeSecs <= 0 ? 'n/a' : '${(secs * 100 / st.upTimeSecs).toStringAsFixed(1)}%';
    GroupRow row(String id, String title, String value, [String? detail]) =>
        GroupRow(rowKey: Key('status-$id'), valueKey: Key('v-$id'), title: title, value: value, detail: detail);
    String split(int flood, int direct) => '${groupedInt(flood)} flood, ${groupedInt(direct)} direct';
    return [
      row('battery', 'Battery', '${(st.battMilliVolts / 1000).toStringAsFixed(2)} V'),
      row('clock', 'Clock', _clockText()),
      row('uptime', 'Uptime', uptimeText(st.upTimeSecs)),
      row('airtime-tx', 'Airtime sending', pct(st.airTimeSecs)),
      if (st.hasRxAir) row('airtime-rx', 'Airtime receiving', pct(st.rxAirTimeSecs)),
      row('signal', 'Last signal', '${st.lastRssiDbm} dBm${st.hasSnr ? ' · ${st.lastSnrDb >= 0 ? '+' : ''}${st.lastSnrDb.toStringAsFixed(1)} dB' : ''}'),
      row('noise', 'Noise floor', '${st.noiseFloorDbm} dBm'),
      row('sent', 'Packets sent', groupedInt(st.packetsSent), split(st.sentFlood, st.sentDirect)),
      row('received', 'Packets received', groupedInt(st.packetsRecv), split(st.recvFlood, st.recvDirect)),
      row('dups', 'Duplicates', groupedInt(st.floodDups + st.directDups), split(st.floodDups, st.directDups)),
      row('queue', 'Waiting to send', '${st.txQueueLen}'),
      if (st.hasErrEvents) row('errors', 'Radio errors', groupedInt(st.errEvents)),
      if (st.bytes >= 56) row('bad', 'Bad packets', groupedInt(st.recvErrors)),
    ];
  }

  /// The repeater's clock against the phone's, from the login answer.
  String _clockText() => clockText(c.snapshot?.clock) ?? 'Not known';

  // ---- telemetry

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

  List<Widget> _telemetry(BuildContext context) {
    final t = c.snapshot?.telemetry;
    if (t == null) return const [];
    final units = AppScope.unitsOf(context);
    final rows = <Widget>[
      if (t.voltageV != null) GroupRow(title: 'Battery', value: '${t.voltageV!.toStringAsFixed(2)} V', valueKey: const Key('tele-battery')),
      if (t.temperatureC != null) GroupRow(title: 'Temperature', value: units.temperature(t.temperatureC!), valueKey: const Key('tele-temp')),
    ];
    var shownV = false, shownT = false;
    for (final v in t.values) {
      // the first battery and temperature of channel 1 are the rows above; with a sensor fitted, a second temperature is the board's own chip
      if (v.type == LppValue.typeVoltage && v.channel == 1 && !shownV) {
        shownV = true;
        continue;
      }
      if (v.type == LppValue.typeTemperature && v.channel == 1) {
        if (shownT) rows.add(GroupRow(title: 'Chip temperature', value: _value(v, units)));
        shownT = true;
        continue;
      }
      rows.add(GroupRow(title: _name(v), value: _value(v, units)));
    }
    if (rows.isEmpty) rows.add(const GroupRow(title: 'It has no sensors to report'));
    if (c.readings != null && c.isAdmin) {
      rows.add(GroupRow(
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
      ));
    }
    return rows;
  }

  List<Widget> _about() {
    final o = c.about;
    if (o == null) return const [];
    return [
      GroupRow(title: 'Name', value: o.name.isEmpty ? 'None' : o.name),
      GroupRow(title: 'Firmware', value: o.firmware.isEmpty ? 'Not known' : o.firmware),
      GroupRow(title: 'Owner note', value: o.owner.isEmpty ? 'None' : o.owner),
    ];
  }
}

class _Muted extends StatelessWidget {
  final String text;
  const _Muted(this.text);
  @override
  Widget build(BuildContext context) => Text(text, key: const Key('guest-note'), style: AppType.footnote.copyWith(color: AppColors.of(context).textMuted));
}
