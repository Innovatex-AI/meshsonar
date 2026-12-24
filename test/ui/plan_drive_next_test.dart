// Plan tab, Where to drive mode ("Where to drive next"): gaps near the phone from the network coverage the app already loaded, with Navigate into
// Apple Maps. Honest states without a fix or without data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/api.dart';

import 'fakes.dart';
import 'shell_test.dart' show phone, drain;

CoverageCell cell(double lat, double lon, {int pings = 6, int heard = 0}) => CoverageCell(
    lat: lat, lon: lon, pings: pings, heard: heard, bestSnr: null, medianSnr: null, repeaters: 0, lastAt: '2026-10-30T12:00:00Z');

/// The Where to drive card is the Planner's fourth mode (release 0.38): open the Plan tab, then its chip.
Future<void> openWhereToDrive(WidgetTester tester) async {
  await tapShellTab(tester, 'Plan');
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const Key('planner-mode-whereToDrive')));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lists silent areas with distance and direction; Navigate opens Apple Maps', (tester) async {
    phone(tester);
    final h = Harness();
    h.client.publicCoverageResult = PublicCoverage(
      asOf: '2026-10-31T00:00:00Z',
      grid: const CoverageGrid.square(cellDeg: 0.005),
      // The fake phone is at 40.126, -82.93: one silent cell 1.1 km north, one measured cell right here.
      cells: [cell(40.136, -82.93), cell(40.126, -82.93, heard: 3)],
    );
    await h.pumpApp(tester);
    await openWhereToDrive(tester);
    expect(find.byKey(const Key('plan-drive-next')), findsOneWidget);
    // Build 77 (round 4 P-V3, P-U1): the list sits under the question; no title of its own, no small map, no plan around it.
    expect(find.text('Where should I drive next?'), findsOneWidget);
    expect(find.text('Where to drive next'), findsNothing);
    expect(find.byKey(const Key('plan-drive-next-map')), findsNothing);
    expect(find.byType(Card), findsNothing);
    for (final gone in const ['plan-menu', 'plan-radio-summary', 'plan-node-list', 'plan-selected', 'plan-first-run']) {
      expect(find.byKey(Key(gone)), findsNothing, reason: '$gone: Where to drive stands on its own');
    }
    expect(find.textContaining('No reply to '), findsOneWidget);
    expect(find.textContaining('Dot: driven'), findsOneWidget, reason: 'build 76: one short line explains dots and rings');
    expect(find.textContaining('Grey means'), findsNothing);
    expect(find.textContaining('Pick a place'), findsNothing);
    expect(find.textContaining('N'), findsWidgets);
    await tester.ensureVisible(find.byKey(const Key('plan-navigate-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('plan-navigate-0')));
    await tester.pump();
    final u = h.openedUrls.last;
    expect(u.host, 'www.google.com');
    expect(u.queryParameters['destination'], '40.136000,-82.930000');
    await drain(tester);
  });

  testWidgets('no gaps in range says so; no coverage yet says loading or failed with a retry', (tester) async {
    phone(tester);
    final h = Harness();
    h.client.publicCoverageResult = PublicCoverage(
        asOf: 'x', grid: const CoverageGrid.square(cellDeg: 0.005), cells: [cell(40.126, -82.93, heard: 3)]);
    await h.pumpApp(tester);
    await openWhereToDrive(tester);
    expect(find.textContaining('Nothing to drive to within'), findsOneWidget);
    expect(find.byKey(const Key('plan-navigate-0')), findsNothing);
    await drain(tester);
  });

  testWidgets('no location fix: explains and offers the permission action, never an empty card', (tester) async {
    phone(tester);
    final h = Harness();
    h.location.currentFix = () => null;
    h.location.permission = false;
    await h.pumpApp(tester);
    await openWhereToDrive(tester);
    expect(find.byKey(const Key('plan-drive-next')), findsOneWidget);
    expect(find.textContaining('location'), findsWidgets);
    await drain(tester);
  });
}
