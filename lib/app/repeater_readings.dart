// Repeater batteries the person reads in the app (the repeater's Status and Telemetry pages, Tools > Telemetry) shown on the repeater's MeshSonar page
// (POST /api/cmh/repeater-readings, site 0238, capability `repeaterReadings`). Nothing is asked for this: only answers to the person's own taps.
//
// Follows the "Share with MeshSonar" switch. Sent: the repeater's key, the time, volts, temperature and the battery type its owner picked. No position
// and nothing about the person or their radio, so privacy zones have nothing to hide here. No signal: kept on the phone up to 7 days (the server's
// limit), at most [maxQueued], and sent with the next reading or when the app comes to the front.
import 'dart:convert';
import 'dart:io';

import '../core/wardrive_api.dart';
import '../radio/tools/device_settings.dart' show BatteryChemistry;

class RepeaterReadings {
  final String? Function() driverKey;
  final WardriveApi Function() api;

  /// The sharing switch, as it is now. Off: nothing is kept or sent.
  final bool Function() sharing;

  /// False when the server says it does not take readings yet: they wait on the phone.
  final bool Function() supported;
  final DateTime Function() clock;

  /// Null = memory only (tests).
  final File? file;

  /// Every reading, shared or not (My repeaters shows it as that repeater's last check).
  void Function(String keyHex, DateTime at, double? volts, double? tempC)? onReading;

  RepeaterReadings({required this.driverKey, required this.api, required this.sharing, required this.supported, required this.clock, this.file}) {
    _load();
  }

  static const int maxQueued = 50;
  static const Duration maxAge = Duration(days: 7);
  static final RegExp _hexKey = RegExp(r'^[0-9a-f]{64}$');

  List<RepeaterReading> _queue = [];
  final Map<String, BatteryChemistry> _types = {};
  Future<bool>? _sending;

  int get queued => _queue.length;

  /// The battery type picked for this repeater, or null (then it counts as Li-ion).
  BatteryChemistry? typeOf(String keyHex) => _types[keyHex.toLowerCase()];

  /// Remembers the battery type; [last] (the reading on screen) goes with it, so the website changes at once.
  Future<void> setType(String keyHex, BatteryChemistry type, {({DateTime at, double? volts, double? tempC})? last}) async {
    _types[keyHex.toLowerCase()] = type;
    _save();
    if (last != null) await add(keyHex, last.at, volts: last.volts, tempC: last.tempC);
  }

  /// One answer of a repeater. A board that cannot measure its battery answers 0 V: that is not a reading. Never throws. True when nothing waits.
  Future<bool> add(String keyHex, DateTime at, {double? volts, double? tempC}) async {
    final key = keyHex.trim().toLowerCase();
    onReading?.call(key, at, volts, tempC);
    if (!sharing() || !_hexKey.hasMatch(key)) return false;
    final mv = volts == null || !volts.isFinite ? null : (volts * 1000).round();
    final r = RepeaterReading(key, at.toUtc(),
        batteryMv: mv != null && mv >= 1000 && mv <= 10000 ? mv : null,
        tempC: tempC != null && tempC.isFinite && tempC >= -60 && tempC <= 150 ? tempC : null,
        battery: switch (_types[key]) { BatteryChemistry.liIon => 'liion', BatteryChemistry.lifepo4 => 'lifepo4', null => null });
    if (r.batteryMv == null && r.tempC == null) return false;
    _queue.add(r);
    if (_queue.length > maxQueued) _queue.removeRange(0, _queue.length - maxQueued);
    _save();
    return flush();
  }

  /// Sends what waits. True when nothing is left.
  Future<bool> flush() async {
    while (_sending != null) {
      await _sending;
    }
    final f = _sending = _send();
    try {
      return await f;
    } finally {
      _sending = null;
    }
  }

  Future<bool> _send() async {
    final oldest = clock().toUtc().subtract(maxAge);
    _queue.removeWhere((r) => r.at.isBefore(oldest));
    if (_queue.isEmpty) return true;
    final dk = driverKey();
    if (dk == null || dk.isEmpty || !sharing() || !supported()) return false;
    final batch = List.of(_queue);
    try {
      await api().reportReadings(dk, batch);
    } on WardriveApiException catch (e) {
      if (e.status != 400) return false;
      // refused as malformed: sending the same again would never work
    } catch (_) {
      return false;
    }
    _queue.removeWhere(batch.contains);
    _save();
    return _queue.isEmpty;
  }

  /// The switch went off, or "Delete my data": what waits is dropped.
  void discard() {
    _queue = [];
    _save();
  }

  void _load() {
    final f = file;
    if (f == null) return;
    try {
      if (!f.existsSync()) return;
      final j = jsonDecode(f.readAsStringSync());
      if (j is! Map) return;
      for (final r in j['queue'] is List ? j['queue'] as List : const []) {
        final p = RepeaterReading.tryParse(r);
        if (p != null) _queue.add(p);
      }
      final t = j['types'];
      if (t is Map) {
        t.forEach((k, v) {
          if (k is String) _types[k] = v == 'lifepo4' ? BatteryChemistry.lifepo4 : BatteryChemistry.liIon;
        });
      }
    } catch (_) {
      // A damaged file costs what waited, never the screen.
    }
  }

  void _save() {
    final f = file;
    if (f == null) return;
    try {
      f.parent.createSync(recursive: true);
      final tmp = File('${f.path}.tmp')
        ..writeAsStringSync(jsonEncode({
          'queue': [for (final r in _queue) r.toJson()],
          'types': {for (final e in _types.entries) e.key: e.value == BatteryChemistry.lifepo4 ? 'lifepo4' : 'liion'},
        }));
      tmp.renameSync(f.path);
    } catch (_) {
      // A full disk loses what waits, never the screen.
    }
  }
}
