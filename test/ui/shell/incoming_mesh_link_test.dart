// A meshcore:// contact or channel link opened from another app (Android) and an announce link: the app asks first, because any
// web page can open one.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/chat/mesh_links.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/ui/chat/chat_tab_provider.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart';
import 'package:meshsonar/ui/design/app_widgets.dart' show MemoryTipStore, appTipStore;
import 'package:meshsonar/ui/shell/chat_tab.dart';
import 'package:meshsonar/ui/shell/chat_tab_host.dart';

import '../chat/chat_kit.dart';
import '../fakes.dart' show Harness, settleLive, useTallScreen;

void main() {
  late ChatKit kit;
  late Harness h;
  late ChatTabProviderImpl provider;
  final key = 'c7' * 32;
  final link = MeshLinks.encodeContact(name: 'Bea Hill', publicKey: key, type: ContactType.companion);

  setUp(() {
    kit = ChatKit();
    h = Harness();
    RedesignedChatTabState.resetSession();
    appTipStore = MemoryTipStore();
    provider = ChatTabProviderImpl(kit.controller);
    ChatTabHost.provider.value = provider;
  });
  tearDown(() {
    ChatTabHost.provider.value = null;
    ChatWiring.controller.value = null;
    provider.dispose();
    kit.dispose();
    dismissAppToast();
  });

  // This kit never had a radio, so the contact book answers with this instead of saving: proof that it was asked to add.
  final asked = find.textContaining('Connect your radio once first');

  testWidgets('a contact link that started the app waits for chat, asks, then adds the contact', (t) async {
    useTallScreen(t);
    await h.pumpApp(t);
    expect(h.state.offerLink(Uri.parse(link)), isTrue);
    await settleLive(t);
    expect(find.byKey(const Key('mesh-link-dialog')), findsNothing, reason: 'chat is not open yet');
    ChatWiring.controller.value = kit.controller;
    await settleLive(t);
    expect(find.text('Add Bea Hill?'), findsOneWidget);
    expect(asked, findsNothing, reason: 'nothing is added before the person says so');
    await t.tap(find.byKey(const Key('mesh-link-confirm')));
    await settleLive(t);
    expect(asked, findsOneWidget);
  });

  testWidgets('Not now adds nothing', (t) async {
    useTallScreen(t);
    ChatWiring.controller.value = kit.controller;
    await h.pumpApp(t);
    h.state.offerLink(Uri.parse(link));
    await settleLive(t);
    await t.tap(find.text('Not now'));
    await settleLive(t);
    expect(asked, findsNothing);
  });

  testWidgets('a channel link asks to join; an announce link asks before the radio sends', (t) async {
    useTallScreen(t);
    ChatWiring.controller.value = kit.controller;
    await h.pumpApp(t);
    h.state.offerLink(Uri.parse(MeshLinks.encodeChannel(name: 'Club', secret: List.filled(16, 7))));
    await settleLive(t);
    expect(find.byKey(const Key('join-link-dialog')), findsOneWidget);
    await t.tap(find.text('Not now'));
    await settleLive(t);
    h.state.offerLink(Uri.parse('meshsonar://radio/announce?wide=1'));
    await settleLive(t);
    expect(find.text('Announce through repeaters?'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await settleLive(t);
  });
}
