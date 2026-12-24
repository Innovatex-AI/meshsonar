import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/inbound.dart';
import 'package:meshsonar/radio/protocol.dart';
import 'package:meshsonar/radio/tools/radio_tools.dart';
import 'package:meshsonar/ui/tools/regions_screen.dart';

import '../../support/tools_rig.dart';
import '../../support/tools_ui_rig.dart';

void main() {
  testWidgets('no repeater answers the search: says so, and Ask again stays', (tester) async {
    final tools = RadioTools(FakeToolsRadio(), testArbiter());
    final host = FakeToolsHost()..toolsValue = tools;
    await pumpTool(tester, const RegionsScreen(), host);
    await tester.tap(find.byKey(const Key('regions-run')));
    await settleReal(tester, real: const Duration(milliseconds: 100));
    expect(find.text('Looking for repeaters nearby'), findsOneWidget);
    await tester.pump(const Duration(seconds: 9));
    await settleReal(tester, real: const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('regions-none')), findsOneWidget);
    expect(find.text('Ask again'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('each answer is handed to the host to send to the server', (tester) async {
    final radio = FakeToolsRadio()
      ..contactList = [
        RadioContact(publicKeyHex: 'ab' * 32, type: AdvType.repeater, outPath: Uint8List(0), outPathLen: 0, name: 'Hill', lastAdvert: 1),
      ];
    radio.onSend = (f) {
      scheduleMicrotask(() => radio.push(Uint8List.fromList([Push.binaryResponse, 0, 7, 0, 0, 0, 0, 0, 0, 0, ...'*,cmh'.codeUnits])));
      return const SentFrame(flood: false, tag: 7, estTimeoutMs: 10);
    };
    final host = FakeToolsHost()..toolsValue = RadioTools(radio, testArbiter());
    await pumpTool(tester, const RegionsScreen(), host);
    await tester.tap(find.byKey(const Key('regions-run')));
    await settleReal(tester, real: const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 9));
    await settleReal(tester, real: const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('#cmh, messages without a region'), findsOneWidget);
    expect(host.regionAnswers.map((a) => (a.key, a.regions?.join(','))), [('ab' * 32, '*,cmh')]);
    expect(find.byKey(const Key('region-cmh')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
