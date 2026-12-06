// Telemetry history card: one row per reading kind (battery, temperature, humidity, pressure) with a small chart of every
// answer kept on this phone, the latest value and the range. Shown under Tools > Telemetry for the radio or contact picked.
import 'package:flutter/material.dart';

import '../../core/units.dart' show Units;
import '../../radio/tools/telemetry_history.dart';
import '../design/sparkline.dart';
import '../theme.dart' show Gap, numberStyle;
import 'telemetry_screen.dart' show formatTemperature;
import 'tool_kit.dart';

/// "since Dec 3" / "since 14:05" (today).
String historySince(DateTime first, DateTime now) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final sameDay = first.year == now.year && first.month == now.month && first.day == now.day;
  if (sameDay) return 'since ${first.hour.toString().padLeft(2, '0')}:${first.minute.toString().padLeft(2, '0')}';
  return 'since ${months[first.month - 1]} ${first.day}';
}

class TelemetryHistoryCard extends StatelessWidget {
  final List<TelemetryPoint> points;
  final Units units;
  final VoidCallback onClear;
  final DateTime Function() now;
  const TelemetryHistoryCard({super.key, required this.points, required this.units, required this.onClear, this.now = DateTime.now});

  String _fmt(TelemetrySeries s, double v) => switch (s) {
        TelemetrySeries.volts => '${v.toStringAsFixed(2)} V',
        TelemetrySeries.tempC => formatTemperature(v, imperial: units.temperatureImperial),
        TelemetrySeries.humidity => '${v.toStringAsFixed(0)} %',
        TelemetrySeries.pressure => units.pressure(v),
      };

  static String _label(TelemetrySeries s) => switch (s) {
        TelemetrySeries.volts => 'Battery',
        TelemetrySeries.tempC => 'Temperature',
        TelemetrySeries.humidity => 'Humidity',
        TelemetrySeries.pressure => 'Pressure',
      };

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (points.isEmpty) return const SizedBox.shrink();
    final rows = <Widget>[];
    for (final s in TelemetrySeries.values) {
      final v = <double>[for (final p in points) if (p.valueOf(s) != null) p.valueOf(s)!];
      if (v.isEmpty) continue;
      var lo = v.first, hi = v.first;
      for (final x in v) {
        if (x < lo) lo = x;
        if (x > hi) hi = x;
      }
      final range = v.length < 2 || lo == hi ? null : '${_fmt(s, lo)} to ${_fmt(s, hi)}';
      final label = _label(s);
      final summary = '$label: now ${_fmt(s, v.last)}${range == null ? '' : ', range $range'}, ${v.length} ${v.length == 1 ? 'reading' : 'readings'}.';
      rows.add(Semantics(
        key: Key('telemetry-history-${s.name}'),
        container: true,
        label: summary,
        excludeSemantics: true,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Gap.xs),
          child: Row(children: [
            Expanded(
              flex: 4,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                Text(_fmt(s, v.last), style: numberStyle(context, size: 18)),
                if (range != null) Text(range, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ]),
            ),
            const SizedBox(width: Gap.m),
            Sparkline(values: v, width: 120, height: 36, semanticLabel: summary),
          ]),
        ),
      ));
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    final n = points.length;
    return Column(key: const Key('telemetry-history'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      const ToolHeading('History'),
      Text('$n ${n == 1 ? 'answer' : 'answers'} ${historySince(points.first.at, now())}. Kept on this phone only; positions are not kept.',
          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      const SizedBox(height: Gap.s),
      ...rows,
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          key: const Key('telemetry-history-clear'),
          style: TextButton.styleFrom(minimumSize: const Size(kToolTarget, kToolTarget)),
          onPressed: onClear,
          child: const Text('Clear history'),
        ),
      ),
    ]);
  }
}
