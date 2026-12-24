// Radio page rows the official MeshCore app has: Radio GPS (CMD_SET_CUSTOM_VAR "gps"), Default region (CMD 63/64), the
// Bluetooth PIN type (random = PIN 0) and the channel count in Device info.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/channel_secret.dart' show hashtagSecret16;
import 'package:meshsonar/radio/inbound.dart' show RadioChannel;
import 'package:meshsonar/radio/protocol.dart';

import 'radio_page_test.dart' show advanced, done, open, rig, wait;

void main() {
  test('frames: custom vars parse, default region set / clear / read', () {
    final v = decodeFrame(Uint8List.fromList([Resp.customVars, ...'gps:1,gps_interval:900'.codeUnits])) as CustomVarsFrame;
    expect(v.vars, {'gps': '1', 'gps_interval': '900'});
    expect(encodeSetCustomVar('gps', '0'), [Cmd.setCustomVar, ...'gps:0'.codeUnits]);
    final set = encodeSetDefaultFloodScope('cmh', hashtagSecret16('cmh'));
    expect(set.length, 48);
    expect(set.sublist(1, 4), 'cmh'.codeUnits);
    expect(set[4], 0);
    expect(set.sublist(32), hashtagSecret16('#cmh'));
    expect(encodeSetDefaultFloodScope(null, null), [Cmd.setDefaultFloodScope]);
    expect(() => encodeSetDefaultFloodScope('x' * 31, hashtagSecret16('x')), throwsArgumentError);
    final none = decodeFrame(Uint8List.fromList([Resp.defaultFloodScope])) as DefaultFloodScopeFrame;
    expect(none.name, isNull);
    final got = decodeFrame(Uint8List.fromList([Resp.defaultFloodScope, ...set.sublist(1)])) as DefaultFloodScopeFrame;
    expect(got.name, 'cmh');
    expect(expectedReplyCodes(encodeGetDefaultFloodScope()), {Resp.defaultFloodScope});
  });

  testWidgets('Radio GPS switch writes gps:1; a board without GPS has no switch', (tester) async {
    final r = rig();
    await open(tester, r);
    expect(find.byKey(const Key('row-gps')), findsOneWidget);
    await tester.tap(find.byKey(const Key('row-gps-switch')));
    await wait(tester);
    expect(r.radio.customVars!['gps'], '1');
    await done(tester);

    final r2 = rig()..radio.customVars = {'bme280': '1'};
    await open(tester, r2);
    expect(find.byKey(const Key('row-gps')), findsNothing);
    await done(tester);
  });

  testWidgets('Default region: set #cmh with its hashtag key, then No default region clears it', (tester) async {
    final r = rig();
    await open(tester, r);
    await advanced(tester);
    expect(find.descendant(of: find.byKey(const Key('row-default-scope')), matching: find.text('None')), findsOneWidget);
    await tester.tap(find.byKey(const Key('row-default-scope')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('scope-name')), '#cmh');
    await tester.pump();
    await tester.tap(find.byKey(const Key('scope-save')));
    await wait(tester);
    await tester.pumpAndSettle();
    expect(r.radio.scopeName, 'cmh');
    expect(r.radio.scopeKey, hashtagSecret16('cmh'));
    expect(find.text('#cmh'), findsOneWidget);
    await tester.tap(find.byKey(const Key('row-default-scope')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('scope-clear')));
    await wait(tester);
    expect(r.radio.scopeName, isNull);
    await done(tester);
  });

  testWidgets('PIN type Random sends PIN 0', (tester) async {
    final r = rig();
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-pin')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('pin-type-random')));
    await tester.pump();
    expect(find.byKey(const Key('pin-a')), findsNothing);
    await tester.tap(find.byKey(const Key('pin-save')));
    await wait(tester);
    expect(r.radio.blePin, 0);
    await done(tester);
  });

  testWidgets('a MeshSonar radio offers its default PIN instead of a random one', (tester) async {
    final r = rig();
    r.radio.fwVersion = 'v1.19.0-ms2.4.0';
    await open(tester, r);
    await tester.tap(find.byKey(const Key('row-pin')));
    await tester.pumpAndSettle();
    expect(find.text('Default PIN (000000)'), findsOneWidget);
    expect(find.text('Random PIN'), findsNothing);
    await done(tester);
  });

  testWidgets('Device info counts the channels on the radio against its limit', (tester) async {
    final r = rig();
    r.radio.channelList = [
      RadioChannel(0, 'Public', Uint8List(16)..[0] = 1),
      RadioChannel(1, '#cmh', Uint8List(16)..[0] = 2),
      RadioChannel(2, '', Uint8List(16)),
    ];
    await open(tester, r);
    await advanced(tester);
    await wait(tester);
    final row = find.byKey(const Key('row-channel-count'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.textContaining('2')), findsWidgets);
    await done(tester);
  });
}
