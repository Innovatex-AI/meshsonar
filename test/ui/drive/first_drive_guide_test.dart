// The three-line guide: once, on the first Start drive of a phone with no drives; again from an empty Drives page and Help.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/core/model.dart';
import 'package:meshsonar/ui/drive/first_drive_guide.dart';
import 'package:meshsonar/ui/onboarding/ui_prefs.dart';

import '../fakes.dart';

final _guide = find.byKey(const Key('first-drive-guide'));

Future<Harness> _app(WidgetTester tester, {bool withDrive = false}) async {
  final h = Harness();
  if (withDrive) {
    h.store.seed(DriveSession(id: 'old', startedAt: DateTime.utc(2026, 10, 1), endedAt: DateTime.utc(2026, 10, 1, 1)), const []);
  }
  attachUiPrefs(h.state, UiPrefs(seen: true, driveGuideSeen: false));
  await h.pumpApp(tester);
  await openDriveTab(tester);
  await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
  await settleLive(tester);
  return h;
}

void main() {
  testWidgets('first Start drive shows three lines; Start drive in the sheet starts; the next drive starts at once', (tester) async {
    final h = await _app(tester);
    await tester.tap(find.byKey(const Key('start-stop')));
    await settleLive(tester);
    expect(_guide, findsOneWidget);
    expect(firstDriveSteps, hasLength(3));
    for (final (_, title, body) in firstDriveSteps) {
      expect(find.text(title), findsOneWidget);
      expect(find.text(body), findsOneWidget);
    }
    expect(h.state.driving, isFalse);
    await tester.tap(find.byKey(const Key('first-drive-go')));
    await settleLive(tester);
    expect(h.state.driving, isTrue);
    expect(uiPrefsFor(h.state).driveGuideSeen, isTrue);
    await h.state.stopDrive();
    await settleLive(tester);
  });

  testWidgets('Not now starts nothing, and Start then starts without the guide', (tester) async {
    final h = await _app(tester);
    await tester.tap(find.byKey(const Key('start-stop')));
    await settleLive(tester);
    await tester.tap(find.byKey(const Key('first-drive-later')));
    await settleLive(tester);
    expect(h.state.driving, isFalse);
    await tester.tap(find.byKey(const Key('start-stop')));
    await settleLive(tester);
    expect(_guide, findsNothing);
    expect(h.state.driving, isTrue);
    await h.state.stopDrive();
    await settleLive(tester);
  });

  testWidgets('at the largest text on a small phone the lines can be read and both choices reached', (tester) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 3.1;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final h = await _app(tester);
    await tester.tap(find.byKey(const Key('start-stop')));
    await settleLive(tester);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(_guide).height, greaterThan(550), reason: 'opens tall');
    await tester.scrollUntilVisible(find.byKey(const Key('first-drive-later')), 200,
        scrollable: find.descendant(of: _guide, matching: find.byType(Scrollable)).first);
    await tester.tap(find.byKey(const Key('first-drive-later')));
    await settleLive(tester);
    expect(h.state.driving, isFalse);
  });

  testWidgets('a phone that already has drives never sees it', (tester) async {
    final h = await _app(tester, withDrive: true);
    await tester.tap(find.byKey(const Key('start-stop')));
    await settleLive(tester);
    expect(_guide, findsNothing);
    expect(h.state.driving, isTrue);
    await h.state.stopDrive();
    await settleLive(tester);
  });

  testWidgets('an empty Drives page opens it, with Done', (tester) async {
    final h = Harness();
    await h.pumpApp(tester);
    await openDrivesTab(tester);
    await settleLive(tester);
    await tester.tap(find.byKey(const Key('drives-empty-guide')));
    await settleLive(tester);
    expect(_guide, findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
    await tester.tap(find.byKey(const Key('first-drive-go')));
    await settleLive(tester);
    expect(_guide, findsNothing);
    expect(h.state.driving, isFalse);
  });
}
