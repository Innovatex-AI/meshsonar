// First start without internet: the region list must come by itself once the phone is online (build 164). Before, it was asked
// for only at launch and on coming back to the front, and the app stayed empty.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/core/api.dart' show CmatException;
import 'package:meshsonar/ui/region/region_switcher.dart';

import '../ui/fakes.dart';
import '../support/regions_559.dart' show syntheticRegion;

void main() {
  Future<Harness> offline(WidgetTester t, {Object error = const SocketException('no route')}) async {
    final h = Harness()..client.regionsIndexError = error;
    addTearDown(h.state.dispose);
    h.state.retryAfterFailure = true;
    await h.state.init();
    await t.pump(const Duration(milliseconds: 100));
    expect(h.state.regionIndexLoaded, isFalse);
    return h;
  }

  void online(Harness h) => h.client
    ..regionsIndexError = null
    ..regionsIndexResult = [syntheticRegion(1), syntheticRegion(2)];

  testWidgets('the list loads by itself once the phone is online, also after many failed tries', (t) async {
    final h = await offline(t);
    await t.pump(AppState.emptyRegionRetry);
    for (var i = 0; i < 20; i++) {
      await t.pump(AppState.emptyRegionRetry);
    }
    expect(h.state.regionIndexLoaded, isFalse);
    online(h);
    await t.pump(AppState.emptyRegionRetry);
    await t.pump(const Duration(milliseconds: 100));
    expect(h.state.regionIndex, hasLength(2));
  });

  testWidgets('opening "Choose a region" asks at once', (t) async {
    final h = await offline(t);
    online(h);
    await t.pumpWidget(MaterialApp(home: Scaffold(body: RegionSwitcherSheet(state: h.state))));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump();
    expect(find.textContaining('No regions loaded yet'), findsNothing);
    expect(h.state.regionIndex, hasLength(2));
  });

  testWidgets('a server that says "too many requests" is left alone for as long as it asked', (t) async {
    final h = await offline(t, error: const CmatException('slow down', status: 429, retryAfterSec: 300));
    online(h);
    await t.pump(const Duration(seconds: 240));
    expect(h.state.regionIndexLoaded, isFalse);
    await t.pump(const Duration(seconds: 70));
    await t.pump(const Duration(milliseconds: 100));
    expect(h.state.regionIndex, hasLength(2));
  });
}
