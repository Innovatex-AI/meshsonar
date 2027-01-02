// Settings, in the official MeshCore app's order: public info, radio settings, then the extra tools, each with its own refresh and check mark. A
// check mark sends at once; only a reboot and a new identity ask first. A guest has three of the tools.
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import '../../../core/radio_presets.dart';
import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_settings.dart';
import '../../design/app_haptics.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_access_view.dart';
import 'admin_common.dart';
import 'admin_controller.dart';
import 'admin_identity_page.dart';
import 'admin_neighbours_view.dart';
import 'admin_push_page.dart';
import 'admin_regions_view.dart';
import 'admin_tool_pages.dart';

/// Where "Choose preset" gets the community's list; replaced in tests.
@visibleForTesting
CommunityPresetSource Function() presetSource = HttpCommunityPresetSource.new;

/// How the refresh icons are meant, at the top of a page of settings.
const String refreshHint = 'To keep mesh traffic low, use the refresh icons to load only what you need.';

class AdminSettingsView extends StatefulWidget {
  final RepeaterAdminController controller;
  const AdminSettingsView({super.key, required this.controller});

  @override
  State<AdminSettingsView> createState() => _AdminSettingsViewState();
}

class _AdminSettingsViewState extends State<AdminSettingsView> {
  RepeaterAdminController get c => widget.controller;
  late final _key = TextEditingController(text: c.session.keyHex);

  /// The tool that is being done right now, by its title.
  String? _doing;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _do(String what, Future<void> Function() f) async {
    if (_doing != null) return;
    setState(() => _doing = what);
    try {
      await f();
    } finally {
      if (mounted) setState(() => _doing = null);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) => Column(children: [
          if (c.session.pendingReboot.isNotEmpty)
            AdminBanner(
              'Saved. Reboot it to use the change.',
              key: const Key('reboot-banner'),
              kind: BannerKind.warning,
              action: CupertinoButton(
                key: const Key('reboot-banner-go'),
                minimumSize: const Size(Hit.min, Hit.min),
                padding: const EdgeInsets.only(left: Gap.s),
                onPressed: () => confirmAndReboot(context, c),
                child: const Text('Reboot'),
              ),
            ),
          Expanded(
            child: PageColumn(
              // Not a lazy list: what was typed in a field stays when it is scrolled away.
              child: SingleChildScrollView(
                key: const Key('admin-settings'),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.only(bottom: Gap.xl),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const AdminBanner(refreshHint),
                  SettingTool(controller: c, def: settingFor('name')!, title: 'Public info', symbol: AppSymbols.person, known: c.name),
                  AdminField(
                    fieldKey: const Key('public-key'),
                    label: 'Public key',
                    text: _key,
                    readOnly: true,
                    symbol: AppSymbols.key,
                    trailing: AdminIcon(
                      key: const Key('copy-key'),
                      symbol: AppSymbols.docOnDoc,
                      label: 'Copy the public key',
                      onTap: () async {
                        await Clipboard.setData(ClipboardData(text: _key.text));
                        AppHaptics.selection();
                        if (context.mounted) showAppToast(context, 'Public key copied');
                      },
                    ),
                  ),
                  RadioTool(controller: c),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.l, Layout.screenMargin, Gap.m),
                    child: Semantics(header: true, child: Text('Extra tools', style: AppType.headline.copyWith(color: AppColors.of(context).textPrimary))),
                  ),
                  ..._tools(context),
                ]),
              ),
            ),
          ),
        ]),
      );

  List<Widget> _tools(BuildContext context) {
    void open(Widget page) => openAdminPage<void>(context, page);
    ToolRow row(String id, AppSymbol symbol, String title, String detail, VoidCallback onTap) =>
        ToolRow(key: Key('tool-$id'), symbol: symbol, title: title, detail: detail, onTap: onTap, busy: _doing == title);
    final password = c.isRoom ? roomPasswordSetting : settingFor('guest.password')!;
    return [
      row('owner', AppSymbols.person, 'Owner info', 'Add public contact details.', () => open(OwnerInfoPage(controller: c))),
      row('advert', AppSymbols.antenna, 'Advert', 'Send a flood advert.', () => _do('Advert', () => runAndSay(context, () => c.sendAdvert(flood: true), done: 'Advert sent.'))),
      row('intervals', AppSymbols.clock, 'Advert intervals', 'Set how often it sends adverts.', () => open(AdvertIntervalsPage(controller: c))),
      row('position', AppSymbols.mappin, 'Position', 'Set its position on the map.', () => open(PositionPage(controller: c))),
      row('clock', AppSymbols.clockAdjusted, 'Sync clock', 'Update its clock.', () => _do('Sync clock', _syncClock)),
      row('access', AppSymbols.shield, 'Access control', 'Add or remove users.', () => open(AccessControlPage(controller: c))),
      row('admin-password', AppSymbols.lock, 'Admin password', 'Set the password for managing it.', () => open(ChangePasswordPage(controller: c, def: settingFor('password')!))),
      row('guest-password', AppSymbols.lock, c.isRoom ? 'Room password' : 'Guest password', c.isRoom ? 'Set the password for reading and posting.' : 'Set the password for viewing its status.',
          () => open(ChangePasswordPage(controller: c, def: password))),
      row('identity', AppSymbols.key, 'Change identity key', 'Choose a new key and prefix.', () => open(IdentityKeyPage(controller: c))),
      if (c.hasRegions) row('regions', AppSymbols.arrowTurnDownRight, 'Manage regions', 'Set which regions it repeats.', () => open(ManageRegionsPage(controller: c))),
      if (c.hasNeighbours) row('neighbours', AppSymbols.person2, 'Neighbors', 'View the repeaters it hears directly.', () => open(NeighborsPage(controller: c))),
      row('paths', AppSymbols.route, 'Paths', 'View the paths through it on a map.', () => open(PathsPage(controller: c))),
      if (!c.isRoom) row('network', AppSymbols.gear, 'Network settings', 'Path hash size and default region.', () => open(NetworkSettingsPage(controller: c))),
      if (!c.isRoom) row('repeat', AppSymbols.repeatArrows, 'Repeat settings', 'Turn repeat mode on or off.', () => open(RepeatSettingsPage(controller: c))),
      row('telemetry', AppSymbols.chartBar, 'Telemetry', 'Battery, temperature and other sensors.', () => open(TelemetryPage(controller: c))),
      if (!c.isRoom) row('push', AppSymbols.antenna, 'Stats push', 'Let it send its own stats to MeshSonar.', () => open(StatsPushPage(controller: c))),
      row('more', AppSymbols.sliders, 'More settings', c.isRoom ? 'TX power, guest reading and position in adverts.' : 'TX power, duty cycle and other settings.', () => open(MoreSettingsPage(controller: c))),
      row('reboot', AppSymbols.arrowClockwise, 'Reboot', 'Reboot the ${c.kind}.', () => _do('Reboot', () => confirmAndReboot(context, c))),
      row('version', AppSymbols.infoCircle, 'Version', c.snapshot?.identity.firmware ?? 'Get its firmware version.', () => _do('Version', () => runAndSay(context, _version))),
    ];
  }

  Future<ActionResult> _version() async {
    await c.loadFirmware();
    final fw = c.snapshot?.identity.firmware;
    return fw == null ? ActionResult(false, c.notices['firmware']?.text ?? 'No answer. Try again.') : ActionResult(true, 'Firmware version: $fw');
  }

  /// Sends at once: setting the clock right harms nothing. Only the restart a clock that is ahead needs is asked about.
  Future<void> _syncClock() async {
    ActionResult r;
    try {
      r = await c.syncClock();
      if (identical(r, RepeaterAdminSession.clockIsAhead)) {
        final clock = c.snapshot?.clock;
        // A repeater refuses every time that is not later than its own, so also when its clock is already right.
        if (clock != null && clock.isRight) {
          r = const ActionResult(true, 'The clock is already right.');
        } else {
          if (!mounted) return;
          final go = await confirmAction(context,
              title: 'Restart it to set the clock back?',
              body: 'Its clock is ${clockText(clock) ?? 'ahead'}, and it can only be set back with a restart. It is off the air for a few seconds.',
              confirmLabel: 'Restart',
              danger: true,
              confirmKey: const Key('act-clock-back-confirm'));
          if (!go || !mounted) return;
          showAppToast(context, 'Restarting. This takes up to a minute and a half.');
          r = await c.setClockBack();
        }
      }
    } on AdminException catch (e) {
      r = ActionResult(false, e.message);
    }
    final said = r;
    if (mounted) await runAndSay(context, () async => said, done: said.message.startsWith('OK') ? 'Clock set.' : null);
  }
}

/// What a guest may look at.
class GuestToolsView extends StatelessWidget {
  final RepeaterAdminController controller;
  const GuestToolsView({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    void open(Widget page) => openAdminPage<void>(context, page);
    return Column(children: [
      const AdminBanner('You are logged in as a guest'),
      Expanded(
        child: PageColumn(
          child: ListView(key: const Key('guest-tools'), padding: const EdgeInsets.symmetric(vertical: Gap.m), children: [
            ToolRow(key: const Key('tool-owner'), symbol: AppSymbols.person, title: 'Owner info', detail: 'View public contact details.', onTap: () => open(OwnerInfoPage(controller: c))),
            if (c.hasNeighbours) ToolRow(key: const Key('tool-neighbours'), symbol: AppSymbols.person2, title: 'Neighbors', detail: 'View the repeaters it hears directly.', onTap: () => open(NeighborsPage(controller: c))),
            ToolRow(key: const Key('tool-paths'), symbol: AppSymbols.route, title: 'Paths', detail: 'View the paths through it on a map.', onTap: () => open(PathsPage(controller: c))),
            ToolRow(key: const Key('tool-telemetry'), symbol: AppSymbols.chartBar, title: 'Telemetry', detail: 'Battery, temperature and other sensors.', onTap: () => open(TelemetryPage(controller: c))),
          ]),
        ),
      ),
    ]);
  }
}

/// One setting: its heading with refresh and check mark, and the field. The field follows the repeater each time its value is read.
class SettingTool extends StatefulWidget {
  final RepeaterAdminController controller;
  final SettingDef def;
  final String? title, label;
  final AppSymbol? symbol;
  final int? counter;
  final int lines;

  /// What the app knows without asking the repeater: in the field until it is read.
  final String? known;

  /// Shows what the setting does under the field.
  final bool help;
  const SettingTool({super.key, required this.controller, required this.def, this.title, this.label, this.symbol, this.counter, this.lines = 1, this.known, this.help = false});

  @override
  State<SettingTool> createState() => _SettingToolState();
}

class _SettingToolState extends State<SettingTool> {
  final _text = TextEditingController();
  String? _picked, _problem;
  SettingValue? _seen;

  RepeaterAdminController get c => widget.controller;
  SettingDef get def => widget.def;
  bool get _choice => def.kind == SettingKind.toggle || def.kind == SettingKind.choice;

  @override
  void initState() {
    super.initState();
    _text.text = widget.known ?? '';
    c.addListener(_follow);
    _follow();
  }

  void _follow() {
    final v = c.settings[def.key];
    if (v == null || !v.ok || identical(v, _seen)) return;
    _seen = v;
    _problem = null;
    if (_choice) {
      _picked = v.value;
    } else {
      _text.text = def.bare(v.value ?? '');
    }
  }

  @override
  void dispose() {
    c.removeListener(_follow);
    _text.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final raw = _choice ? _picked : _text.text;
    if (raw == null) return setState(() => _problem = 'Pick a value first.');
    final wrong = def.validate(raw, c.session.boardLimits);
    setState(() => _problem = wrong);
    if (wrong != null) return AppHaptics.error();
    if (widget.help) {
      final warnings = def.warnings(_seen?.value, def.normalize(raw), c.session.boardLimits);
      if (warnings.isNotEmpty) {
        final go = await confirmAction(context, title: 'Save ${def.label}?', body: warnings.join('\n'), confirmLabel: 'Save', confirmKey: const Key('warning-confirm'));
        if (!go || !mounted) return;
      }
    }
    await runAndSay(context, () => c.save(def, raw));
  }

  @override
  Widget build(BuildContext context) {
    // The name of the setting is its heading; under More settings the field says only what goes in it.
    final label = widget.label ?? (widget.help ? (_choice ? 'Setting' : 'Value') : def.label);
    final unit = switch (def.unit) { 'min' => 'minutes', 'h' => 'hours', 's' => 'seconds', final u => u };
    final field = Key('field-${def.key}');
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ToolHeader(controller: c, title: widget.title ?? def.label, id: 'setting:${def.key}', onRefresh: () => c.loadSetting(def), onSave: _save),
      _choice
          ? AdminPicker<String>(
              fieldKey: field,
              label: label,
              title: widget.title ?? def.label,
              value: _picked,
              choices: def.choices,
              text: (v) => def.valueLabel?.call(v) ?? (v == 'on' ? 'On' : (v == 'off' ? 'Off' : v)),
              onPick: (v) => setState(() => _picked = v),
            )
          : AdminField(
              fieldKey: field,
              label: unit == null ? label : '$label ($unit)',
              text: _text,
              symbol: widget.symbol,
              hint: _seen == null ? null : 'None',
              problem: _problem,
              counter: widget.counter,
              lines: widget.lines,
              keyboard: switch (def.kind) {
                SettingKind.integer => const TextInputType.numberWithOptions(signed: true),
                SettingKind.decimal => const TextInputType.numberWithOptions(decimal: true, signed: true),
                _ => null,
              },
            ),
      if (_choice && _problem != null) FieldProblem(_problem!),
      if (widget.help)
        Padding(padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, Gap.m), child: Text(def.help, style: AppType.footnote.copyWith(color: AppColors.of(context).textMuted))),
    ]);
  }
}

/// Frequency, bandwidth, spreading factor and coding rate: one setting on the repeater.
class RadioTool extends StatefulWidget {
  final RepeaterAdminController controller;
  const RadioTool({super.key, required this.controller});

  @override
  State<RadioTool> createState() => _RadioToolState();
}

class _RadioToolState extends State<RadioTool> {
  static const _bandwidths = [7.8, 10.4, 15.6, 20.8, 31.25, 41.7, 62.5, 125.0, 250.0, 500.0];
  final _freq = TextEditingController();
  double? _bw;
  int? _sf, _cr;
  SettingValue? _seen;
  String? _problem;
  bool _listing = false;

  RepeaterAdminController get c => widget.controller;
  SettingDef get def => settingFor('radio')!;

  @override
  void initState() {
    super.initState();
    c.addListener(_follow);
    _follow();
  }

  void _follow() {
    final v = c.settings['radio'], p = v == null || !v.ok || identical(v, _seen) ? null : parseRadioParams(v.value ?? '');
    if (p == null) return;
    _seen = v;
    _problem = null;
    _fill(p.freqMhz, p.bwKhz, p.sf, p.cr);
  }

  static String _short(double v, int digits) => v.toStringAsFixed(digits).replaceFirst(RegExp(r'\.?0+$'), '');

  void _fill(double f, double bw, int sf, int cr) {
    _freq.text = _short(f, 3);
    _bw = _bandwidths.firstWhere((x) => (x - bw).abs() < 0.06, orElse: () => bw);
    _sf = sf;
    _cr = cr;
  }

  @override
  void dispose() {
    c.removeListener(_follow);
    _freq.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final full = _bw != null && _sf != null && _cr != null && _freq.text.trim().isNotEmpty;
    final raw = full ? '${_freq.text.trim()},${_short(_bw!, 2)},$_sf,$_cr' : '';
    final wrong = full ? def.validate(raw, c.session.boardLimits) : 'Refresh first, or fill in all four.';
    setState(() => _problem = wrong);
    if (wrong != null) return AppHaptics.error();
    await runAndSay(context, () => c.save(def, raw));
  }

  Future<void> _preset() async {
    final region = c.regionPreset;
    List<CommunityPreset> list;
    setState(() => _listing = true);
    try {
      list = await presetSource().fetch();
    } catch (_) {
      list = const [];
    }
    if (!mounted) return;
    setState(() => _listing = false);
    if (list.isEmpty && region == null) return showAppToast(context, 'The preset list did not load. Check your connection and try again.', kind: AppToastKind.error);
    final all = [
      if (region != null) CommunityPreset(title: 'This region: ${region.name}', freqMhz: region.freqMhz, bwKhz: region.bwKhz, sf: region.sf, cr: region.cr),
      ...list,
    ];
    final p = await showAppSheet<CommunityPreset>(
      context,
      detents: const [0.6, 0.92],
      builder: (sheet, scroll) => AppSheetScaffold(controller: scroll, title: 'Choose preset', children: [
        for (final (i, x) in all.indexed)
          ToolRow(
            key: Key('preset-$i'),
            symbol: AppSymbols.antenna,
            title: x.title,
            detail: '${_short(x.freqMhz, 3)} MHz, ${_short(x.bwKhz, 2)} kHz, SF${x.sf}, CR${x.cr}',
            onTap: () => Navigator.of(sheet).pop(x),
          ),
      ]),
    );
    if (p != null && mounted) setState(() => _fill(p.freqMhz, p.bwKhz, p.sf, p.cr));
  }

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ToolHeader(
          controller: c,
          title: 'Radio settings',
          id: 'setting:radio',
          onRefresh: () => c.loadSetting(def),
          onSave: _save,
          menu: _listing ? const AdminSpinner(label: 'Loading the presets') : AdminIcon(key: const Key('radio-preset'), symbol: AppSymbols.listBullet, label: 'Choose preset', onTap: _preset),
        ),
        AdminField(fieldKey: const Key('radio-freq'), label: 'Frequency (MHz)', text: _freq, keyboard: const TextInputType.numberWithOptions(decimal: true)),
        AdminPicker<double>(
          fieldKey: const Key('radio-bw'),
          label: 'Bandwidth',
          value: _bw,
          choices: _bandwidths,
          text: (v) => '${_short(v, 2)} kHz',
          onPick: (v) => setState(() => _bw = v),
        ),
        AdminPicker<int>(
            fieldKey: const Key('radio-sf'), label: 'Spreading factor', value: _sf, choices: const [5, 6, 7, 8, 9, 10, 11, 12], text: (v) => '$v', onPick: (v) => setState(() => _sf = v)),
        AdminPicker<int>(fieldKey: const Key('radio-cr'), label: 'Coding rate', value: _cr, choices: const [5, 6, 7, 8], text: (v) => '$v', onPick: (v) => setState(() => _cr = v)),
        if (_problem != null) FieldProblem(_problem!),
      ]);
}
