// SET_RADIO_PARAMS and SET_ADVERT_LATLON against MeshCore v1.19 (fw code 14): never write a stale repeat flag, use the
// radio's own repeat frequencies, and clear a first position on undo.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/radio_presets.dart';
import 'package:meshsonar/chat/channel_secret.dart' show hashtagSecret16;
import 'package:meshsonar/radio/crypto.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/tools/radio_setup.dart';
import 'package:meshsonar/radio/tools/tool_frames.dart';

import '../../support/device_radio_fake.dart';

void main() {
  Uint8List last(DeviceRadioFake r, int cmd) => r.sent.lastWhere((s) => s.frame[0] == cmd).frame;

  test('ALLOWED_REPEAT_FREQ [26]([low u32][high u32])...; a cut pair is ignored', () {
    expect(encodeGetAllowedRepeatFreq(), [60]);
    final f = decodeFrame(Uint8List.fromList([26, 0x68, 0x9B, 0x06, 0, 0x68, 0x9B, 0x06, 0, 1, 2]));
    expect((f as AllowedRepeatFreqFrame).ranges, [(433000, 433000)]);
    expect((decodeFrame(Uint8List.fromList([26])) as AllowedRepeatFreqFrame).ranges, isEmpty);
  });

  test('codes this app does not know are skipped, not an error', () {
    for (final c in [30, 31, 0x7F, 0x91, 0x9F, 0xF0]) {
      expect(decodeFrame(Uint8List.fromList([c, 1, 2])), isA<UnknownFrame>(), reason: '$c');
      expect(decodeFrame(Uint8List.fromList([c])), isA<UnknownFrame>(), reason: '$c');
    }
    expect((decodeFrame(Uint8List.fromList([1, 99])) as ErrFrame).code, 99);
  });

  test('a frequency change keeps repeat mode another app turned on since the page was read', () async {
    final r = DeviceRadioFake()..freqKhz = 918000;
    final s = RadioSetupTool(r);
    await s.read();
    r.repeat = true;
    final res = await s.applyRadioParams(const RadioParams(918000, 62500, 8, 5));
    expect(res.ok, isTrue, reason: res.message);
    final f = last(r, ToolCmd.setRadioParams);
    expect(f.length, 12);
    expect(f[11], 1);
  });

  test('nothing is written when the repeat flag cannot be read', () async {
    final r = DeviceRadioFake();
    final s = RadioSetupTool(r);
    await s.read();
    final h = r.onSend!;
    r.onSend = (f) => f[0] == Cmd.deviceQuery ? const ErrFrame(ErrCode.badState) : h(f);
    final res = await s.applyRadioParams(const RadioParams(910525, 62500, 8, 5));
    expect(res.ok, isFalse);
    expect(res.message, 'Could not read the radio first. Nothing was changed.');
    expect(r.sent.where((x) => x.frame[0] == ToolCmd.setRadioParams), isEmpty);
  });

  test('repeat mode follows the frequencies the radio reports', () async {
    final r = DeviceRadioFake()
      ..freqKhz = 915000
      ..repeatRanges = const [(902000, 928000)];
    final s = RadioSetupTool(r);
    await s.read();
    expect(s.canRepeatAt(915000), isTrue);
    expect(s.canRepeatAt(869495), isFalse);
    expect(s.repeatFreqLabel, '902.000 to 928.000 MHz');
    expect((await s.setRepeat(true)).ok, isTrue);
    expect(r.repeat, isTrue);
  });

  test('without that answer the three MeshCore frequencies apply', () async {
    final s = RadioSetupTool(DeviceRadioFake());
    await s.read();
    expect(s.canRepeatAt(918000), isTrue);
    expect(s.canRepeatAt(915000), isFalse);
    expect(s.repeatFreqLabel, '433.000, 869.495 or 918.000 MHz');
  });

  test('undo of a first position leaves the radio without one again', () async {
    final r = DeviceRadioFake();
    final s = RadioSetupTool(r);
    await s.read();
    expect((await s.setPosition(39.9, -83)).ok, isTrue);
    expect((await s.undo()).ok, isTrue);
    expect(last(r, ToolCmd.setAdvertLatLon).sublist(0, 9), [ToolCmd.setAdvertLatLon, 0, 0, 0, 0, 0, 0, 0, 0]);
  });

  test('region key: SHA256 of the name as written, capitals kept', () {
    expect(regionKey16('CMH'), isNot(regionKey16('cmh')));
    expect(regionKey16('#CMH'), regionKey16('CMH'));
    expect(regionKey16('cmh'), hashtagSecret16('cmh'));
  });
}
