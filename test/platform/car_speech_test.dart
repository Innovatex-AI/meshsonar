// What Siri says for the hands-free commands (lib/platform/car_speech.dart).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/launch_reconnect.dart' show AskedConnect;
import 'package:meshsonar/app/connect_errors.dart' show ConnectProblem;
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/platform/car_speech.dart';

String clock(DateTime t) => '${t.hour}:${t.minute.toString().padLeft(2, '0')}';

void main() {
  test('spoken units and compass', () {
    expect(spokenDistance('2.3 mi'), '2.3 miles');
    expect(spokenDistance('1.0 mi'), '1.0 mile');
    expect(spokenDistance('850 m'), '850 meters');
    expect(spokenDistance('4.1 km'), '4.1 kilometers');
    expect(spokenDistance('300 ft'), '300 feet');
    expect(spokenCompass('NE'), 'northeast');
  });

  test('my repeaters: all OK, one quiet with its time, weak ones, and failures', () {
    expect(repeatersSpeech([for (var i = 0; i < 4; i++) {'name': 'R$i', 'status': 'ok'}], clock: clock),
        'All 4 of your repeaters are OK.');
    expect(repeatersSpeech([{'name': 'Hill', 'status': 'ok'}], clock: clock), 'Your repeater Hill is OK.');
    final quietAt = DateTime(2026, 12, 8, 18, 10).millisecondsSinceEpoch;
    expect(
      repeatersSpeech([
        {'name': 'Ridge Top', 'status': 'quiet', 'lastTsMs': quietAt},
        {'name': 'Barn', 'status': 'weak'},
        {'name': 'A', 'status': 'ok'},
        {'name': 'B', 'status': 'ok'},
      ], clock: clock),
      'Ridge Top has been quiet since 18:10. Barn is weak. 2 others are OK.',
    );
    expect(repeatersSpeech(null, clock: clock), contains("couldn't load"));
    expect(repeatersSpeech(const [], clock: clock), contains("haven't added"));
  });

  test('conditions: word and score, extra range, duct, best ahead; states', () {
    expect(
      conditionsSpeech({
        'state': 'ok',
        'word': 'Some extra range',
        'score': 4,
        'extraRangePct': 12,
        'bestWord': 'Good extra range',
        'bestAtMs': DateTime(2026, 12, 8, 21).millisecondsSinceEpoch,
      }, clock: clock),
      'Some extra range right now, 4 out of 10. Signals carry about 12 percent farther than usual. Good extra range expected around 21:00.',
    );
    expect(conditionsSpeech({'state': 'ok', 'word': 'Normal range', 'score': 1, 'extraRangePct': 2}, clock: clock),
        'Normal range right now, 1 out of 10.');
    expect(conditionsSpeech({'state': 'ok', 'word': 'Duct possible', 'score': 6, 'extraRangePct': -3, 'ductPossible': true}, clock: clock),
        'Duct possible right now, 6 out of 10. On average signals bend about normally, but one thin layer is bending them sharply, so a duct may form.');
    expect(conditionsSpeech({'state': 'nofix'}, clock: clock), contains("don't know where you are"));
    expect(conditionsSpeech({'state': 'none'}, clock: clock), contains("doesn't have radio conditions"));
  });

  test('drive to a gap: the spot in words, or why there is none', () {
    expect(gapSpeech({'title': 'Silent spot · 2.3 mi NE'}), 'Silent spot, 2.3 miles northeast. Opening directions.');
    expect(gapSpeech({'title': 'Not driven yet · 850 m S'}), 'Not driven yet, 850 meters south. Opening directions.');
    expect(gapSpeech(null), contains('Every place near you'));
    expect(gapSpeech(null, state: 'loading'), contains('Still loading'));
  });

  test('ping result: who heard it, best by SNR, names by key prefix', () {
    final names = {'aa11': 'Ridge Top', 'bb22': 'Barn', 'cc33': ''};
    DrivePing p(List<Echo> e) => DrivePing(id: '1', ts: DateTime.utc(2026), lat: 0, lon: 0, echoes: e);
    expect(pingSpeech(p(const []), names), 'Ping sent. No repeater heard it here.');
    expect(pingSpeech(p(const [Echo(repeater: 'aa', snrDb: 3)]), names), 'Heard by Ridge Top.');
    expect(
      pingSpeech(p(const [Echo(repeater: 'bb', snrDb: 1), Echo(repeater: 'AA', snrDb: 6.5), Echo(repeater: 'cc', snrDb: -2)]), names),
      'Heard by 3 repeaters, best Ridge Top.',
    );
    expect(pingSpeech(p(const [Echo(repeater: 'cc', snrDb: 2)]), names), 'Heard by an unnamed repeater.');
    expect(pingSpeech(null, names), contains("didn't go out"));
  });

  test('drive summary', () {
    expect(driveSummarySpeech(minutes: 42, pings: 118, heard: 72), 'Drive saved. 42 minutes, 118 pings, 61 percent heard by a repeater.');
    expect(driveSummarySpeech(minutes: 75, pings: 1, heard: 1), 'Drive saved. 1 hour 15 minutes, 1 ping, 100 percent heard by a repeater.');
    expect(driveSummarySpeech(minutes: 3, pings: 0, heard: 0), contains('No pings went out'));
  });

  test('Connect in the car says what is really the matter', () {
    expect(carConnectWords(AskedConnect.noRadio), 'Connect your radio on the iPhone once first.');
    expect(carConnectWords(AskedConnect.stillTrying, radio: 'V4'), 'Still looking for V4. It connects when it answers.');
    expect(carConnectWords(AskedConnect.noAnswer, radio: 'V4', problem: ConnectProblem.noAnswer), 'V4 did not answer. Check it is on and nearby.');
    expect(carConnectWords(AskedConnect.noAnswer, radio: 'V4', problem: ConnectProblem.phone, why: 'Bluetooth is off.'), 'Bluetooth is off.');
    expect(carConnectWords(AskedConnect.noAnswer, radio: 'V4', problem: ConnectProblem.pairing), contains('pairing failed'));
  });

  test('another region chosen in the app is said, not "nothing to map"', () {
    expect(gapSpeech(null, state: 'elsewhere'), contains('another region'));
  });
}
