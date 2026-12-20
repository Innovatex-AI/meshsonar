// First-use setup (Dec 14 2026, Andy: "make it easy. Maybe an app settings walkthrough on first use. Set radio acct call etc
// so it's auto and intuitive"). One page, everything filled in from what the app already knows, so the person checks and
// taps Done:
//   * Radio: the connected radio's name (as the official MeshCore app asks for it first) and whether its frequency settings
//     match the region's preset, with one switch to use the preset. Antenna opens the existing antenna sheet.
//   * You: callsign (found in the radio name when it has one) and the name shown on the map and leaderboard (the radio
//     name), saved through driver-settings, so nobody stays "Driver 105".
//   * Account: made automatically (no form, no password); this page only says where it stands.
// Shown once: after the intro's Connect radio, and the first time a radio connects on a phone whose account has no name
// of its own. Also from Settings and Help ("Set up MeshSonar").
import 'dart:async';

import 'package:flutter/material.dart';

import '../../app/app_state.dart';
import '../../core/api.dart' show RadioPreset;
import '../../core/driver_settings.dart' show SettingField, callsignProblem, kDisplayNameMax;
import '../../core/setup_guess.dart';
import '../../radio/tools/radio_setup.dart';
import '../antenna_sheet.dart';
import '../settings/account_card.dart' show readAccountLink, websiteName;
import '../app.dart';
import '../design/app_surfaces.dart' show showAppToast;
import '../design/tokens.dart';
import '../radio/inset_list.dart';
import '../tools/tools_host.dart';
import 'ui_prefs.dart';

/// Opens the setup page (marks it seen first, so it never comes back by itself however it is left).
/// One at a time: the intro and the shell can both decide to open it in the same moment.
Future<void> openSetup(BuildContext context) async {
  if (_setupOpen) return;
  _setupOpen = true;
  try {
    final s = AppScope.read(context);
    await uiPrefsFor(s).markSetupSeen();
    if (!context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SetupScreen()));
  } finally {
    _setupOpen = false;
  }
}

bool _setupOpen = false;

/// Whether to offer the setup by itself now: never shown on this phone, a radio is connected, and the account has no
/// public name of its own (no callsign, and no name or the generic "Driver N").
bool setupDue(AppState s) {
  final prefs = uiPrefsFor(s);
  if (!prefs.loaded || prefs.setupSeen || !s.connected) return false;
  final ds = s.driverSettings;
  final cs = ds.callsign ?? '';
  return cs.isEmpty && isGenericDriverName(ds.display ?? s.settings.display);
}

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _radioName = TextEditingController();
  final _callsign = TextEditingController();
  final _display = TextEditingController();
  final _email = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _usePreset = false;
  bool _saving = false;
  bool _filledFromRadio = false;
  bool _filledFromAccount = false;
  RadioConfig? _config;
  bool _reading = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    if (!_filledFromAccount) {
      _filledFromAccount = true;
      final ds = s.driverSettings;
      _callsign.text = ds.callsign ?? '';
      final d = ds.display ?? s.settings.display;
      _display.text = isGenericDriverName(d) ? '' : d!;
      unawaited(ds.sync()); // the server's current values, in case they were set on the website
      unawaited(s.ensureKey()); // the account is made in the background if it is not there yet
    }
    _readRadio();
  }

  void _readRadio() {
    final tools = ToolsHostScope.of(context).tools;
    if (tools == null || _reading || _config != null) return;
    _reading = true;
    tools.setup.read().then((c) {
      if (!mounted) return;
      setState(() {
        _reading = false;
        _config = c;
        if (c != null && !_filledFromRadio) {
          _filledFromRadio = true;
          _radioName.text = c.name;
          if (_callsign.text.isEmpty) _callsign.text = callsignInName(c.name) ?? '';
          if (_display.text.isEmpty) _display.text = displayFromRadioName(c.name) ?? '';
        }
      });
    }, onError: (_) {
      if (mounted) setState(() => _reading = false);
    });
  }

  @override
  void dispose() {
    _radioName.dispose();
    _callsign.dispose();
    _display.dispose();
    _email.dispose();
    super.dispose();
  }

  RadioParams? _presetParams(RadioPreset? p) => p == null ? null : RadioParams.fromMhz(freqMhz: p.freqMhz, bwKhz: p.bwKhz, sf: p.sf, cr: p.cr);

  Future<void> _done() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    final s = AppScope.read(context);
    final host = ToolsHostScope.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    final problems = <String>[];
    final tools = host.tools;
    final cfg = _config;
    if (tools != null && cfg != null) {
      final name = _radioName.text.trim();
      if (name.isNotEmpty && name != cfg.name) {
        final r = await tools.setup.setName(name);
        if (!r.ok) problems.add('Radio name: ${r.message}');
      }
      final want = _presetParams(host.regionPreset);
      if (_usePreset && want != null && !cfg.params.matches(want) && !host.driveRecording) {
        final r = await tools.setup.applyRadioParams(want);
        if (!r.ok) problems.add('Frequency: ${r.message}');
      }
    }
    final ds = s.driverSettings;
    final cs = _callsign.text.trim().toUpperCase();
    if (cs != (ds.callsign ?? '')) await ds.set(SettingField.callsign, cs.isEmpty ? null : cs);
    final dn = _display.text.trim();
    if (dn.isNotEmpty && dn != (ds.display ?? '')) await ds.set(SettingField.display, dn);
    final email = _email.text.trim();
    if (email.isNotEmpty) {
      if (!s.hasKey) await s.ensureKey();
      final why = await s.linkEmail(email);
      if (why != null) problems.add('Website: $why');
    }
    await uiPrefsFor(s).markSetupSeen();
    if (!mounted) return;
    setState(() => _saving = false);
    if (problems.isNotEmpty) {
      setState(() => _error = problems.join('\n'));
      return;
    }
    showAppToast(context, email.isEmpty ? 'You\'re set up.' : 'You\'re set up. Sign in on ${websiteName(s)} with $email to link this phone.');
    // Dec 20 2026: with an email, open My phones with this phone's id; signed in with that email, the website links it by itself.
    if (email.isNotEmpty) {
      final id = (await readAccountLink(s))?.driverId;
      unawaited(s.openWebPage(id == null ? '/me/devices' : '/me/devices?link=${Uri.encodeQueryComponent(id)}'));
    }
    if (!mounted) return;
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final host = ToolsHostScope.of(context);
    final t = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([host, s.driverSettings]),
      builder: (context, _) {
        if (host.tools != null && _config == null && !_reading) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _readRadio() : null);
        return Scaffold(
          key: const Key('setup-screen'),
          appBar: AppBar(
            title: const Text('Set up MeshSonar'),
            actions: [
              TextButton(
                key: const Key('setup-later'),
                onPressed: _saving ? null : () => Navigator.of(context).maybePop(),
                child: const Text('Not now'),
              ),
            ],
          ),
          body: SafeArea(
            child: Form(
              key: _form,
              child: ListView(
                key: const Key('setup-list'),
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.only(top: Gap.m, bottom: Layout.sectionGap),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(Layout.screenMargin + Gap.l, 0, Layout.screenMargin + Gap.l, Gap.l),
                    child: Text('We filled this in from your radio. Check it and tap Done. You can change any of it later in Settings.',
                        style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  ),
                  ..._radioSection(context, s, host),
                  _youSection(context),
                  _accountSection(context, s),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.l),
                      child: Text(_error!, key: const Key('setup-error'), style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.error)),
                    ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
                    child: FilledButton(
                      key: const Key('setup-done'),
                      style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
                      onPressed: _saving ? null : _done,
                      child: _saving
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Text('Done'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// A text field that sits in an inset group like a row: no filled box, the text starts where every row title starts
  /// (the theme's filled box added 12 px inside the row margin, so fields sat to the right of Antenna). Focus shows as
  /// an orange underline.
  static InputDecoration _rowField(BuildContext context, String label, {String? helper}) {
    final c = Theme.of(context).colorScheme;
    return InputDecoration(
      labelText: label,
      helperText: helper,
      filled: false,
      contentPadding: const EdgeInsets.symmetric(vertical: Gap.s),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      errorBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.error)),
      focusedErrorBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.error, width: 2)),
      focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: c.primary, width: 2)),
    );
  }

  List<Widget> _radioSection(BuildContext context, AppState s, ToolsHost host) {
    final t = Theme.of(context);
    final cfg = _config;
    if (host.tools == null) {
      return [
        InsetGroup(
          groupKey: const Key('setup-radio'),
          header: 'Radio',
          footer: 'Any MeshCore companion radio works. You can also do this later.',
          rows: [
            InsetRow(
              key: const Key('setup-connect'),
              title: 'Connect your radio',
              subtitle: 'Bluetooth or Wi-Fi. Its name and frequency fill in here.',
              onTap: () => host.openConnect(context),
            ),
          ],
        ),
      ];
    }
    if (cfg == null) {
      return [
        InsetGroup(header: 'Radio', rows: [
          InsetRow(
            title: _reading ? 'Reading your radio…' : 'Could not read the radio',
            chevron: !_reading,
            onTap: _reading ? null : _readRadio,
            trailing: _reading ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : null,
          ),
        ]),
      ];
    }
    final preset = host.regionPreset;
    final want = _presetParams(preset);
    final matches = want != null && cfg.params.matches(want);
    final region = host.regionName ?? 'your region';
    return [
      InsetGroup(
        groupKey: const Key('setup-radio'),
        header: 'Radio',
        footer: want == null
            ? 'Frequency: ${cfg.params.label}.'
            : matches
                ? 'Frequency matches the $region preset: ${preset!.name}.'
                : _usePreset
                    ? 'Your radio will move from ${cfg.params.label} to ${want.label}. Radios on other settings will no longer hear it.'
                    : 'Your radio is on ${cfg.params.label}. Most radios in $region use ${want.label}.',
        rows: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.s),
            child: TextFormField(
              key: const Key('setup-radio-name'),
              controller: _radioName,
              decoration: _rowField(context, 'Radio name', helper: 'Others see this in chats and on the map.'),
              textInputAction: TextInputAction.next,
              validator: (v) => (v ?? '').trim() == cfg.name ? null : RadioSetupTool.nameProblem(v ?? ''),
            ),
          ),
          if (want != null && !matches)
            SwitchListTile(
              key: const Key('setup-preset'),
              title: Text('Use the $region preset'),
              subtitle: Text(host.driveRecording ? 'Stop the drive first.' : '${preset!.name}: ${want.label}', style: t.textTheme.bodySmall),
              value: _usePreset,
              onChanged: host.driveRecording ? null : (v) => setState(() => _usePreset = v),
            ),
          InsetRow(
            key: const Key('setup-antenna'),
            title: 'Antenna',
            subtitle: 'Type, gain and height make coverage maps fair.',
            onTap: () => showAntennaSheet(context),
          ),
        ],
      ),
    ];
  }

  Widget _youSection(BuildContext context) => InsetGroup(
        groupKey: const Key('setup-you'),
        header: 'You',
        footer: 'Shown with your drives on the coverage map and leaderboard. Leave the callsign empty if you have none.',
        rows: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.xs),
            child: TextFormField(
              key: const Key('setup-callsign'),
              controller: _callsign,
              textCapitalization: TextCapitalization.characters,
              autocorrect: false,
              decoration: _rowField(context, 'Callsign (optional)'),
              textInputAction: TextInputAction.next,
              validator: (v) => callsignProblem(v ?? ''),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, Gap.s),
            child: TextFormField(
              key: const Key('setup-display'),
              controller: _display,
              maxLength: kDisplayNameMax,
              decoration: _rowField(context, 'Name on the map').copyWith(counterText: ''),
              textInputAction: TextInputAction.done,
            ),
          ),
        ],
      );

  Widget _accountSection(BuildContext context, AppState s) {
    final t = Theme.of(context);
    final (String title, String sub) = s.hasKey
        ? ('Ready', 'Your drives upload to the coverage map. No password needed.')
        : s.keyBusy
            ? ('Setting up this phone…', 'Takes a few seconds once the phone is online.')
            : s.settings.autoKey
                ? ('Sets itself up', 'As soon as the phone is online. Drives are kept on the phone until then.')
                : ('Off on this phone', 'Turn it on in Settings > Account to upload drives.');
    return InsetGroup(
      groupKey: const Key('setup-account'),
      header: 'Account',
      footer: 'Email is optional and never shown. Add it to see this phone\'s drives on ${websiteName(s)}: Done opens the website, and '
          'signing in there with the same email links this phone. You can also do it later in Settings › Account.',
      rows: [
        InsetRow(
          key: const Key('setup-account-row'),
          title: title,
          subtitle: sub,
          chevron: false,
          trailing: s.hasKey
              ? Icon(Icons.check_circle, color: t.colorScheme.primary)
              : s.keyBusy
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : null,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, Gap.s),
          child: TextFormField(
            key: const Key('setup-email'),
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: _rowField(context, 'Email for the website (optional)'),
            validator: (v) {
              final t = (v ?? '').trim();
              return t.isEmpty || RegExp(r'^[^\s@]{1,64}@[^\s@]{1,120}\.[^\s@]{2,}$').hasMatch(t) ? null : 'That email doesn\'t look right.';
            },
          ),
        ),
      ],
    );
  }
}
