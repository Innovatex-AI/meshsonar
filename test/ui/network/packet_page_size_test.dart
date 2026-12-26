// Network > Packets stays small: controls and words of the list, the filter sheet and the packet page as they open
// (test/support/page_count.dart).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/v1/packets_api.dart';
import 'package:meshsonar/ui/network/packets/packet_detail_screen.dart';

import '../../support/page_count.dart';
import 'packets_screens_test.dart' show Server, app, base, list, now, settle;

void main() {
  setUp(resetV1NotLive);

  Future<void> fits(WidgetTester t, String name, int controls, int words) async {
    final n = await countPage(t);
    expect(n.controls, lessThanOrEqualTo(controls), reason: '$name: controls');
    expect(n.words, lessThanOrEqualTo(words), reason: '$name: words');
  }

  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(1170, 9000); // tall: the toolbar over a scrolled list would count again at every step
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  testWidgets('the list and its filter sheet', (t) async {
    phone(t);
    await t.pumpWidget(list(Server()));
    await settle(t);
    await fits(t, 'packet list', 36, 165);
    await t.tap(find.byKey(const Key('packets-filters')));
    await t.pumpAndSettle();
    await fits(t, 'filter sheet', 12, 45);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the packet page', (t) async {
    phone(t);
    // The map has its full-screen button; a packet with several paths has a button and a row for each.
    for (final h in const ['1add53ffce368256', 'c4b06ee8fc39b187', '1c26c203910896f0', '50b835a910da5aac', '3d729e68c935af6f']) {
      await t.pumpWidget(app(NetworkPacketScreen(baseUrl: base, regionSlug: 'cmh', hash: h, api: Server().api, clock: () => now)));
      await settle(t);
      await fits(t, 'packet $h', 16, 200);
      await t.pumpWidget(const SizedBox());
    }
  });
}
