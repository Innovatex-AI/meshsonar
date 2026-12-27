// The drive report's numbers (lib/core/drive_analysis.dart). The website's copy of this drive and of the expected values is
// src/components/me/drive-analysis.test.ts in meshcore-insights: keep the two the same.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/drive_analysis.dart';
import 'package:meshsonar/core/heard.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/core/privacy_zones.dart';

final t0 = DateTime.utc(2026, 12, 20, 20);
const degPerKm = 1000 / 111195.0802;

/// A ping [km] north of the start.
DrivePing p(int sec, double km, {List<Echo> echoes = const [], Neighbor? near, bool none = false, String? tag, double? mps, PingKind kind = PingKind.tx}) =>
    DrivePing(id: '$sec', ts: t0.add(Duration(seconds: sec)), lat: 40 + km * degPerKm, lon: -83, echoes: echoes, neighbor: near, noAnswer: none, wireTag: tag, speedMps: mps, kind: kind);

final lookup = RepeaterLookup([
  (RepeaterSource.cmat, const [
    RepeaterRef(key: 'aa11bb22', name: 'North', lat: 40.0, lon: -83.0),
    RepeaterRef(key: 'cc33dd44', name: 'Hill', lat: 40 + 10 * degPerKm, lon: -83.0),
    RepeaterRef(key: 'ee550001', name: 'Twin A', lat: 40.0, lon: -83.0),
    RepeaterRef(key: 'ee550002', name: 'Twin B', lat: 40.0, lon: -83.0),
  ]),
]);

final drive = [
  // Flood, two direct replies.
  p(0, 0, tag: 'a', mps: 0, echoes: const [Echo(repeater: 'aa11', snrDb: 10, rssiDbm: -80, hops: 1, delayMs: 400), Echo(repeater: 'ee55', snrDb: 2, hops: 1, delayMs: 900)]),
  // Nearby check, measured both ways; the answer is listed twice, under a short and a long id.
  p(60, 1, mps: 16, echoes: const [Echo(repeater: 'aa11', snrDb: 6, rssiDbm: -90, hops: 1)], near: const Neighbor(repeater: 'aa11bb22', localSnrDb: 6, localRssiDbm: -90, remoteSnrDb: 9)),
  // Flood without a reply, then a nearby check without one.
  p(120, 2, tag: 'b', mps: 16),
  p(180, 3, none: true, mps: 16),
  // Overheard only.
  p(200, 3, kind: PingKind.rx, echoes: const [Echo(repeater: 'cc33', snrDb: -9, hops: 1)]),
  // Flood answered through another repeater: an answer, but no signal.
  p(240, 4, tag: 'c', mps: 16, echoes: const [Echo(repeater: 'cc33', snrDb: 11, hops: 2, delayMs: 2500)]),
  // Parked.
  p(600, 4, tag: 'd', mps: 0, echoes: const [Echo(repeater: 'cc33', snrDb: -8, rssiDbm: -118, hops: 1, delayMs: 1000)]),
];

DriveAnalysis run({List<bool>? hidden, DateTime? from, String? only}) => DriveAnalysis.compute(pings: drive, lookup: lookup, hidden: hidden, from: from, onlyRepeater: only);

void main() {
  test('answers: floods and nearby checks apart, an unanswered check counts, an overheard packet is no ping', () {
    final a = run();
    expect(a.all, const Answered(4, 6));
    expect(a.floods, const Answered(3, 4));
    expect(a.checks, const Answered(1, 2));
    expect(a.all.percent, 67);
    expect(const Answered(0, 0).percent, isNull);
  });

  test('every ping falls in one signal band; a relayed reply has no signal of its own', () {
    final a = run();
    // Excellent 10, Good 6, Edge -8, relayed, and two without a reply.
    expect(a.byBand, [2, 1, 0, 0, 1, 1, 1]);
    expect(a.snrBins, {10.0: 1, 0.0: 1, 5.0: 1, -10.0: 1});
    expect(a.medianSnr, 6);
    expect(a.bestSnr, 10);
  });

  test('a repeater heard under a short and a long id is one row with one reading per ping', () {
    final north = run().named.firstWhere((r) => r.label == 'North');
    expect(north.replies, 2);
    expect(north.replySnr, [10.0, 6.0]);
    expect(north.medianReplyRssi, -85);
    expect((north.youHeardIt, north.itHeardYou), (6.0, 9.0));
    expect(north.farthestM, closeTo(1000, 1));
  });

  test('replies and overheard packets stay apart', () {
    final hill = run().named.firstWhere((r) => r.label == 'Hill');
    expect((hill.replies, hill.overheard), (2, 1));
    expect((hill.medianReplySnr, hill.medianOverheardSnr), (-8.0, -9.0));
    expect(run().farthest!.label, 'Hill');
  });

  test('an id that fits two repeaters is counted, not named', () {
    final a = run();
    expect(a.unnamedCount, 1);
    expect(a.named.map((r) => r.label), ['Hill', 'North']); // two replies each, Hill was also overheard
  });

  test('speed, reply time, distance and the longest gap', () {
    final a = run();
    expect(a.bySpeed, const [Answered(2, 2), Answered(0, 0), Answered(0, 0), Answered(2, 4), Answered(0, 0)]);
    expect(a.byReplyTime, [1, 1, 1, 1]);
    expect(a.medianReplyMs, 950);
    expect(a.distanceM, closeTo(4000, 1));
    expect(a.moving, const Duration(seconds: 220)); // the 3 km ping and the overheard packet are at one place
    expect(a.longestGap!.duration, const Duration(minutes: 6));
    expect(a.longestGap!.meters, closeTo(0, 1));
    expect(a.medianByDistance, everyElement(isNull)); // no group has three replies
  });

  test('one part of the drive, and one repeater', () {
    expect(run(from: t0.add(const Duration(seconds: 120))).all, const Answered(2, 4));
    final only = run(only: 'cc33');
    expect(only.all, const Answered(2, 6));
    expect(only.repeaters.single.label, 'Hill');
  });

  test('hidden places: the start, the end and zones; they give no distance, the counts stay', () {
    expect(hiddenPlaces(drive), everyElement(isFalse));
    final ends = hiddenPlaces(drive, trimM: 500);
    expect(ends, [true, false, false, false, false, true, true]);
    final zone = hiddenPlaces(drive, zones: const [PrivacyZone(lat: 40 + 2 * degPerKm, lon: -83, radiusM: 300)]);
    expect(zone, [false, false, true, false, false, false, false]);
    final a = run(hidden: ends);
    expect(a.all, run().all);
    expect(a.named.map((r) => r.distancesM.length), [1, 1]);
    expect(a.sent.map((s) => s.hidden), [true, false, false, false, true, true]);
    expect(hiddenPlaces(const [], trimM: 500), isEmpty);
  });

  test('a repeater heard only at hidden places has no nearest and no farthest: they would give the parking spot away', () {
    final north = run(hidden: [true, true, false, false, false, false, false]).named.firstWhere((r) => r.label == 'North');
    expect(north.distancesM, isEmpty);
    expect([north.nearestM, north.farthestM], [null, null]);
    expect(run(hidden: List.filled(drive.length, true)).farthest, isNull);
  });

  test('a drive that comes back past its start hides that place too', () {
    final loop = [p(0, 0), p(60, 3), p(120, 0.2), p(180, 3), p(240, 6)];
    expect(hiddenPlaces(loop, trimM: 500), [true, false, true, false, true]);
  });

  test('earlier drives are compared on the same count', () {
    const drives = [(answered: 30, pings: 40, unansweredChecks: 10), (answered: 9, pings: 10, unansweredChecks: 0), (answered: 0, pings: 0, unansweredChecks: 0)];
    final same = earlierReplyRate(drives, withChecks: true);
    expect((same.rate, same.drives), (const Answered(30, 50), 1));
    final without = earlierReplyRate(drives, withChecks: false);
    expect((without.rate, without.drives), (const Answered(39, 50), 2));
  });

  test('no pings', () {
    final a = DriveAnalysis.compute(pings: const []);
    expect(a.all, const Answered(0, 0));
    expect((a.medianSnr, a.longestGap, a.farthest, a.medianReplyMs), (null, null, null, null));
  });
}
