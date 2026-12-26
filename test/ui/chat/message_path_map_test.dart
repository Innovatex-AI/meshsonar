// The chat message's map: every path the message took, each in its own color, or one alone with its repeaters numbered and named. An unknown
// hop is listed and breaks the line; a likely one is dashed.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/hop_resolver.dart';
import 'package:meshsonar/chat/message_info.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/core/map_definition.dart';
import 'package:meshsonar/ui/chat/message_info_card.dart';
import 'package:meshsonar/ui/map/active_map_definition.dart';
import 'package:meshsonar/ui/map/look_marker.dart';
import 'package:meshsonar/ui/map/still/paths_view.dart';
import 'package:meshsonar/ui/theme.dart';
import '../../support/definition_v1.dart';

HopNode _n(String h, String? name, {double? lat, double? lon, List<String> candidates = const []}) =>
    HopNode(hash: h, name: name, source: HopSource.roster, lat: lat, lon: lon, candidates: candidates);

Future<void> _open(WidgetTester t, MessagePaths paths, {int? picked}) async {
  t.view.physicalSize = const Size(1170, 2400);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(theme: meshSonarTheme(Brightness.light), home: MessagePathMapScreen(title: 'How it reached you', paths: paths, picked: picked)));
  await t.pump();
}

RepeatView _copy(List<HopNode> path, {int after = 0}) =>
    RepeatView(repeat: MessageRepeat(messageId: 'm', heardMs: after, pathHashes: path.map((h) => h.hash).join(), hashSize: 1, hops: path.length), path: path, afterMs: after);

List<(int, int, bool)> _legs(WidgetTester t) =>
    [for (final l in (t.widget<CustomPaint>(find.byKey(const Key('paths-lines'))).painter! as PathsPainter).legs) (l.n, l.slot, !l.sure)];

void main() {
  // The map's name font, so names have their real width.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await (FontLoader('IBMPlexSans')..addFont(rootBundle.load('assets/fonts/IBMPlexSans-SemiBold.ttf'))).load();
  });
  void useLive() {
    ActiveMapDefinition.notifier.value = MapDefinition.parse(File('test/fixtures/map_v2/definition-v2-minor7-cmh.json').readAsStringSync());
    addTearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);
  }

  final nodes = [
    _n('a1', 'Ridge', lat: 40.0, lon: -83.0),
    _n('b2', null),
    _n('c3', 'Hill', lat: 40.05, lon: -83.05),
    _n('d4', 'Dale', lat: 40.1, lon: -83.1, candidates: ['Dale', 'Dell']),
  ];

  testWidgets('one path: its repeaters numbered and named, the unknown hop listed and breaking the line, the likely link dashed', (t) async {
    useLive();
    await _open(t, MessagePaths.single(nodes));
    expect(find.byKey(const Key('path-map')), findsOneWidget);
    expect(_legs(t), [(1, 0, true)], reason: '1-2 and 2-3 are broken by the unknown hop; 3-4 is likely');
    expect([for (final l in t.widgetList<LookLabel>(find.byType(LookLabel))) l.text]..sort(), ['1 · Ridge', '3 · Hill', '4? · Dale']);
    expect(find.byKey(const Key('paths-pick')), findsNothing, reason: 'nothing to pick');
    expect(find.text('1 of 4 hops has no position: listed, not drawn.'), findsOneWidget);
  });

  testWidgets('several copies: a path for each way it came, copies over the same repeaters are one, and one can stand alone', (t) async {
    useLive();
    final a = nodes[0], c = nodes[2], d = nodes[3];
    final paths = MessagePaths.copies([_copy([a, c]), _copy([a, c], after: 900), _copy([a, d], after: 1200)]);
    expect([for (final p in paths.items) (p.n, p.count)], [(1, 2), (2, 1)]);
    expect(paths.of, [1, 1, 2]);
    await _open(t, paths);
    expect(_legs(t), [(1, 0, false), (2, 1, true)], reason: 'each path in its own color');
    await t.tap(find.byKey(const Key('path-row-1')));
    await t.pumpAndSettle();
    expect(_legs(t), [(2, 1, true)]);
    await t.tap(find.byKey(const Key('paths-all')));
    await t.pumpAndSettle();
    expect(_legs(t), hasLength(2));
    await t.pumpWidget(const SizedBox());
    await _open(t, paths, picked: 2);
    expect(_legs(t), [(2, 1, true)], reason: 'opened from its own row');
  });

  testWidgets('no repeater with a place: it says so, and lists the path', (t) async {
    await _open(t, MessagePaths.single([_n('b2', null)]));
    expect(find.byKey(const Key('path-map-none')), findsOneWidget);
    expect(find.byKey(const Key('path-map')), findsNothing);
  });

  testWidgets('a definition with no path colors: the app\'s own', (t) async {
    ActiveMapDefinition.notifier.value = definitionV1;
    addTearDown(() => ActiveMapDefinition.notifier.value = MapDefinition.bundled);
    await _open(t, MessagePaths.single(nodes));
    expect(_legs(t), [(1, 0, true)]);
  });
}
