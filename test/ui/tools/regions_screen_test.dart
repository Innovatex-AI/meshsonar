import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/tools/radio_tools.dart';
import 'package:meshsonar/ui/tools/regions_screen.dart';

import '../../support/tools_rig.dart';
import '../../support/tools_ui_rig.dart';

void main() {
  testWidgets('no repeater heard directly: says to run Discover nearby nodes first', (tester) async {
    final tools = RadioTools(FakeToolsRadio(), testArbiter());
    final host = FakeToolsHost()..toolsValue = tools;
    await pumpTool(tester, const RegionsScreen(), host);
    await tester.tap(find.byKey(const Key('regions-run')));
    await settleReal(tester, real: const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('regions-none')), findsOneWidget);
    expect(find.text('Ask again'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
