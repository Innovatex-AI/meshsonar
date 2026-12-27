// The Tools list and Help (build 83: the More tab became Settings; its tool rows are the Tools tab, Help is Settings >
// About > Help). M0 (Nov 8 2026): no Developer switch, even after a long-press on the version row.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'shell_test.dart' show drain;

void main() {
  testWidgets('no Developer section or "New Drive screen" switch, even after a long-press on About (build 70)', (tester) async {
    useTallScreen(tester);
    await Harness().pumpApp(tester);
    await openSettingsTab(tester);
    await scrollSettingsUntil(tester, find.byKey(const Key('about')));
    await tester.longPress(find.byKey(const Key('about')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('more-drive-redesign')), findsNothing);
    expect(find.text('Developer'), findsNothing);
    expect(find.text('New Drive screen'), findsNothing);
    await drain(tester);
  });

  testWidgets('build 83: Tools is four groups (Your network: build 100) in a fixed order; Help sits under Settings › Help & about', (tester) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await Harness().pumpApp(tester);
    await tapShellTab(tester, 'Tools');
    const rows = [
      'tools-network', 'tools-my-repeaters', // Network
      'tools-drives', 'tools-planner', 'tools-conditions', // Coverage
      // Radio tools (the wardrive channel's traffic moved here from Chats in 1.0.22, R10)
      'tools-trace', 'tools-discover', 'tools-regions', 'tools-adverts', 'tools-rxLog', 'tools-noiseFloor', 'tools-telemetry', 'tools-wardrive-traffic',
      'tools-meshtrack', 'tools-leaderboard', 'tools-observerJoin', // Community
    ];
    final list = find.byKey(const Key('tools-list'));
    expect(find.descendant(of: list, matching: find.byType(ListTile)), findsNWidgets(rows.length));
    var lastY = double.negativeInfinity;
    for (final k in rows) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: k);
      final y = tester.getTopLeft(find.byKey(Key(k))).dy;
      expect(y, greaterThan(lastY), reason: '$k is in order');
      lastY = y;
    }
    for (final h in ['Network', 'Coverage', 'Radio tools', 'Community']) {
      expect(find.descendant(of: list, matching: find.text(h)), findsOneWidget, reason: 'group "$h"');
    }
    // Without a radio, the radio tools say once what they need, and each row still says what it does.
    expect(find.byKey(const Key('tools-needs-radio')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const Key('tools-trace')), matching: find.text('Signal at every hop of a path')), findsOneWidget);
    // Settings rows are not in Tools.
    for (final k in ['tools-settings', 'tools-radio', 'tools-help', 'tools-about']) {
      expect(find.byKey(Key(k)), findsNothing, reason: k);
    }

    await openSettingsTab(tester);
    await scrollSettingsUntil(tester, find.byKey(const Key('help')));
    await tester.tap(find.byKey(const Key('help')));
    await tester.pumpAndSettle();
    for (final k in ['more-whats-wrong', 'more-user-guide', 'more-howItWorks', 'more-method', 'more-legend', 'more-fix-a-problem', 'more-report', 'more-myReports', 'more-discord', 'more-privacy-policy', 'more-terms']) {
      expect(find.byKey(Key(k)), findsOneWidget, reason: '$k is under Help');
    }
    // One name per thing (round 5 S7): the legend is "Map legend" here as in Settings.
    expect(find.descendant(of: find.byKey(const Key('more-legend')), matching: find.text('Map legend')), findsOneWidget);
    expect(find.text('Colour legend'), findsNothing);
    expect(tester.getTopLeft(find.byKey(const Key('more-terms'))).dy, greaterThan(tester.getTopLeft(find.byKey(const Key('more-privacy-policy'))).dy),
        reason: 'the terms beside the privacy policy');
    expect(find.byKey(const Key('more-tour')), findsOneWidget, reason: 'the intro is one tap away under Help');
    await drain(tester);
  });

  testWidgets('Help opens the user guide and its "Fix a problem" page in the browser', (tester) async {
    tester.view.physicalSize = const Size(1200, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final h = Harness();
    await h.pumpApp(tester);
    await openSettingsTab(tester);
    await scrollSettingsUntil(tester, find.byKey(const Key('help')));
    await tester.tap(find.byKey(const Key('help')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('more-user-guide')));
    await tester.pumpAndSettle();
    expect(h.openedUrls.last.path, '/guide');
    await tester.tap(find.byKey(const Key('more-fix-a-problem')));
    await tester.pumpAndSettle();
    expect(h.openedUrls.last.path, '/guide/fix-a-problem');
    // Beside "Report a problem": try the fix first, then report.
    expect(tester.getTopLeft(find.byKey(const Key('more-fix-a-problem'))).dy,
        lessThan(tester.getTopLeft(find.byKey(const Key('more-report'))).dy));
    await drain(tester);
  });
}
