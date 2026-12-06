// "How is this radio's antenna set up?": asked once per radio when it first connects, and opened again from the
// drive screen's antenna chip or Settings → Antenna. Mount, gain (or "Don't know") and height above ground.
import 'package:flutter/material.dart';

import '../core/antenna_profile.dart';
import '../core/model.dart';
import '../core/units.dart';
import 'app.dart';
import 'design/app_surfaces.dart' show showAppSheet;
import 'design/sheet_detents.dart';
import 'design/adaptive_tiles.dart';

/// Opens the antenna sheet for [radioKey] (default: the connected radio), prefilled from its saved profile, or for a
/// radio set up for the first time from the antenna setting of MeshSonar 0.3.x.
///
/// [userInitiated] false is the first-connect auto prompt: the drive guard holds it while a drive is active.
Future<void> showAntennaSheet(BuildContext context, {String? radioKey, bool userInitiated = true}) {
  return showAppSheet<void>(
    context,
    detents: formSheetDetents(context),
    userInitiated: userInitiated,
    builder: (_, controller) => _AntennaSheet(radioKey: radioKey, controller: controller),
  );
}

/// Icon and one-line description of each mount.
const Map<AntennaMount, (IconData, String)> antennaMountInfo = {
  AntennaMount.handheld: (Icons.back_hand_outlined, 'In your hand or pocket'),
  AntennaMount.insideCar: (Icons.directions_car_outlined, 'On the dash or a seat'),
  AntennaMount.roofMagMount: (Icons.settings_input_antenna, 'Magnet antenna on the car roof'),
  AntennaMount.fixedMast: (Icons.cell_tower, 'A mast or pole that stays put'),
};

class _AntennaSheet extends StatefulWidget {
  final String? radioKey;
  final ScrollController controller;
  const _AntennaSheet({this.radioKey, required this.controller});
  @override
  State<_AntennaSheet> createState() => _AntennaSheetState();
}

class _AntennaSheetState extends State<_AntennaSheet> {
  final _gain = TextEditingController();
  final _height = TextEditingController();
  AntennaMount? _mount;
  bool _gainUnknown = false;

  /// The 0.3.x setting this first setup was prefilled from, if any.
  Antenna? _legacy;
  bool _started = false;
  Units _units = Units.metric;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final s = AppScope.read(context);
    _units = s.units;
    final key = widget.radioKey;
    final saved = key == null ? s.antennaProfile : s.settings.antennaProfiles[key];
    if (saved != null && !saved.isUnknown) {
      _mount = saved.mount;
      _gainUnknown = saved.gainDbi == null;
      _gain.text = saved.gainDbi == null ? '' : formatAntennaNumber(saved.gainDbi!);
      _height.text = _units.heightNumber(saved.heightM!);
    } else if (saved != null) {
      // "Don't know" (recorded when a drive started without an answer, round 5 decision 4): the sheet starts empty.
    } else if (s.legacyAntenna case final a?) {
      _legacy = a;
      _gainUnknown = a.gainDbi == null;
      _gain.text = a.gainDbi == null ? '' : formatAntennaNumber(a.gainDbi!);
      _height.text = a.heightM == null ? '' : _units.heightNumber(a.heightM!);
    }
  }

  @override
  void dispose() {
    _gain.dispose();
    _height.dispose();
    super.dispose();
  }

  static double? _number(String text) => double.tryParse(text.trim().replaceAll(',', '.'));

  double? get _gainValue {
    final v = _number(_gain.text);
    return v != null && AntennaProfile.validGain(v) ? v : null;
  }

  double? get _heightValue {
    final v = _units.parseHeightToM(_height.text);
    return v != null && AntennaProfile.validHeight(v) ? v : null;
  }

  bool get _valid => _mount != null && _heightValue != null && (_gainUnknown || _gainValue != null);

  /// Mounts in the order offered: the ones matching the 0.3.x choice first.
  /// "Don't know" is not a mount to pick here: it is what Start records when the sheet was never answered.
  List<AntennaMount> get _mounts {
    final legacy = _legacy;
    final all = AntennaMount.values.where((m) => m != AntennaMount.unknown);
    if (legacy == null) return all.toList();
    return [
      ...all.where((m) => m.wireType == legacy.type),
      ...all.where((m) => m.wireType != legacy.type),
    ];
  }

  /// The usual height of each mount, in metres (the helper text's own figures); a mast has none.
  static const Map<AntennaMount, double> _usualHeightM = {AntennaMount.handheld: 1.0, AntennaMount.insideCar: 1.0, AntennaMount.roofMagMount: 1.5};

  /// The height the sheet last filled in by itself, so picking another mount may replace it but never what the person typed.
  String? _autoHeight;

  /// Picking a mount fills in its usual height when the field is empty (build 76): a first setup is a mount, a gain and
  /// Save, with no typing for the height. The person can still change the number.
  void _pickMount(AntennaMount m) {
    setState(() {
      _mount = m;
      final cur = _height.text.trim();
      if (cur.isEmpty || cur == _autoHeight) {
        final h = _usualHeightM[m];
        _height.text = h == null ? '' : _units.heightNumber(h);
        _autoHeight = h == null ? null : _height.text;
      }
    });
  }

  /// What Save still waits for, one thing at a time.
  String get _missing {
    if (_mount == null) return 'Pick how the antenna is mounted';
    if (_heightValue == null) return 'Enter the height above ground';
    return 'Enter the gain, or turn on Don\'t know';
  }

  Future<void> _save() async {
    final s = AppScope.read(context);
    final nav = Navigator.of(context);
    await s.saveAntennaProfile(
      AntennaProfile(
        mount: _mount!,
        gainDbi: _gainUnknown ? null : _gainValue,
        heightM: _heightValue!,
        updatedAt: s.services.clock().toUtc(),
      ),
      radioKey: widget.radioKey,
    );
    nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final key = widget.radioKey;
    final radio = key == null ? s.selfInfo?.name : s.radioName(key);
    final gainText = _gain.text.trim();
    final heightText = _height.text.trim();
    final legacy = _legacy;
    return Padding(
      key: const Key('antenna-sheet'),
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        controller: widget.controller,
        padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(header: true, child: Text('How is this radio\'s antenna set up?', style: t.textTheme.titleLarge)),
            const SizedBox(height: Gap.xs),
            Text(
              '${radio ?? 'This radio'}: saved with every drive. Change it any time in Settings.',
              style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
            ),
            if (legacy != null) ...[
              const SizedBox(height: Gap.s),
              Text(
                'Before 0.4.0 you chose ${legacy.type == 'external' ? 'External' : 'Internal'}. '
                'Pick the mount that matches.',
                key: const Key('antenna-upgrade-note'),
                style: t.textTheme.bodyMedium,
              ),
            ],
            const SizedBox(height: Gap.m),
            for (final m in _mounts) _mountTile(context, m),
            const SizedBox(height: Gap.m),
            _fieldLabel(t, 'Gain (dBi)'),
            TextField(
              key: const Key('antenna-gain-field'),
              controller: _gain,
              enabled: !_gainUnknown,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: InputDecoration(
                helperText: 'From −10 to 20 dBi. Often printed on the antenna.',
                helperMaxLines: 8,
                errorMaxLines: 3,
                errorText: !_gainUnknown && gainText.isNotEmpty && _gainValue == null ? 'Enter −10 to 20 dBi' : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            AppSwitchListTile(
              key: const Key('antenna-gain-unknown'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Don\'t know'),
              subtitle: const Text('The gain is recorded as unknown.'),
              value: _gainUnknown,
              onChanged: (v) => setState(() => _gainUnknown = v),
            ),
            const SizedBox(height: Gap.s),
            _fieldLabel(t, 'Height above ground (${_units.heightImperial ? 'feet' : 'metres'})'),
            TextField(
              key: const Key('antenna-height-field'),
              controller: _height,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                helperText: _units.heightImperial
                    ? 'Roughly: about 3 ft in a hand or inside a car, 5 ft on a car roof.'
                    : 'Roughly: about 1 m in a hand or inside a car, 1.5 m on a car roof.',
                helperMaxLines: 8,
                errorMaxLines: 3,
                errorText: heightText.isNotEmpty && _heightValue == null ? _units.heightImperial ? 'Enter 0 to 984 feet' : 'Enter 0 to 300 metres' : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: Gap.l),
            FilledButton(
              key: const Key('antenna-save'),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              onPressed: _valid ? _save : null,
              child: const Text('Save antenna'),
            ),
            if (!_valid) ...[
              const SizedBox(height: Gap.xs),
              Text(
                _missing,
                key: const Key('antenna-save-hint'),
                textAlign: TextAlign.center,
                style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// The field's name sits above it and wraps; a floating InputDecoration label would ellipsise at large text sizes.
  Widget _fieldLabel(ThemeData t, String text) =>
      Padding(padding: const EdgeInsets.only(bottom: Gap.xs), child: Text(text, style: t.textTheme.labelLarge));

  Widget _mountTile(BuildContext context, AntennaMount m) {
    final t = Theme.of(context);
    final (icon, about) = antennaMountInfo[m]!;
    final selected = _mount == m;
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.s),
      child: Semantics(
        inMutuallyExclusiveGroup: true,
        checked: selected,
        child: AppListTile(
          key: ValueKey('mount-${m.name}'),
          selected: selected,
          selectedTileColor: t.colorScheme.primaryContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(Corners.chip),
            side: BorderSide(color: selected ? t.colorScheme.primary : t.colorScheme.outlineVariant, width: 1.5),
          ),
          dense: true,
          visualDensity: VisualDensity.compact,
          minTileHeight: 56,
          leading: Icon(icon),
          title: Text(m.label, style: t.textTheme.titleMedium),
          subtitle: Text(about),
          trailing: Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked),
          onTap: () => _pickMount(m),
        ),
      ),
    );
  }
}
