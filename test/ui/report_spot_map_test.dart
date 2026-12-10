// "Show on map" on the drive report's best / dead spot cards. The report opens on the ROOT navigator (an iOS sheet or a pushed
// Android page), beside the shell rather than under it; the button used to look the shell up only among its ancestors, found
// nothing and did nothing (Boston driver, Dec 9 2026: "the maps links don't work on the report").
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/map/main_map_focus.dart';
import 'package:meshsonar/ui/report/drive_report_screen.dart' show showSpotOnMap;
import 'package:meshsonar/ui/shell/shell_controller.dart';

void main() {
  testWidgets('from a page pushed on the root navigator it closes the report, opens the Drive tab and centres the spot', (tester) async {
    final shell = ShellController(initial: AppTab.chat);
    await tester.pumpWidget(MaterialApp(
      home: ShellScope(
        controller: shell,
        child: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              key: const Key('open-report'),
              onPressed: () => Navigator.of(context, rootNavigator: true).push(MaterialPageRoute<void>(
                builder: (ctx) => Scaffold(
                  body: TextButton(
                    key: const Key('spot-map'),
                    onPressed: () => showSpotOnMap(ctx, 42.3601, -71.0589),
                    child: const Text('Show on map'),
                  ),
                ),
              )),
              child: const Text('Report'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.byKey(const Key('open-report')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('spot-map')), findsOneWidget);

    await tester.tap(find.byKey(const Key('spot-map')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('spot-map')), findsNothing, reason: 'the report closed');
    expect(shell.tab, AppTab.drive);
    final r = MainMapFocus.notifier.value;
    expect(r, isNotNull);
    expect(r!.at.latitude, closeTo(42.3601, 1e-9));
    expect(r.zoom, 16);
  });
}
