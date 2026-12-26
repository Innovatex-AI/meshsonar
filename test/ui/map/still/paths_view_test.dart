// The row of path buttons and the key over a map with several paths.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/ui/map/still/paths_view.dart';

PathStop _stop(int n, String name, double lat) => PathStop(n: n, key: name, name: name, lat: lat, lon: -83.0 + n * .02);

void main() {
  Future<PathsController> show(WidgetTester t, List<PathItem> items, Widget Function(PathsController) child) async {
    final paths = PathsController(items, spots: true);
    addTearDown(paths.dispose);
    t.view.physicalSize = const Size(1290, 2796);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: child(paths))));
    await t.pumpAndSettle();
    return paths;
  }

  testWidgets('the picked path stands clear of the faded edge', (t) async {
    final paths = await show(t, [
      for (var n = 1; n <= 6; n++) PathItem(n: n, id: 'p$n', hops: [_stop(1, 'Repeater $n', 40 + n * .01), _stop(2, 'Another repeater $n', 40.2)]),
    ], (p) => PathPicker(paths: p));
    paths.pick(3);
    await t.pumpAndSettle();
    final row = t.getRect(find.byType(SingleChildScrollView)), chip = t.getRect(find.byKey(const Key('path-chip-3')));
    expect(chip.left - row.left, greaterThanOrEqualTo(35.9));
    expect(chip.left - row.left, lessThan(60));
    paths.pick(1);
    await t.pumpAndSettle();
    expect(t.getRect(find.byKey(const Key('path-chip-1'))).left, closeTo(row.left, 1), reason: 'the first one: nothing before it, so no fade');
  });

  testWidgets('the key speaks of lines only when the map has some', (t) async {
    await show(t, [for (var n = 1; n <= 2; n++) PathItem(n: n, id: 'p$n', hops: [_stop(1, 'Repeater $n', 40 + n * .01)])], (p) => PathsKey(paths: p));
    expect(find.text('One color and number for each path'), findsOneWidget);
    await show(t, [
      for (var n = 1; n <= 2; n++) PathItem(n: n, id: 'p$n', hops: [_stop(1, 'Repeater $n', 40 + n * .01), _stop(2, 'Other $n', 40.2)]),
    ], (p) => PathsKey(paths: p));
    expect(find.text('One color for each path, with its number on the line'), findsOneWidget);
  });
}
