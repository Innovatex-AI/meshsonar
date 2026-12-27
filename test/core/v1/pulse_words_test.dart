import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/time_format.dart';
import 'package:meshsonar/core/v1/network_api.dart';
import 'package:meshsonar/core/v1/pulse_words.dart';

PulseEvent ev(String kind, String title, String detail, Map<String, Object?> evidence) =>
    PulseEvent.tryParse({'id': 'pl_1', 'kind': kind, 'severity': 'warn', 'state': 'open', 'title': title, 'detail': detail, 'evidence': evidence})!;

void main() {
  final now = DateTime.utc(2026, 12, 24, 9);
  String at(DateTime t) => timeOrShortDateTime(t, now: now);

  test('a quiet repeater: when it was last heard, on the person\'s clock', () {
    final w = pulseWords(
        ev('repeater_silent', 'Hilltop went quiet', 'Not heard since 2026-12-22 20:51 UTC (14 h); it was heard in 150 of the 168 hours before, and other nodes in the region are still heard.',
            {'lastHeardAt': '2026-12-22T20:51:32.000Z', 'heardHours7d': 150}),
        now: now);
    expect(w.title, 'Hilltop went quiet');
    expect(w.detail, 'Last heard ${at(DateTime.utc(2026, 12, 22, 20, 51, 32))}. It was heard in 150 of the 168 hours before. Other nodes in the region are still heard.');
  });

  test('the end of a quiet repeater is that it was heard again', () {
    expect(pulseEndWord(ev('repeater_silent', 'T', 'D', const {})), 'Heard again');
    expect(pulseEndWord(ev('traffic_spike', 'T', 'D', const {})), 'Ended');
  });

  test('traffic up and down', () {
    const d = '3661 transmissions (copies on distinct paths, relays included) of 518 distinct packets in the hour from 00:00 UTC against a usual 669 transmissions (median of the same hour over 14 days), mostly channel messages.';
    final hour = DateTime.utc(2026, 12, 23);
    final up = pulseWords(ev('traffic_spike', 'Traffic 5.5x the usual for this hour', d, {'hour': '2026-12-23T00:00:00.000Z', 'expected': 669, 'observed': 3661}), now: now);
    expect(up.title, 'Traffic 5.5 times the usual');
    expect(up.detail, 'In the hour from ${at(hour)}: 3,661 heard, repeats included. Usual for that hour: 669. Mostly channel messages.');
    final down = pulseWords(ev('traffic_drop', 'Traffic 18% of the usual for two hours', 'x.', {'hour': '2026-12-23T00:00:00.000Z', 'expected': 549, 'observed': 97}), now: now);
    expect(down.title, 'Traffic down to 18% of the usual');
    expect(down.detail, endsWith('Usual for that hour: 549.'));
  });

  test('an observer that hears little', () {
    final w = pulseWords(ev('observer_deaf', 'An observer hears 1% of its usual traffic', 'x', {'hour': '2026-12-23T16:00:00.000Z', 'expected': 221, 'observed': 1}), now: now);
    expect(w.detail, contains('it heard 1 packet. Usual: 221. The rest of the region was as usual.'));
  });

  test('an observer that hears little is named, or has its short ID', () {
    final j = {
      'id': 'pl_1', 'kind': 'observer_deaf', 'severity': 'info', 'state': 'open', 'title': 'An observer hears 4% of its usual traffic', 'detail': 'x', //
      'evidence': {'hour': '2026-12-23T16:00:00.000Z', 'expected': 68, 'observed': 3, 'observer': 'f1cd1b62dda29cb2'},
      'region': {'slug': 'msp', 'name': 'Twin Cities, MN'},
    };
    expect(pulseWords(PulseEvent.tryParse(j)!, now: now).title, 'Observer F1CD1B hears 4% of its usual traffic');
    expect(PulseEvent.tryParse(j)!.regionName, 'Twin Cities, MN');
    final named = PulseEvent.tryParse({...j, 'subjects': [{'key': 'f1cd1b62dda29cb2', 'name': 'Roof OBS', 'role': 'observer'}]})!;
    expect(pulseWords(named, now: now).title, 'Roof OBS hears 4% of its usual traffic');
  });

  test('without its numbers, or a kind not known here, the server\'s words stay', () {
    expect(pulseWords(ev('repeater_silent', 'T', 'D', const {})), (title: 'T', detail: 'D'));
    expect(pulseWords(ev('something_new', 'T', 'D', {'hour': '2026-12-23T16:00:00.000Z'})), (title: 'T', detail: 'D'));
  });
}
