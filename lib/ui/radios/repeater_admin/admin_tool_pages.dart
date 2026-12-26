// The pages behind the extra tools that are a field or two, as in the official MeshCore app: owner info, advert intervals, position, passwords,
// network, repeat, telemetry; and ours: the paths through it, and the settings that app leaves to the command line.
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;

import '../../../core/time_format.dart' as tf;
import '../../../core/units.dart' show Units;
import '../../../radio/repeater_settings.dart';
import '../../../radio/repeater_wire.dart';
import '../../../radio/tools/device_settings.dart' show BatteryChemistry, batteryChemistryLabel;
import '../../app.dart' show AppScope;
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import '../../repeaters/location_picker.dart' show pickLocation;
import '../../repeaters/network_maps.dart' show RepeaterNetworkMaps;
import 'admin_common.dart';
import 'admin_controller.dart';
import 'admin_settings_view.dart' show SettingTool, refreshHint;
import 'admin_status_view.dart' show batteryText;

/// A page that redraws with the controller, with a banner and a scrolling body.
class _Form extends StatelessWidget {
  final RepeaterAdminController controller;
  final String title;
  final String? banner;
  final List<Widget> Function(BuildContext) actions;
  final List<Widget> Function(BuildContext) children;
  const _Form({required this.controller, required this.title, this.banner, this.actions = _none, required this.children});

  static List<Widget> _none(BuildContext _) => const [];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => AdminPage(
          controller: controller,
          title: title,
          actions: actions(context),
          body: SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.only(bottom: Gap.xl),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [if (banner != null) AdminBanner(banner!), ...children(context)]),
          ),
        ),
      );
}

class OwnerInfoPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const OwnerInfoPage({super.key, required this.controller});

  @override
  State<OwnerInfoPage> createState() => _OwnerInfoPageState();
}

class _OwnerInfoPageState extends State<OwnerInfoPage> {
  RepeaterAdminController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    // A guest came to read it: there is nothing else on the page.
    if (!c.isAdmin && c.about == null) WidgetsBinding.instance.addPostFrameCallback((_) => c.loadAbout());
  }

  @override
  Widget build(BuildContext context) => _Form(
        controller: c,
        title: 'Owner info',
        banner: c.isAdmin ? 'Anyone can read this. Use the refresh icon to load what it has now.' : null,
        children: (context) {
          if (c.isAdmin) return [SettingTool(controller: c, def: settingFor('owner.info')!, title: 'Owner info', label: 'Contact details or other info', counter: 119, lines: 5)];
          final o = c.about;
          return [
            ToolHeader(controller: c, title: 'Owner info', id: 'about', onRefresh: c.loadAbout),
            if (o != null)
              for (final (id, label, value) in [('name', 'Name', o.name), ('firmware', 'Firmware', o.firmware), ('owner', 'Contact details', o.owner)])
                FieldBox(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(label, style: AppType.caption.copyWith(color: AppColors.of(context).textMuted)),
                    Padding(
                      padding: const EdgeInsets.only(top: 2, bottom: Gap.s),
                      child: SelectableText(value.isEmpty ? 'None' : value, key: Key('about-$id'), style: AppType.body.copyWith(color: AppColors.of(context).textPrimary)),
                    ),
                  ]),
                ),
          ];
        },
      );
}

class AdvertIntervalsPage extends StatelessWidget {
  final RepeaterAdminController controller;
  const AdvertIntervalsPage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) => _Form(
        controller: controller,
        title: 'Advert intervals',
        banner: refreshHint,
        children: (_) => [
          SettingTool(controller: controller, def: settingFor('advert.interval')!, title: 'Zero-hop advert', label: 'Interval'),
          SettingTool(controller: controller, def: settingFor('flood.advert.interval')!, title: 'Flood advert', label: 'Interval'),
        ],
      );
}

class PositionPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const PositionPage({super.key, required this.controller});

  @override
  State<PositionPage> createState() => _PositionPageState();
}

class _PositionPageState extends State<PositionPage> {
  final _lat = TextEditingController(), _lon = TextEditingController();
  bool _saving = false;

  RepeaterAdminController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _fromRepeater();
  }

  @override
  void dispose() {
    _lat.dispose();
    _lon.dispose();
    super.dispose();
  }

  void _fromRepeater() {
    final lat = c.settings['lat'], lon = c.settings['lon'];
    if (lat?.ok == true) _lat.text = lat!.value!;
    if (lon?.ok == true) _lon.text = lon!.value!;
  }

  Future<void> _load() async {
    await c.loadSection('position');
    if (mounted) setState(_fromRepeater);
  }

  /// The map opens at what is typed, else where the repeater is as far as anyone knows. It has a button for where the phone is.
  Future<void> _map() async {
    final known = c.position ?? c.placeForPrefix?.call(c.session.keyHex);
    final p = await pickLocation(context, lat: double.tryParse(_lat.text) ?? known?.lat, lon: double.tryParse(_lon.text) ?? known?.lon, name: c.name);
    if (p == null || !mounted) return;
    setState(() {
      _lat.text = p.latitude.toStringAsFixed(5);
      _lon.text = p.longitude.toStringAsFixed(5);
    });
  }

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    final lat = double.tryParse(_lat.text.trim()), lon = double.tryParse(_lon.text.trim());
    if (lat == null || lon == null || lat.abs() > 90 || lon.abs() > 180) return showAppToast(context, 'Enter a latitude and a longitude, or pick a place on the map.', kind: AppToastKind.error);
    setState(() => _saving = true);
    final ok = await runAndSay(context, () => c.setPosition(lat, lon));
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) => _Form(
        controller: c,
        title: 'Position',
        actions: (_) => [_CheckAction(busy: _saving, onTap: _save)],
        children: (context) => [
          const AdminNote('This position goes out with its adverts. Everyone who gets one can see it and share it, also on the internet.'),
          Row(children: [
            Expanded(child: AdminField(fieldKey: const Key('position-lat'), label: 'Latitude', text: _lat, keyboard: const TextInputType.numberWithOptions(decimal: true, signed: true))),
            Expanded(
              child: AdminField(
                fieldKey: const Key('position-lon'),
                label: 'Longitude',
                text: _lon,
                keyboard: const TextInputType.numberWithOptions(decimal: true, signed: true),
                trailing: AdminIcon(key: const Key('position-map'), symbol: AppSymbols.map, label: 'Pick on the map', onTap: _map),
              ),
            ),
          ]),
          if (c.notices['position'] case final n?)
            Padding(padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, 0), child: Text(n.text, style: AppType.footnote.copyWith(color: AppColors.of(context).danger))),
          Padding(
            padding: const EdgeInsets.all(Gap.m),
            child: AdminButton(key: const Key('position-load'), wide: true, busy: c.isPending('position'), label: 'Get from repeater', onTap: _load),
          ),
        ],
      );
}

/// The check mark in a page's bar.
class _CheckAction extends StatelessWidget {
  final bool busy;
  final VoidCallback? onTap;
  const _CheckAction({required this.busy, required this.onTap});

  @override
  Widget build(BuildContext context) => busy
      ? const SizedBox(width: 48, height: 48, child: Center(child: CupertinoActivityIndicator()))
      : AdminIcon(key: const Key('page-save'), symbol: AppSymbols.checkmark, label: 'Save', color: AppColors.of(context).accent, onTap: onTap);
}

class ChangePasswordPage extends StatefulWidget {
  final RepeaterAdminController controller;

  /// The admin, guest, room or read-only password.
  final SettingDef def;
  const ChangePasswordPage({super.key, required this.controller, required this.def});

  @override
  State<ChangePasswordPage> createState() => _ChangePasswordPageState();
}

class _ChangePasswordPageState extends State<ChangePasswordPage> {
  final _pw = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _pw.dispose();
    super.dispose();
  }

  String get _note => switch (widget.def.key) {
        'password' => 'The admin password gives full control of it from anywhere on the mesh. Use a strong one.',
        'ro.password' => 'With this password someone can read everything on it and change nothing. Leave it empty to turn this off.',
        _ when widget.controller.isRoom => 'With this password someone can read and post in the room.',
        _ => 'With this password someone can see its status, neighbors and telemetry. Leave it empty to let anyone in as a guest.',
      };

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);
    final ok = await runAndSay(context, () => widget.controller.save(widget.def, _pw.text), done: 'Password saved.');
    if (!mounted) return;
    setState(() => _saving = false);
    if (ok) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) => _Form(
        controller: widget.controller,
        title: widget.def.label,
        actions: (_) => [_CheckAction(busy: _saving, onTap: _save)],
        children: (_) => [
          AdminNote(_note),
          AdminField(
            fieldKey: const Key('new-password'),
            label: 'New ${widget.def.label.toLowerCase()}',
            text: _pw,
            symbol: AppSymbols.lock,
            secret: true,
            problem: widget.controller.notices['setting:${widget.def.key}']?.text,
            counter: 15,
            formatters: [LengthLimitingTextInputFormatter(15)],
            onSubmitted: (_) => _save(),
          ),
        ],
      );
}

class NetworkSettingsPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const NetworkSettingsPage({super.key, required this.controller});

  @override
  State<NetworkSettingsPage> createState() => _NetworkSettingsPageState();
}

class _NetworkSettingsPageState extends State<NetworkSettingsPage> {
  RepeaterAdminController get c => widget.controller;
  late final _region = TextEditingController(text: c.defaultRegion ?? '');

  @override
  void dispose() {
    _region.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Form(
        controller: c,
        title: 'Network settings',
        banner: refreshHint,
        children: (_) => [
          SettingTool(controller: c, def: settingFor('path.hash.mode')!, label: 'Size', help: false),
          const _Help('How many bytes of its key it puts in the path of its own adverts. Repeaters with firmware older than 1.14 do not pass on 2 and 3 byte ones.'),
          ToolHeader(
            controller: c,
            title: 'Default region scope',
            id: 'default-region',
            onRefresh: () async {
              await c.loadDefaultRegion();
              if (mounted && c.defaultRegion != null) _region.text = c.defaultRegion!;
            },
            onSave: () => runAndSay(context, () => c.setDefaultRegion(_region.text.trim()), done: 'Saved.'),
          ),
          AdminField(fieldKey: const Key('field-default-region'), label: 'Region', text: _region),
          const _Help('The region its own adverts are sent in. Leave it empty for none.'),
        ],
      );
}

class _Help extends StatelessWidget {
  final String text;
  const _Help(this.text);
  @override
  Widget build(BuildContext context) =>
      Padding(padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, Gap.m), child: Text(text, style: AppType.footnote.copyWith(color: AppColors.of(context).textMuted)));
}

class RepeatSettingsPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const RepeatSettingsPage({super.key, required this.controller});

  @override
  State<RepeatSettingsPage> createState() => _RepeatSettingsPageState();
}

class _RepeatSettingsPageState extends State<RepeatSettingsPage> {
  RepeaterAdminController get c => widget.controller;
  final _def = settingFor('repeat')!;
  String? _setting;

  Future<void> _set(String v) async {
    setState(() => _setting = v);
    await runAndSay(context, () => c.save(_def, v), done: v == 'on' ? 'Repeat mode is on.' : 'Repeat mode is off.');
    if (mounted) setState(() => _setting = null);
  }

  @override
  Widget build(BuildContext context) => _Form(
        controller: c,
        title: 'Repeat settings',
        children: (context) {
          final colors = AppColors.of(context);
          final now = c.settings['repeat']?.value;
          return [
            ToolHeader(controller: c, title: 'Repeat mode: ${now == 'on' ? 'On' : (now == 'off' ? 'Off' : 'Unknown')}', id: 'setting:repeat', onRefresh: () => c.loadSetting(_def)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
              child: Text('When it is on, this device:\n• repeats all flood packets\n• repeats direct packets when it is the next hop\n• answers path traces and zero-hop pings',
                  style: AppType.subhead.copyWith(color: colors.textMuted, height: 1.4)),
            ),
            Padding(
              padding: const EdgeInsets.all(Layout.screenMargin),
              child: Row(children: [
                Expanded(child: AdminButton(key: const Key('repeat-on'), label: 'Enable', busy: _setting == 'on', onTap: _setting == null ? () => _set('on') : null)),
                const SizedBox(width: Gap.m),
                Expanded(child: AdminButton(key: const Key('repeat-off'), label: 'Disable', plain: true, busy: _setting == 'off', onTap: _setting == null ? () => _set('off') : null)),
              ]),
            ),
          ];
        },
      );
}

class TelemetryPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const TelemetryPage({super.key, required this.controller});

  @override
  State<TelemetryPage> createState() => _TelemetryPageState();
}

class _TelemetryPageState extends State<TelemetryPage> {
  RepeaterAdminController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => c.refreshTelemetry());
  }

  static (AppSymbol, String, String) _line(RepeaterAdminController c, LppValue v, Units units) => switch (v.type) {
        LppValue.typeVoltage when v.channel == 1 => (AppSymbols.battery, 'Battery', batteryText(c, (v.value * 1000).round())),
        LppValue.typeVoltage => (AppSymbols.bolt, 'Voltage', '${v.value.toStringAsFixed(2)} V'),
        LppValue.typeTemperature => (AppSymbols.thermometer, 'Temperature', units.temperature(v.value)),
        LppValue.typeHumidity => (AppSymbols.gauge, 'Humidity', '${v.value.toStringAsFixed(0)}%'),
        LppValue.typePressure => (AppSymbols.gauge, 'Pressure', units.pressure(v.value)),
        _ => (AppSymbols.waveform, 'Sensor', v.value.toStringAsFixed(2)),
      };

  Future<void> _batteryType() async {
    final pick = await showAppActionSheet<BatteryChemistry>(context,
        title: 'Battery type', message: 'Sets when the battery counts as low.', actions: [for (final b in BatteryChemistry.values) AppAction(batteryChemistryLabel(b), b, key: Key('tele-type-${b.name}'))]);
    if (pick != null) await c.setBatteryType(pick);
  }

  @override
  Widget build(BuildContext context) => _Form(
        controller: c,
        title: 'Telemetry',
        children: (context) {
          final colors = AppColors.of(context), units = AppScope.unitsOf(context);
          final t = c.snapshot?.telemetry, at = c.telemetryAt;
          final channels = <int, List<LppValue>>{};
          for (final v in t?.values ?? const <LppValue>[]) {
            (channels[v.channel] ??= []).add(v);
          }
          return [
            ToolHeader(controller: c, title: at == null ? (c.loadingTelemetry ? 'Loading…' : 'Telemetry') : 'Updated: ${tf.relativeTime(at, now: c.now())}', id: 'telemetry', onRefresh: c.refreshTelemetry),
            if (t != null && channels.isEmpty) const _Help('It has no sensors to report.'),
            for (final MapEntry(key: ch, value: values) in channels.entries) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.m, Layout.screenMargin, Gap.xs),
                child: Semantics(header: true, child: Text('Channel $ch', style: AppType.headline.copyWith(color: colors.textPrimary))),
              ),
              for (final (i, v) in values.indexed)
                if (_line(c, v, units) case (final symbol, final name, final value))
                  Padding(
                    key: Key('tele-$ch-$i'),
                    padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.s),
                    child: Row(children: [
                      AppSymbolIcon(symbol, size: 24, color: colors.textMuted),
                      const SizedBox(width: Gap.l),
                      Expanded(
                        child: MergeSemantics(
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(name, style: AppType.body.copyWith(color: colors.textPrimary)),
                            Text(value, style: AppType.num(15, weight: FontWeight.w400).copyWith(color: colors.textMuted)),
                          ]),
                        ),
                      ),
                    ]),
                  ),
            ],
            if (t != null && c.readings != null && c.isAdmin)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Gap.xs),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: CupertinoButton(key: const Key('tele-battery-type'), minimumSize: const Size(Hit.minAndroid, Hit.minAndroid), onPressed: _batteryType, child: Text('Battery type: ${batteryChemistryLabel(c.batteryType)}')),
                ),
              ),
            if (t != null && c.readings != null && c.readings!.sharing()) const _Help('Your readings show on this repeater\'s MeshSonar page.'),
          ];
        },
      );
}

/// Replaced in tests: the maps load from the network.
@visibleForTesting
Widget Function(RepeaterAdminController c, {bool neighbours}) pathsMapBuilder = defaultPathsMap;

Widget defaultPathsMap(RepeaterAdminController c, {bool neighbours = false}) {
  final at = c.position ?? c.placeForPrefix?.call(c.session.keyHex);
  return RepeaterNetworkMaps(nodeKey: c.session.keyHex, name: c.name, lat: at?.lat, lon: at?.lon, showNeighbours: neighbours);
}

/// The paths packets took through it, from the network's observers: no request to the repeater.
class PathsPage extends StatelessWidget {
  final RepeaterAdminController controller;
  const PathsPage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) => AdminPage(
        controller: controller,
        title: 'Paths',
        body: SingleChildScrollView(key: const Key('admin-paths'), padding: const EdgeInsets.all(Layout.screenMargin), child: pathsMapBuilder(controller)),
      );
}

/// Both maps as the network's observers see them: no login, and no request to the repeater.
class NetworkMapsPage extends StatelessWidget {
  final RepeaterAdminController controller;
  const NetworkMapsPage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) => AdminPage(
        controller: controller,
        title: 'Neighbors and paths',
        body: SingleChildScrollView(key: const Key('admin-network-maps'), padding: const EdgeInsets.all(Layout.screenMargin), child: pathsMapBuilder(controller, neighbours: true)),
      );
}

/// Every other setting, each with its own refresh and check mark, and the uplink of an observer build.
class MoreSettingsPage extends StatelessWidget {
  final RepeaterAdminController controller;
  const MoreSettingsPage({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final ro = settingFor('ro.password')!;
    return _Form(
      controller: c,
      title: 'More settings',
      banner: refreshHint,
      children: (context) {
        final o = c.observer;
        return [
          // The key keeps what is typed or read with its own setting when a row is added above it.
          for (final d in c.section('advanced')) SettingTool(key: ValueKey(d.key), controller: c, def: d, help: true),
          if (c.isRoom) SettingTool(controller: c, def: settingFor('allow.read.only')!, help: true),
          const SizedBox(height: Gap.m),
          if (!c.isRoom && c.visibleSettings.contains(ro))
            ToolRow(
                key: const Key('tool-ro-password'),
                symbol: AppSymbols.lock,
                title: 'Read-only password',
                detail: 'Let someone read everything and change nothing.',
                onTap: () => openAdminPage<void>(context, ChangePasswordPage(controller: c, def: ro))),
          if (c.isObserverBuild) ...[
            ToolHeader(controller: c, title: 'Observer uplink', id: 'observer', onRefresh: c.loadObserver),
            if (o != null)
              _Help([
                for (final s in o.slots) '${s.number}. ${s.name}: ${s.ok ? 'Connected' : s.state}',
                if (o.slots.isEmpty) 'No connection set up',
                'Waiting to send: ${o.queueLen} of ${o.queueMax}',
                'Dropped: ${o.drops}, failed: ${o.failed}',
                'Reconnects since start: ${o.disconnects}',
                if (o.ntpOk != null) 'Network time: ${o.ntpOk! ? 'working' : 'not answering'}',
              ].join('\n')),
          ],
        ];
      },
    );
  }
}
