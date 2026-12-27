import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/repeater_health.dart';

void main() {
  test('observer uplink parses the measured strings', () {
    final ok = ObserverStatus.parse({
      'get mqtt.status': '> msgs: on, 1: analyzer-us (ok), 2: meshmapper (ok), 3: okimesh-1 (ok), 4: meshomatic (ok), 5: custom (ok), q:1',
      'get mqtt.stats': '> Free=134020 Max=120820 q:1/50 Outbox=0 drops=0/0 | s1=963/0',
      'get mqtt1.diag': '> mqtt1: ok, dc:76, first_disc:148510s, no errors',
      'get mqtt6.diag': '> not configured',
      'get mqtt.ntp.diag': 'pool.ntp.org ok\ntime.google.com ok',
    });
    expect(ok.slots.length, 5);
    expect(ok.slots.last.name, 'custom');
    expect(ok.queueLen, 1);
    expect(ok.disconnects, 76);
    expect(ok.ntpOk, isTrue);
    final bad = ObserverStatus.parse({'get mqtt.status': '> msgs: on, 1: a (ok), 2: meshmapper (connecting), q:40', 'get mqtt.stats': 'q:40/50 drops=3/1'});
    expect(bad.slots.last.ok, isFalse);
    expect(bad.slots.last.state, 'connecting');
    expect((bad.queueLen, bad.queueMax, bad.drops, bad.failed), (40, 50, 3, 1));
    expect(ObserverStatus.parse({}).slots, isEmpty);
  });
}
