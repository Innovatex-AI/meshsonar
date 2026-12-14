// Overhaul 12-13: Tester tools are hidden in user builds until the version in About is tapped 7 times.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/about_screen.dart';
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart' show dismissAppToast;
import 'package:meshsonar/ui/settings/settings_index.dart';

import 'fakes.dart';

void main() {
  tearDown(() => testerToolsAlwaysShown = true);

  testWidgets('hidden until 7 taps on the version; 7 more hide it again', (tester) async {
    testerToolsAlwaysShown = false;
    useTallScreen(tester);
    final h = Harness();
    await h.state.init();
    await tester.pumpWidget(MeshSonarApp(state: h.state));
    await tester.pump();
    expect(settingsPage('diagnostics-advanced').isAvailable(h.state), isFalse);
    expect(searchSettings('map health overlay', state: h.state).map((e) => e.id), isNot(contains('map-health-overlay')));

    Navigator.of(tester.element(find.byType(Scaffold).first)).push(MaterialPageRoute<void>(builder: (_) => const AboutScreen()));
    await tester.pumpAndSettle();
    for (var i = 0; i < 7; i++) {
      await tester.tap(find.byKey(const Key('about-version')));
      await tester.pump(const Duration(milliseconds: 200));
    }
    await tester.pump();
    expect(h.state.settings.testerTools, isTrue);
    expect(settingsPage('diagnostics-advanced').isAvailable(h.state), isTrue);
    expect(find.textContaining('Tester tools are on'), findsOneWidget);

    for (var i = 0; i < 7; i++) {
      await tester.tap(find.byKey(const Key('about-version')));
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(h.state.settings.testerTools, isFalse);
    dismissAppToast();
    await tester.pumpAndSettle();
  });
}
