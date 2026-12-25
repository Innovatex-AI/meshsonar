import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/radio/crypto.dart';
import 'package:meshsonar/radio/packet.dart';
import 'package:meshsonar/radio/session.dart' show LinkState;
import 'package:meshsonar/radio/tools/rx_log.dart';
import 'package:meshsonar/ui/tools/rx_log_screen.dart';

import '../../support/tools_ui_rig.dart';

/// The simulated radio's timers are real ones: put packets on the air inside runAsync.
Future<void> inject(WidgetTester tester, void Function() body) async {
  await tester.runAsync(() async {
    body();
    await Future<void>.delayed(const Duration(milliseconds: 500));
  });
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> end(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

void main() {
  testWidgets('no radio: the plain-language gate', (tester) async {
    final host = FakeToolsHost()..linkState = LinkState.disconnected;
    await pumpTool(tester, const RxLogScreen(), host);
    expect(find.text('Radio not connected'), findsOneWidget);
    expect(find.byKey(const Key('rxlog-privacy')), findsNothing);
    await end(tester);
  });

  testWidgets('empty: the privacy card is there with the ring size, and the empty words are honest', (tester) async {
    final (rig, host) = await connectedRig(tester);
    await pumpTool(tester, const RxLogScreen(), host, device: Device.ipad);
    expect(find.byKey(const Key('rxlog-privacy')), findsOneWidget);
    // Build 76: one line on the screen; the whole statement opens from "Privacy".
    expect(find.textContaining('Headers only'), findsOneWidget);
    expect(find.textContaining('can stay silent for minutes'), findsOneWidget);
    await tester.tap(find.byKey(const Key('rxlog-privacy-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('rxlog-privacy-sheet')), findsOneWidget);
    expect(find.textContaining('same text you see in Chats'), findsOneWidget);
    expect(find.textContaining('stay sealed'), findsOneWidget);
    expect(find.textContaining('never includes message text'), findsOneWidget);
    expect(find.textContaining('last ${rig.tools.rxLog.capacity} packets'), findsOneWidget);
    Navigator.of(tester.element(find.byKey(const Key('rxlog-privacy-sheet')))).pop();
    await tester.pumpAndSettle();
    await end(tester);
  });

  testWidgets('packets on the air show up with route, hops, path, signal; counts and filters work', (tester) async {
    final (rig, host) = await connectedRig(tester);
    await pumpTool(tester, const RxLogScreen(), host, device: Device.ipad);
    await inject(tester, () {
      rig.radio.injectAdvertHeard('Hill Top', lat: 40.13, lon: -82.93, pathHashes: [0xaa, 0xbb], scope: '#cmh', snrDb: 5.5);
      rig.radio.injectChatter('Ann', 'hello', slot: 0);
    });
    expect(find.text('2 heard'), findsOneWidget);
    expect(find.textContaining('Announce from Hill Top (repeater)'), findsOneWidget);
    expect(find.text('Transport flood, 2 hops'), findsOneWidget);
    expect(find.text('Route Unknown repeater › Unknown repeater'), findsOneWidget);
    expect(find.text('Region #cmh'), findsOneWidget);
    expect(find.textContaining('+5.5 dB'), findsOneWidget);
    expect(find.text('Channel message 1'), findsOneWidget);

    await tester.tap(find.byKey(Key('rxlog-type-${PayloadType.advert}')));
    await tester.pump();
    expect(find.text('Showing 1 of 2'), findsOneWidget);
    expect(find.textContaining('Announce from Hill Top'), findsOneWidget);
    expect(find.textContaining('Channel message on another channel'), findsNothing);
    await tester.tap(find.byKey(const Key('rxlog-filter-clear')));
    await tester.pump();
    expect(find.textContaining('Filter on'), findsNothing);
    await end(tester);
  });

  testWidgets('a joined channel shows its text; another channel stays sealed', (tester) async {
    final (rig, host) = await connectedRig(tester);
    host.channels = [KnownChannel('Public', Uint8List.fromList(publicChannelSecret))];
    await pumpTool(tester, const RxLogScreen(), host, device: Device.ipad);
    await tester.pump();
    await inject(tester, () {
      rig.radio.injectChatter('Ann', 'secret words here', slot: 0);
      rig.radio.injectChatter('Bob', 'other words there', slot: 1);
    });
    expect(find.textContaining('Public: Ann: secret words here'), findsOneWidget);
    expect(find.textContaining('Channel message on another channel'), findsOneWidget);
    expect(find.textContaining('other words'), findsNothing);
    expect(find.textContaining('Bob'), findsNothing);

    await tester.tap(find.byKey(const Key('rxlog-filter')));
    await tester.pumpAndSettle();
    // Done sits at the right edge, over the switch, not beside the title.
    expect(tester.getRect(find.byKey(const Key('rxlog-filter-done'))).right, closeTo(tester.getRect(find.byKey(const Key('rxlog-filter-known'))).right, 1));
    await tester.tap(find.byKey(const Key('rxlog-filter-known')));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('Showing 1 of 2'), findsOneWidget);
    expect(find.textContaining('Public: Ann'), findsOneWidget);
    await end(tester);
  });

  testWidgets('pause stops the list and counts what it missed; resume lists again; clear empties', (tester) async {
    final (rig, host) = await connectedRig(tester);
    await pumpTool(tester, const RxLogScreen(), host, device: Device.ipad);
    await inject(tester, () => rig.radio.injectChatter('Ann', 'one'));
    await tester.tap(find.byKey(const Key('rxlog-pause')));
    await tester.pump();
    expect(find.text('Resume'), findsOneWidget);
    await inject(tester, () => rig.radio.injectChatter('Ann', 'two'));
    expect(find.text('Paused. 1 packet heard since, counted but not listed.'), findsOneWidget);
    expect(find.text('2 heard, last 1 listed'), findsOneWidget);
    await tester.tap(find.byKey(const Key('rxlog-pause')));
    await tester.pump();
    await inject(tester, () => rig.radio.injectChatter('Ann', 'three'));
    expect(find.text('3 heard, last 2 listed'), findsOneWidget);
    // Build 76: Clear, Copy as CSV and Reload my channels are in the More menu.
    await tester.tap(find.byKey(const Key('rxlog-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rxlog-clear')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('rxlog-empty')), findsOneWidget);
    expect(find.text('0 heard'), findsOneWidget);
    await end(tester);
  });

  testWidgets('copy as CSV: headers only, to the clipboard, and it says how many rows', (tester) async {
    String? clip;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clip = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    final (rig, host) = await connectedRig(tester);
    await pumpTool(tester, const RxLogScreen(), host, device: Device.ipad);
    await inject(tester, () {
      rig.radio.injectChatter('Ann', 'secret words here');
      rig.radio.injectAdvertHeard('Hill Top', lat: 40.13, lon: -82.93);
    });
    await tester.tap(find.byKey(const Key('rxlog-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('rxlog-export')));
    await tester.pumpAndSettle();
    expect(find.text('Copied 2 rows (headers only, no message text)'), findsOneWidget);
    expect(clip, startsWith('time_utc,route,payload_type'));
    expect(clip, contains('Channel message'));
    expect(clip, contains('Hill Top'));
    expect(clip!.contains('secret words'), isFalse);
    expect(clip!.contains('40.13'), isFalse, reason: 'positions are not exported');
    await end(tester);
  });

  testWidgets('detail sheet: header fields, transport codes, announce facts; never message text', (tester) async {
    final (rig, host) = await connectedRig(tester);
    await pumpTool(tester, const RxLogScreen(), host, device: Device.ipad);
    await inject(tester, () => rig.radio.injectAdvertHeard('Hill Top', lat: 40.13, lon: -82.93, pathHashes: [0xaa], scope: '#cmh'));
    await tester.tap(find.textContaining('Announce from Hill Top').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('rxlog-detail')), findsOneWidget);
    expect(find.textContaining('Transport codes:'), findsOneWidget);
    expect(find.text('Region:'), findsOneWidget);
    expect(find.text('#cmh'), findsOneWidget);
    expect(find.text('Announce name:'), findsOneWidget);
    expect(find.text('40.13000, -82.93000'), findsOneWidget);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await inject(tester, () => rig.radio.injectChatter('Ann', 'secret words here', slot: 1));
    await tester.tap(find.textContaining('Channel message on another channel').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('Channel hash byte:'), findsOneWidget);
    expect(find.text('one you have not joined'), findsOneWidget);
    expect(find.textContaining('secret words'), findsNothing);
    await end(tester);
  });

  testWidgets('rows read their facts to a screen reader', (tester) async {
    final sem = tester.ensureSemantics();
    final (rig, host) = await connectedRig(tester);
    await pumpTool(tester, const RxLogScreen(), host, device: Device.ipad);
    await inject(tester, () => rig.radio.injectAdvertHeard('Hill Top', pathHashes: [0xaa], snrDb: 2));
    expect(find.bySemanticsLabel(RegExp(r'Announce from Hill Top \(repeater\)\..*1 hop.*Opens details\.$')), findsOneWidget);
    sem.dispose();
    await end(tester);
  });

  testWidgets('every look: no overflow, tap targets 48', (tester) async {
    final (rig, host) = await connectedRig(tester);
    host.channels = [KnownChannel('A rather long channel name', Uint8List.fromList(publicChannelSecret))];
    await pumpTool(tester, const RxLogScreen(), host);
    await inject(tester, () {
      rig.radio.injectAdvertHeard('A very long repeater name that keeps going and going', lat: 40.1, lon: -82.9, pathHashes: [1, 2, 3], scope: '#cmh');
      rig.radio.injectChatter('Ann', 'hi', slot: 0);
    });
    await forEachLook(tester, () => const RxLogScreen(), () => host, (t) async {
      await t.pump(const Duration(milliseconds: 300));
      expectTapTargets(t);
    });
    await end(tester);
  });
}
