import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/units.dart' show Units;
import 'package:meshsonar/radio/tools/lpp.dart';
import 'package:meshsonar/radio/tools/telemetry_history.dart';
import 'package:meshsonar/ui/tools/telemetry_history_card.dart';

LppReading volts(double v) => LppReading(1, 116, LppKind.voltage, 'Voltage', v, 'V');
LppReading temp(double c) => LppReading(1, 103, LppKind.temperature, 'Temperature', c, '°C');
LppReading gps() => const LppReading(1, 136, LppKind.gps, 'GPS', null, '', lat: 43.0, lon: -88.0, altitudeM: 200);

void main() {
  final t0 = DateTime.now().subtract(const Duration(hours: 5));

  group('TelemetryHistory', () {
    test('keeps battery and sensors, oldest first, and never a position', () {
      final h = TelemetryHistory();
      expect(h.add('abc', 'Hilltop', t0.add(const Duration(minutes: 10)), [volts(4.0), gps()]), isTrue);
      expect(h.add('abc', 'Hilltop', t0, [volts(4.1), temp(21)]), isTrue);
      final pts = h.pointsFor('abc');
      expect(pts.map((p) => p.volts), [4.1, 4.0]);
      expect(pts.first.tempC, 21);
      expect(jsonEncode(h.toJson()), isNot(contains('43.0')));
    });

    test('an answer with only a position is not kept', () {
      final h = TelemetryHistory();
      expect(h.add('abc', 'Hilltop', t0, [gps()]), isFalse);
      expect(h.nodes, isEmpty);
    });

    test('caps points per node and drops old points', () {
      final h = TelemetryHistory();
      h.add('old', 'Old', DateTime.now().subtract(const Duration(days: 120)), [volts(3.9)]);
      for (var i = 0; i < TelemetryHistory.maxPerNode + 5; i++) {
        h.add('abc', 'Hilltop', t0.add(Duration(seconds: i)), [volts(4.0)]);
      }
      expect(h.pointsFor('abc').length, TelemetryHistory.maxPerNode);
      expect(h.pointsFor('old'), isEmpty);
    });

    test('keeps the most recently read nodes when there are too many', () {
      final h = TelemetryHistory();
      for (var i = 0; i < TelemetryHistory.maxNodes + 3; i++) {
        h.add('n$i', 'N$i', t0.add(Duration(minutes: i)), [volts(4.0)]);
      }
      expect(h.nodes.length, TelemetryHistory.maxNodes);
      expect(h.pointsFor('n0'), isEmpty);
      expect(h.nodes.first.key, 'n${TelemetryHistory.maxNodes + 2}');
    });

    test('clear removes one node', () async {
      final h = TelemetryHistory()
        ..add('a', 'A', t0, [volts(4.0)])
        ..add('b', 'B', t0, [volts(4.0)]);
      await h.clear('a');
      expect(h.nodes.map((n) => n.key), ['b']);
    });

    test('a file survives a restart, and a damaged file starts empty', () async {
      final dir = await Directory.systemTemp.createTemp('tel-hist');
      addTearDown(() => dir.delete(recursive: true));
      final f = File('${dir.path}/telemetry_history.json');
      final h = FileTelemetryHistory.openSync(f);
      h.add(TelemetryHistory.selfKey, 'This radio', t0, [volts(4.05), temp(19.5)]);
      await h.persist();
      final again = FileTelemetryHistory.openSync(f);
      expect(again.pointsFor(TelemetryHistory.selfKey).single.volts, 4.05);
      expect(again.pointsFor(TelemetryHistory.selfKey).single.tempC, 19.5);
      await f.writeAsString('{not json');
      expect(FileTelemetryHistory.openSync(f).nodes, isEmpty);
    });
  });

  group('TelemetryHistoryCard', () {
    testWidgets('shows a row per reading kind with the latest value and range', (tester) async {
      final h = TelemetryHistory()
        ..add('a', 'A', t0, [volts(3.90), temp(20)])
        ..add('a', 'A', t0.add(const Duration(hours: 1)), [volts(4.10)]);
      var cleared = false;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TelemetryHistoryCard(points: h.pointsFor('a'), units: Units.metric, onClear: () => cleared = true)),
      ));
      expect(find.text('4.10 V'), findsOneWidget);
      expect(find.text('3.90 V to 4.10 V'), findsOneWidget);
      expect(find.byKey(const Key('telemetry-history-volts')), findsOneWidget);
      expect(find.byKey(const Key('telemetry-history-tempC')), findsOneWidget);
      expect(find.byKey(const Key('telemetry-history-humidity')), findsNothing);
      expect(find.textContaining('2 answers since'), findsOneWidget);
      await tester.tap(find.byKey(const Key('telemetry-history-clear')));
      expect(cleared, isTrue);
    });

    test('since reads a clock time today and a date before', () {
      final now = DateTime(2026, 12, 5, 18);
      expect(historySince(DateTime(2026, 12, 5, 9, 5), now), 'since 09:05');
      expect(historySince(DateTime(2026, 12, 3, 9, 5), now), 'since Dec 3');
    });
  });
}
