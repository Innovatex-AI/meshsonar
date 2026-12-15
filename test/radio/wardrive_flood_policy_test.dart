// Wardriving plan v2, Stage 1 (Andy 2026-12-15): the automatic flood goes out at most once every 3 minutes, and only where
// the map has no good result from the last 14 days; between floods and on mapped roads the automatic ping is zero-hop
// discovery; a radio that cannot discover sends nothing then. Fake clock, hand-driven GPS, the simulator's real frames.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/radio/simulator.dart';
import 'package:meshsonar/radio/wardrive_engine.dart';

const lat0 = 40.1262, lon0 = -82.9293;
const mLat = 111320.0;
final mLon = mLat * math.cos(lat0 * math.pi / 180);
final t0 = DateTime.utc(2026, 12, 15, 18);

class HandGps implements LocationSource {
  final DateTime Function() clock;
  double north = 0;
  final _c = StreamController<GeoFix>.broadcast(sync: true);
  HandGps(this.clock);
  GeoFix get fix => GeoFix(lat: lat0 + north / mLat, lon: lon0, at: clock(), accuracyM: 5);
  void emit() => _c.add(fix);
  @override
  Stream<GeoFix> get fixes => _c.stream;
  @override
  Future<GeoFix?> current() async => fix;
  @override
  Future<bool> ensurePermission() async => true;
}

class Drive {
  DateTime now = t0;
  late final HandGps gps = HandGps(() => now);
  late final SimulatedTransport radio;
  late final MeshCoreCompanionLink link;
  late final DefaultWardriveEngine engine;
  final pings = <DrivePing>[];
  final statuses = <EngineStatus>[];
  final floodTimes = <DateTime>[];

  Drive({int firmware = 9, bool answers = true}) {
    radio = SimulatedTransport(location: SimulatedLocationSource(speedMps: 0), seed: 5, timeScale: 40)..firmwareVerCode = firmware;
    if (answers) {
      radio.repeaters.add(SimulatedRepeater('On the route', lat0, lon0));
    } else {
      radio.repeaters.clear();
    }
    link = MeshCoreCompanionLink(radio, timeout: const Duration(seconds: 2));
    var n = 0;
    engine = DefaultWardriveEngine(link: link, location: gps, clock: () => now, newId: () => 'p${n++}', tick: const Duration(milliseconds: 5));
    engine.pings.listen(pings.add);
    engine.status.listen(statuses.add);
    engine.onPingSent = (_) {};
  }

  int get floods => radio.sentFrames.where((f) => f[0] == 3).length;
  int get discovers => radio.sentFrames.where((f) => f[0] == 55).length;

  Future<void> start({int intervalSec = 30}) async {
    await link.start();
    await engine.start(WardriveConfig(intervalSec: intervalSec, minDistanceM: 15, listenWindow: const Duration(milliseconds: 40)));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    _noteFloods();
  }

  var _seenFloods = 0;
  void _noteFloods() {
    while (_seenFloods < floods) {
      _seenFloods++;
      floodTimes.add(now);
    }
  }

  /// [secs] of driving at 15 m/s, one fix a second; the fake clock holds while something is on the air.
  Future<void> drive(int secs) async {
    for (var i = 0; i < secs; i++) {
      now = now.add(const Duration(seconds: 1));
      gps.north += 15;
      gps.emit();
      await Future<void>.delayed(const Duration(milliseconds: 4));
      while (engine.current.state == EngineState.pinging) {
        await Future<void>.delayed(const Duration(milliseconds: 4));
      }
      _noteFloods();
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _noteFloods();
  }
}

void main() {
  test('unmapped roads, 10 minutes at a 30 s cadence: a flood at most every 3 minutes, zero-hop checks in between', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => false;
    await d.start();
    await d.drive(600);
    expect(d.floods, inInclusiveRange(3, 4), reason: '10 minutes / 3 minutes, the first at the start');
    for (var i = 1; i < d.floodTimes.length; i++) {
      expect(d.floodTimes[i].difference(d.floodTimes[i - 1]), greaterThanOrEqualTo(const Duration(minutes: 3)));
    }
    expect(d.discovers, greaterThanOrEqualTo(10), reason: 'the other automatic pings are zero-hop checks');
    expect(d.engine.floodPings, d.floods);
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('mapped roads: no flood at all, only zero-hop checks', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => true;
    await d.start();
    await d.drive(400);
    expect(d.floods, 0);
    expect(d.discovers, greaterThanOrEqualTo(8));
    expect(d.pings.every((p) => p.wireTag == null), isTrue, reason: 'every recorded ping is an answered discovery');
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('nobody answers on a mapped road: "no answer" each time, never a flood, nothing recorded as a gap', () async {
    final d = Drive(answers: false);
    d.engine.mappedHere = (lat, lon) => true;
    await d.start();
    await d.drive(200);
    expect(d.floods, 0);
    expect(d.engine.discoveryMisses, greaterThanOrEqualTo(4));
    expect(d.engine.noAnswerSpots, hasLength(d.engine.discoveryMisses));
    expect(d.pings, isEmpty);
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a radio too old for zero-hop discovery: capped floods only, silent and listening in between', () async {
    final d = Drive(firmware: 7);
    d.engine.mappedHere = (lat, lon) => false;
    await d.start();
    await d.drive(420);
    expect(d.discovers, 0);
    expect(d.floods, 3, reason: 't = 0, 180 and 360 s');
    expect(d.statuses.any((s) => (s.message ?? '').contains('Next flood allowed in')), isTrue);
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a radio too old for discovery on a mapped road sends nothing at all', () async {
    final d = Drive(firmware: 7);
    d.engine.mappedHere = (lat, lon) => true;
    await d.start();
    await d.drive(120);
    expect(d.floods, 0);
    expect(d.discovers, 0);
    expect(d.engine.current.message, contains('Mapped here'));
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('Ping now is one flood and counts against the cap: the next automatic flood waits 3 minutes', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => false;
    await d.start(); // automatic flood at t = 0
    await d.drive(100);
    final before = d.floods;
    await d.engine.pingNow();
    d.floodTimes.add(d.now);
    expect(d.floods, before + 1);
    final manualAt = d.now;
    await d.drive(170);
    expect(d.floods, before + 1, reason: 'no automatic flood within 3 minutes of the manual one');
    await d.drive(20);
    expect(d.floods, before + 2);
    expect(d.now.difference(manualAt), greaterThanOrEqualTo(const Duration(minutes: 3)));
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('the scope shown with a flood', () async {
    final d = Drive();
    d.engine.floodScopeLabel = floodScopeWords('');
    await d.start();
    expect(d.statuses.any((s) => s.message == 'Pinging #wardriving, unscoped'), isTrue);
    expect(floodScopeWords('cmh'), 'scope #cmh');
    await d.engine.stop();
  });
}
