// Pictures of the contacts pages and the sender sheet with real letters, to look at (not compared with anything):
//   CONTACT_SHOTS=/tmp/shots flutter test test/ui/contacts/contacts_shots_test.dart
// SHOT_FONTS=<dir> holds Inter-Regular/Medium/SemiBold/Bold.otf (close to the phone's own letters); skipped without both.
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/chat/contact_port.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/sender_resolver.dart';
import 'package:meshsonar/ui/app.dart' show AppScope;
import 'package:meshsonar/ui/chat/chat_tab_provider.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';
import 'package:meshsonar/ui/contacts/auto_add_sheet.dart';
import 'package:meshsonar/ui/contacts/contacts_controller.dart';
import 'package:meshsonar/ui/contacts/block_list_screen.dart';
import 'package:meshsonar/ui/contacts/cleanup_screen.dart';
import 'package:meshsonar/ui/contacts/found_person.dart';
import 'package:meshsonar/ui/design/app_surfaces.dart';
import 'package:meshsonar/ui/design/app_widgets.dart' show MemoryTipStore, appTipStore;
import 'package:meshsonar/ui/shell/chat_tab.dart';
import 'package:meshsonar/ui/shell/chat_tab_host.dart';
import 'package:meshsonar/ui/theme.dart';

import '../../chat/contact_support.dart' show FakeRadioPort, keyN;
import '../chat/chat_kit.dart';
import '../fakes.dart' show Harness;

Future<void> _fonts(String dir) async {
  Future<ByteData> read(String p) async => ByteData.sublistView(File(p).readAsBytesSync());
  for (final family in ['Roboto', 'CupertinoSystemText', 'CupertinoSystemDisplay', '.SF Pro Text', '.SF Pro Display', '.SF UI Text', 'Menlo']) {
    final l = FontLoader(family);
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      l.addFont(read('$dir/Inter-$w.otf'));
    }
    await l.load();
  }
  final icons = File('${Platform.environment['FLUTTER_ROOT'] ?? '/opt/flutter'}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) await (FontLoader('MaterialIcons')..addFont(read(icons.path))).load();
  final pkgs = (jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Map)['packages'] as List;
  final root = Uri.parse(pkgs.cast<Map>().firstWhere((p) => p['name'] == 'cupertino_icons')['rootUri'] as String).toFilePath();
  await (FontLoader('packages/cupertino_icons/CupertinoIcons')..addFont(read('$root/assets/CupertinoIcons.ttf'))).load();
}

void main() {
  final out = Platform.environment['CONTACT_SHOTS'], fonts = Platform.environment['SHOT_FONTS'];

  for (final (suffix, scale, light) in [('', 1.0, false), ('-large', 1.8, false), ('-light', 1.0, true)]) {
    testWidgets('pictures$suffix', skip: out == null || fonts == null, (tester) async {
      await tester.runAsync(() => _fonts(fonts!));
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
      final kit = ChatKit()..clockMs = DateTime.now().millisecondsSinceEpoch;
      final h = Harness();
      final port = FakeRadioPort(capacity: 350);
      final now = kit.clockMs;
      int secs(int minutes) => (now - minutes * 60000) ~/ 1000;
      Contact c(int n, String name, ContactType t, int minutes, {int hops = -1, double? lat}) => Contact(
          radioId: radioA, publicKey: keyN(n), type: t, name: name, lat: lat, lon: lat == null ? null : -82.9, lastAdvertTs: secs(minutes), outPathLen: hops, outPath: hops > 0 ? Uint8List.fromList(List.generate(hops, (i) => 0xa1 + i)) : null);
      for (final x in [
        c(0x21, 'KE8ANN', ContactType.companion, 2, hops: 0, lat: 39.97),
        c(0x42, 'Lakeside Dan', ContactType.companion, 18, hops: 2, lat: 40.05),
        c(0x63, 'Hilltop Repeater', ContactType.repeater, 4, hops: 1, lat: 40.0),
        c(0x84, 'North room', ContactType.room, 65, hops: 2),
        c(0xa5, 'Priya', ContactType.companion, 60 * 26, hops: 3, lat: 40.1),
        c(0xc6, 'Garage temp', ContactType.sensor, 60 * 5),
        c(0xe7, 'Old Mobile', ContactType.companion, 60 * 24 * 44),
        c(0x38, 'Camp 7', ContactType.companion, 60 * 24 * 71),
        c(0x59, 'Trail Walker', ContactType.companion, 60 * 24 * 120),
      ]) {
        port.radioAdd(x);
      }
      for (var i = 0; i < 30; i++) {
        port.radioAdd(c(0x01 + i, 'Node ${i + 1}', ContactType.companion, 60 * 30 + i * 60));
      }
      port.policy = const ContactPolicy(askBeforeAdding: true);
      final m = kit.service.contacts;
      m.attach(port);
      await m.syncNow();
      m
        ..rename(keyN(0x21), 'Ann (sister)')
        ..setFavourite(keyN(0x21), true)
        ..setFavourite(keyN(0x63), true)
        ..setNotes(keyN(0x21), 'Blue truck. Net control on Thursdays.');
      void heard(int n, String name, ContactType t, int minutes, int hops) => kit.store.adverts.noteHeard(AdvertSeen(
          radioId: radioA, publicKey: keyN(n), type: t, name: name, firstTsMs: now - minutes * 60000, lastTsMs: now - minutes * 60000, pathLen: hops, lat: 40.02, lon: -82.8));
      heard(0xf1, 'River Scout', ContactType.companion, 1, 2);
      heard(0xd2, 'East Tower', ContactType.repeater, 7, 1);
      heard(0xb3, 'Sam', ContactType.companion, 33, 3);
      heard(0x94, 'Sam', ContactType.companion, 60 * 9, 4);

      RedesignedChatTabState.resetSession();
      ChatWiring.controller.value = kit.controller;
      final provider = ChatTabProviderImpl(kit.controller);
      ChatTabHost.provider.value = provider;
      appTipStore = MemoryTipStore();
      tester.view.physicalSize = const Size(393 * 2, 852 * 2);
      tester.view.devicePixelRatio = 2;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await h.state.init();

      final shot = GlobalKey();
      Future<void> save(String name) async {
        await tester.pump(const Duration(milliseconds: 400));
        await tester.runAsync(() async {
          final b = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final img = await b.toImage(pixelRatio: 2);
          final png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
          Directory(out!).createSync(recursive: true);
          File('$out/$name$suffix.png').writeAsBytesSync(png);
        });
        final e = tester.takeException();
        if (e != null) debugPrint('SHOT $name$suffix: ${e.toString().split('\n').first}');
      }

      Future<void> show(Widget w) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(RepaintBoundary(
          key: shot,
          child: AppScope(
            state: h.state,
            child: MaterialApp(debugShowCheckedModeBanner: false, theme: meshSonarTheme(light ? Brightness.light : Brightness.dark).copyWith(platform: TargetPlatform.iOS), home: w),
          ),
        ));
        await settle(tester);
      }

      Future<void> tap(String key) async {
        await tester.ensureVisible(find.byKey(Key(key)).first);
        await tester.tap(find.byKey(Key(key)).first);
        await settle(tester);
      }

      const tab = Scaffold(body: ChatTab(kind: ChatTabKind.contacts));
      Future<void> contacts() async {
        RedesignedChatTabState.resetSession();
        await show(tab);
      }

      await contacts();
      await save('01-contacts');
      await tester.longPress(find.byKey(Key('contact-${keyN(0x21).substring(0, 8)}')));
      await settle(tester);
      await save('02-select');
      await contacts();
      await tap('segment-heard');
      await save('03-heard');
      await tap('heard-${keyN(0xf1).substring(0, 8)}');
      await save('04-heard-person');
      await contacts();
      await tap('contact-${keyN(0x21).substring(0, 8)}');
      await save('05-person');
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -500));
      await settle(tester);
      await save('06-person-more');
      await tester.drag(find.byType(Scrollable).last, const Offset(0, 900));
      await settle(tester);
      await tap('tile-nickname');
      await save('07-nickname');

      await contacts();
      final ContactsController ctl = provider.navigator.contacts;
      Future<void> page(String name, void Function(BuildContext c) open) async {
        await show(Scaffold(body: Builder(builder: (c) => GestureDetector(key: const Key('go'), behavior: HitTestBehavior.opaque, onTap: () => open(c), child: const SizedBox.expand()))));
        await tester.tap(find.byKey(const Key('go')));
        await settle(tester);
        await save(name);
      }

      await page('08-clean-up', (c) => CleanupScreen.open(c, ctl));
      await page('09-who-gets-added', (c) => showWhoGetsAdded(c, m));
      await tap('add-mode-chosen');
      await save('10-who-gets-added-chosen');
      await contacts();
      await tap('chat-add-contact');
      await save('11-add');

      final ch = await kit.channel(1, 'Public');
      kit.incoming(ch, 'River Scout', 'Anyone near the lake today?');
      kit.incoming(ch, 'KE8ANN', 'Yes, until six. Bring the long antenna.');
      kit.incoming(ch, 'Sam', 'Copy that');
      kit.incoming(ch, 'Dusty', 'Who runs the tower in the east?');
      final msgs = kit.service.page(ch.convKey).messages;
      String id(String who) => msgs.firstWhere((x) => x.senderName == who).id;
      debugSiteSearch = (q) async => const <SenderMatch>[];
      Future<void> sender(String who) async {
        await show(ConversationScreen(controller: kit.controller, convKey: ch.convKey));
        await tester.tapAt(tester.getRect(find.byKey(Key('bubble-${id(who)}'))).topLeft + const Offset(24, 12));
        await settle(tester);
      }

      await show(ConversationScreen(controller: kit.controller, convKey: ch.convKey));
      await save('12-channel');
      await sender('River Scout');
      if (find.byKey(const Key('sender-sheet')).evaluate().isNotEmpty) {
        await save('13-sender');
        await sender('Sam');
        await tap('sender-add');
        await save('14-which-one');
        await sender('Dusty');
        await tap('sender-message');
        await save('15-not-found');
      }
      m.setBlocked(keyN(0x42), true);
      kit.service.blockedSenders.setBlocked('Loud Bot', true);
      await page('16-blocked', (c) => BlockListScreen.open(c, ctl));

      kit.service.sendOwnAdvert = () async => true;
      await m.addNearby(m.nearby().firstWhere((a) => a.publicKey == keyN(0xf1)));
      final dm = ConvKey.dm(keyN(0xf1));
      final first = kit.service.send(radioId: radioA, convKey: dm, text: 'Hi, I saw you on Public. At the lake until six?');
      await tester.runAsync(() => kit.service.pump());
      kit.store.messages.update(first.id, state: MessageState.acked);
      await show(ConversationScreen(controller: kit.controller, convKey: dm));
      await save('17-first-message');

      await tester.pumpWidget(const SizedBox());
      dismissAppToast();
      debugSiteSearch = null;
      ChatTabHost.provider.value = null;
      ChatWiring.controller.value = null;
      provider.dispose();
      kit.dispose();
      debugDefaultTargetPlatformOverride = null;
      await tester.pump(const Duration(seconds: 12));
    });
  }
}
