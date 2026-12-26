// Radio: the ONE page for everything stored on the connected radio (app overhaul, Dec 13). It replaces Radio setup,
// Device settings and Compare with region preset, which were three pages reached from eight places that linked to each
// other in a loop.
//
// Layout follows the official MeshCore app's settings page: Public info (name, position, share position), Radio settings
// (frequency, TX power, antenna), Contacts, Security, Device info, then Advanced (folded: repeat mode, hops, telemetry
// access, path hash size, default region, console, what this radio cannot do), restart and erase.
//
//  * Fields you type or slide (name, position, share position, add contacts, frequency, TX power, repeat mode) are a draft.
//    Nothing is sent until the check mark in the top bar is pressed. Save writes only what changed, then reads the radio
//    back: "Saved" means the radio reports it. Leaving with unsaved changes asks first.
//  * Actions that open their own sheet (auto-add types, telemetry, path hash size, PIN, backup, reboot, reset) ask and
//    write right there, each with its own confirm, as in the official app.
//  * A frequency change still needs the loud confirm. A row the firmware cannot do is hidden and listed with its reason under Advanced.
//  * The antenna is part of the radio here: it follows this radio, not the phone.
import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:io';

import 'package:flutter/material.dart' hide Radio;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/model.dart' show Radio;
import '../../core/api.dart' show RadioPreset;
import '../../core/radio_presets.dart';
import '../../platform/file_pick.dart';
import '../../radio/protocol.dart' show TelemetryModes, maxAdvertNameBytesWithPosition, maxNodeNameBytes;
import '../../radio/inbound.dart' show ContactPolicy;
import '../../radio/tools/device_settings.dart';
import '../../radio/tools/radio_setup.dart';
import '../../radio/tools/radio_tools.dart';
import '../../radio/tools/tool_frames.dart' show RadioParamLimits;
import '../../chat/channel_secret.dart' show regionSecret16;
import '../../core/antenna_profile.dart';
import '../../core/units.dart' show Units;
import '../antenna_sheet.dart' show antennaMountInfo;
import '../app.dart' show AppScope;
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_widgets.dart';
import '../design/tokens.dart';
import '../msradio/ms_radio_host.dart' show MsRadioHost;
import '../msradio/ms_radio_page.dart' show MsRadioPage, msOpen;
import '../msradio/ms_sections.dart' show MsSection, msSectionScreen;
import '../theme.dart' show numberStyle;
import '../tools/telemetry_screen.dart';
import '../tools/tool_kit.dart';
import '../tools/tools_host.dart';
import 'device_console_screen.dart';
import 'device_settings_sheets.dart';
import 'inset_list.dart';

final Uri flasherUrl = Uri.parse('https://flasher.meshcore.io');

Future<void> _defaultShare(Uint8List bytes, String name) async {
  final dir = await getTemporaryDirectory();
  final f = File('${dir.path}${Platform.pathSeparator}$name');
  await f.writeAsBytes(bytes, flush: true);
  await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: 'application/json')], subject: 'MeshSonar radio backup'));
  // It can hold the radio's identity key: do not leave it in the temp folder.
  try {
    await f.delete();
  } catch (_) {}
}

Future<String?> _defaultPaste() async => (await Clipboard.getData(Clipboard.kTextPlain))?.text;
Future<void> _defaultCopy(String s) async {
  await Clipboard.setData(ClipboardData(text: s));
}

/// How often the open Radio page re-reads the radio's battery (in front only).
const Duration batteryReadEvery = Duration(seconds: 60);

class RadioPage extends StatelessWidget {
  /// Test seams: where an exported backup goes, where an imported one comes from (clipboard, file), the community preset list.
  final Future<void> Function(Uint8List bytes, String name)? shareFile;
  final Future<String?> Function()? pasteText;
  final Future<void> Function(String text)? copyText;
  final FilePick pick;
  final CommunityPresetSource? communitySource;
  const RadioPage({super.key, this.shareFile, this.pasteText, this.copyText, this.pick = const DeviceFilePick(), this.communitySource});

  @override
  Widget build(BuildContext context) => ToolPage(
        id: 'radio',
        title: 'Radio settings',
        about: 'Name, position, frequency, power, antenna and everything else stored on your radio.',
        builder: (context, host, tools) => _Body(
          host: host,
          tools: tools,
          shareFile: shareFile ?? _defaultShare,
          pasteText: pasteText ?? _defaultPaste,
          copyText: copyText ?? _defaultCopy,
          pick: pick,
          communitySource: communitySource,
        ),
      );
}

class _Body extends StatefulWidget {
  final ToolsHost host;
  final RadioTools tools;
  final Future<void> Function(Uint8List, String) shareFile;
  final Future<String?> Function() pasteText;
  final Future<void> Function(String) copyText;
  final FilePick pick;
  final CommunityPresetSource? communitySource;
  const _Body({required this.host, required this.tools, required this.shareFile, required this.pasteText, required this.copyText, required this.pick, this.communitySource});
  @override
  State<_Body> createState() => _BodyState();
}

/// What the person has typed or slid but not saved yet.
class _Draft {
  String name = '';
  String lat = '', lon = '';
  bool sharePosition = false;
  bool autoAdd = true;
  int tx = 0;
  RadioParams? params;
  bool repeat = false;

  /// The antenna (kept on this phone, per radio): saved with the same check mark as the radio's own settings.
  AntennaMount? antMount;
  bool antGainUnknown = false;
  String antGain = '', antHeight = '';
}

class _BodyState extends State<_Body> with WidgetsBindingObserver {
  DeviceSettingsTool get d => widget.tools.device;
  RadioSetupTool get setup => widget.tools.setup;
  StreamSubscription<void>? _sub;
  Timer? _battery;
  bool _loading = true;
  bool _failed = false;
  bool _saving = false;
  int? _contactCount;
  int? _channelCount;
  bool _contactsAsked = false, _channelsAsked = false; // asked and no answer: say so, never "Counting..." for good
  bool _advanced = false;
  bool _antennaOpen = false;
  final _draft = _Draft();
  final _name = TextEditingController();
  final _lat = TextEditingController();
  final _lon = TextEditingController();
  final _antGain = TextEditingController();
  final _antHeight = TextEditingController();
  late final CommunityPresetSource _source = widget.communitySource ?? HttpCommunityPresetSource();

  @override
  void initState() {
    super.initState();
    _sub = d.changed.listen((_) {
      if (mounted) setState(() {});
    });
    _load();
    WidgetsBinding.instance.addObserver(this);
    _startBatteryTimer();
  }

  void _startBatteryTimer() {
    _battery?.cancel();
    _battery = Timer.periodic(batteryReadEvery, (_) => _readBattery());
  }

  void _readBattery() {
    if (d.available(DeviceFeature.battery) && !widget.host.driveRecording && !d.busy && !_saving) d.refreshBattery();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_battery == null) {
        _readBattery();
        _startBatteryTimer();
      }
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden || state == AppLifecycleState.detached) {
      _battery?.cancel();
      _battery = null;
    }
  }

  /// True while the 60 s battery read is scheduled (tests).
  @visibleForTesting
  bool get batteryTimerRunning => _battery != null;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _sub?.cancel();
    _battery?.cancel();
    for (final c in [_name, _lat, _lon, _antGain, _antHeight]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = false;
      _contactsAsked = _channelsAsked = false;
    });
    final s = await d.read();
    if (s != null) await setup.read();
    if (!mounted) return;
    setState(() {
      _loading = false;
      _failed = s == null || setup.config == null;
      if (!_failed) {
        _fill();
        if (setup.repeatOn) _advanced = true; // a radio that repeats says so without a tap
      }
    });
    if (s != null) {
      final n = await d.contactCount();
      if (mounted) {
        setState(() {
          _contactCount = n ?? _contactCount;
          _contactsAsked = true;
        });
      }
      final ch = await d.channelCount();
      if (mounted) {
        setState(() {
          _channelCount = ch ?? _channelCount;
          _channelsAsked = true;
        });
      }
    }
  }

  /// Puts what the radio reports into the draft (after a read and after every save).
  void _fill() {
    final c = setup.config;
    if (c == null) return;
    _draft
      ..name = c.name
      ..lat = c.lat?.toStringAsFixed(5) ?? ''
      ..lon = c.lon?.toStringAsFixed(5) ?? ''
      ..sharePosition = c.advertSharesPosition
      ..autoAdd = !c.manualAdd
      ..tx = c.txDbm
      ..params = c.params
      ..repeat = setup.repeatOn;
    _name.text = _draft.name;
    _lat.text = _draft.lat;
    _lon.text = _draft.lon;
    final a = _savedAntenna;
    final u = _units;
    _draft
      ..antMount = a == null || a.isUnknown ? null : a.mount
      ..antGainUnknown = a != null && !a.isUnknown && a.gainDbi == null
      ..antGain = a?.gainDbi == null ? '' : formatAntennaNumber(a!.gainDbi!)
      ..antHeight = a?.heightM == null ? '' : u.heightNumber(a!.heightM!);
    _antGain.text = _draft.antGain;
    _antHeight.text = _draft.antHeight;
  }

  String? get _radioKey => setup.config?.publicKeyHex.toLowerCase();
  AntennaProfile? get _savedAntenna {
    final k = _radioKey;
    return k == null ? null : AppScope.maybeOf(context)?.settings.antennaProfiles[k];
  }

  Units get _units => AppScope.maybeOf(context)?.units ?? Units.metric;

  double? get _antGainValue {
    final v = _num(_draft.antGain);
    return v != null && AntennaProfile.validGain(v) ? v : null;
  }

  double? get _antHeightValue {
    final v = _units.parseHeightToM(_draft.antHeight);
    return v != null && AntennaProfile.validHeight(v) ? v : null;
  }

  /// The usual height of each mount, in metres, filled in when the height is empty (as the antenna sheet did).
  static const Map<AntennaMount, double> _usualHeightM = {AntennaMount.handheld: 1.0, AntennaMount.insideCar: 1.0, AntennaMount.roofMagMount: 1.5};

  bool get _antennaChanged {
    if (AppScope.maybeOf(context) == null || _radioKey == null) return false;
    final a = _savedAntenna;
    if (_draft.antMount == null) return false; // nothing picked: nothing to save
    if (a == null || a.isUnknown) return true;
    if (a.mount != _draft.antMount || (a.gainDbi == null) != _draft.antGainUnknown) return true;
    if (!_draft.antGainUnknown && _num(_draft.antGain) != a.gainDbi) return true;
    final h = _antHeightValue;
    return h == null || _units.heightNumber(h) != _units.heightNumber(a.heightM!);
  }

  // ------------------------------------------------------------ draft state

  static double? _num(String s) => double.tryParse(s.trim().replaceAll(',', '.'));

  bool get _nameChanged => setup.config != null && _draft.name.trim() != setup.config!.name;
  bool get _positionChanged {
    final c = setup.config;
    if (c == null) return false;
    if (c.lat == null) return _draft.lat.trim().isNotEmpty || _draft.lon.trim().isNotEmpty;
    return _num(_draft.lat) != double.parse(c.lat!.toStringAsFixed(5)) || _num(_draft.lon) != double.parse(c.lon!.toStringAsFixed(5));
  }

  bool get _shareChanged => setup.config != null && _draft.sharePosition != setup.config!.advertSharesPosition;
  bool get _autoAddChanged => setup.config != null && _draft.autoAdd == setup.config!.manualAdd;
  bool get _txChanged => setup.config != null && _draft.tx != setup.config!.txDbm;
  bool get _paramsChanged => setup.config != null && _draft.params != null && !_draft.params!.matches(setup.config!.params);
  bool get _repeatChanged => setup.hasRepeatMode && _draft.repeat != setup.repeatOn;

  bool get _dirty => _nameChanged || _positionChanged || _shareChanged || _autoAddChanged || _txChanged || _paramsChanged || _repeatChanged || _antennaChanged;

  /// Why the draft cannot be saved, or null.
  String? get _draftProblem {
    if (_nameChanged) {
      final p = RadioSetupTool.nameProblem(_draft.name);
      if (p != null) return p;
    }
    if (_positionChanged) {
      final p = RadioSetupTool.positionProblem(_num(_draft.lat), _num(_draft.lon));
      if (p != null) return p;
    }
    if (_txChanged) {
      final p = setup.txPowerProblem(_draft.tx);
      if (p != null) return p;
    }
    if (_antennaChanged) {
      if (_antHeightValue == null) return 'Enter the antenna height above ground (0 to ${_units.heightNumber(AntennaProfile.maxHeightM)} ${_units.heightUnit}).';
      if (!_draft.antGainUnknown && _antGainValue == null) return 'Enter the antenna gain (-10 to 20 dBi), or turn on Don\u2019t know.';
    }
    if (_draft.repeat && setup.hasRepeatMode && _draft.params != null && !setup.canRepeatAt(_draft.params!.freqKhz)) {
      return 'Repeat mode only works on ${setup.repeatFreqLabel}.';
    }
    return null;
  }

  // ------------------------------------------------------------ save

  Future<void> save() async {
    if (_saving || !_dirty) return;
    final problem = _draftProblem;
    if (problem != null) {
      showAppToast(context, problem, kind: AppToastKind.error);
      return;
    }
    final airwaves = _txChanged || _paramsChanged || _repeatChanged;
    if (airwaves && widget.host.driveRecording) {
      final ok = await showAppAlert(
        context,
        title: 'A drive is recording',
        message: 'Changing the frequency, TX power or repeat mode now splits the survey into parts measured with different settings.',
        confirmLabel: 'Change it anyway',
        dialogKey: const Key('radio-drive-confirm'),
        confirmKey: const Key('radio-drive-ok'),
      );
      if (ok != true || !mounted) return;
    }
    if (_paramsChanged) {
      final c = setup.config!;
      final ok = await showAppSheet<bool>(
        context,
        detents: const [0.92],
        builder: (ctx, scroll) => ConfirmFrequencySheet(controller: scroll, from: c.params, target: _draft.params!, driveRecording: widget.host.driveRecording),
      );
      if (ok != true || !mounted) return;
    } else if (_repeatChanged && _draft.repeat) {
      final ok = await showAppAlert(
        context,
        title: 'Turn on repeat mode?',
        message: 'Your radio will also pass on packets for other radios, like a repeater. It uses more battery and airtime.',
        confirmLabel: 'Turn on',
        dialogKey: const Key('radio-repeat-confirm'),
        confirmKey: const Key('radio-repeat-ok'),
      );
      if (ok != true || !mounted) return;
    }
    if (_shareChanged && _draft.sharePosition) {
      final ok = await showAppAlert(
        context,
        title: 'Share this radio’s position in adverts?',
        message: 'Every advert will carry the position stored on the radio. Anyone with a radio or a map site that hears it can see it. You can turn this off again.',
        confirmLabel: 'Share position',
        dialogKey: const Key('row-location-confirm'),
        confirmKey: const Key('row-location-ok'),
      );
      if (ok != true || !mounted) return;
    }
    // The antenna is kept on this phone: worked out now, before any await, while the page's context is current.
    final app = AppScope.maybeOf(context);
    final radioKey = _radioKey;
    final antenna = _antennaChanged && app != null
        ? AntennaProfile(
            mount: _draft.antMount!,
            gainDbi: _draft.antGainUnknown ? null : _antGainValue,
            heightM: _antHeightValue!,
            updatedAt: app.services.clock().toUtc(),
          )
        : null;
    setState(() => _saving = true);
    final saved = <String>[];
    final failed = <String>[];
    Future<void> step(String what, Future<bool> Function() run) async {
      try {
        (await run()) ? saved.add(what) : failed.add(what);
      } catch (_) {
        failed.add(what);
      }
    }

    // Order: what identifies the radio first, the airwaves last (a frequency change can drop the link).
    if (_nameChanged) await step('name', () async => (await setup.setName(_draft.name)).ok);
    if (_positionChanged) await step('position', () async => (await setup.setPosition(_num(_draft.lat)!, _num(_draft.lon)!)).ok);
    if (_shareChanged) await step('share position', () async => (await d.setShareLocation(_draft.sharePosition)).ok);
    final rules = _autoAddChanged;
    if (rules) await step('add new contacts', () async => (await d.setAskBeforeAdding(!_draft.autoAdd)).ok);
    if (antenna != null && app != null) {
      await step('antenna', () async {
        await app.saveAntennaProfile(antenna, radioKey: radioKey);
        return true;
      });
    }
    if (_txChanged) await step('TX power', () async => (await setup.setTxPower(_draft.tx)).ok);
    if (_paramsChanged || _repeatChanged) {
      final what = _paramsChanged && _repeatChanged ? 'frequency and repeat mode' : (_paramsChanged ? 'frequency' : 'repeat mode');
      await step(what, () async => (await (_paramsChanged ? setup.applyRadioParams(_draft.params!, repeat: _repeatChanged ? _draft.repeat : null) : setup.setRepeat(_draft.repeat))).ok);
    }
    // Read everything back: the page shows the radio's word, not ours.
    await d.read();
    await setup.read();
    if (rules) unawaited(app?.onContactRulesChanged?.call());
    if (!mounted) return;
    setState(() {
      _saving = false;
      _fill();
    });
    final msg = failed.isEmpty
        ? 'Saved on your radio: ${saved.join(', ')}.'
        : saved.isEmpty
            ? 'Not saved: ${failed.join(', ')}. The radio refused or did not answer; the page shows what it reports now.'
            : 'Saved: ${saved.join(', ')}. Not saved: ${failed.join(', ')}. The page shows what the radio reports now.';
    showAppToast(context, msg, kind: failed.isEmpty ? AppToastKind.success : AppToastKind.error);
  }

  Future<void> _confirmLeave() async {
    final ok = await showAppAlert(
      context,
      title: 'Discard your changes?',
      message: 'Nothing you changed on this page has been sent to the radio.',
      confirmLabel: 'Discard',
      destructive: true,
      dialogKey: const Key('radio-discard'),
      confirmKey: const Key('radio-discard-ok'),
    );
    if (ok == true && mounted) {
      setState(_fill);
      Navigator.of(context).pop();
    }
  }

  // ------------------------------------------------------------ helpers

  void _toast(DeviceResult r) {
    if (!mounted) return;
    showAppToast(
      context,
      r.message,
      kind: r.ok ? AppToastKind.success : AppToastKind.error,
      actionLabel: r.ok && d.canUndo ? 'Undo' : null,
      onAction: r.ok && d.canUndo
          ? () async {
              final u = await d.undo();
              _toast(u);
            }
          : null,
    );
  }

  bool _driveBlocks(String what) {
    if (!widget.host.driveRecording) return false;
    showAppToast(context, 'A drive is recording. Stop it before $what, so the survey keeps one radio setup.', kind: AppToastKind.error);
    return true;
  }

  Future<void> _write(Future<DeviceResult> Function() w) async {
    final r = await w();
    _toast(r);
  }

  /// A radio on MeshSonar Firmware updates on its own page. The flasher would put MeshCore's firmware over it.
  Widget _firmwareRow(String? fw) {
    final ms = MsRadioHost.instance.of(context);
    return InsetRow(
      key: const Key('row-firmware'),
      title: 'Firmware',
      subtitle: ms == null ? 'Opens the MeshCore flasher' : null,
      value: fw,
      onTap: ms == null
          ? () => widget.host.openUrl(flasherUrl)
          : () => msOpen(context, (ms.state.paired ? msSectionScreen(MsSection.firmware, ms) : null) ?? MsRadioPage(controller: ms)),
    );
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ToolsHostScope(host: widget.host, child: page)));

  // ------------------------------------------------------------ build

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (_loading) return const Center(child: CircularProgressIndicator(key: Key('device-loading')));
    final s = d.snapshot;
    final c = setup.config;
    if (_failed || s == null || c == null) {
      return ListView(padding: const EdgeInsets.all(Layout.screenMargin), children: [
        const NoteCard('The radio did not report its settings. Check the Bluetooth link and try again. Nothing was changed.', kind: NoteKind.problem, title: 'Could not read the radio'),
        const SizedBox(height: Gap.m),
        FilledButton(key: const Key('device-retry'), onPressed: _load, child: const Text('Try again')),
      ]);
    }
    final info = s.info;
    final batt = s.battery;
    final policy = s.policy;
    final tel = s.telemetry;
    final canAutoAdd = d.available(DeviceFeature.autoAdd) && policy != null && policy.autoAddSupported;
    final fw = s.firmwareVersion ?? (info == null ? null : 'code ${info.firmwareVerCode}');
    final battText = batt == null
        ? null
        : !batt.batteryMeasured
        ? 'No battery meter'
        : '${(batt.batteryMv / 1000).toStringAsFixed(2)} V, about ${estimateBatteryPercent(batt.batteryMv)}%';
    final capacity = info?.maxContacts;
    final hidden = <(String, String)>[
      for (final e in d.unavailable.entries) (_featureLabel(e.key), e.value),
      if (!setup.hasRepeatMode && info != null) ('Repeat mode', 'Needs firmware version code 9 or newer. This radio reports code ${info.firmwareVerCode}.'),
    ];
    final problem = _dirty ? _draftProblem : null;

    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmLeave();
      },
      child: Column(children: [
        Expanded(
          child: RefreshIndicator(
            onRefresh: _dirty ? () async {} : _load,
            child: ListView(
              key: const Key('device-list'),
              padding: const EdgeInsets.only(top: Gap.s, bottom: Layout.sectionGap),
              children: [
                _Header(
                  name: c.name,
                  line: (info?.manufacturer ?? '').isEmpty ? 'Connected' : info!.manufacturer!, // battery and firmware: Device info below
                ),
                _publicInfo(c),
                _radioSettings(c),
                InsetGroup(header: 'Contacts', rows: [
                  AppSwitchTile(
                    key: const Key('row-autoadd-all'),
                    title: 'Add new contacts automatically',
                    value: _draft.autoAdd,
                    onChanged: _saving ? null : (v) => setState(() => _draft.autoAdd = v),
                    switchKey: const Key('row-autoadd-all-switch'),
                  ),
                  if (canAutoAdd && !_draft.autoAdd)
                    InsetRow(key: const Key('row-autoadd'), title: 'Types still added', value: _autoAddSummary(policy), onTap: () => _autoAdd(policy, false)),
                  InsetRow(
                    key: const Key('row-contact-count'),
                    title: 'Contacts',
                    value: _contactCount == null ? (_contactsAsked ? 'Not read' : 'Counting...') : (capacity == null ? '$_contactCount' : '$_contactCount of $capacity'),
                  ),
                ]),
                InsetGroup(header: 'Security', rows: [
                  InsetRow(key: const Key('row-pin'), title: 'Bluetooth PIN', onTap: _pin),
                  InsetRow(key: const Key('row-export'), title: 'Export backup', onTap: _export),
                  InsetRow(key: const Key('row-import'), title: 'Import backup', onTap: _import),
                ]),
                InsetGroup(header: 'Device info', rows: [
                  if (d.available(DeviceFeature.battery) && batt != null)
                    InsetRow(key: const Key('row-battery'), title: 'Battery & storage', value: battText, onTap: () => _batterySheet()),
                  _firmwareRow(fw),
                  InsetRow(key: const Key('row-public-key'), title: 'Public key', value: '${c.publicKeyHex.substring(0, 8)}…', onTap: () => _copyKey(c.publicKeyHex)),
                ]),
                // What almost nobody needs, folded: the page above is what the official app shows first.
                InsetGroup(groupKey: const Key('group-advanced'), rows: [
                  InsetRow(
                    key: const Key('row-advanced'),
                    title: 'Advanced',
                    trailing: Icon(_advanced ? Icons.expand_less : Icons.expand_more, color: t.colorScheme.onSurfaceVariant),
                    onTap: () => setState(() => _advanced = !_advanced),
                  ),
                  if (_advanced) ...[
                    if (setup.hasRepeatMode) _repeatRow(),
                    if (canAutoAdd) InsetRow(key: const Key('row-hops'), title: 'Max hops and full list', onTap: () => _autoAdd(policy, true)),
                    InsetRow(key: const Key('row-telemetry'), title: 'Who can request my telemetry', value: _telemetrySummary(tel), onTap: () => _telemetry(tel)),
                    if (d.available(DeviceFeature.pathHashMode))
                      InsetRow(
                          key: const Key('row-hash'),
                          title: 'Path hash size',
                          value: s.pathHashBytes == null ? null : '${s.pathHashBytes} byte${s.pathHashBytes == 1 ? '' : 's'}',
                          onTap: () => _pathHash(s.pathHashBytes)),
                    if (s.defaultScope != null)
                      InsetRow(
                          key: const Key('row-default-scope'),
                          title: 'Default region',
                          value: s.defaultScope!.name == null ? 'None' : '#${s.defaultScope!.name}',
                          onTap: () => _defaultScope(s.defaultScope!.name)),
                    InsetRow(
                      key: const Key('row-channel-count'),
                      title: 'Channels',
                      value: _channelCount == null ? (_channelsAsked ? 'Not read' : 'Counting...') : (info?.maxChannels == null ? '$_channelCount' : '$_channelCount of ${info!.maxChannels}'),
                    ),
                    if (info?.buildDate != null && info!.buildDate!.isNotEmpty) InsetRow(key: const Key('row-build-date'), title: 'Build date', value: info.buildDate),
                    InsetRow(key: const Key('row-view-telemetry'), title: 'View telemetry', onTap: () => _push(const TelemetryScreen())),
                    if (d.available(DeviceFeature.console)) InsetRow(key: const Key('row-console'), title: 'Console', onTap: () => _push(DeviceConsoleScreen(tool: d))),
                    if (hidden.isNotEmpty)
                      Padding(
                        key: const Key('device-hidden'),
                        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.m, Layout.screenMargin, Gap.s),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text('Not on this radio', style: t.textTheme.bodyLarge),
                          for (final h in hidden)
                            Padding(
                              padding: const EdgeInsets.only(top: Gap.xs),
                              child: Text('${h.$1}. ${h.$2}', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                            ),
                        ]),
                      ),
                  ],
                ]),
                InsetGroup(groupKey: const Key('group-restart'), rows: [
                  InsetRow(key: const Key('row-reboot'), title: 'Reboot radio', chevron: false, onTap: _reboot),
                ]),
                InsetGroup(groupKey: const Key('group-erase'), rows: [
                  InsetRow(key: const Key('row-reset'), title: 'Factory reset', destructive: true, chevron: false, onTap: _reset),
                ]),
              ],
            ),
          ),
        ),
        // The one Save, always in reach at the bottom while something is changed (the check mark in the top bar does the same).
        if (_dirty) _SaveBar(saving: _saving, problem: problem, onSave: save, onDiscard: () => setState(_fill)),
      ]),
    );
  }

  // ------------------------------------------------------------ public info

  Widget _publicInfo(RadioConfig c) {
    final t = Theme.of(context);
    final bytes = utf8.encode(_draft.name.trim()).length;
    final nameProblem = _nameChanged ? RadioSetupTool.nameProblem(_draft.name) : null;
    final cut = RadioSetupTool.nameCutInAdvert(_draft.name) && _draft.sharePosition;
    final posProblem = _positionChanged ? RadioSetupTool.positionProblem(_num(_draft.lat), _num(_draft.lon)) : null;
    return InsetGroup(header: 'Public info', rows: [
      Padding(
        // Room above for the floating label: the group clips its rows, and the label sits half outside the field.
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.m + Gap.xs, Layout.screenMargin, Gap.s),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(
            key: const Key('setup-name-field'),
            controller: _name,
            enabled: !_saving,
            onChanged: (v) => setState(() => _draft.name = v),
            textInputAction: TextInputAction.done,
            decoration: InputDecoration(labelText: 'Name', helperText: bytes > maxNodeNameBytes - 8 ? '$bytes of $maxNodeNameBytes bytes' : null, errorText: nameProblem, errorMaxLines: 3),
          ),
          if (cut)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Text('Adverts that carry a position cut a name longer than $maxAdvertNameBytesWithPosition bytes.', style: t.textTheme.bodySmall),
            ),
          const SizedBox(height: Gap.m),
          _FieldPair(
            TextField(
              key: const Key('setup-lat-field'),
              controller: _lat,
              enabled: !_saving,
              onChanged: (v) => setState(() => _draft.lat = v),
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: const InputDecoration(labelText: 'Latitude'),
            ),
            TextField(
              key: const Key('setup-lon-field'),
              controller: _lon,
              enabled: !_saving,
              onChanged: (v) => setState(() => _draft.lon = v),
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: const InputDecoration(labelText: 'Longitude'),
            ),
          ),
          if (posProblem != null)
            Padding(
              padding: const EdgeInsets.only(top: Gap.xs),
              child: Text(posProblem, key: const Key('setup-position-problem'), style: TextStyle(color: t.colorScheme.error)),
            ),
          const SizedBox(height: Gap.s),
          OutlinedButton.icon(
            key: const Key('setup-position-phone'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(kToolTarget)),
            onPressed: _saving ? null : _usePhone,
            icon: const Icon(Icons.my_location),
            label: const Text('Use my phone’s location'),
          ),
        ]),
      ),
      AppSwitchTile(
        key: const Key('row-location'),
        title: 'Share position in adverts',
        subtitle: _draft.sharePosition ? 'Anyone who hears your radio sees this position.' : null,
        value: _draft.sharePosition,
        onChanged: _saving ? null : (v) => setState(() => _draft.sharePosition = v),
        switchKey: const Key('row-location-switch'),
      ),
      if (d.snapshot?.hasGps ?? false)
        AppSwitchTile(
          key: const Key('row-gps'),
          title: 'Radio GPS',
          subtitle: 'Uses more battery.',
          value: d.snapshot!.gpsOn,
          onChanged: _saving ? null : (v) => _write(() => d.setGps(v)),
          switchKey: const Key('row-gps-switch'),
        ),
    ]);
  }

  Future<void> _usePhone() async {
    final p = await widget.host.phonePosition();
    if (!mounted) return;
    if (p == null) {
      showAppToast(context, 'Your phone did not give a position. Allow location for MeshSonar in Settings, or type the position in.', kind: AppToastKind.error);
      return;
    }
    setState(() {
      _draft.lat = _lat.text = p.lat.toStringAsFixed(5);
      _draft.lon = _lon.text = p.lon.toStringAsFixed(5);
    });
  }

  // ------------------------------------------------------------ radio settings

  Widget _radioSettings(RadioConfig c) {
    final t = Theme.of(context);
    final host = widget.host;
    final preset = host.regionPreset;
    final params = _draft.params ?? c.params;
    final now = Radio(freqMhz: params.freqMhz, bwKhz: params.bwKhz, sf: params.sf, cr: params.cr);
    final cmp = preset == null ? null : compareRegionPreset(now, preset);
    final region = host.regionName ?? 'this region';
    final txMin = RadioParamLimits.txDbmMin.toDouble();
    final txMax = c.maxTxDbm.toDouble().clamp(txMin + 1, 40).toDouble();
    final app = AppScope.maybeOf(context);
    final antennaLocked = host.driveRecording || app == null || _saving;
    return InsetGroup(
      header: 'Radio settings',
      footer: cmp?.allMatch ?? false ? null : 'The frequency must match the repeaters around you.',
      rows: [
        InsetRow(
          key: const Key('row-frequency'),
          title: 'Frequency',
          subtitle: cmp == null
              ? (host.regionPresetUnknown ? 'The $region preset has not loaded yet.' : 'No preset on file for $region.')
              : cmp.allMatch
                  ? 'Matches the $region preset.'
                  : cmp.anyDiffers
                      ? 'Differs from the $region preset in: ${cmp.differing.join(', ')}.'
                      : 'Not enough reported to compare with the $region preset.',
          value: params.label,
          onTap: _saving ? null : () => _pickFrequency(c),
        ),
        Padding(
          key: const Key('row-tx'),
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.xs),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: double.infinity,
              child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: Gap.m, children: [
                Text('TX power', style: t.textTheme.bodyLarge),
                Text('${_draft.tx} dBm', key: const Key('setup-tx-value'), style: numberStyle(context, size: 17)),
              ]),
            ),
            Slider(
              key: const Key('setup-tx-slider'),
              min: txMin,
              max: txMax,
              divisions: (txMax - txMin).round(),
              value: _draft.tx.toDouble().clamp(txMin, txMax),
              label: '${_draft.tx} dBm',
              semanticFormatterCallback: (v) => '${v.round()} dBm',
              onChanged: _saving ? null : (v) => setState(() => _draft.tx = v.round()),
            ),
            Text('Up to ${c.maxTxDbm} dBm on this board. Local rules may allow less.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          ]),
        ),
        _antennaRows(antennaLocked),
      ],
    );
  }

  Widget _repeatRow() => AppSwitchTile(
        key: const Key('row-repeat'),
        title: 'Repeat mode',
        subtitle: 'Passes on packets for other radios. Only on ${setup.repeatFreqLabel}.',
        value: _draft.repeat,
        onChanged: _saving ? null : (v) => setState(() => _draft.repeat = v),
        switchKey: const Key('row-repeat-switch'),
      );

  /// The antenna, right under TX power: how it is mounted, its gain and its height. Kept on this phone for this radio and
  /// used by coverage, the planner (its default for this radio's spot) and drive reports. No sheet, so no keyboard fight.
  Widget _antennaRows(bool locked) {
    final t = Theme.of(context);
    final u = _units;
    final heightProblem = _antennaChanged && _antHeightValue == null;
    final gainProblem = _antennaChanged && !_draft.antGainUnknown && _antGainValue == null;
    // Folded to one row that says what is set; a change that is not saved yet keeps it open.
    final open = _antennaOpen || _antennaChanged;
    final row = InsetRow(
      key: const Key('row-antenna'),
      title: 'Antenna',
      subtitle: AppScope.maybeOf(context) == null
          ? 'Not available here.'
          : widget.host.driveRecording
              ? 'Locked while a drive is recording.'
              : open
                  ? 'Used for coverage and planning. Kept on this phone.'
                  : null,
      value: open ? null : _antennaSummary,
      trailing: Icon(open ? Icons.expand_less : Icons.expand_more, color: t.colorScheme.onSurfaceVariant),
      onTap: () => setState(() => _antennaOpen = !open),
    );
    if (!open) return row;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      row,
      Padding(
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.s),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: Gap.s, runSpacing: Gap.xs, children: [
            for (final m in AntennaMount.values.where((m) => m != AntennaMount.unknown))
              ChoiceChip(
                key: Key('antenna-mount-${m.name}'),
                label: Text(m.label),
                avatar: Icon(antennaMountInfo[m]!.$1, size: 18),
                showCheckmark: false, // it would cover the icon
                selected: _draft.antMount == m,
                onSelected: locked
                    ? null
                    : (_) => setState(() {
                          final auto = _draft.antMount == null ? null : _usualHeightM[_draft.antMount!];
                          final cur = _draft.antHeight.trim();
                          _draft.antMount = m;
                          if (cur.isEmpty || (auto != null && cur == u.heightNumber(auto))) {
                            final h = _usualHeightM[m];
                            _draft.antHeight = _antHeight.text = h == null ? '' : u.heightNumber(h);
                          }
                        }),
              ),
          ]),
          if (_draft.antMount != null) ...[
            const SizedBox(height: Gap.s),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: TextField(
                  key: const Key('antenna-gain-field'),
                  controller: _antGain,
                  enabled: !locked && !_draft.antGainUnknown,
                  onChanged: (v) => setState(() => _draft.antGain = v),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(labelText: 'Gain', suffixText: 'dBi', errorText: gainProblem ? '-10 to 20' : null),
                ),
              ),
              const SizedBox(width: Gap.m),
              Expanded(
                child: TextField(
                  key: const Key('antenna-height-field'),
                  controller: _antHeight,
                  enabled: !locked,
                  onChanged: (v) => setState(() => _draft.antHeight = v),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  textInputAction: TextInputAction.done,
                  decoration: InputDecoration(labelText: 'Height', helperText: 'Above ground', suffixText: u.heightUnit, errorText: heightProblem ? 'Enter a height' : null),
                ),
              ),
            ]),
            SwitchListTile(
              key: const Key('antenna-gain-unknown'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Don\u2019t know the gain'),
              value: _draft.antGainUnknown,
              onChanged: locked ? null : (v) => setState(() => _draft.antGainUnknown = v),
            ),
          ],
        ]),
      ),
    ]);
  }

  /// "Roof mag-mount, 5.8 dBi, 1.5 m", or "Not set".
  String get _antennaSummary {
    final a = _savedAntenna;
    if (a == null || a.isUnknown) return 'Not set';
    return [
      a.mount.label,
      if (a.gainDbi != null) '${formatAntennaNumber(a.gainDbi!)} dBi',
      if (a.heightM != null) '${_units.heightNumber(a.heightM!)} ${_units.heightUnit}',
    ].join(', ');
  }

  Future<void> _pickFrequency(RadioConfig c) async {
    final picked = await showAppSheet<RadioParams>(
      context,
      detents: const [0.92],
      builder: (ctx, scroll) => FrequencySheet(
        controller: scroll,
        current: _draft.params ?? c.params,
        regionPreset: widget.host.regionPreset,
        presetUnknown: widget.host.regionPresetUnknown,
        regionName: widget.host.regionName,
        source: _source,
      ),
    );
    if (picked != null && mounted) setState(() => _draft.params = picked);
  }

  // ------------------------------------------------------------ sheets that write on their own

  static String _featureLabel(DeviceFeature f) => switch (f) {
        DeviceFeature.battery => 'Battery & storage',
        DeviceFeature.pathHashMode => 'Path hash size',
        DeviceFeature.console => 'Console',
        DeviceFeature.identityKeyExport => 'Identity key in backups',
        DeviceFeature.identityKeyImport => 'Restoring an identity key',
        DeviceFeature.autoAdd => 'Choosing which types are added',
      };

  static String _telemetrySummary(TelemetryModes m) {
    if (m.byte == 0) return 'Nobody';
    if (m.base == 2 && m.location == 2 && m.env == 2) return 'Everyone';
    return 'Custom';
  }

  static String _autoAddSummary(ContactPolicy p) {
    final n = [p.autoAddChat, p.autoAddRepeaters, p.autoAddRooms, p.autoAddSensors].where((b) => b).length;
    return n == 0 ? 'None' : (n == 4 ? 'All types' : '$n type${n == 1 ? '' : 's'}');
  }

  Future<void> _copyKey(String hex) async {
    await widget.copyText(hex);
    if (mounted) showAppToast(context, 'Public key copied.', kind: AppToastKind.success);
  }

  Future<void> _batterySheet() async {
    await d.refreshBattery();
    if (!mounted) return;
    final b = d.snapshot?.battery;
    if (b == null) return;
    final used = b.storageUsedKb, total = b.storageTotalKb;
    await showAppSheet<void>(
      context,
      detents: const [0.45],
      builder: (ctx, scroll) => AppSheetScaffold(controller: scroll, title: 'Battery & storage', children: [
        InsetGroup(rows: [
          if (!b.batteryMeasured)
            const InsetRow(key: Key('batt-none'), title: 'Battery', value: 'No meter on this board')
          else
            InsetRow(key: const Key('batt-volts'), title: 'Voltage', value: '${(b.batteryMv / 1000).toStringAsFixed(2)} V'),
          if (b.batteryMeasured) InsetRow(key: const Key('batt-percent'), title: 'Charge', value: 'about ${estimateBatteryPercent(b.batteryMv)}%'),
          if (b.batteryMeasured) InsetRow(
            key: const Key('batt-chemistry'),
            title: 'Battery type',
            value: batteryChemistryLabel(activeBatteryChemistry),
            onTap: () async {
              final app = AppScope.maybeOf(context);
              final pick = await showAppActionSheet<BatteryChemistry>(ctx,
                  title: 'Battery type',
                  message: 'Sets the curve that turns the voltage into a percentage. Most boards use Li-ion or LiPo.',
                  actions: [for (final c in BatteryChemistry.values) AppAction(batteryChemistryLabel(c), c, key: Key('batt-chem-${c.name}'))]);
              if (pick == null) return;
              if (app != null) {
                await app.updateSettings(app.settings.copyWith(lifepo4: pick == BatteryChemistry.lifepo4));
              } else {
                activeBatteryChemistry = pick; // no app around (a test host): this run only
              }
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
          ),
          if (used != null && total != null) InsetRow(key: const Key('batt-storage'), title: 'Radio storage', value: '${(used / 1024).toStringAsFixed(1)} of ${(total / 1024).toStringAsFixed(1)} MB used'),
        ]),
        if (b.batteryMeasured) Text('The percentage is a guess from the voltage; the voltage is what the radio measures.', style: Theme.of(ctx).textTheme.bodySmall),
      ]),
    );
  }

  Future<void> _autoAdd(ContactPolicy policy, bool hops) async {
    final p = await showAutoAddSheet(context, policy, hopsAndOverwrite: hops);
    if (p == null) return;
    await _write(() => d.setAutoAdd(p));
    if (mounted) unawaited(AppScope.maybeOf(context)?.onContactRulesChanged?.call());
  }

  Future<void> _telemetry(TelemetryModes cur) async {
    final m = await showTelemetrySheet(context, cur);
    if (m != null) await _write(() => d.setTelemetryModes(m));
  }

  Future<void> _pathHash(int? cur) async {
    if (_driveBlocks('changing the path hash size')) return;
    final n = await showPathHashSheet(context, cur);
    if (n != null) await _write(() => d.setPathHashSize(n));
  }

  Future<void> _defaultScope(String? current) async {
    if (_driveBlocks('changing the default region')) return;
    final name = await showDefaultScopeSheet(context, current: current);
    if (name == null) return;
    await _write(() => d.setDefaultScope(name.isEmpty ? null : name, name.isEmpty ? null : regionSecret16(name)));
  }

  Future<void> _pin() async {
    if (_driveBlocks('changing the Bluetooth PIN')) return;
    final pin = await showPinSheet(context, zeroIsDefault: d.zeroPinIsDefault);
    if (pin == '0') {
      await _write(d.setRandomPin);
    } else if (pin != null) {
      await _write(() => d.setPin(pin, pin));
    }
  }

  Future<void> _export() async {
    await showExportBackupSheet(context, tool: d, shareFile: widget.shareFile, copyText: widget.copyText, identityKnownDisabled: !d.available(DeviceFeature.identityKeyExport));
  }

  Future<void> _import() async {
    final choice = await showImportBackupSheet(context, tool: d, pasteText: widget.pasteText, pick: widget.pick);
    if (choice == null) return;
    if (choice.replaceIdentity && _driveBlocks('replacing the radio\'s identity') || choice.settings && _driveBlocks('changing the radio\'s settings')) {
      choice.data.wipe();
      return;
    }
    final r = await d.restoreBackup(choice.data, replaceIdentity: choice.replaceIdentity, typed: choice.typed, setup: choice.settings ? setup : null);
    choice.data.wipe();
    _toast(r.result);
    if (mounted) await _load();
    if (mounted && choice.settings) unawaited(AppScope.maybeOf(context)?.onContactRulesChanged?.call());
  }

  Future<void> _reboot() async {
    if (_driveBlocks('restarting the radio')) return;
    final ok = await showAppAlert(
      context,
      title: 'Reboot ${d.snapshot?.config.name ?? 'this radio'}?',
      message: 'Nothing is erased. The radio disconnects while it restarts.',
      confirmLabel: 'Reboot',
      dialogKey: const Key('reboot-confirm'),
      confirmKey: const Key('reboot-confirm-ok'),
    );
    if (ok != true || !mounted) return;
    AppScope.maybeOf(context)?.radioRestarts();
    await _write(d.reboot);
  }

  Future<void> _reset() async {
    if (_driveBlocks('resetting the radio')) return;
    final ok = await showFactoryResetSheet(context, radioName: d.snapshot?.config.name ?? 'this radio', contacts: _contactCount);
    if (!ok) return;
    await _write(() => d.factoryReset(TypedConfirm.factoryReset));
  }
}

/// The bar that holds the one Save while anything on the page is changed.
class _SaveBar extends StatelessWidget {
  final bool saving;
  final String? problem;
  final VoidCallback onSave, onDiscard;
  const _SaveBar({required this.saving, required this.problem, required this.onSave, required this.onDiscard});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Material(
      key: const Key('radio-save-bar'),
      color: t.colorScheme.surfaceContainerHigh,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.s),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(bottom: Gap.xs),
                child: Text(problem!, key: const Key('radio-save-problem'), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.error)),
              ),
            Row(children: [
              TextButton(key: const Key('radio-discard-button'), onPressed: saving ? null : onDiscard, child: const Text('Discard')),
              const SizedBox(width: Gap.s),
              Expanded(
                child: FilledButton.icon(
                  key: const Key('radio-save'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(kToolTarget)),
                  onPressed: saving || problem != null ? null : onSave,
                  icon: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check),
                  label: Text(saving ? 'Saving' : 'Save to radio'),
                ),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String name, line;
  const _Header({required this.name, required this.line});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final c = t.colorScheme;
    return Padding(
      key: const Key('device-header'),
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Layout.sectionGap - 8),
      child: Row(children: [
        Container(
          width: 56,
          height: 56,
          decoration: BoxDecoration(color: c.primary.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(Corners.chip)),
          child: AppSymbolIcon(AppSymbols.antenna, size: 28, color: c.primary),
        ),
        const SizedBox(width: Gap.l),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: t.textTheme.titleLarge),
            Text(line, style: t.textTheme.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
          ]),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- frequency

enum _Choice { region, community, custom }

/// Choose new frequency settings: the region's preset, a MeshCore community preset, or values by hand. Returns the
/// chosen settings into the page's draft; nothing is sent from here.
class FrequencySheet extends StatefulWidget {
  final ScrollController controller;
  final RadioParams current;
  final RadioPreset? regionPreset;

  /// The server has not answered yet, so whether the region has a preset is not known.
  final bool presetUnknown;
  final String? regionName;
  final CommunityPresetSource source;
  const FrequencySheet({super.key, required this.controller, required this.current, required this.regionPreset, this.presetUnknown = false, required this.regionName, required this.source});

  @override
  State<FrequencySheet> createState() => _FrequencySheetState();
}

class _FrequencySheetState extends State<FrequencySheet> {
  late _Choice _choice = widget.regionPreset != null ? _Choice.region : _Choice.custom;
  CommunityPreset? _community;
  List<CommunityPreset>? _list;
  bool _loading = false;
  String? _error;
  late final _freq = TextEditingController(text: widget.current.freqMhz.toStringAsFixed(3));
  late final _bw = TextEditingController(text: widget.current.bwKhz.toStringAsFixed(widget.current.bwKhz % 1 == 0 ? 0 : 1));
  late int _sf = widget.current.sf.clamp(5, 12);
  late int _cr = widget.current.cr.clamp(5, 8);

  @override
  void dispose() {
    _freq.dispose();
    _bw.dispose();
    super.dispose();
  }

  static double? _num(String s) => double.tryParse(s.trim().replaceAll(',', '.'));

  RadioParams? get _target {
    switch (_choice) {
      case _Choice.region:
        final p = widget.regionPreset;
        return p == null ? null : RadioParams.fromMhz(freqMhz: p.freqMhz, bwKhz: p.bwKhz, sf: p.sf, cr: p.cr);
      case _Choice.community:
        final p = _community;
        return p == null ? null : RadioParams.fromMhz(freqMhz: p.freqMhz, bwKhz: p.bwKhz, sf: p.sf, cr: p.cr);
      case _Choice.custom:
        final f = _num(_freq.text), b = _num(_bw.text);
        if (f == null || b == null) return null;
        return RadioParams.fromMhz(freqMhz: f, bwKhz: b, sf: _sf, cr: _cr);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final list = await widget.source.fetch();
      if (!mounted) return;
      setState(() {
        _list = list;
        _loading = false;
        if (list.isEmpty) _error = 'The community list had no usable presets.';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Could not load the community list. Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final preset = widget.regionPreset;
    final target = _target;
    final problems = target?.problems() ?? const <String>[];
    final now = Radio(freqMhz: widget.current.freqMhz, bwKhz: widget.current.bwKhz, sf: widget.current.sf, cr: widget.current.cr);
    return AppSheetScaffold(
      key: const Key('frequency-sheet'),
      controller: widget.controller,
      title: 'Frequency settings',
      primaryAction: FilledButton(
        key: const Key('frequency-use'),
        onPressed: target != null && problems.isEmpty ? () => Navigator.pop(context, target) : null,
        child: const Text('Use these settings'),
      ),
      secondaryAction: TextButton(key: const Key('frequency-cancel'), onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      children: [
        Text('Now: ${widget.current.label}', key: const Key('setup-params-current')),
        const SizedBox(height: Gap.xs),
        Text('Nothing changes on the radio until you press Save to radio.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        RadioGroup<_Choice>(
          groupValue: _choice,
          onChanged: (v) {
            setState(() => _choice = v ?? _choice);
            if (_choice == _Choice.community && _list == null && !_loading) unawaited(_load());
          },
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            RadioListTile<_Choice>(
              key: const Key('setup-choice-region'),
              contentPadding: EdgeInsets.zero,
              value: _Choice.region,
              enabled: preset != null,
              title: Text(preset == null ? 'The region’s preset' : '${widget.regionName ?? 'Region'}: ${preset.name}'),
              subtitle: preset == null
                  ? Text(widget.presetUnknown ? 'Not loaded yet. Check your connection.' : 'Not available for this region.')
                  : Text(RadioParams.fromMhz(freqMhz: preset.freqMhz, bwKhz: preset.bwKhz, sf: preset.sf, cr: preset.cr).label),
            ),
            RadioListTile<_Choice>(
              key: const Key('setup-choice-community'),
              contentPadding: EdgeInsets.zero,
              value: _Choice.community,
              title: const Text('A community preset'),
              subtitle: const Text('MeshCore’s list for every area.'),
            ),
            RadioListTile<_Choice>(
              key: const Key('setup-choice-custom'),
              contentPadding: EdgeInsets.zero,
              value: _Choice.custom,
              title: const Text('Enter the values by hand'),
              subtitle: const Text('For experts. A wrong value means your radio cannot hear the radios around it.'),
            ),
          ]),
        ),
        if (_choice == _Choice.community) _communityPicker(),
        if (_choice == _Choice.custom) _customFields(),
        if (target != null && problems.isEmpty) ...[
          const SizedBox(height: Gap.m),
          _Compare(now: now, target: target),
        ],
        for (final p in problems)
          Padding(padding: const EdgeInsets.only(top: Gap.s), child: Text(p, key: const Key('setup-params-problem'), style: TextStyle(color: t.colorScheme.error))),
      ],
    );
  }

  Widget _communityPicker() {
    final list = _list;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.only(top: Gap.s),
        child: Row(children: [SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)), SizedBox(width: Gap.m), Text('Loading')]),
      );
    }
    if (list == null || list.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: Gap.s),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (_error != null) Padding(padding: const EdgeInsets.only(bottom: Gap.s), child: Text(_error!, key: const Key('setup-community-error'))),
          OutlinedButton.icon(
            key: const Key('setup-community-load'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
            onPressed: _load,
            icon: const Icon(Icons.public),
            label: const Text('Try again'),
          ),
        ]),
      );
    }
    return RadioGroup<CommunityPreset>(
      groupValue: _community,
      onChanged: (v) => setState(() => _community = v),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (final p in list)
          RadioListTile<CommunityPreset>(
            key: Key('setup-community-${p.title}'),
            contentPadding: EdgeInsets.zero,
            value: p,
            title: Text(p.title),
            subtitle: Text(RadioParams.fromMhz(freqMhz: p.freqMhz, bwKhz: p.bwKhz, sf: p.sf, cr: p.cr).label),
          ),
      ]),
    );
  }

  Widget _customFields() => Column(children: [
        _FieldPair(
          TextField(
            key: const Key('setup-freq-field'),
            controller: _freq,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            decoration: const InputDecoration(labelText: 'Frequency (MHz)'),
          ),
          TextField(
            key: const Key('setup-bw-field'),
            controller: _bw,
            onChanged: (_) => setState(() {}),
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
            decoration: const InputDecoration(labelText: 'Bandwidth (kHz)'),
          ),
        ),
        const SizedBox(height: Gap.s),
        _FieldPair(
          DropdownButtonFormField<int>(
            key: const Key('setup-sf-field'),
            initialValue: _sf,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Spreading factor'),
            items: [for (var i = 5; i <= 12; i++) DropdownMenuItem(value: i, child: Text('SF$i'))],
            onChanged: (v) => setState(() => _sf = v ?? _sf),
          ),
          DropdownButtonFormField<int>(
            key: const Key('setup-cr-field'),
            initialValue: _cr,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Coding rate'),
            items: [for (var i = 5; i <= 8; i++) DropdownMenuItem(value: i, child: Text('CR$i'))],
            onChanged: (v) => setState(() => _cr = v ?? _cr),
          ),
        ),
      ]);
}

/// Two short fields side by side; under each other at large text, where their labels were cut off.
class _FieldPair extends StatelessWidget {
  final Widget first, second;
  const _FieldPair(this.first, this.second);

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.textScalerOf(context).scale(10) > 14) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [first, const SizedBox(height: Gap.s), second]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: first),
      const SizedBox(width: Gap.m),
      Expanded(child: second),
    ]);
  }
}

/// Now vs new, field by field.
class _Compare extends StatelessWidget {
  final Radio now;
  final RadioParams target;
  const _Compare({required this.now, required this.target});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    String fmt(double v, int d) => v.toStringAsFixed(v % 1 == 0 ? 0 : d);
    final rows = <(String, String, String)>[
      ('Frequency', '${now.freqMhz?.toStringAsFixed(3) ?? '?'} MHz', '${target.freqMhz.toStringAsFixed(3)} MHz'),
      ('Bandwidth', '${now.bwKhz == null ? '?' : fmt(now.bwKhz!, 1)} kHz', '${fmt(target.bwKhz, 1)} kHz'),
      ('Spreading factor', 'SF${now.sf ?? '?'}', 'SF${target.sf}'),
      ('Coding rate', 'CR${now.cr ?? '?'}', 'CR${target.cr}'),
    ];
    // Large text: each setting on its own line, now and new under it.
    if (MediaQuery.textScalerOf(context).scale(10) > 14) {
      return Column(
        key: const Key('setup-compare'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(r.$1, style: t.textTheme.bodySmall),
                Text(r.$2 == r.$3 ? r.$2 : '${r.$2} to ${r.$3}', style: r.$2 == r.$3 ? null : const TextStyle(fontWeight: FontWeight.w700)),
              ]),
            ),
        ],
      );
    }
    return Table(
      key: const Key('setup-compare'),
      columnWidths: const {0: FlexColumnWidth(3), 1: FlexColumnWidth(3), 2: FlexColumnWidth(3)},
      children: [
        TableRow(children: [
          const SizedBox.shrink(),
          Text('Now', style: t.textTheme.labelMedium),
          Text('New', style: t.textTheme.labelMedium),
        ]),
        for (final r in rows)
          TableRow(children: [
            Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(r.$1, style: t.textTheme.bodySmall)),
            Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(r.$2)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(r.$3, style: r.$2 == r.$3 ? null : const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ]),
      ],
    );
  }
}

/// The loud confirm before a frequency change goes to the radio.
class ConfirmFrequencySheet extends StatefulWidget {
  final ScrollController controller;
  final RadioParams from, target;
  final bool driveRecording;
  const ConfirmFrequencySheet({super.key, required this.controller, required this.from, required this.target, required this.driveRecording});

  @override
  State<ConfirmFrequencySheet> createState() => _ConfirmFrequencySheetState();
}

class _ConfirmFrequencySheetState extends State<ConfirmFrequencySheet> {
  bool _understood = false;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AppSheetScaffold(
      key: const Key('setup-confirm'),
      controller: widget.controller,
      title: 'Change your radio\'s frequency settings?',
      primaryAction: FilledButton(
        key: const Key('setup-confirm-apply'),
        style: FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError),
        onPressed: _understood ? () => Navigator.pop(context, true) : null,
        child: const Text('Apply frequency settings'),
      ),
      secondaryAction: TextButton(key: const Key('setup-confirm-cancel'), onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
      children: [
        Icon(Icons.warning_amber_rounded, color: cs.error, size: 36),
        const SizedBox(height: Gap.s),
        Text('Now:  ${widget.from.label}', key: const Key('setup-confirm-from')),
        Text('New:  ${widget.target.label}', key: const Key('setup-confirm-to'), style: const TextStyle(fontWeight: FontWeight.w700)),
        const SizedBox(height: Gap.m),
        const Text('This happens at once and changes which radios can hear yours.'),
        const SizedBox(height: Gap.s),
        const Text('Radios and repeaters on the old settings will no longer hear it. It may disconnect you from other devices that use this radio.'),
        if (widget.driveRecording) ...[
          const SizedBox(height: Gap.s),
          const Text('A drive is recording: it will contain both settings.', style: TextStyle(fontWeight: FontWeight.w700)),
        ],
        const SizedBox(height: Gap.m),
        CheckboxListTile(
          key: const Key('setup-confirm-understood'),
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          title: const Text('I understand'),
          value: _understood,
          onChanged: (v) => setState(() => _understood = v ?? false),
        ),
      ],
    );
  }
}
