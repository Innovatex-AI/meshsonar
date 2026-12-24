// Automatic pings (Andy 2026-12-20 17:49 UTC: "it does a discovery, waits 15s, does a flood, waits 15s, does a discovery"): steps
// 15 s apart once moved, taking turns: a zero-hop check turn, then a flood turn. "Check every" (default 30 s) and "Flood every"
// (default 30 s = two a minute, the server's maximum) space each kind. Where the map has no good result from the last 14 days the
// flood turn floods; on mapped roads it stays quiet unless the check just before it got no answer (repeaters answer 4 checks per
// 2 minutes for everyone, so a miss is often the limiter). A radio that cannot discover floods on unmapped roads at the flood gap
// and listens on mapped ones. A miss does not slow checks down.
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

  Future<void> start({int intervalSec = 15}) async {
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
  test('unmapped roads, 10 minutes: check, 15 s, flood, 15 s, check; two floods and two checks a minute, floods never closer than 28 s', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => false;
    await d.start();
    await d.drive(600);
    expect(d.sequence, startsWith('CFCFCF'), reason: 'a drive starts with a check, then they take turns');
    expect(d.sequence, isNot(contains('FF')));
    expect(d.sequence, isNot(contains('CC')));
    expect(d.floods, inInclusiveRange(19, 21), reason: 'two a minute, the first 15 s in');
    expect(d.discovers, inInclusiveRange(20, 21), reason: 'two a minute, the first at the start');
    for (var i = 1; i < d.floodTimes.length; i++) {
      expect(d.floodTimes[i].difference(d.floodTimes[i - 1]), greaterThanOrEqualTo(const Duration(seconds: 28)), reason: 'never every 15 s');
    }
    expect(d.engine.floodPings, d.floods);
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('Flood every 1 min: check, flood, check, quiet, check, flood; never two floods in a row', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => false;
    d.engine.floodMinGap = const Duration(minutes: 1);
    await d.start();
    await d.drive(600);
    expect(d.floods, inInclusiveRange(9, 11));
    for (var i = 1; i < d.floodTimes.length; i++) {
      expect(d.floodTimes[i].difference(d.floodTimes[i - 1]), greaterThanOrEqualTo(const Duration(seconds: 58)));
    }
    expect(d.sequence, isNot(contains('FF')), reason: 'a check between every two automatic floods');
    expect(d.sequence, startsWith('CFCCF'), reason: 'every other flood turn stays quiet');
    expect(d.discovers, inInclusiveRange(19, 21), reason: 'checks still every 30 s');
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('Check every 1 min, Flood every 30 s: check, flood, quiet, flood, check', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => false;
    d.engine.checkEvery = const Duration(minutes: 1);
    await d.start();
    await d.drive(600);
    expect(d.sequence, startsWith('CFFCFF'));
    expect(d.discovers, inInclusiveRange(10, 11));
    expect(d.floods, inInclusiveRange(19, 21));
    for (var i = 1; i < d.floodTimes.length; i++) {
      expect(d.floodTimes[i].difference(d.floodTimes[i - 1]), greaterThanOrEqualTo(const Duration(seconds: 28)));
    }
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

  test('nobody answers on a mapped road: each "no answer" check is followed by a flood that tells a dead spot from the limiter', () async {
    final d = Drive(answers: false);
    d.engine.mappedHere = (lat, lon) => true;
    await d.start();
    await d.drive(200);
    expect(d.sequence, startsWith('CFCF'), reason: 'check (missed), 15 s, flood, 15 s, check, flood');
    expect(d.sequence, isNot(contains('CC')));
    expect(d.engine.discoveryMisses, inInclusiveRange(6, 7), reason: 't = 0, 30, ... 180 s');
    expect(d.floods, inInclusiveRange(6, 7));
    expect(d.engine.noAnswerSpots, hasLength(d.engine.discoveryMisses));
    expect(d.pings.where((p) => p.noAnswer).every((p) => !p.heardNothing), isTrue, reason: 'a check miss is "no answer", never a ping nobody heard');
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('an answered check on a mapped road clears the follow-up flood', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => true;
    await d.start();
    await d.drive(200);
    expect(d.floods, 0, reason: 'every check was answered');
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('a radio too old for zero-hop discovery: floods on unmapped roads, at the flood gap, listening in between', () async {
    final d = Drive(firmware: 7);
    d.engine.mappedHere = (lat, lon) => false;
    d.engine.floodMinGap = const Duration(minutes: 1);
    await d.start();
    await d.drive(420);
    expect(d.discovers, 0);
    expect(d.floods, inInclusiveRange(7, 8), reason: 't = 0, 60, ... 420 s');
    for (var i = 1; i < d.floodTimes.length; i++) {
      expect(d.floodTimes[i].difference(d.floodTimes[i - 1]), greaterThanOrEqualTo(const Duration(seconds: 58)));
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

  test('Ping now is one flood and counts against the cap: the next automatic flood waits the flood gap', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => false;
    d.engine.floodMinGap = const Duration(minutes: 1);
    await d.start(); // automatic flood at t = 0
    await d.drive(100);
    final before = d.floods;
    await d.engine.pingNow();
    expect(d.floods, before + 1);
    await d.drive(55);
    expect(d.floods, before + 1, reason: 'no automatic flood within a minute of the manual one');
    await d.drive(40);
    expect(d.floods, before + 2);
    await d.engine.stop();
  }, timeout: const Timeout(Duration(minutes: 3)));

  test('the scope shown with a flood', () async {
    final d = Drive();
    d.engine.mappedHere = (lat, lon) => false;
    d.engine.floodScopeLabel = floodScopeWords('');
    await d.start(); // check first, the flood 15 s on
    await d.drive(20);
    expect(d.statuses.any((s) => s.message == 'Pinging #wardriving, unscoped'), isTrue);
    expect(floodScopeWords('cmh'), 'scope #cmh');
    await d.engine.stop();
  });

  group('Stage 4: region rules, modes, back-off, new ground, Level 0', () {
    test('floods off (the driver\'s switch, a forced zero-hop region or budget 0): no flood at all, Ping now is a zero-hop check', () async {
      final d = Drive(answers: false);
      d.engine.mappedHere = (lat, lon) => true;
      d.engine.floodMinGap = null;
      d.engine.floodsOffWhy = 'Floods are off in Settings > Driving';
      await d.start();
      await d.drive(240);
      expect(d.floods, 0, reason: 'not even after a missed check');
      expect(d.discovers, greaterThanOrEqualTo(3));
      final checksBefore = d.discovers;
      await expectLater(d.engine.pingNow(), throwsA(isA<StateError>().having((e) => e.message, 'message', contains('No answer'))));
      expect(d.discovers, checksBefore + 1, reason: 'Ping now sent a check, not a flood');
      expect(d.floods, 0);
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('floods off on a radio too old for checks: Ping now says why, the status names the setting', () async {
      final d = Drive(firmware: 7);
      d.engine.mappedHere = (lat, lon) => false;
      d.engine.floodMinGap = null;
      d.engine.floodsOffWhy = 'Floods are off in Settings > Driving';
      await d.start();
      await d.drive(60);
      expect(d.floods + d.discovers, 0);
      expect(d.engine.current.message, contains('Floods are off in Settings > Driving'));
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
      expect(d.floods, inInclusiveRange(13, 14), reason: 't = 0, 30, ... 390');
      for (var i = 1; i < d.floodTimes.length; i++) {
        expect(d.floodTimes[i].difference(d.floodTimes[i - 1]), greaterThanOrEqualTo(const Duration(seconds: 28)));
      }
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
      expect(d.discovers, inInclusiveRange(5, 6), reason: 'one check per 2 minutes instead of one per 30 s: t = 0, 120, ... 600');
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('no back-off: nobody answers on a mapped road, checks keep going every 30 s with a flood 15 s after each; each miss is "no answer"', () async {
      final d = Drive(answers: false);
      d.engine.mappedHere = (lat, lon) => true;
      await d.start();
      await d.drive(600);
      expect(d.discovers, inInclusiveRange(20, 21), reason: 't = 0, 30, ... 600');
      expect(d.floods, inInclusiveRange(20, 21), reason: 'a flood after each miss');
      final na = d.pings.where((p) => p.noAnswer).toList();
      expect(na.length, d.engine.discoveryMisses);
      expect(na.every((p) => p.kind == PingKind.tx && p.echoes.isEmpty && p.neighbor == null && p.wireTag == null), isTrue);
      expect(na.every((p) => !p.heardNothing), isTrue, reason: 'never counted as a ping nobody heard');
      expect(DriveBatch.outcomeOf(na.first), 'no_answer');
      await d.engine.stop();
    }, timeout: const Timeout(Duration(minutes: 3)));

    test('a dead spot on an unmapped road: a flood nobody repeats every 30 s, each a gap on the map', () async {
      final d = Drive(answers: false);
      d.engine.mappedHere = (lat, lon) => false;
      await d.start();
      await d.drive(600);
      expect(d.floods, inInclusiveRange(19, 21));
      final gaps = d.pings.where((p) => p.heardNothing).toList();
      expect(gaps.length, d.floods, reason: 'every flood with no repeat is a ping nobody heard: red on the map, as in 1.0.18');
      expect(gaps.every((p) => p.wireTag != null), isTrue);
      // 2 floods a minute at 15 m/s (900 m a minute): 3.6 a mile, with a check between each two.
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
      expect(d.radio.sentFrames.lastWhere((f) => f[0] == 0x36), [0x36, 0], reason: 'the end of the drive takes the region off the radio again');
    }, timeout: const Timeout(Duration(minutes: 3)));
  });
}
