// The MeshSonar radio's settings over Bluetooth: the frames, the answer joined from its parts, a radio that does not know
// the command, and the start sequence of a stock MeshCore companion, which never gets a MeshSonar command.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/msradio/msradio.dart';
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/radio_bt_api.dart';
import 'package:meshsonar/radio/simulator.dart';

void main() {
  test('a long request is cut into frames the link carries and joined again, in any order', () {
    final text = 'POST /settings\n${List.filled(500, 'x').join()}';
    final frames = encodeBtApiRequest(7, text);
    expect(frames, hasLength(4));
    expect(frames.every((f) => f.length <= btApiMaxFrame && f[0] == 0xF4 && f[1] == 7), isTrue);
    final j = BtApiJoiner(BtApiCode.request);
    ({int id, Uint8List bytes})? whole;
    for (final f in [frames[3], frames[0], frames[0], frames[2], frames[1]]) {
      whole = j.take(f) ?? whole;
    }
    expect(whole!.id, 7);
    expect(utf8.decode(whole.bytes), text);
  });

  test('frames of another command, broken ones and an old request\'s answer are passed over', () async {
    final pushes = StreamController<Uint8List>.broadcast();
    final api = RadioBtApi(
      write: (f) async {
        pushes.add(Uint8List.fromList([0xE8, 1, 2]));
        pushes.add(Uint8List.fromList([0xFC, f[1], 5, 2]));
        encodeBtApiResponse(f[1] - 1, 500, utf8.encode('old')).forEach(pushes.add);
        encodeBtApiResponse(f[1], 404, utf8.encode('new')).forEach(pushes.add);
      },
      pushes: pushes.stream,
      refusals: const Stream.empty(),
    );
    final (status, body) = await api.call('GET', '/info');
    expect((status, utf8.decode(body)), (404, 'new'));
  });

  test('no answer: a timeout, not a hang', () async {
    final api = RadioBtApi(
        write: (_) async {}, pushes: StreamController<Uint8List>.broadcast().stream, refusals: const Stream.empty(), timeout: const Duration(milliseconds: 20));
    await expectLater(api.call('GET', '/info'), throwsA(isA<TimeoutException>()));
  });

  test('right after a connect the request waits behind the contacts: the time counts from when it is on its way', () async {
    final pushes = StreamController<Uint8List>.broadcast();
    final api = RadioBtApi(
      write: (f) async {
        await Future<void>.delayed(const Duration(milliseconds: 120));
        encodeBtApiResponse(f[1], 200, utf8.encode('late')).forEach(pushes.add);
      },
      pushes: pushes.stream,
      refusals: const Stream.empty(),
      timeout: const Duration(milliseconds: 40),
    );
    expect(utf8.decode((await api.call('GET', '/info')).$2), 'late');
  });

  test('no link: the words are about Bluetooth, not Wi-Fi', () async {
    final api = MsRadioApi(baseUrl: MsBtClient.base, client: MsBtClient(() => null));
    await expectLater(api.info(), throwsA(isA<MsRadioError>().having((e) => e.message, 'message', isNot(contains('Wi-Fi')))));
  });

  test('over the real link: a radio that answers ERR 1 is asked once, and the next command keeps its own reply', () async {
    final t = SimulatedTransport(meshSonar: true);
    final link = MeshCoreCompanionLink(t);
    await link.start();
    final api = RadioBtApi(write: link.sendNoReply, pushes: link.rawPushes, refusals: link.refusedCommands);
    await expectLater(api.call('GET', '/info'), throwsA(isA<RadioBtApiRefused>()));
    await expectLater(api.call('GET', '/status'), throwsA(isA<RadioBtApiRefused>()));
    expect(t.sentFrames.where((f) => f[0] == BtApiCode.request), hasLength(1));
    expect(await link.getChannel(0), isNotNull);
    await link.close();
  });

  test('settings read and written over Bluetooth, no request on the network', () async {
    final radio = FakeMsRadio()..latency = Duration.zero;
    final api = MsRadioApi(baseUrl: MsBtClient.base, client: radio.bluetoothClient());
    expect((await api.info()).key, radio.keyHex);
    expect((await api.status()).device, isNotNull);
    await api.setUplink(share: false);
    expect(radio.share, isFalse);
    await api.setUplink(share: true);
    expect((await api.uplink()).uplink?.share, isTrue);
  });

  test('a stock MeshCore companion never gets a MeshSonar command: every byte the app starts with is in MeshCore\'s list', () async {
    final t = SimulatedTransport();
    final link = MeshCoreCompanionLink(t);
    await link.start();
    await link.listChannels();
    await link.sync.firstDrainDone.timeout(const Duration(seconds: 5), onTimeout: () {});
    expect(t.sentFrames.map((f) => f[0]).toSet().where((c) => c > 68), isEmpty);
    expect(t.sentFrames.first[0], 22, reason: 'DEVICE_QUERY first, as the official app does');
    expect(t.sentFrames[1][0], 1, reason: 'then APP_START');
    await link.close();
  });
}
