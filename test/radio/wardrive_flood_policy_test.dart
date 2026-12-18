// Automatic pings (1.0.21, Andy 2026-12-18: coverage first, "not every 15 s", the way MeshMapper's Hybrid mode works): every 30 s
// once moved, alternating a zero-hop check and a #wardriving flood, so at most one flood a minute and never two in a row. Floods
// only where the map has no good result from the last 14 days; on mapped roads zero-hop checks only; a radio that cannot discover
// floods once a minute on unmapped roads and listens on mapped ones. A miss does not slow the checks down.
// Fake clock, hand-driven GPS, the simulator's real frames.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/radio/simulator.dart';
import 'package:meshsonar/radio/wardrive_engine.dart';
import 'package:meshsonar/radio/crypto.dart' show toHex;
import 'package:meshsonar/radio/inbound.dart' show FloodScope;
import 'dart:typed_data';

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

  final double speed;
  Drive({int firmware = 9, bool answers = true, this.speed = 15}) {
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

  /// The automatic pings in order: 'F' flood, 'C' zero-hop check.
  String get sequence => radio.sentFrames.where((f) => f[0] == 3 || f[0] == 55).map((f) => f[0] == 3 ? 'F' : 'C').join();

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
      gps.north += speed;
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
  test('unmapped roads, 10 minutes at a 30 s cadence: check and flood alternate, one flood a minute, never two in a row', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => false;
    await d.start();
    await d.drive(600);
    expect(d.floods, inInclusiveRange(9, 11), reason: 'one a minute, the first at the start');
    for (var i = 1; i < d.floodTimes.length; i++) {
      expect(d.floodTimes[i].difference(d.floodTimes[i - 1]), greaterThanOrEqualTo(const Duration(minutes: 1)));
    }
    expect(d.sequence, isNot(contains('FF')), reason: 'a check between every two automatic floods');
    expect(d.discovers, greaterThanOrEqualTo(9), reason: 'the other automatic pings are zero-hop checks');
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
    expect(d.engine.discoveryMisses, inInclusiveRange(6, 7), reason: 'no back-off: a check every 30 s, t = 0 .. 180 s');
    expect(d.engine.noAnswerSpots, hasLength(d.engine.discoveryMisses));
    expect(d.pings.every((p) => p.noAnswer && !p.heardNothing), isTrue, reason: '"no answer", never a ping nobody heard');
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a radio too old for zero-hop discovery: one flood a minute on unmapped roads, listening in between', () async {
    final d = Drive(firmware: 7);
    d.engine.mappedHere = (lat, lon) => false;
    await d.start();
    await d.drive(420);
    expect(d.discovers, 0);
    expect(d.floods, inInclusiveRange(7, 8), reason: 't = 0, 60, ... 420 s');
    for (var i = 1; i < d.floodTimes.length; i++) {
      expect(d.floodTimes[i].difference(d.floodTimes[i - 1]), greaterThanOrEqualTo(const Duration(minutes: 1)));
    }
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

  test('Ping now is one flood and counts against the cap: the next automatic flood waits a minute', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => false;
    await d.start(); // automatic flood at t = 0
    await d.drive(100);
    final before = d.floods;
    await d.engine.pingNow();
    d.floodTimes.add(d.now);
    expect(d.floods, before + 1);
    final manualAt = d.now;
    await d.drive(55);
    expect(d.floods, before + 1, reason: 'no automatic flood within a minute of the manual one');
    await d.drive(40);
    expect(d.floods, before + 2);
    expect(d.floodTimes.last.difference(manualAt), greaterThanOrEqualTo(const Duration(minutes: 1)));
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

  group('Stage 4: region rules, modes, back-off, new ground, Level 0', () {
    test('region floods off (forced zero-hop or budget 0): no automatic flood, and Ping now is refused', () async {
      final d = Drive();
      d.engine.mappedHere = (lat, lon) => false;
      d.engine.floodMinGap = null;
      await d.start();
      await d.drive(240);
      expect(d.floods, 0);
      expect(d.discovers, greaterThanOrEqualTo(3));
      await expectLater(d.engine.pingNow(), throwsA(isA<StateError>()));
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('region forces listen only: nothing is transmitted, the status says why', () async {
      final d = Drive();
      d.engine.transmitHold = () => 'This region asks for listen only: nothing is sent';
      await d.start();
      await d.drive(120);
      expect(d.floods + d.discovers, 0);
      expect(d.engine.current.message, contains('listen only'));
      await expectLater(d.engine.pingNow(), throwsA(isA<StateError>()));
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('Survey: floods also on mapped roads, still never closer than the cap', () async {
      final d = Drive();
      d.engine.mappedHere = (lat, lon) => true;
      d.engine.survey = true;
      await d.start();
      await d.drive(400);
      expect(d.floods, inInclusiveRange(6, 7), reason: 't = 0, 60, ... 360');
      for (var i = 1; i < d.floodTimes.length; i++) {
        expect(d.floodTimes[i].difference(d.floodTimes[i - 1]), greaterThanOrEqualTo(const Duration(minutes: 1)));
      }
      expect(d.sequence, isNot(contains('FF')));
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a region admin lowers the budget to 5 an hour (12 minutes), and 4 drivers here spread checks out 4x', () async {
      final d = Drive();
      d.engine.mappedHere = (lat, lon) => false;
      d.engine.floodMinGap = const Duration(minutes: 12);
      d.engine.nearbyDrivers = 4;
      await d.start();
      await d.drive(600);
      expect(d.floods, 1, reason: 'only the first; the next is due at 12 min');
      expect(d.discovers, inInclusiveRange(3, 5), reason: 'one check per 2 minutes instead of one per 30 s');
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('no back-off: nobody answers, checks keep going every 30 s; each miss is a "no answer" ping, never a flood', () async {
      final d = Drive(answers: false);
      d.engine.mappedHere = (lat, lon) => true;
      await d.start();
      await d.drive(600);
      expect(d.floods, 0);
      expect(d.discovers, inInclusiveRange(19, 21), reason: 't = 0, 30, ... 600');
      final na = d.pings.where((p) => p.noAnswer).toList();
      expect(na.length, d.engine.discoveryMisses);
      expect(na.every((p) => p.kind == PingKind.tx && p.echoes.isEmpty && p.neighbor == null && p.wireTag == null), isTrue);
      expect(na.every((p) => !p.heardNothing), isTrue, reason: 'never counted as a ping nobody heard');
      expect(DriveBatch.outcomeOf(na.first), 'no_answer');
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a dead spot on an unmapped road: a flood nobody repeats every minute (a gap on the map), a "no answer" check between', () async {
      final d = Drive(answers: false);
      d.engine.mappedHere = (lat, lon) => false;
      await d.start();
      await d.drive(600);
      expect(d.floods, inInclusiveRange(9, 11));
      expect(d.discovers, inInclusiveRange(9, 11));
      expect(d.sequence, isNot(contains('FF')));
      final gaps = d.pings.where((p) => p.heardNothing).toList();
      expect(gaps.length, d.floods, reason: 'every flood with no repeat is a ping nobody heard: red on the map, as in 1.0.18');
      expect(gaps.every((p) => p.wireTag != null), isTrue);
      expect(d.pings.where((p) => p.noAnswer).length, d.engine.discoveryMisses);
      // About 2 automatic pings a minute at 15 m/s (900 m a minute): 3.6 a mile, half of them floods.
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('new ground: crawling after an answered check, no further check until the car is 250 m on', () async {
      final d = Drive(speed: 1);
      d.engine.mappedHere = (lat, lon) => true;
      await d.start();
      await d.drive(200);
      expect(d.discovers, 1, reason: '200 m moved: still the same ground');
      expect(d.engine.current.message, contains('new ground'));
      await d.drive(60);
      expect(d.discovers, 2, reason: 'past 250 m: a new check');
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('Level 0: a drive that sends pings also records repeaters heard repeating anyone\'s traffic, as heard-only (rx) pings', () async {
      final d = Drive();
      d.engine.mappedHere = (lat, lon) => true;
      await d.start();
      await d.drive(40);
      d.radio.injectChatter('Someone', 'hello', pathHashes: const [0x3c]);
      await d.drive(40);
      final rx = d.pings.where((p) => p.kind == PingKind.rx).toList();
      expect(rx.map((p) => p.echoes.single.repeater), contains('3c'));
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('Level 0: another driver\'s check answer is recorded with the full key, and our own check gives way for 30 s', () async {
      final d = Drive();
      d.engine.mappedHere = (lat, lon) => true;
      await d.start(); // our check at t = 0
      await d.drive(25);
      final before = d.discovers;
      final r = d.radio.repeaters.first;
      d.radio.injectOverheardDiscoverAnswer(r);
      await d.drive(20);
      expect(d.discovers, before, reason: 'at t = 30 s our check waits: one was just answered for someone else');
      expect(d.engine.overheardAnswers, 1);
      await d.drive(40);
      final rx = d.pings.where((p) => p.kind == PingKind.rx).expand((p) => p.echoes).map((e) => e.repeater);
      expect(rx, contains(toHex(r.publicKey)));
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a region scope is put on every flood', () async {
      final d = Drive();
      d.engine.mappedHere = (lat, lon) => false;
      d.engine.floodScope = FloodScope.key(Uint8List(16)..[0] = 7);
      await d.start();
      await d.engine.pingNow();
      expect(d.radio.sentFrames.where((f) => f[0] == 0x36 && f.length == 18), isNotEmpty, reason: 'SET_FLOOD_SCOPE_KEY with the region key before the send');
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
