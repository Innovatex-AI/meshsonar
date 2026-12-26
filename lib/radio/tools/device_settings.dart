// Device settings: the writes of the Device settings screen (chat plan 4.14, WP12) that Radio setup does not do, and the
// guard rails for all of them.
//
//  * Every write is: validate on the phone -> send -> READ BACK (fresh SELF_INFO or DEVICE_INFO, never a cached copy) ->
//    compare. "Saved" means the radio reports it. A write that reads back differently is reported, not hidden.
//  * The radio's answers map to ONE error vocabulary ([DeviceErrorKind]). ERR 1 (unsupported) and DISABLED (15) switch the
//    feature OFF for this radio ([unavailable]) and the screen hides the row and lists the reason.
//  * Destructive actions check their typed word HERE as well as in the UI (factory reset: RESET, identity import: REPLACE),
//    so a caller that skipped the UI cannot skip the confirmation.
//  * The identity key lives in memory for the length of one call, is zeroed after, and is never logged or put in a message.
//
// Commands (protocol.dart "device settings"): SET_OTHER_PARAMS 38, SET_PATH_HASH_MODE 61, SET_DEVICE_PIN 37, REBOOT 19,
// FACTORY_RESET 51, EXPORT/IMPORT_PRIVATE_KEY 23/24, RUN_CLI_COMMAND 66, GET_BATT_AND_STORAGE 20, GET/SET_AUTOADD_CONFIG 59/58.
// Layouts are from the firmware source, not from a radio. Pure Dart.
import 'dart:async';
import 'dart:convert' show utf8;
import 'dart:typed_data';

import '../../chat/backup.dart';
import '../../chat/backup_crypto.dart';
import '../../chat/meshcore_config_file.dart';
import '../caps.dart';
import '../command_queue.dart';
import '../inbound.dart' show ContactPolicy, RadioChannel, RadioContact;
import '../meshsonar_fw.dart' show meshSonarFwPattern;
import '../protocol.dart';
import 'radio_setup.dart' show RadioConfig, RadioSetupTool;
import 'tool_state.dart';
import 'tools_radio.dart';

/// Words a person types to confirm what cannot be undone.
abstract final class TypedConfirm {
  static const String factoryReset = 'RESET';
  static const String replaceIdentity = 'REPLACE';

  /// True only for exactly [word] (surrounding spaces ignored, case must match: the point is to slow the hand down).
  static bool matches(String typed, String word) => typed.trim() == word;
}

/// Why a device call did not work, in the radio's terms.
enum DeviceErrorKind {
  /// ERR 1: this firmware does not know the command.
  unsupported,

  /// DISABLED (15): the firmware knows it but was built without it (private key export/import).
  disabled,

  /// ERR 6: the radio refused the value.
  refused,

  /// ERR 5: the radio could not write its storage.
  storage,

  /// ERR 2 / 3 / 4.
  notFound,
  tableFull,
  badState,

  /// No answer within the time limit.
  noAnswer,

  /// The Bluetooth link is down.
  disconnected,

  /// Anything else, including a reply that makes no sense for the command.
  unexpected,

  /// The phone refused before sending (bad value, wrong typed word, no permission).
  invalid,
}

/// Maps a reply frame to an error kind; null when [f] is an OK.
DeviceErrorKind? deviceErrorOf(Frame f) {
  if (f is OkFrame) return null;
  if (f is DisabledFrame) return DeviceErrorKind.disabled;
  if (f is ErrFrame) {
    return switch (f.code) {
      ErrCode.unsupportedCmd => DeviceErrorKind.unsupported,
      ErrCode.notFound => DeviceErrorKind.notFound,
      ErrCode.tableFull => DeviceErrorKind.tableFull,
      ErrCode.badState => DeviceErrorKind.badState,
      ErrCode.fileIoError => DeviceErrorKind.storage,
      ErrCode.illegalArg => DeviceErrorKind.refused,
      _ => DeviceErrorKind.unexpected,
    };
  }
  return DeviceErrorKind.unexpected;
}

/// Plain-language text for an error kind.
String deviceErrorText(DeviceErrorKind k, {String what = 'that'}) => switch (k) {
      DeviceErrorKind.unsupported => 'This radio\'s firmware does not support $what.',
      DeviceErrorKind.disabled => 'This radio\'s firmware was built without $what.',
      DeviceErrorKind.refused => 'The radio refused those values.',
      DeviceErrorKind.storage => 'The radio could not save that to its own storage.',
      DeviceErrorKind.notFound => 'The radio did not find what it was asked for.',
      DeviceErrorKind.tableFull => 'The radio\'s list is full.',
      DeviceErrorKind.badState => 'The radio is busy. Try again in a moment.',
      DeviceErrorKind.noAnswer => 'The radio did not answer. Check what it reports before trying again.',
      DeviceErrorKind.disconnected => 'The radio disconnected.',
      DeviceErrorKind.unexpected => 'The radio gave an unexpected answer.',
      DeviceErrorKind.invalid => 'That value cannot be used.',
    };

/// The features of the Device settings screen that depend on the radio's firmware.
enum DeviceFeature { battery, pathHashMode, console, identityKeyExport, identityKeyImport, autoAdd }

class DeviceResult {
  final bool ok;
  final String message;
  final DeviceErrorKind? error;

  /// The radio reported the new value when asked again.
  final bool verified;
  const DeviceResult.ok(this.message, {this.verified = true})
      : ok = true,
        error = null;
  const DeviceResult.fail(this.message, this.error)
      : ok = false,
        verified = false;
}

/// What the screen shows, as last read.
class DeviceSnapshot {
  final RadioConfig config;
  final DeviceInfoFrame? info;
  final BattAndStorageFrame? battery;
  final ContactPolicy? policy;

  /// The radio's sensor settings (CMD_GET_CUSTOM_VARS): only what its board has, e.g. {gps: 1, gps_interval: 900}. Null when
  /// it did not answer.
  final Map<String, String>? customVars;

  /// The radio's default region scope (CMD_GET_DEFAULT_FLOOD_SCOPE). Null when the firmware has none to report; a frame
  /// with a null name = no default.
  final DefaultFloodScopeFrame? defaultScope;
  const DeviceSnapshot({required this.config, this.info, this.battery, this.policy, this.customVars, this.defaultScope});

  /// This snapshot with the parts that were read again; everything else is kept.
  DeviceSnapshot copyWith({RadioConfig? config, DeviceInfoFrame? info, BattAndStorageFrame? battery, ContactPolicy? policy}) => DeviceSnapshot(
        config: config ?? this.config,
        info: info ?? this.info,
        battery: battery ?? this.battery,
        policy: policy ?? this.policy,
        customVars: customVars,
        defaultScope: defaultScope,
      );

  /// The board has a GPS the companion firmware can switch (ENV_INCLUDE_GPS boards report "gps").
  bool get hasGps => customVars?.containsKey('gps') ?? false;
  bool get gpsOn => customVars?['gps'] == '1';

  TelemetryModes get telemetry => TelemetryModes.fromByte(config.telemetryModes);
  String? get firmwareVersion => info?.firmwareVersion;

  /// The radio's path hash size, 1, 2 or 3 bytes (mode 0-2). Null when unknown, or for the reserved mode 3: MeshCore has no
  /// 4-byte path hash, so that is never shown as one.
  int? get pathHashBytes => switch (info?.pathHashMode) { final int m when m >= 0 && m <= 2 => m + 1, _ => null };
}

/// The radio's cell type, for the charge estimate (Settings > Radio > the radio > Battery & storage). App-wide, set by
/// AppState from the settings, like `activeTimeZone`.
enum BatteryChemistry { liIon, lifepo4 }

BatteryChemistry activeBatteryChemistry = BatteryChemistry.liIon;

String batteryChemistryLabel(BatteryChemistry c) => switch (c) { BatteryChemistry.liIon => 'Li-ion / LiPo', BatteryChemistry.lifepo4 => 'LiFePO4' };

/// Rough charge from a single cell's resting voltage: the Li-ion / LiPo curve, or the much flatter LiFePO4 one. An
/// ESTIMATE (the curve differs per cell and under load), so the screen always shows the voltage next to it and calls the
/// percentage estimated.
int estimateBatteryPercent(int millivolts, {BatteryChemistry? chemistry}) {
  final curve = switch (chemistry ?? activeBatteryChemistry) {
    BatteryChemistry.liIon => const <(int, int)>[(3300, 0), (3500, 5), (3600, 15), (3700, 30), (3800, 50), (3900, 70), (4000, 82), (4100, 92), (4200, 100)],
    BatteryChemistry.lifepo4 => const <(int, int)>[(2500, 0), (3000, 10), (3200, 20), (3220, 30), (3250, 40), (3260, 50), (3270, 60), (3300, 70), (3320, 80), (3350, 90), (3400, 100)],
  };
  if (millivolts <= curve.first.$1) return 0;
  if (millivolts >= curve.last.$1) return 100;
  for (var i = 1; i < curve.length; i++) {
    final (v1, p1) = curve[i];
    if (millivolts <= v1) {
      final (v0, p0) = curve[i - 1];
      return (p0 + (p1 - p0) * (millivolts - v0) / (v1 - v0)).round();
    }
  }
  return 100;
}

/// PIN rules. The radio takes exactly 6 digits (or 0 for a random PIN at each boot, which this app does not offer: a PIN
/// nobody knows is a locked-out phone).
abstract final class PinCheck {
  /// A reason the PIN cannot be used, or null. [confirm] is the second typing.
  static String? problem(String pin, String confirm) {
    if (!RegExp(r'^\d{6}$').hasMatch(pin)) return 'A PIN is exactly 6 digits.';
    if (pin.startsWith('0')) return 'The first digit cannot be 0 (the radio reads the PIN as a number).';
    if (pin != confirm) return 'The two PINs are different.';
    return null;
  }

  /// A gentle warning for a PIN everybody tries first; the PIN is still allowed.
  static String? weakness(String pin) {
    if (pin == '123456' || pin == '654321' || pin == '111111' || pin == '121212') return 'That is one of the first PINs anyone tries.';
    if (RegExp(r'^(\d)\1{5}$').hasMatch(pin)) return 'That is one digit repeated.';
    return null;
  }
}

/// Local-CLI lines this app will not send. They are the console's irreversible or secret-revealing commands: reboot and
/// factory reset have their own rows with a typed confirmation, the key never leaves except through Export backup.
String? blockedCliReason(String line) {
  final t = line.trim().toLowerCase();
  if (t.isEmpty) return 'Type a command.';
  bool starts(String w) => t == w || t.startsWith('$w ');
  if (t.contains('prv.key')) return 'The identity key is never shown in the console. Use Export backup.';
  if (starts('get wifi.pwd')) return 'The Wi-Fi password is never shown in the console.';
  if (starts('reboot') || starts('clkreboot')) return 'Use Reboot radio, which asks first.';
  if (starts('erase') || starts('factory') || starts('format')) return 'Use Factory reset, which shows what is lost and asks you to type RESET.';
  if (starts('start') && t.contains('ota')) return 'Updating firmware happens at flasher.meshcore.io, not here.';
  if (starts('poweroff') || starts('shutdown')) return 'Powering the radio off from the app can strand it somewhere you cannot reach.';
  if (utf8.encode(t).length > maxCliCommandBytes) return 'That line is too long (limit $maxCliCommandBytes bytes).';
  return null;
}

/// What a backup restore did.
class RestoreReport {
  bool identityReplaced = false;
  int channels = 0;
  int contacts = 0;
  int contactsTableFull = 0;

  /// Channels that found no free slot.
  int channelsFull = 0;
  int failed = 0;

  /// The settings were written, except [settingsRefused].
  bool settings = false;
  final List<String> settingsRefused = [];
  bool get needsReboot => identityReplaced;
}

/// "1 channel", "3 channels".
String countOf(int n, String thing) => '$n $thing${n == 1 ? '' : 's'}';

/// A backup made from the radio, or why there is none ([file] null).
class RadioExport {
  final Uint8List? file;

  /// The file name MeshCore's own app gives it.
  final String name;
  final bool identityIncluded;
  final DeviceResult result;
  const RadioExport({required this.file, required this.name, required this.identityIncluded, required this.result});
  const RadioExport.failed(this.result)
      : file = null,
        name = '',
        identityIncluded = false;
}

class DeviceSettingsTool with ToolChanges {
  final ToolsRadio radio;
  final int backupIterations;
  final bool backupUseIsolate;
  final DateTime Function() _clock;
  DeviceSnapshot? _snapshot;
  final Map<DeviceFeature, String> _unavailable = {};
  String? _undoLabel;
  Future<DeviceResult> Function()? _undo;
  bool _busy = false;

  DeviceSettingsTool(this.radio, {this.backupIterations = BackupCrypto.defaultIterations, this.backupUseIsolate = true, DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  DeviceSnapshot? get snapshot => _snapshot;
  bool get busy => _busy;
  String? get undoLabel => _undoLabel;
  bool get canUndo => _undo != null;

  /// Features this radio cannot do and why, for the "Not available on this radio" list. Rows for these are hidden.
  Map<DeviceFeature, String> get unavailable => Map.unmodifiable(_unavailable);
  bool available(DeviceFeature f) => !_unavailable.containsKey(f);

  RadioCaps get caps {
    final di = _snapshot?.info;
    return di == null ? RadioCaps.baseline : RadioCaps.fromDeviceInfo(di);
  }

  void _markUnavailable(DeviceFeature f, String reason) {
    _unavailable[f] = reason;
    notifyChanged();
  }

  // ------------------------------------------------------------ read

  /// Reads everything the screen shows. Null when the radio does not report its settings. Feature gates come from the
  /// firmware version first and from the radio's own refusal after.
  Future<DeviceSnapshot?> read() async {
    final si = await radio.readSelfInfo();
    if (si == null) return null;
    final info = await _readInfo();
    final battery = await _readBattery();
    final policy = await _readPolicy();
    final vars = await _readSmall(encodeGetCustomVars());
    final scope = await _readSmall(encodeGetDefaultFloodScope());
    _snapshot = DeviceSnapshot(
      config: RadioConfig.fromFrame(si),
      info: info,
      battery: battery,
      policy: policy,
      customVars: vars is CustomVarsFrame ? vars.vars : null,
      defaultScope: scope is DefaultFloodScopeFrame ? scope : null,
    );
    _applyFirmwareGates();
    notifyChanged();
    return _snapshot;
  }

  void _applyFirmwareGates() {
    final info = _snapshot?.info;
    final c = caps;
    if (info != null && !c.hasPathHashMode) {
      _unavailable[DeviceFeature.pathHashMode] = 'Needs firmware with path hash sizes (version code ${FwCode.pathHashMode} or newer). This radio reports code ${info.firmwareVerCode}.';
    } else if (info != null) {
      _unavailable.remove(DeviceFeature.pathHashMode);
    }
    if (info != null && !c.hasLocalCli) {
      final v = c.fwVersion;
      _unavailable[DeviceFeature.console] =
          'Needs firmware ${localCliMinVersion.$1}.${localCliMinVersion.$2} or newer. This radio runs ${v == null ? 'an unknown version' : '${v.$1}.${v.$2}'}.';
    } else if (info != null) {
      // stays available unless the radio itself refuses (ERR 1) on first use
      if (_unavailable[DeviceFeature.console]?.startsWith('Needs firmware') ?? false) _unavailable.remove(DeviceFeature.console);
    }
  }

  /// One read that older firmware may refuse (ERR) or not know: anything but an answer is null, never an error.
  Future<Frame?> _readSmall(Uint8List cmd) async {
    if (!radio.isConnected) return null;
    try {
      return await radio.send(cmd, priority: CommandPriority.admin);
    } on TimeoutException {
      return null;
    } on StateError {
      return null;
    }
  }

  /// Radio GPS on or off (the official app's switch): CMD_SET_CUSTOM_VAR "gps:1" / "gps:0". The firmware also saves it, so
  /// it survives a reboot. Only for boards that report a GPS.
  Future<DeviceResult> setGps(bool on) => _exclusive(() async {
        final s = await _send(encodeSetCustomVar('gps', on ? '1' : '0'));
        if (s.failure != null) return s.failure!;
        final k = deviceErrorOf(s.frame!);
        if (k != null) return DeviceResult.fail(deviceErrorText(k, what: 'the GPS'), k);
        await read();
        return DeviceResult.ok(on ? 'The radio\u2019s GPS is on.' : 'The radio\u2019s GPS is off.');
      });

  /// The radio's default region scope: every flood it sends is scoped to [name] unless an app picks another one. Null
  /// clears it (floods go to every region). [key16] is the region's key (the hashtag key of its name, as MeshCore's
  /// region map derives it).
  Future<DeviceResult> setDefaultScope(String? name, Uint8List? key16) => _exclusive(() async {
        final Uint8List cmd;
        try {
          cmd = encodeSetDefaultFloodScope(name, key16);
        } on ArgumentError {
          return DeviceResult.fail('A region name is 1 to 30 characters.', DeviceErrorKind.invalid);
        }
        final s = await _send(cmd);
        if (s.failure != null) return s.failure!;
        final k = deviceErrorOf(s.frame!);
        if (k != null) return DeviceResult.fail(deviceErrorText(k, what: 'a default region'), k);
        await read();
        return DeviceResult.ok(name == null ? 'No default region: floods go everywhere.' : 'Default region set to $name.');
      });

  Future<DeviceInfoFrame?> _readInfo() async {
    try {
      final f = await radio.send(encodeDeviceQuery(), priority: CommandPriority.admin);
      return f is DeviceInfoFrame ? f : null;
    } on TimeoutException {
      return null;
    } on StateError {
      return null;
    }
  }

  Future<BattAndStorageFrame?> _readBattery() async {
    if (!available(DeviceFeature.battery)) return null;
    try {
      final f = await radio.send(encodeGetBattAndStorage(), priority: CommandPriority.admin);
      if (f is BattAndStorageFrame) return f;
      final k = deviceErrorOf(f);
      if (k == DeviceErrorKind.unsupported) _unavailable[DeviceFeature.battery] = 'This radio\'s firmware does not report battery and storage.';
      return null;
    } on TimeoutException {
      return null;
    } on StateError {
      return null;
    }
  }

  /// Battery and storage again (the screen refreshes it on a timer while open).
  Future<BattAndStorageFrame?> refreshBattery() async {
    final b = await _readBattery();
    final s = _snapshot;
    if (b != null && s != null) {
      _snapshot = s.copyWith(battery: b);
      notifyChanged();
    }
    return b;
  }

  Future<ContactPolicy?> _readPolicy() async {
    if (!available(DeviceFeature.autoAdd)) return null;
    try {
      final si = await radio.readSelfInfo();
      if (si == null) return null;
      final f = await radio.send(encodeGetAutoAddConfig(), priority: CommandPriority.admin);
      if (f is AutoAddConfigFrame) return _policyOf(si.asksBeforeAdding, f.config, f.maxHops, true);
      if (deviceErrorOf(f) == DeviceErrorKind.unsupported) {
        _unavailable[DeviceFeature.autoAdd] = 'This radio\'s firmware cannot choose which node types it adds by itself.';
        return ContactPolicy(askBeforeAdding: si.asksBeforeAdding, autoAddSupported: false);
      }
      return null;
    } on TimeoutException {
      return null;
    } on StateError {
      return null;
    }
  }

  static ContactPolicy _policyOf(bool ask, int cfg, int hops, bool supported) => ContactPolicy(
        askBeforeAdding: ask,
        autoAddSupported: supported,
        autoAddChat: cfg & AutoAddFlags.chat != 0,
        autoAddRepeaters: cfg & AutoAddFlags.repeater != 0,
        autoAddRooms: cfg & AutoAddFlags.room != 0,
        autoAddSensors: cfg & AutoAddFlags.sensor != 0,
        overwriteOldest: cfg & AutoAddFlags.overwriteOldest != 0,
        maxHops: hops,
      );

  /// How many contacts the radio holds. A full GET_CONTACTS, so the screen asks once, after the first paint.
  Future<int?> contactCount() async {
    try {
      return (await radio.contacts()).length;
    } catch (_) {
      return null;
    }
  }

  /// How many channel slots hold a channel. Reads every slot, so the screen asks once, after the first paint.
  Future<int?> channelCount() async {
    try {
      return (await radio.channels()).where((c) => !c.isEmpty).length;
    } catch (_) {
      return null;
    }
  }

  // ------------------------------------------------------------ guarded send

  Future<({Frame? frame, DeviceResult? failure})> _send(Uint8List frame) async {
    if (!radio.isConnected) return (frame: null, failure: DeviceResult.fail(deviceErrorText(DeviceErrorKind.disconnected), DeviceErrorKind.disconnected));
    try {
      return (frame: await radio.send(frame, priority: CommandPriority.admin), failure: null);
    } on TimeoutException {
      return (frame: null, failure: DeviceResult.fail(deviceErrorText(DeviceErrorKind.noAnswer), DeviceErrorKind.noAnswer));
    } on StateError {
      return (frame: null, failure: DeviceResult.fail(deviceErrorText(DeviceErrorKind.disconnected), DeviceErrorKind.disconnected));
    }
  }

  Future<T> _exclusive<T>(Future<T> Function() body) async {
    _busy = true;
    notifyChanged();
    try {
      return await body();
    } finally {
      _busy = false;
      notifyChanged();
    }
  }

  // ------------------------------------------------------------ SET_OTHER_PARAMS (flags, telemetry sharing)

  /// Writes the four SET_OTHER_PARAMS fields from a FRESH SELF_INFO with [change] applied, reads back, compares. [restore]
  /// puts only this setting back to what the first frame held, on top of what the radio holds at that later moment: the
  /// undo must not drag the other three back with it.
  Future<DeviceResult> _setOther({
    required String what,
    required ({int manual, int tel, int policy, int acks}) Function(SelfInfoFrame fresh) change,
    required ({int manual, int tel, int policy, int acks}) Function(SelfInfoFrame fresh, SelfInfoFrame before) restore,
    bool allowUndo = true,
  }) =>
      _exclusive(() async {
        final fresh = await radio.readSelfInfo();
        if (fresh == null) return DeviceResult.fail('Could not read the radio first. Nothing was changed.', DeviceErrorKind.noAnswer);
        final want = change(fresh);
        final s = await _send(encodeSetOtherParams(manualAdd: want.manual, telemetryModes: want.tel, advertLocPolicy: want.policy, multiAcks: want.acks));
        if (s.failure != null) return s.failure!;
        final k = deviceErrorOf(s.frame!);
        if (k != null) return DeviceResult.fail(deviceErrorText(k, what: what), k);
        final after = await radio.readSelfInfo();
        if (after == null) return const DeviceResult.ok('The radio accepted the change but did not report back, so it could not be checked.', verified: false);
        _snapshot = _snapshot?.copyWith(config: RadioConfig.fromFrame(after));
        if (after.manualAdd != want.manual || after.telemetryModes != want.tel || after.advertLocPolicy != want.policy || after.multiAcks != want.acks) {
          notifyChanged();
          return DeviceResult.fail('The radio accepted the change, but it reads back differently. Check $what before relying on it.', DeviceErrorKind.unexpected);
        }
        if (allowUndo) {
          _undoLabel = what;
          _undo = () => _setOther(what: what, change: (now) => restore(now, fresh), restore: restore, allowUndo: false);
        }
        return DeviceResult.ok('Saved: the radio reports the new $what.');
      });

  Future<DeviceResult> setTelemetryModes(TelemetryModes m) {
    if (!m.valid) return Future.value(DeviceResult.fail('Unknown sharing choice.', DeviceErrorKind.invalid));
    return _setOther(
      what: 'telemetry sharing',
      change: (f) => (manual: f.manualAdd, tel: m.byte, policy: f.advertLocPolicy, acks: f.multiAcks),
      restore: (f, was) => (manual: f.manualAdd, tel: was.telemetryModes, policy: f.advertLocPolicy, acks: f.multiAcks),
    );
  }

  /// "Direct message acks" (multi_acks: 1 or 2).
  Future<DeviceResult> setMultiAcks(bool on) => _setOther(
        what: 'extra acknowledgements',
        change: (f) => (manual: f.manualAdd, tel: f.telemetryModes, policy: f.advertLocPolicy, acks: on ? 1 : 0),
        restore: (f, was) => (manual: f.manualAdd, tel: f.telemetryModes, policy: f.advertLocPolicy, acks: was.multiAcks),
      );

  /// "Add new contacts myself": manual_add bit 0 (the other bits are kept).
  Future<DeviceResult> setAskBeforeAdding(bool on) => _setOther(
        what: 'contact adding',
        change: (f) => (manual: on ? (f.manualAdd | 1) : (f.manualAdd & ~1), tel: f.telemetryModes, policy: f.advertLocPolicy, acks: f.multiAcks),
        restore: (f, was) => (manual: (f.manualAdd & ~1) | (was.manualAdd & 1), tel: f.telemetryModes, policy: f.advertLocPolicy, acks: f.multiAcks),
      );

  /// "Share location in adverts": 0 = no, 1 = yes. A radio already sharing another way (policy 2) keeps its own policy.
  Future<DeviceResult> setShareLocation(bool on) => _setOther(
        what: 'location sharing in adverts',
        change: (f) => (manual: f.manualAdd, tel: f.telemetryModes, policy: on ? (f.advertLocPolicy == 0 ? 1 : f.advertLocPolicy) : 0, acks: f.multiAcks),
        restore: (f, was) => (manual: f.manualAdd, tel: f.telemetryModes, policy: was.advertLocPolicy, acks: f.multiAcks),
      );

  // ------------------------------------------------------------ auto-add

  static int _cfgOf(ContactPolicy p) =>
      (p.overwriteOldest ? AutoAddFlags.overwriteOldest : 0) |
      (p.autoAddChat ? AutoAddFlags.chat : 0) |
      (p.autoAddRepeaters ? AutoAddFlags.repeater : 0) |
      (p.autoAddRooms ? AutoAddFlags.room : 0) |
      (p.autoAddSensors ? AutoAddFlags.sensor : 0);

  /// Writes the per-type auto-add switches, overwrite-oldest and max hops, then reads the config back. The radio is read
  /// first and only what [p] changes from the page's copy is changed; bits this app does not know are kept.
  Future<DeviceResult> setAutoAdd(ContactPolicy p) {
    if (!available(DeviceFeature.autoAdd)) return Future.value(DeviceResult.fail(deviceErrorText(DeviceErrorKind.unsupported, what: 'choosing node types'), DeviceErrorKind.unsupported));
    if (p.maxHops < 0 || p.maxHops > 64) return Future.value(DeviceResult.fail('Max hops is 0 to 64.', DeviceErrorKind.invalid));
    return _exclusive(() async {
      final r = await _send(encodeGetAutoAddConfig());
      if (r.failure != null) return r.failure!;
      final now = r.frame;
      if (now is! AutoAddConfigFrame) {
        final k = deviceErrorOf(now!) ?? DeviceErrorKind.unexpected;
        if (k == DeviceErrorKind.unsupported) _markUnavailable(DeviceFeature.autoAdd, 'This radio\'s firmware cannot choose which node types it adds by itself.');
        return DeviceResult.fail(deviceErrorText(k, what: 'choosing node types'), k);
      }
      final shown = _snapshot?.policy;
      final changed = shown == null ? _cfgOf(p) ^ (now.config & 0x1F) : _cfgOf(p) ^ _cfgOf(shown);
      final cfg = (now.config & ~changed) | (_cfgOf(p) & changed);
      final hops = shown == null || p.maxHops != shown.maxHops ? p.maxHops : now.maxHops;
      final s = await _send(encodeSetAutoAddConfig(cfg, maxHops: hops));
      if (s.failure != null) return s.failure!;
      final k = deviceErrorOf(s.frame!);
      if (k != null) {
        if (k == DeviceErrorKind.unsupported) _markUnavailable(DeviceFeature.autoAdd, 'This radio\'s firmware cannot choose which node types it adds by itself.');
        return DeviceResult.fail(deviceErrorText(k, what: 'choosing node types'), k);
      }
      final g = await _send(encodeGetAutoAddConfig());
      final f = g.frame;
      if (f is! AutoAddConfigFrame) return const DeviceResult.ok('The radio accepted the change but did not report back, so it could not be checked.', verified: false);
      final ok = f.config == cfg && f.maxHops == hops;
      final s0 = _snapshot;
      if (s0 != null) {
        _snapshot = s0.copyWith(policy: _policyOf(s0.config.manualAdd, f.config, f.maxHops, true));
      }
      if (!ok) return DeviceResult.fail('The radio accepted the change, but it reads back differently.', DeviceErrorKind.unexpected);
      if (shown != null) {
        _undoLabel = 'node types';
        final was = _policyOf(shown.askBeforeAdding, now.config, now.maxHops, true);
        _undo = () => setAutoAdd(was).then((r) {
              _undo = null;
              _undoLabel = null;
              return r;
            });
      }
      return const DeviceResult.ok('Saved: the radio reports the new node-type settings.');
    });
  }

  // ------------------------------------------------------------ path hash size

  /// SET_PATH_HASH_MODE. [bytes] is the hash size per hop, 1 to 3. Read back from DEVICE_INFO.
  Future<DeviceResult> setPathHashSize(int bytes) {
    if (!available(DeviceFeature.pathHashMode)) {
      return Future.value(DeviceResult.fail(_unavailable[DeviceFeature.pathHashMode] ?? deviceErrorText(DeviceErrorKind.unsupported, what: 'path hash sizes'), DeviceErrorKind.unsupported));
    }
    if (bytes < 1 || bytes > 3) return Future.value(DeviceResult.fail('A path hash is 1, 2 or 3 bytes.', DeviceErrorKind.invalid));
    return _exclusive(() async {
      final before = _snapshot?.pathHashBytes;
      final s = await _send(encodeSetPathHashMode(bytes - 1));
      if (s.failure != null) return s.failure!;
      final k = deviceErrorOf(s.frame!);
      if (k != null) {
        if (k == DeviceErrorKind.unsupported) _markUnavailable(DeviceFeature.pathHashMode, 'This radio\'s firmware refused the path hash command.');
        return DeviceResult.fail(deviceErrorText(k, what: 'path hash sizes'), k);
      }
      final info = await _readInfo();
      if (info == null || info.pathHashMode == null) {
        return const DeviceResult.ok('The radio accepted the change but did not report back, so it could not be checked.', verified: false);
      }
      final s0 = _snapshot;
      if (s0 != null) _snapshot = s0.copyWith(info: info);
      if (info.pathHashMode != bytes - 1) {
        notifyChanged();
        return DeviceResult.fail('The radio accepted the change, but it reads back as ${info.pathHashMode! + 1} bytes.', DeviceErrorKind.unexpected);
      }
      if (before != null && before != bytes) {
        _undoLabel = 'path hash size';
        _undo = () async {
          _undo = null;
          _undoLabel = null;
          return setPathHashSize(before);
        };
      }
      return DeviceResult.ok('Saved: the radio reports $bytes-byte path hashes.');
    });
  }

  // ------------------------------------------------------------ Bluetooth PIN

  /// SET_DEVICE_PIN, then DEVICE_INFO to see the radio holds it. The PIN is never put in a message.
  Future<DeviceResult> setPin(String pin, String confirm) {
    final problem = PinCheck.problem(pin, confirm);
    if (problem != null) return Future.value(DeviceResult.fail(problem, DeviceErrorKind.invalid));
    final value = int.parse(pin);
    return _exclusive(() async {
      final s = await _send(encodeSetDevicePin(value));
      if (s.failure != null) return s.failure!;
      final k = deviceErrorOf(s.frame!);
      if (k != null) return DeviceResult.fail(deviceErrorText(k, what: 'a Bluetooth PIN'), k);
      final info = await _readInfo();
      final bp = info?.blePin;
      if (bp == null) {
        return const DeviceResult.ok('The radio accepted the new PIN but did not report back, so it could not be checked. Reboot the radio to use it.', verified: false);
      }
      if (bp != value) return DeviceResult.fail('The radio accepted the PIN, but it reads back differently. Try again.', DeviceErrorKind.unexpected);
      return const DeviceResult.ok('Saved. Reboot the radio to use the new PIN.');
    });
  }

  /// True for a radio with MeshSonar Firmware: PIN 0 there means the fixed default 000000, not a random PIN.
  bool get zeroPinIsDefault => meshSonarFwPattern.hasMatch((_snapshot?.info?.firmwareVersion ?? '').trim());

  /// "Random PIN" (the official app's PIN type): PIN 0 makes the radio pick a new random PIN at every start and show it
  /// on its screen, so only boards with a screen should use it.
  Future<DeviceResult> setRandomPin() => _exclusive(() async {
        final s = await _send(encodeSetDevicePin(0));
        if (s.failure != null) return s.failure!;
        final k = deviceErrorOf(s.frame!);
        if (k != null) return DeviceResult.fail(deviceErrorText(k, what: 'a Bluetooth PIN'), k);
        if (zeroPinIsDefault) return const DeviceResult.ok('Saved: the PIN is 000000. It applies the next time you pair.');
        return const DeviceResult.ok('Saved. From the next start the radio picks a random PIN and shows it on its screen.');
      });

  // ------------------------------------------------------------ reboot / factory reset

  /// REBOOT. The radio restarts without a reply, so a timeout or a dropped link IS the success.
  Future<DeviceResult> reboot() => _exclusive(() async {
        if (!radio.isConnected) return DeviceResult.fail(deviceErrorText(DeviceErrorKind.disconnected), DeviceErrorKind.disconnected);
        try {
          final f = await radio.send(encodeReboot(), priority: CommandPriority.admin);
          final k = deviceErrorOf(f);
          if (k != null && f is! OkFrame) return DeviceResult.fail(deviceErrorText(k, what: 'rebooting'), k);
        } on TimeoutException {
          // expected: no reply
        } on StateError {
          // expected: the link went down with the radio
        }
        return const DeviceResult.ok('The radio is restarting. MeshSonar reconnects when it is back.', verified: false);
      });

  /// FACTORY_RESET. Refuses unless [typed] is exactly RESET, whatever the caller's UI did.
  Future<DeviceResult> factoryReset(String typed) => _exclusive(() async {
        if (!TypedConfirm.matches(typed, TypedConfirm.factoryReset)) {
          return DeviceResult.fail('Type ${TypedConfirm.factoryReset} to confirm.', DeviceErrorKind.invalid);
        }
        if (!radio.isConnected) return DeviceResult.fail(deviceErrorText(DeviceErrorKind.disconnected), DeviceErrorKind.disconnected);
        try {
          final f = await radio.send(encodeFactoryReset(), priority: CommandPriority.admin);
          final k = deviceErrorOf(f);
          if (k != null) return DeviceResult.fail(deviceErrorText(k, what: 'a factory reset'), k);
        } on TimeoutException {
          // the radio formats and restarts; a missing reply is not a failure
        } on StateError {
          // link dropped with the restart
        }
        _snapshot = null;
        _undo = null;
        _undoLabel = null;
        return const DeviceResult.ok('The radio was reset and is restarting. It has a new identity now.', verified: false);
      });

  // ------------------------------------------------------------ backup / restore

  /// Reads the radio's settings, contacts, channels and (when the firmware allows) identity key into a file only this app
  /// opens, encrypted with [passphrase]. A radio that refuses the key export still gets the rest, and [identityIncluded]
  /// says so.
  Future<RadioExport> exportBackup(String passphrase) async {
    final problem = RadioBackup.passphraseProblem(passphrase);
    if (problem != null) return RadioExport.failed(DeviceResult.fail(problem, DeviceErrorKind.invalid));
    return _export(
      withKey: true,
      encode: (d) => RadioBackup.seal(d, passphrase, iterations: backupIterations, useIsolate: backupUseIsolate),
      tail: 'Only your passphrase opens it.',
    );
  }

  /// The same in MeshCore's own config file ([MeshCoreConfigFile]), which is NOT encrypted. The identity key is read and
  /// written only when the person asked for it ([includeKey]).
  Future<RadioExport> exportConfigFile({required bool includeKey}) =>
      _export(withKey: includeKey, encode: (d) async => MeshCoreConfigFile.encode(d), tail: '');

  Future<RadioExport> _export({required bool withKey, required Future<Uint8List> Function(RadioBackupData) encode, required String tail}) => _exclusive(() async {
        // Read now: the page may have changed the radio since its settings were last read here.
        final si = await radio.readSelfInfo();
        final config = si == null ? null : RadioConfig.fromFrame(si);
        if (config == null) return RadioExport.failed(DeviceResult.fail('Could not read the radio first. Nothing was backed up.', DeviceErrorKind.noAnswer));
        Uint8List? key;
        try {
          if (withKey) {
            final s = await _send(encodeExportPrivateKey());
            if (s.failure != null) return RadioExport.failed(s.failure!);
            final f = s.frame;
            if (f is PrivateKeyFrame) {
              key = Uint8List.fromList(f.key);
              f.key.fillRange(0, f.key.length, 0);
            } else {
              final k = deviceErrorOf(f!);
              if (k == DeviceErrorKind.disabled || k == DeviceErrorKind.unsupported) {
                _unavailable[DeviceFeature.identityKeyExport] = 'This radio\'s firmware does not allow exporting its identity key. Backups hold everything else.';
              } else {
                return RadioExport.failed(DeviceResult.fail(deviceErrorText(k ?? DeviceErrorKind.unexpected, what: 'exporting the key'), k ?? DeviceErrorKind.unexpected));
              }
            }
          }
          final auto = await _readSmall(encodeGetAutoAddConfig());
          final channels = await radio.channels();
          final contacts = await radio.contacts();
          final hasAuto = auto is AutoAddConfigFrame;
          final bytes = await encode(RadioBackupData(
            radioName: config.name,
            publicKeyHex: config.publicKeyHex,
            createdMs: _clock().millisecondsSinceEpoch,
            identityKey: key,
            contacts: contacts,
            channels: channels,
            settings: RadioSettingsBackup.of(config, autoAdd: hasAuto ? auto.config & 0x1F : null, autoAddMaxHops: hasAuto ? auto.maxHops : null),
          ));
          final has = [
            'settings',
            countOf(channels.where((c) => !c.isEmpty).length, 'channel'),
            countOf(contacts.length, 'contact'),
            if (key != null) 'the identity key',
          ];
          final refused = withKey && key == null ? ' This radio does not allow exporting its identity key, so that is not in it.' : '';
          return RadioExport(
            file: bytes,
            name: MeshCoreConfigFile.fileName(config.name, _clock()),
            identityIncluded: key != null,
            result: DeviceResult.ok('Ready: ${has.sublist(0, has.length - 1).join(', ')} and ${has.last}.$refused${tail.isEmpty ? '' : ' $tail'}'),
          );
        } catch (_) {
          return RadioExport.failed(DeviceResult.fail('The backup could not be made. Check the radio is connected and try again.', DeviceErrorKind.unexpected));
        } finally {
          key?.fillRange(0, key.length, 0);
        }
      });

  /// Opens a backup file with [passphrase] (wrong passphrase throws [BackupWrongPassphrase]). Nothing is sent to the radio.
  Future<RadioBackupData> openBackup(Uint8List file, String passphrase) => RadioBackup.open(file, passphrase, useIsolate: backupUseIsolate);

  /// Reads a file in MeshCore's own format, or null when [file] is something else (such as our encrypted backup).
  RadioBackupData? openConfigFile(Uint8List file) {
    final j = MeshCoreConfigFile.read(file);
    return j == null || !MeshCoreConfigFile.looksLike(j) ? null : MeshCoreConfigFile.decode(j);
  }

  /// Writes [data] to the radio: channels, contacts, with [setup] also the settings and, only when [replaceIdentity] and [typed] is exactly REPLACE, the
  /// identity key. A radio without key import reports it and the rest still restores.
  ///
  /// Nothing already on the radio is overwritten: a channel goes to its old slot only when that slot is free (else the first
  /// free one), and a contact the radio already has keeps the radio's newer route, position and time. So the radio is read
  /// first, and when it cannot be read nothing is written. The settings do replace the radio's; its frequency goes last.
  Future<({DeviceResult result, RestoreReport report})> restoreBackup(RadioBackupData data, {bool replaceIdentity = false, String typed = '', RadioSetupTool? setup}) async {
    final report = RestoreReport();
    if (replaceIdentity) {
      if (!TypedConfirm.matches(typed, TypedConfirm.replaceIdentity)) {
        return (result: DeviceResult.fail('Type ${TypedConfirm.replaceIdentity} to confirm replacing this radio\'s identity.', DeviceErrorKind.invalid), report: report);
      }
      if (!data.hasIdentity) {
        return (result: DeviceResult.fail('This backup has no identity key to restore.', DeviceErrorKind.invalid), report: report);
      }
    }
    return _exclusive(() async {
      // An Undo from before would put one old value back on top of what is restored here.
      _undo = null;
      _undoLabel = null;
      String? note;
      final List<RadioChannel> slots;
      final Map<String, RadioContact> have;
      try {
        slots = List.of(await radio.channels());
        have = {for (final c in await radio.contacts()) c.publicKeyHex.toLowerCase(): c};
      } catch (_) {
        return (result: DeviceResult.fail('Could not read the radio first. Nothing was changed.', DeviceErrorKind.noAnswer), report: report);
      }
      if (replaceIdentity) {
        final s = await _send(encodeImportPrivateKey(data.identityKey!));
        if (s.failure != null) return (result: s.failure!, report: report);
        final k = deviceErrorOf(s.frame!);
        if (k == null) {
          report.identityReplaced = true;
        } else if (k == DeviceErrorKind.disabled || k == DeviceErrorKind.unsupported) {
          _unavailable[DeviceFeature.identityKeyImport] = 'This radio\'s firmware does not allow importing an identity key.';
          note = 'This radio\'s firmware does not allow importing an identity key, so its identity was not changed.';
        } else {
          return (result: DeviceResult.fail(deviceErrorText(k, what: 'importing the key'), k), report: report);
        }
      }
      for (final ch in data.channels) {
        if (ch.isEmpty) continue;
        if (slots.any((c) => !c.isEmpty && _sameBytes(c.secret, ch.secret))) {
          report.channels++; // already on the radio
          continue;
        }
        var at = slots.indexWhere((c) => c.index == ch.index && c.isEmpty);
        if (at < 0) at = slots.indexWhere((c) => c.isEmpty);
        if (at < 0) {
          report.channelsFull++;
          continue;
        }
        final slot = slots[at].index;
        final s = await _send(encodeSetChannel(slot, ch.name, ch.secret));
        if (s.failure != null) {
          report.failed++;
          continue;
        }
        if (deviceErrorOf(s.frame!) == null) {
          slots[at] = RadioChannel(slot, ch.name, ch.secret);
          report.channels++;
        } else {
          report.failed++;
        }
      }
      for (final c in data.contacts) {
        final there = have[c.publicKeyHex.toLowerCase()];
        final write = there == null ? c : _mergeContact(there, c);
        if (write == null) {
          report.contacts++; // already on the radio
          continue;
        }
        try {
          await radio.addContact(write);
          report.contacts++;
        } catch (e) {
          if (e.toString().contains('full')) {
            report.contactsTableFull++;
          } else {
            report.failed++;
          }
        }
      }
      final settings = data.settings;
      if (setup != null && settings != null) {
        report.settingsRefused.addAll(await _restoreSettings(settings, setup));
        report.settings = true;
      }
      final parts = <String>[
        if (report.identityReplaced) 'identity replaced',
        if (report.settings) report.settingsRefused.isEmpty ? 'settings' : 'settings except ${report.settingsRefused.join(', ')}',
        countOf(report.channels, 'channel'),
        countOf(report.contacts, 'contact'),
        if (report.channelsFull > 0) '${countOf(report.channelsFull, 'channel')} did not fit',
        if (report.contactsTableFull > 0) '${countOf(report.contactsTableFull, 'contact')} did not fit',
        if (report.failed > 0) '${report.failed} could not be written',
      ];
      final tail = report.needsReboot ? ' Reboot the radio now so it uses the restored identity.' : '';
      return (
        result: DeviceResult.ok('Restored: ${parts.join(', ')}.${note == null ? '' : ' $note'}$tail', verified: false),
        report: report,
      );
    });
  }

  /// Writes the settings of a backup and returns the ones the radio did not take.
  Future<List<String>> _restoreSettings(RadioSettingsBackup s, RadioSetupTool setup) async {
    final refused = <String>[];
    final fresh = await radio.readSelfInfo();
    if (fresh == null) return ['all of them'];
    Future<void> put(String what, Future<bool> Function() write) async {
      if (!await write()) refused.add(what);
    }

    await setup.read();
    final now = RadioConfig.fromFrame(fresh);
    final name = s.name, tx = s.txDbm, params = s.params, auto = s.autoAdd;
    if (name != null && name != now.name) await put('name', () async => (await setup.setName(name)).ok);
    if (s.hasPosition && (s.lat != now.lat || s.lon != now.lon)) await put('position', () async => (await setup.setPosition(s.lat!, s.lon!)).ok);
    final manual = s.manualAdd == null ? fresh.manualAdd : (fresh.manualAdd & ~1) | s.manualAdd!;
    final policy = s.advertLocPolicy ?? fresh.advertLocPolicy;
    if (manual != fresh.manualAdd || policy != fresh.advertLocPolicy) {
      await put('sharing and adding contacts', () async {
        final r = await _send(encodeSetOtherParams(manualAdd: manual, telemetryModes: fresh.telemetryModes, advertLocPolicy: policy, multiAcks: fresh.multiAcks));
        return r.frame != null && deviceErrorOf(r.frame!) == null;
      });
    }
    if (auto != null) {
      final a = await _readSmall(encodeGetAutoAddConfig());
      // A firmware without these switches has nothing to restore them to.
      if (a is AutoAddConfigFrame) {
        final cfg = (a.config & ~0x1F) | auto, hops = s.autoAddMaxHops ?? a.maxHops;
        if (cfg != a.config || hops != a.maxHops) {
          await put('node types', () async {
            final r = await _send(encodeSetAutoAddConfig(cfg, maxHops: hops));
            return r.frame != null && deviceErrorOf(r.frame!) == null;
          });
        }
      }
    }
    if (tx != null && tx != now.txDbm) await put('TX power', () async => (await setup.setTxPower(tx)).ok);
    if (params != null && !params.matches(now.params)) await put('radio settings', () async => (await setup.applyRadioParams(params)).ok);
    return refused;
  }

  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// The radio's copy [there] with what only the backup [saved] has: the favourite and telemetry flags when the radio has
  /// none, and a route when the radio has none. Null = nothing to add.
  static RadioContact? _mergeContact(RadioContact there, RadioContact saved) {
    final flags = there.flags == 0 ? saved.flags : there.flags;
    final takeRoute = there.outPathLen == 0xFF && saved.outPathLen != 0xFF;
    if (flags == there.flags && !takeRoute) return null;
    return RadioContact(
      publicKeyHex: there.publicKeyHex,
      type: there.type,
      flags: flags,
      outPathLen: takeRoute ? saved.outPathLen : there.outPathLen,
      outPath: takeRoute ? saved.outPath : there.outPath,
      name: there.name,
      lastAdvert: there.lastAdvert,
      lat: there.lat,
      lon: there.lon,
      lastMod: there.lastMod,
    );
  }

  // ------------------------------------------------------------ console

  /// Runs one line on the radio's own command line and returns its reply. The blocked lines never reach the radio.
  Future<({String? reply, DeviceResult? failure})> runCli(String line) async {
    if (!available(DeviceFeature.console)) {
      return (reply: null, failure: DeviceResult.fail(_unavailable[DeviceFeature.console] ?? deviceErrorText(DeviceErrorKind.unsupported, what: 'the console'), DeviceErrorKind.unsupported));
    }
    final blocked = blockedCliReason(line);
    if (blocked != null) return (reply: null, failure: DeviceResult.fail(blocked, DeviceErrorKind.invalid));
    final Uint8List frame;
    try {
      frame = encodeRunCliCommand(line.trim());
    } on ArgumentError {
      return (reply: null, failure: DeviceResult.fail('That line is too long (limit $maxCliCommandBytes bytes).', DeviceErrorKind.invalid));
    }
    final s = await _send(frame);
    if (s.failure != null) return (reply: null, failure: s.failure);
    final f = s.frame!;
    if (f is CliReplyFrame) return (reply: f.text, failure: null);
    if (f is OkFrame) return (reply: '', failure: null);
    final k = deviceErrorOf(f) ?? DeviceErrorKind.unexpected;
    if (k == DeviceErrorKind.unsupported) {
      _markUnavailable(DeviceFeature.console, 'This radio\'s firmware does not have the console command (ERR 1).');
    }
    return (reply: null, failure: DeviceResult.fail(deviceErrorText(k, what: 'the console'), k));
  }

  // ------------------------------------------------------------ undo

  Future<DeviceResult> undo() async {
    final u = _undo;
    if (u == null) return DeviceResult.fail('Nothing to undo.', DeviceErrorKind.invalid);
    final label = _undoLabel;
    _undo = null;
    _undoLabel = null;
    final r = await u();
    notifyChanged();
    return r.ok ? DeviceResult.ok('Put back: $label.') : r;
  }

  void dispose() => disposeChanges();
}
