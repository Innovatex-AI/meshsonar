// The sheets behind the Device settings rows: telemetry sharing, path hash size, auto-add, Bluetooth PIN, backup,
// restore, factory reset. Each sheet only collects and validates; the screen runs the write through DeviceSettingsTool.

import 'dart:convert' show utf8;
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chat/backup.dart';
import '../../chat/backup_crypto.dart';
import '../../chat/meshcore_config_file.dart' show RadioSettingsBackup;
import '../../platform/file_pick.dart';
import '../../radio/inbound.dart' show ContactPolicy;
import '../../radio/protocol.dart' show TelemetryModes;
import '../../radio/tools/device_settings.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_widgets.dart';
import '../design/tokens.dart';

/// Where a paired radio is forgotten on this phone.
String get _bluetoothSettings =>
    defaultTargetPlatform == TargetPlatform.android ? 'Android Settings › Connected devices' : 'iOS Settings › Bluetooth';

Widget _help(BuildContext context, String text, {Key? key, bool warn = false}) {
  final t = Theme.of(context);
  final c = warn ? t.colorScheme.error : t.colorScheme.onSurfaceVariant;
  return Padding(
    key: key,
    padding: const EdgeInsets.only(bottom: Gap.m),
    child: Text(text, style: t.textTheme.bodyMedium?.copyWith(color: c)),
  );
}

Widget _choice(BuildContext context, {required Key key, required String label, String? sub, required bool selected, required VoidCallback onTap}) {
  final t = Theme.of(context);
  return Semantics(
    button: true,
    selected: selected,
    label: sub == null ? label : '$label. $sub',
    excludeSemantics: true,
    onTap: onTap,
    child: InkWell(
      key: key,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Hit.min),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.s),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: t.textTheme.bodyLarge),
                if (sub != null) Text(sub, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ]),
            ),
            if (selected) AppSymbolIcon(AppSymbols.checkmark, size: 20, color: t.colorScheme.primary),
          ]),
        ),
      ),
    ),
  );
}

Widget _primary(String label, VoidCallback? onTap, {Key? key, bool destructive = false, bool busy = false}) => Builder(builder: (context) {
      final c = Theme.of(context).colorScheme;
      return FilledButton(
        key: key,
        style: destructive ? FilledButton.styleFrom(backgroundColor: c.error, foregroundColor: c.onError) : null,
        onPressed: busy ? null : onTap,
        child: busy ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(label),
      );
    });

// ------------------------------------------------------------------------------------------------ telemetry sharing

Future<TelemetryModes?> showTelemetrySheet(BuildContext context, TelemetryModes current) => showAppSheet<TelemetryModes>(
      context,
      detents: const [0.92],
      builder: (ctx, scroll) => _TelemetrySheet(scroll: scroll, current: current),
    );

class _TelemetrySheet extends StatefulWidget {
  final ScrollController scroll;
  final TelemetryModes current;
  const _TelemetrySheet({required this.scroll, required this.current});
  @override
  State<_TelemetrySheet> createState() => _TelemetrySheetState();
}

class _TelemetrySheetState extends State<_TelemetrySheet> {
  late TelemetryModes m = widget.current;

  Widget _group(String key, String title, int value, ValueChanged<int> set) {
    final t = Theme.of(context);
    const labels = ['Nobody', 'Contacts I allow', 'Everyone'];
    const subs = [null, 'Only contacts with the telemetry permission on this radio.', null];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.only(top: Gap.m, bottom: Gap.xs), child: Text(title, style: t.textTheme.titleMedium)),
      for (var i = 0; i < 3; i++) _choice(context, key: Key('tel-$key-$i'), label: labels[i], sub: subs[i], selected: value == i, onTap: () => set(i)),
    ]);
  }

  @override
  Widget build(BuildContext context) => AppSheetScaffold(
        controller: widget.scroll,
        title: 'Who can request my telemetry',
        primaryAction: _primary('Save', m == widget.current ? null : () => Navigator.pop(context, m), key: const Key('tel-save')),
        children: [
          _help(context, 'What your radio sends when another node asks for its battery, position or sensor readings.'),
          _group('base', 'Battery and basics', m.base, (v) => setState(() => m = m.copyWith(base: v))),
          _group('loc', 'Position', m.location, (v) => setState(() => m = m.copyWith(location: v))),
          _group('env', 'Sensors', m.env, (v) => setState(() => m = m.copyWith(env: v))),
        ],
      );
}

// ------------------------------------------------------------------------------------------------ path hash size

Future<int?> showPathHashSheet(BuildContext context, int? current) => showAppSheet<int>(
      context,
      detents: const [0.92],
      builder: (ctx, scroll) => _PathHashSheet(scroll: scroll, current: current),
    );

class _PathHashSheet extends StatefulWidget {
  final ScrollController scroll;
  final int? current;
  const _PathHashSheet({required this.scroll, required this.current});
  @override
  State<_PathHashSheet> createState() => _PathHashSheetState();
}

class _PathHashSheetState extends State<_PathHashSheet> {
  late int? v = widget.current;
  @override
  Widget build(BuildContext context) {
    const subs = {
      1: 'Compatible with every repeater. Up to 64 hops.',
      2: 'Fewer wrong guesses in busy meshes. Up to 32 hops. Needs repeater firmware 1.14 or newer.',
      3: 'Fewest wrong guesses. Up to 21 hops. Needs repeater firmware 1.14 or newer.',
    };
    return AppSheetScaffold(
      controller: widget.scroll,
      title: 'Path hash size',
      primaryAction: _primary('Apply', v == null || v == widget.current ? null : () => Navigator.pop(context, v), key: const Key('hash-apply')),
      children: [
        _help(context, 'How many bytes of a repeater\'s ID each hop uses in a path.'),
        _help(context, 'Repeaters on firmware older than 1.14 drop packets with 2 or 3 byte hashes. Change this only if the repeaters around you are up to date.', warn: true, key: const Key('hash-warning')),
        for (final n in [1, 2, 3]) _choice(context, key: Key('hash-$n'), label: '$n byte${n > 1 ? 's' : ''}', sub: subs[n], selected: v == n, onTap: () => setState(() => v = n)),
      ],
    );
  }
}

// ------------------------------------------------------------------------------------------------ auto-add

Future<ContactPolicy?> showAutoAddSheet(BuildContext context, ContactPolicy current, {required bool hopsAndOverwrite}) => showAppSheet<ContactPolicy>(
      context,
      detents: const [0.92],
      builder: (ctx, scroll) => _AutoAddSheet(scroll: scroll, current: current, hopsAndOverwrite: hopsAndOverwrite),
    );

class _AutoAddSheet extends StatefulWidget {
  final ScrollController scroll;
  final ContactPolicy current;
  final bool hopsAndOverwrite;
  const _AutoAddSheet({required this.scroll, required this.current, required this.hopsAndOverwrite});
  @override
  State<_AutoAddSheet> createState() => _AutoAddSheetState();
}

class _AutoAddSheetState extends State<_AutoAddSheet> {
  late ContactPolicy p = widget.current;
  /// MeshCore Max Hops, 0 to 63 like the official app (CMD_SET_AUTOADD_CONFIG; the radio refuses a node heard over
  /// this many hops or more, BaseChatMesh.cpp). 0 = any distance, 1 = heard directly, N = through up to N-1 repeaters.
  static String hopsLabel(int n) => switch (n) {
        0 => 'No limit',
        1 => 'Heard directly',
        2 => 'Up to 1 repeater',
        _ => 'Up to ${n - 1} repeaters',
      };

  Widget _sw(String key, String title, bool v, ValueChanged<bool> set, {String? sub}) => AppSwitchTile(key: Key(key), title: title, subtitle: sub, value: v, onChanged: set, switchKey: Key('$key-switch'));

  @override
  Widget build(BuildContext context) {
    final changed = p.autoAddChat != widget.current.autoAddChat ||
        p.autoAddRepeaters != widget.current.autoAddRepeaters ||
        p.autoAddRooms != widget.current.autoAddRooms ||
        p.autoAddSensors != widget.current.autoAddSensors ||
        p.overwriteOldest != widget.current.overwriteOldest ||
        p.maxHops != widget.current.maxHops;
    return AppSheetScaffold(
      controller: widget.scroll,
      title: widget.hopsAndOverwrite ? 'Max hops and full list' : 'Types to add',
      primaryAction: _primary('Save', changed ? () => Navigator.pop(context, p) : null, key: const Key('autoadd-save')),
      children: widget.hopsAndOverwrite
          ? [
              _help(context, 'These apply to nodes your radio adds by itself.'),
              _sw('aa-overwrite', 'Replace the oldest when full', p.overwriteOldest, (v) => setState(() => p = p.copyWith(overwriteOldest: v)),
                  sub: 'When the contact list is full, the oldest contact that is not a favorite is replaced.'),
              const SizedBox(height: Gap.m),
              Text('Max hops', style: Theme.of(context).textTheme.titleMedium),
              Text(p.maxHops <= 0 ? hopsLabel(0) : '${p.maxHops.clamp(0, 63)}: ${hopsLabel(p.maxHops.clamp(0, 63))}', key: const Key('aa-hops-value')),
              Slider(
                key: const Key('aa-hops-slider'),
                min: 0,
                max: 63,
                divisions: 63,
                value: p.maxHops.clamp(0, 63).toDouble(),
                label: hopsLabel(p.maxHops.clamp(0, 63)),
                onChanged: (v) => setState(() => p = p.copyWith(maxHops: v.round())),
              ),
            ]
          : [
              _help(context, 'With "Add new contacts automatically" off, your radio adds only these types and offers you the rest.'),
              _sw('aa-chat', 'People', p.autoAddChat, (v) => setState(() => p = p.copyWith(autoAddChat: v))),
              _sw('aa-repeater', 'Repeaters', p.autoAddRepeaters, (v) => setState(() => p = p.copyWith(autoAddRepeaters: v)),
                  sub: 'Repeaters fill the list fast in a busy area.'),
              _sw('aa-room', 'Rooms', p.autoAddRooms, (v) => setState(() => p = p.copyWith(autoAddRooms: v))),
              _sw('aa-sensor', 'Sensors', p.autoAddSensors, (v) => setState(() => p = p.copyWith(autoAddSensors: v))),
            ],
    );
  }
}

// ------------------------------------------------------------------------------------------------ PIN

/// [zeroIsDefault]: a MeshSonar radio, where PIN 0 is the fixed default 000000 instead of a random PIN at every start.
Future<String?> showPinSheet(BuildContext context, {bool zeroIsDefault = false}) => showAppSheet<String>(
      context,
      detents: const [0.92],
      builder: (ctx, scroll) => _PinSheet(scroll: scroll, zeroIsDefault: zeroIsDefault),
    );

class _PinSheet extends StatefulWidget {
  final ScrollController scroll;
  final bool zeroIsDefault;
  const _PinSheet({required this.scroll, this.zeroIsDefault = false});
  @override
  State<_PinSheet> createState() => _PinSheetState();
}

class _PinSheetState extends State<_PinSheet> {
  final a = TextEditingController(), b = TextEditingController();

  /// The official app's PIN type: a PIN you choose, or a random one the radio picks at every start (PIN 0).
  bool random = false;
  @override
  void dispose() {
    a.dispose();
    b.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final problem = PinCheck.problem(a.text, b.text);
    final weak = a.text.length == 6 ? PinCheck.weakness(a.text) : null;
    Widget field(String key, String label, TextEditingController c) => Padding(
          padding: const EdgeInsets.only(bottom: Gap.m),
          child: TextField(
            key: Key(key),
            controller: c,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 6,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(labelText: label, counterText: ''),
            onChanged: (_) => setState(() {}),
          ),
        );
    return AppSheetScaffold(
      controller: widget.scroll,
      title: 'Bluetooth PIN',
      primaryAction: _primary('Set PIN', random ? () => Navigator.pop(context, '0') : (problem == null ? () => Navigator.pop(context, a.text) : null), key: const Key('pin-save')),
      children: [
        _help(context, 'The 6 digits your phone asks for when it pairs with this radio.'),
        _choice(context, key: const Key('pin-type-fixed'), label: 'A PIN I choose', selected: !random, onTap: () => setState(() => random = false)),
        _choice(context,
            key: const Key('pin-type-random'),
            label: widget.zeroIsDefault ? 'Default PIN (000000)' : 'Random PIN',
            sub: widget.zeroIsDefault ? null : 'The radio picks a new one each time it starts and shows it on its screen. Only for radios with a screen.',
            selected: random,
            onTap: () => setState(() => random = true)),
        if (!random) ...[
        _help(context, 'Write it down. If you forget it you cannot pair a new phone, and the way back is a factory reset.', warn: true, key: const Key('pin-warning')),
        field('pin-a', 'New PIN', a),
        field('pin-b', 'Type it again', b),
        if (a.text.isNotEmpty && b.text.isNotEmpty && problem != null) _help(context, problem, key: const Key('pin-problem'), warn: true),
        if (weak != null) _help(context, weak, key: const Key('pin-weak')),
        ],
        _help(context, 'Then reboot the radio, forget it in $_bluetoothSettings and pair again.'),
      ],
    );
  }
}

// ------------------------------------------------------------------------------------------------ backup

Future<void> showExportBackupSheet(
  BuildContext context, {
  required DeviceSettingsTool tool,
  required Future<void> Function(Uint8List bytes, String name) shareFile,
  required Future<void> Function(String text) copyText,
  required bool identityKnownDisabled,
}) =>
    showAppSheet<void>(
      context,
      detents: const [0.92],
      builder: (ctx, scroll) => _ExportSheet(scroll: scroll, tool: tool, shareFile: shareFile, copyText: copyText, identityKnownDisabled: identityKnownDisabled),
    );

class _ExportSheet extends StatefulWidget {
  final ScrollController scroll;
  final DeviceSettingsTool tool;
  final Future<void> Function(Uint8List, String) shareFile;
  final Future<void> Function(String) copyText;
  final bool identityKnownDisabled;
  const _ExportSheet({required this.scroll, required this.tool, required this.shareFile, required this.copyText, required this.identityKnownDisabled});
  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  final a = TextEditingController(), b = TextEditingController();
  bool locked = false;
  bool withKey = false;
  bool busy = false;
  String? message;
  bool failed = false;
  RadioExport? made;
  bool copied = false;

  @override
  void dispose() {
    a.dispose();
    b.dispose();
    super.dispose();
  }

  String? get problem => RadioBackup.passphraseProblem(a.text) ?? (a.text != b.text ? 'The two passphrases are different.' : null);

  /// The button says it, because a toast would show behind this sheet.
  Future<void> _copy(Uint8List file) async {
    await widget.copyText(utf8.decode(file));
    if (mounted) setState(() => copied = true);
  }

  Future<void> _make() async {
    setState(() {
      busy = true;
      message = null;
    });
    final r = locked ? await widget.tool.exportBackup(a.text) : await widget.tool.exportConfigFile(includeKey: withKey);
    if (!mounted) return;
    setState(() {
      busy = false;
      failed = !r.result.ok;
      message = r.result.message;
      made = r.file == null ? null : r;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    Widget field(String key, String label, TextEditingController c) => Padding(
          padding: const EdgeInsets.only(bottom: Gap.m),
          child: TextField(key: Key(key), controller: c, obscureText: true, decoration: InputDecoration(labelText: label), onChanged: (_) => setState(() {})),
        );
    final disabled = widget.identityKnownDisabled || !widget.tool.available(DeviceFeature.identityKeyExport);
    final file = made;
    return AppSheetScaffold(
      controller: widget.scroll,
      title: 'Export backup',
      primaryAction: file == null
          ? _primary('Create backup', !locked || problem == null ? _make : null, key: const Key('backup-create'), busy: busy)
          : _primary('Share the backup file', () => widget.shareFile(file.file!, file.name), key: const Key('backup-share')),
      secondaryAction: file == null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: Gap.s),
              child: OutlinedButton(
                key: const Key('backup-copy'),
                onPressed: () => _copy(file.file!),
                child: Text(copied ? 'Copied' : 'Copy as text'),
              ),
            ),
      children: [
        _help(context, 'Saves this radio\'s settings, channels and contacts in one file.', key: const Key('backup-explain')),
        if (file == null) ...[
          _choice(context,
              key: const Key('backup-plain'),
              label: 'MeshCore file',
              sub: "MeshCore's file layout. Not locked.",
              selected: !locked,
              onTap: () => setState(() => locked = false)),
          _choice(context,
              key: const Key('backup-locked'),
              label: 'Locked with a passphrase',
              sub: 'Only MeshSonar opens it.',
              selected: locked,
              onTap: () => setState(() => locked = true)),
          const SizedBox(height: Gap.m),
          if (disabled)
            _help(context, 'This radio\'s firmware does not allow exporting its identity key, so the key is not in the file.', key: const Key('backup-no-key'))
          else if (locked)
            _help(context, 'The identity key is in the file. Without the passphrase nobody can open it.', key: const Key('backup-locked-key'))
          else
            AppSwitchTile(
              key: const Key('backup-key'),
              title: 'Include the identity key',
              subtitle: 'Needed to move this radio\'s identity to another radio.',
              value: withKey,
              onChanged: (v) => setState(() => withKey = v),
              switchKey: const Key('backup-key-switch'),
              inset: 0,
            ),
          const SizedBox(height: Gap.m),
          if (locked) ...[
            field('backup-pass-a', 'Passphrase', a),
            field('backup-pass-b', 'Passphrase again', b),
            if (a.text.isNotEmpty && problem != null) _help(context, problem!, key: const Key('backup-problem'), warn: true),
          ],
        ],
        if (!locked)
          _help(
            context,
            withKey && !disabled
                ? 'Keep this file to yourself. Anyone who has it can act as this radio and read its channels.'
                : 'The channel keys are in the file. Anyone who has it can read those channels.',
            key: const Key('backup-warning'),
            warn: withKey && !disabled,
          ),
        if (message != null)
          Text(message!, key: const Key('backup-message'), style: t.textTheme.bodyMedium?.copyWith(color: failed ? t.colorScheme.error : t.colorScheme.onSurface)),
      ],
    );
  }
}

class RestoreChoice {
  final RadioBackupData data;
  final bool settings;
  final bool replaceIdentity;
  final String typed;
  const RestoreChoice(this.data, {required this.settings, required this.replaceIdentity, required this.typed});
}

Future<RestoreChoice?> showImportBackupSheet(
  BuildContext context, {
  required DeviceSettingsTool tool,
  required Future<String?> Function() pasteText,
  required FilePick pick,
}) =>
    showAppSheet<RestoreChoice>(
      context,
      detents: const [0.92],
      builder: (ctx, scroll) => _ImportSheet(scroll: scroll, tool: tool, pasteText: pasteText, pick: pick),
    );

class _ImportSheet extends StatefulWidget {
  final ScrollController scroll;
  final DeviceSettingsTool tool;
  final Future<String?> Function() pasteText;
  final FilePick pick;
  const _ImportSheet({required this.scroll, required this.tool, required this.pasteText, required this.pick});
  @override
  State<_ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends State<_ImportSheet> {
  static const int _maxBytes = 16 * 1024 * 1024;
  final pass = TextEditingController(), typed = TextEditingController();
  bool busy = false;
  String? error;

  /// A backup that asks for its passphrase.
  Uint8List? lockedFile;
  RadioBackupData? data;
  bool settings = true;
  bool replace = false;

  @override
  void dispose() {
    pass.dispose();
    typed.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    try {
      final f = await widget.pick.pickFile(extensions: const ['json']);
      if (f == null || !mounted) return;
      if (f.size > _maxBytes) return setState(() => error = 'That file is too large to be a radio backup.');
      final b = BytesBuilder(copy: false);
      await for (final part in f.openRead()) {
        b.add(part);
      }
      if (mounted) _take(b.takeBytes());
    } on FilePickRefused catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = 'That file could not be read.');
    }
  }

  Future<void> _paste() async {
    final s = await widget.pasteText();
    if (!mounted) return;
    if (s == null || s.trim().isEmpty) return setState(() => error = 'The clipboard is empty. Copy the backup first.');
    _take(Uint8List.fromList(utf8.encode(s.trim())));
  }

  void _take(Uint8List file) => setState(() {
        error = null;
        lockedFile = null;
        try {
          data = widget.tool.openConfigFile(file);
          if (data == null) {
            if (RadioBackup.isLocked(file)) {
              lockedFile = file;
            } else {
              error = 'That is not a radio backup.';
            }
          }
        } on BackupFormatException catch (e) {
          error = 'That backup cannot be used: ${e.message}.';
        }
      });

  Future<void> _open() async {
    setState(() {
      busy = true;
      error = null;
    });
    String? problem;
    RadioBackupData? d;
    try {
      d = await widget.tool.openBackup(lockedFile!, pass.text);
    } on BackupWrongPassphrase {
      problem = 'Wrong passphrase, or the file is damaged.';
    } on BackupFormatException catch (e) {
      problem = 'That is not a radio backup: ${e.message}.';
    } catch (_) {
      problem = 'That backup could not be opened.';
    }
    if (!mounted) return;
    setState(() {
      busy = false;
      error = problem;
      data = d;
    });
  }

  /// "Hilltop, 910.525 MHz, 62.5 kHz, SF7, CR5, 22 dBm, position, contact settings".
  static String _settingsLine(RadioSettingsBackup s) => [
        if (s.name != null) s.name!,
        if (s.params != null) s.params!.label,
        if (s.txDbm != null) '${s.txDbm} dBm',
        if (s.hasPosition) 'position',
        if (s.manualAdd != null || s.autoAdd != null) 'contact settings',
      ].join(', ');

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final d = data;
    final canRestore = d != null && (!replace || TypedConfirm.matches(typed.text, TypedConfirm.replaceIdentity));
    final errorText = error == null
        ? null
        : Padding(padding: const EdgeInsets.only(top: Gap.m), child: Text(error!, key: const Key('import-error'), style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.error)));
    return AppSheetScaffold(
      controller: widget.scroll,
      title: 'Import backup',
      primaryAction: d != null
          ? _primary('Restore to this radio',
              canRestore ? () => Navigator.pop(context, RestoreChoice(d, settings: settings && d.settings != null, replaceIdentity: replace, typed: typed.text)) : null,
              key: const Key('import-restore'), destructive: replace)
          : lockedFile != null
              ? _primary('Open backup', pass.text.isEmpty ? null : _open, key: const Key('import-open'), busy: busy)
              : _primary('Choose a file', _choose, key: const Key('import-file')),
      secondaryAction: d != null || lockedFile != null
          ? null
          : Padding(
              padding: const EdgeInsets.only(top: Gap.s),
              child: OutlinedButton(key: const Key('import-paste'), onPressed: _paste, child: const Text('Paste from clipboard')),
            ),
      children: [
        if (d == null) ...[
          if (lockedFile == null)
            _help(context, 'Opens a backup from MeshSonar or a file in MeshCore\'s layout. You see what is in it before anything changes on the radio.')
          else ...[
            _help(context, 'This backup is locked.'),
            TextField(key: const Key('import-pass'), controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Passphrase'), onChanged: (_) => setState(() {})),
          ],
          ?errorText,
        ] else ...[
          Text(d.radioName.isEmpty ? 'A radio' : d.radioName, key: const Key('import-summary-name'), style: t.textTheme.titleMedium),
          _help(context, '${countOf(d.channels.length, 'channel')}, ${countOf(d.contacts.length, 'contact')}${d.hasIdentity ? ' and the identity key' : ', no identity key'}.${d.skipped > 0 ? ' ${d.skipped} damaged ${d.skipped == 1 ? 'entry was' : 'entries were'} left out.' : ''}', key: const Key('import-summary')),
          _help(context, 'Channels and contacts are added to what the radio already has.'),
          if (d.settings != null)
            AppSwitchTile(
              key: const Key('import-settings'),
              title: 'Also change this radio\'s settings',
              subtitle: _settingsLine(d.settings!),
              value: settings,
              onChanged: (v) => setState(() => settings = v),
              switchKey: const Key('import-settings-switch'),
              inset: 0,
            ),
          if (d.hasIdentity)
            AppSwitchTile(
              key: const Key('import-replace'),
              title: 'Also replace this radio\'s identity',
              subtitle: 'Makes this radio the radio of the backup.',
              value: replace,
              onChanged: (v) => setState(() => replace = v),
              switchKey: const Key('import-replace-switch'),
              inset: 0,
            ),
          if (replace) ...[
            const SizedBox(height: Gap.m),
            _help(context, 'This radio\'s public key changes to the one in the backup. People who have the old key can no longer reach it. Export a backup first if you want to keep it. Reboot after restoring.', warn: true, key: const Key('import-replace-warning')),
            TextField(key: const Key('import-typed'), controller: typed, decoration: InputDecoration(labelText: 'Type ${TypedConfirm.replaceIdentity} to confirm'), onChanged: (_) => setState(() {})),
          ],
        ],
      ],
    );
  }
}

// ------------------------------------------------------------------------------------------------ factory reset

Future<bool> showFactoryResetSheet(BuildContext context, {required String radioName, required int? contacts}) async {
  final r = await showAppSheet<bool>(
    context,
    detents: const [0.92],
    builder: (ctx, scroll) => _ResetSheet(scroll: scroll, radioName: radioName, contacts: contacts),
  );
  return r == true;
}

class _ResetSheet extends StatefulWidget {
  final ScrollController scroll;
  final String radioName;
  final int? contacts;
  const _ResetSheet({required this.scroll, required this.radioName, required this.contacts});
  @override
  State<_ResetSheet> createState() => _ResetSheetState();
}

class _ResetSheetState extends State<_ResetSheet> {
  final typed = TextEditingController();
  @override
  void dispose() {
    typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final lost = <String>[
      'Its identity key. The radio gets a new public key, so others see it as a new node.',
      'Its name, "${widget.radioName}", and every radio setting.',
      widget.contacts == null ? 'Every contact stored on it.' : 'All ${widget.contacts} contacts stored on it.',
      'Every channel, including the Public channel setup.',
      'The Bluetooth bond: forget the radio in $_bluetoothSettings and pair again.',
    ];
    return AppSheetScaffold(
      controller: widget.scroll,
      title: 'Factory reset',
      primaryAction: _primary('Erase this radio', TypedConfirm.matches(typed.text, TypedConfirm.factoryReset) ? () => Navigator.pop(context, true) : null,
          key: const Key('reset-confirm'), destructive: true),
      children: [
        Text('This erases the radio and cannot be undone.', key: const Key('reset-headline'), style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.error)),
        const SizedBox(height: Gap.s),
        Text('What is lost', style: t.textTheme.titleSmall),
        for (final l in lost)
          Padding(
            padding: const EdgeInsets.only(top: Gap.xs),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('•  '), Expanded(child: Text(l, style: t.textTheme.bodyMedium))]),
          ),
        const SizedBox(height: Gap.m),
        _help(context, 'Your messages and drives on this phone stay. If you want to keep this radio\'s identity, close this sheet and use Export backup first.', key: const Key('reset-backup-hint')),
        TextField(key: const Key('reset-typed'), controller: typed, autocorrect: false, textCapitalization: TextCapitalization.characters, decoration: InputDecoration(labelText: 'Type ${TypedConfirm.factoryReset} to confirm'), onChanged: (_) => setState(() {})),
      ],
    );
  }
}

// ------------------------------------------------------------------------------------------------ default region

/// Default region scope (the official app's Network setting): the region every flood of this radio is scoped to unless
/// an app picks another. Returns the name, '' for "no default", or null when cancelled.
Future<String?> showDefaultScopeSheet(BuildContext context, {String? current}) => showAppSheet<String>(
      context,
      detents: const [0.92],
      builder: (ctx, scroll) => _ScopeSheet(scroll: scroll, current: current),
    );

class _ScopeSheet extends StatefulWidget {
  final ScrollController scroll;
  final String? current;
  const _ScopeSheet({required this.scroll, this.current});
  @override
  State<_ScopeSheet> createState() => _ScopeSheetState();
}

class _ScopeSheetState extends State<_ScopeSheet> {
  late final name = TextEditingController(text: widget.current ?? '');

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  static String clean(String v) {
    final t = v.trim();
    return t.startsWith('#') ? t.substring(1) : t;
  }

  @override
  Widget build(BuildContext context) {
    final n = clean(name.text);
    final bytes = utf8.encode(n).length;
    final ok = n.isNotEmpty && bytes <= 30 && !n.contains(' ');
    return AppSheetScaffold(
      controller: widget.scroll,
      title: 'Default region',
      primaryAction: _primary('Set region', ok && n != widget.current ? () => Navigator.pop(context, n) : null, key: const Key('scope-save')),
      children: [
        _help(context, 'Messages your radio floods stay in this region. Repeaters that are not set up for it may not pass them on.'),
        Padding(
          padding: const EdgeInsets.only(bottom: Gap.m),
          child: TextField(
            key: const Key('scope-name'),
            controller: name,
            autocorrect: false,
            decoration: InputDecoration(labelText: 'Region name', prefixText: '#', errorText: n.isNotEmpty && !ok ? 'One word, up to 30 characters' : null),
            onChanged: (_) => setState(() {}),
          ),
        ),
        if (widget.current != null)
          _choice(context,
              key: const Key('scope-clear'),
              label: 'No default region',
              sub: 'Floods go to every region, as on a new radio.',
              selected: false,
              onTap: () => Navigator.pop(context, '')),
      ],
    );
  }
}
