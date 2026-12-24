// The site-config flags rfWindow and snrDaily, and `snrDaily` parsing with the 30-day trend numbers.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';
import 'package:meshsonar/core/repeater_detail_api.dart';
import 'package:meshsonar/core/snr_trend.dart';

DailySnr d(int day, double? mean, int n) => DailySnr(DateTime.utc(2026, 10, day), mean, n);

void main() {
  group('site-config capability flags', () {
    test('rfWindow and snrDaily read from capabilities; absent = off', () {
      final on = SiteConfig(region: const RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com'), capabilities: parseCapabilities({'rfWindow': true, 'snrDaily': true}));
      expect(on.rfWindow && on.snrDaily, isTrue);
      final off = SiteConfig(region: const RegionInfo(slug: 'cmh', url: 'https://cmh.meshsonar.com'), capabilities: parseCapabilities({'rfWindow': false}));
      expect(off.rfWindow || off.snrDaily, isFalse);
    });
  });

  group('snrDaily parser', () {
    Map<String, dynamic> body(Object? daily) => {
          'status': {'state': 'ready'},
          'row': null,
          'snrDaily': ?daily,
        };

    test('absent field = null (not shown), never an empty list of zeros', () {
      expect(RepeaterDetailData.parse(body(null)).snrDaily, isNull);
      expect(RepeaterDetailData.parse(body('x')).snrDaily, isNull);
    });

    test('sorted, deduped, garbage skipped, a mean without readings is a gap, unknown stays null', () {
      final r = RepeaterDetailData.parse(body([
        {'day': '2026-10-24', 'meanDb': 4.5, 'n': 3},
        {'day': '2026-10-22', 'meanDb': null, 'n': 0},
        {'day': '2026-10-23', 'meanDb': 9, 'n': 0}, // no readings behind it
        {'day': 'Oct 21', 'meanDb': 1, 'n': 1},
        {'day': '2026-10-20', 'meanDb': 'x', 'n': 2},
        7,
        {'meanDb': 2, 'n': 1},
        {'day': '2026-10-24', 'meanDb': 5.5, 'n': 4}, // duplicate: the later row wins
      ]));
      final s = r.snrDaily!;
      expect([for (final x in s) x.day.day], [20, 22, 23, 24]);
      expect(s[0].meanDb, isNull);
      expect(s[2].meanDb, isNull);
      expect(s.last.meanDb, 5.5);
      expect(s.last.n, 4);
    });

    test('keeps at most 30 days (the newest)', () {
      final rows = [for (var i = 0; i < 40; i++) {'day': DateTime.utc(2026, 9, 1).add(Duration(days: i)).toIso8601String().substring(0, 10), 'meanDb': 1.0, 'n': 1}];
      final s = RepeaterDetailData.parse(body(rows)).snrDaily!;
      expect(s, hasLength(30));
      expect(s.last.day, DateTime.utc(2026, 10, 10));
    });
  });

  group('SnrTrend', () {
    test('no data', () {
      final t = SnrTrend.of([d(1, null, 0), d(2, null, 0)]);
      expect(t.hasData, isFalse);
      expect(t.sentence, isNull);
      expect(SnrTrend.of(const []).hasData, isFalse);
    });

    test('summary numbers; no sentence under 7 days with readings', () {
      final t = SnrTrend.of([d(1, 2, 4), d(2, null, 0), d(3, 6, 1), d(4, -1, 2)]);
      expect(t.daysWithData, 3);
      expect(t.days, 4);
      expect(t.readings, 7);
      expect(t.minDb, -1);
      expect(t.maxDb, 6);
      expect(t.latest!.day.day, 4);
      expect(t.sentence, isNull);
    });

    test('trend: stronger, weaker, steady, with the compared window named', () {
      List<DailySnr> days(List<double> v) => [for (var i = 0; i < v.length; i++) d(i + 1, v[i], 2)];
      final up = SnrTrend.of(days([0, 0, 0, 0, 0, 0, 0, 3, 3, 3, 3, 3, 3, 3]));
      expect(up.sentence, 'The last 7 days with readings against the 7 before: about 3.0 dB stronger.');
      final down = SnrTrend.of(days([9, 5, 5, 5, 2.5, 2.5, 2.5]));
      expect(down.compareDays, 3);
      expect(down.sentence, contains('about 2.5 dB weaker'));
      final flat = SnrTrend.of(days([4, 4, 4, 4.4, 4.2, 3.9, 4.1]));
      expect(flat.sentence, endsWith('steady within 1 dB.'));
    });
  });
}
