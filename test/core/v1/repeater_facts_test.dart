// The owner's facts of a repeater: read as sent, missing stays missing, gaps filled from the page's other answers only.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/time_format.dart';
import 'package:meshsonar/core/v1/insights_api.dart' show InsightsOverview;
import 'package:meshsonar/core/v1/nodes_api.dart';

Map<String, Object?> answer(Map<String, Object?> facts) =>
    {'verdict': 'attention', 'headline': 'Weaker than most repeaters here', 'region': {'slug': 'cmh', 'name': 'Columbus, US'}, 'findings': [], 'facts': facts};

void main() {
  setUp(() => activeTimeZone = TimeZonePreference.utc);
  tearDown(() => activeTimeZone = TimeZonePreference.phone);

  test('every field as the server sends it', () {
    final f = RepeaterFacts.fromJson(answer({
      'lastHeardAt': '2026-12-26T22:40:00Z', 'lastHeardBy': 'EASTON', 'hoursHeard7d': 68, 'hoursKnown7d': 168, 'relayed24h': 400, 'relayed7d': 5764,
      'neighbours': 20, 'neighboursNotSeen2d': 2, 'strongestNeighbour': {'name': 'SolarShed', 'snrDb': 5.5}, 'regionPackets24h': 6958, 'regionPackets7d': 39956,
      'regionShare24h': 0.0575, 'regionShare7d': 0.144, 'regionRank': 10, 'regionRankOf': 100, 'days': [['2026-12-20', 957, 5774, 33500], ['2026-12-21', 1252, 0, 0], 'junk'],
      'batteryMv': 3896, 'batteryAt': '2026-12-25T23:33:00Z', 'batteryOwn': false, 'batteryTempC': 7, 'regions': ['*'], 'sharedPrefix': {'bytes': 1, 'others': 0}, 'clockSkewS': 8,
    }));
    expect((f.lastHeardBy, f.hoursHeard7d, f.relayed24h, f.relayed7d, f.neighbours, f.neighboursNotSeen2d), ('EASTON', 68, 400, 5764, 20, 2));
    expect((f.strongestName, f.strongestSnrDb, f.regionShare24h, f.regionRank, f.regionRankOf, f.regionSlug), ('SolarShed', 5.5, 0.0575, 10, 100, 'cmh'));
    expect((f.batteryMv, f.batteryOwn, f.batteryTempC, f.clockSkewS), (3896, false, 7.0, 8.0));
    expect(f.regions, ['*']);
    expect(f.days, hasLength(2));
    expect(f.days.first.share, closeTo(957 / 5774, 1e-9));
    expect(f.days.first.timesHeard, closeTo(5.8, .01));
    expect((f.days.last.share, f.days.last.timesHeard), (null, null), reason: 'no region packets that day: no share, never a division by 0');
    expect(f.trafficShared, isFalse);
  });

  test('an answer of a server without facts, or junk, is all unknown', () {
    for (final d in [answer({}), {'verdict': 'healthy'}, null, 'x', []]) {
      final f = RepeaterFacts.fromJson(d);
      expect((f.batteryMv, f.relayed24h, f.neighbours, f.regionShare24h, f.lastHeardAt), (null, null, null, null, null));
      expect(f.days, isEmpty);
    }
  });

  test('a shared 1-byte Short ID with nothing counted is "not counted", with a count it is shown', () {
    RepeaterFacts f(int? n, int bytes, int others) => RepeaterFacts.fromJson(answer({'relayed24h': n, 'relayed7d': n, 'sharedPrefix': {'bytes': bytes, 'others': others}}));
    expect(f(0, 1, 2).trafficShared, isTrue);
    expect(f(null, 1, 2).trafficShared, isTrue);
    expect(f(12, 1, 2).trafficShared, isFalse);
    expect(f(0, 2, 2).trafficShared, isFalse);
    expect(f(0, 1, 0).trafficShared, isFalse);
  });

  test('from the page alone: the neighbors of the list, and how many were last seen over 2 days ago', () {
    final now = DateTime.utc(2026, 12, 26, 22);
    NeighbourRow n(String k, Duration? ago) => NeighbourRow(node: PacketNode(key: k, name: k), avgSnr: 5, lastAt: ago == null ? null : now.subtract(ago));
    final rows = [n('a', const Duration(hours: 1)), n('b', const Duration(hours: 48)), n('c', const Duration(hours: 49))];
    NodePage page(List<NeighbourRow>? r) => NodePage(detail: NodeDetail(key: 'k'), neighbours: r);
    final f = const RepeaterFacts().withPage(page(rows), now: now);
    expect((f.neighbours, f.neighboursNotSeen2d), (3, 1));
    final g = const RepeaterFacts().withPage(page([...rows, n('d', null)]), now: now);
    expect((g.neighbours, g.neighboursNotSeen2d), (4, 1), reason: 'one without a time counts as here');
    final h = const RepeaterFacts().withPage(page([n('d', null), n('e', null)]), now: now);
    expect((h.neighbours, h.neighboursNotSeen2d), (2, null), reason: 'none has a time: nothing is said about it');
    final some = const RepeaterFacts(neighbours: 2).withPage(page([rows.first, n('d', null)]), now: now);
    expect((some.neighbours, some.neighboursNotSeen2d), (2, null), reason: 'none is known to be missing, one has no time: "all seen" would be a guess');
    final older = const RepeaterFacts(neighbours: 3).withPage(page(rows), now: now);
    expect((older.neighbours, older.neighboursNotSeen2d), (3, 1), reason: 'a server that only counts them: the tile and the list say the same');
    expect(const RepeaterFacts().withPage(page(null)).neighbours, isNull);
    final own = const RepeaterFacts(neighbours: 20, neighboursNotSeen2d: 2).withPage(page(rows), now: now);
    expect((own.neighbours, own.neighboursNotSeen2d), (20, 2), reason: 'the server counts first');
  });

  test('the strongest neighbor: the best average signal of those seen in the last 2 days, as the server picks it', () {
    final now = DateTime.utc(2026, 12, 26, 22);
    NeighbourRow n(String? name, double? snr, int hours) => NeighbourRow(node: PacketNode(key: '$name$snr', name: name), avgSnr: snr, lastAt: now.subtract(Duration(hours: hours)));
    final page = NodePage(detail: NodeDetail(key: 'k'), neighbours: [n('Far', 9, 72), n(null, 8, 1), n('Near', 2, 1), n('Weak', -4, 1), n('Silent', null, 1)]);
    final f = const RepeaterFacts().withPage(page, now: now);
    expect((f.strongestName, f.strongestSnrDb), ('Near', 2.0));
    final older = const RepeaterFacts(neighbours: 5).withPage(page, now: now);
    expect((older.strongestName, older.strongestSnrDb), ('Near', 2.0), reason: 'a server that counts them but does not name one');
    final own = const RepeaterFacts(neighbours: 5, neighboursNotSeen2d: 1, strongestName: 'SolarShed', strongestSnrDb: 5.5).withPage(page, now: now);
    expect((own.strongestName, own.strongestSnrDb), ('SolarShed', 5.5), reason: 'the server comes first');
    final none = const RepeaterFacts(neighbours: 5, neighboursNotSeen2d: 5).withPage(page, now: now);
    expect((none.strongestName, none.strongestSnrDb), (null, null), reason: 'the server says nobody: nothing is filled in');
  });

  test('hours: seven calendar days, not covered is null, silent is 0', () {
    final t0 = DateTime.utc(2026, 12, 20, 5);
    final days = heardDays([(t0, 3, 1), (t0.add(const Duration(hours: 2)), 70, 60), (t0.add(const Duration(days: 1)), 1, null)]);
    expect(days.map((d) => d.day.day), [20, 21]);
    expect(days.first.hours.sublist(4, 9), [null, 3, 0, 70, 0]);
    expect(days.last.hours[5], 1);
    expect(days.last.hours[6], isNull);
    // nobody in the region heard anything on the 20th: its empty hours are not counted, never "None"
    final dark = heardDays([(t0, 3, 1), (t0.add(const Duration(hours: 2)), 0, 0), (t0.add(const Duration(days: 1)), 0, null)],
        facts: [FactDay(DateTime.utc(days.first.day.year, days.first.day.month, 20), 0, regionPackets: 0)]);
    expect(dark.first.hours.sublist(4, 9), [null, 3, null, null, null]);
    expect(dark.last.hours[5], 0);
    // The server names only the hours with packets: a quiet repeater's days still end today.
    final quiet = heardDays([(t0, 3, 1)], now: t0.add(const Duration(days: 2, minutes: 10)));
    expect(quiet, hasLength(3));
    expect(quiet.first.hours[t0.hour], 3);
    expect(quiet.expand((d) => d.hours).whereType<int>(), hasLength(48), reason: 'the full hours up to now; the running hour is not counted yet');
    expect(heardDays([(t0, 3, 1)], now: t0.subtract(const Duration(hours: 5))), hasLength(1), reason: 'a clock behind the server cuts nothing');
    expect(heardDays(const []), isEmpty);
    expect(heardDays([for (var h = 0; h < 24 * 9; h++) (t0.add(Duration(hours: h)), 1, null)]), hasLength(7));
  });

  test('what it carries: its own adverts come off, a type the region did not hear is left out', () {
    final a = NodeActivity(types: const {'REQ': 27, 'ADVERT': 20, 'TXT_MSG': 5}, timeline: [(DateTime.utc(2026), 52, 48)]);
    final o = InsightsOverview(typeMix: const [('REQ', 100, null), ('ADVERT', 100, null), ('GRP_TXT', 10, null)]);
    expect(carriedShares(a, o), [('Requests', .27), ('Channel messages', 0.0), ('Adverts', .16)]);
    expect(carriedShares(NodeActivity(types: const {'REQ': 1}, timeline: [(DateTime.utc(2026), 1, null)]), o), isEmpty, reason: 'relays not known');
    // it shares its short ID: the types are its own adverts and a few more, not the 48 it passed on
    expect(carriedShares(NodeActivity(types: const {'ADVERT': 9}, timeline: [(DateTime.utc(2026), 52, 48)]), o), isEmpty, reason: 'types of a part only');
  });
}
