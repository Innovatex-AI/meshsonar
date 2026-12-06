// Telemetry history: the battery and sensor answers of each node, kept on the phone so a node's trend survives an app
// restart (Tools > Telemetry shows it as small charts). Local only, never uploaded. Positions are NOT kept: a node's
// location stays a live answer, so the history file holds no track of anyone.
//
// Bounded: [maxPerNode] points per node, [maxNodes] nodes (the least recently read go first), [maxAge] old points are
// dropped. A damaged file costs only the history, never the screen.
import 'dart:convert';
import 'dart:io';

import 'lpp.dart';

/// One reading time of one node. Null fields were not in that answer.
class TelemetryPoint {
  final DateTime at;
  final double? volts;
  final double? tempC;
  final double? humidity;
  final double? pressure;
  const TelemetryPoint(this.at, {this.volts, this.tempC, this.humidity, this.pressure});

  bool get isEmpty => volts == null && tempC == null && humidity == null && pressure == null;

  /// The non-position readings of an answer; null when it had none worth keeping.
  static TelemetryPoint? fromReadings(DateTime at, List<LppReading> readings) {
    double? first(LppKind k) {
      for (final r in readings) {
        if (r.kind == k && r.value != null && r.value!.isFinite) return r.value;
      }
      return null;
    }

    final p = TelemetryPoint(at,
        volts: first(LppKind.voltage), tempC: first(LppKind.temperature), humidity: first(LppKind.humidity), pressure: first(LppKind.pressure));
    return p.isEmpty ? null : p;
  }

  double? valueOf(TelemetrySeries s) => switch (s) {
        TelemetrySeries.volts => volts,
        TelemetrySeries.tempC => tempC,
        TelemetrySeries.humidity => humidity,
        TelemetrySeries.pressure => pressure,
      };

  Map<String, Object?> toJson() => {
        't': at.millisecondsSinceEpoch,
        if (volts != null) 'v': volts,
        if (tempC != null) 'c': tempC,
        if (humidity != null) 'h': humidity,
        if (pressure != null) 'p': pressure,
      };

  static TelemetryPoint? fromJson(Object? j) {
    if (j is! Map) return null;
    final t = j['t'];
    if (t is! int) return null;
    double? d(String k) {
      final v = j[k];
      return v is num && v.isFinite ? v.toDouble() : null;
    }

    final p = TelemetryPoint(DateTime.fromMillisecondsSinceEpoch(t), volts: d('v'), tempC: d('c'), humidity: d('h'), pressure: d('p'));
    return p.isEmpty ? null : p;
  }
}

enum TelemetrySeries { volts, tempC, humidity, pressure }

class _Node {
  String name;
  final List<TelemetryPoint> points;
  _Node(this.name, this.points);
}

/// In memory; [FileTelemetryHistory] keeps it in a file.
class TelemetryHistory {
  static const int maxPerNode = 200;
  static const int maxNodes = 100;
  static const Duration maxAge = Duration(days: 90);

  /// Key of the connected radio's own readings.
  static const String selfKey = 'self';

  final Map<String, _Node> _nodes = {};

  TelemetryHistory();

  /// Nodes with history, most recently read first.
  List<({String key, String name, int count, DateTime last})> get nodes {
    final out = [
      for (final e in _nodes.entries)
        if (e.value.points.isNotEmpty) (key: e.key, name: e.value.name, count: e.value.points.length, last: e.value.points.last.at),
    ]..sort((a, b) => b.last.compareTo(a.last));
    return out;
  }

  /// Oldest first.
  List<TelemetryPoint> pointsFor(String key) => List.unmodifiable(_nodes[key]?.points ?? const []);

  /// Adds one answer. Returns false when it held nothing to keep.
  bool add(String key, String name, DateTime at, List<LppReading> readings) {
    final p = TelemetryPoint.fromReadings(at, readings);
    if (p == null) return false;
    final n = _nodes.putIfAbsent(key, () => _Node(name, []));
    if (name.isNotEmpty) n.name = name;
    n.points.add(p);
    n.points.sort((a, b) => a.at.compareTo(b.at));
    _trim(at);
    persist();
    return true;
  }

  Future<void> clear(String key) async {
    if (_nodes.remove(key) != null) await persist();
  }

  /// Delete my data: every kept answer.
  Future<void> clearAll() async {
    if (_nodes.isEmpty) return;
    _nodes.clear();
    await persist();
  }

  void _trim(DateTime now) {
    final cutoff = now.subtract(maxAge);
    for (final n in _nodes.values) {
      n.points.removeWhere((p) => p.at.isBefore(cutoff));
      if (n.points.length > maxPerNode) n.points.removeRange(0, n.points.length - maxPerNode);
    }
    _nodes.removeWhere((_, n) => n.points.isEmpty);
    if (_nodes.length > maxNodes) {
      final byLast = _nodes.entries.toList()..sort((a, b) => a.value.points.last.at.compareTo(b.value.points.last.at));
      for (final e in byLast.take(_nodes.length - maxNodes)) {
        _nodes.remove(e.key);
      }
    }
  }

  Future<void> persist() async {}

  Object toJson() => {
        for (final e in _nodes.entries) e.key: {'n': e.value.name, 'p': [for (final p in e.value.points) p.toJson()]},
      };

  void _load(Object? j) {
    if (j is! Map) return;
    for (final e in j.entries) {
      final k = e.key, v = e.value;
      if (k is! String || k.isEmpty || k.length > 64 || v is! Map) continue;
      final pts = <TelemetryPoint>[];
      final raw = v['p'];
      if (raw is List) {
        for (final x in raw) {
          final p = TelemetryPoint.fromJson(x);
          if (p != null) pts.add(p);
        }
      }
      pts.sort((a, b) => a.at.compareTo(b.at));
      if (pts.isEmpty) continue;
      final name = v['n'] is String ? v['n'] as String : '';
      _nodes[k] = _Node(name, pts);
    }
    _trim(DateTime.now());
  }
}

class FileTelemetryHistory extends TelemetryHistory {
  final File file;
  Future<void> _writing = Future.value();
  FileTelemetryHistory._(this.file);

  /// Synchronous load at first use of the Tools (a small file).
  static FileTelemetryHistory openSync(File file) {
    final h = FileTelemetryHistory._(file);
    try {
      if (file.existsSync()) h._load(jsonDecode(file.readAsStringSync()));
    } catch (_) {}
    return h;
  }

  @override
  Future<void> persist() => _writing = _writing.then((_) async {
        try {
          await file.parent.create(recursive: true);
          final tmp = File('${file.path}.tmp');
          await tmp.writeAsString(jsonEncode(toJson()), flush: true);
          await tmp.rename(file.path);
        } catch (_) {
          // A full disk loses the history, never the screen.
        }
      });
}
