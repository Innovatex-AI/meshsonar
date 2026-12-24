// Settings > Messages > What alerts you (overhaul, build 117, as the official MeshCore app): contact, channel and room
// messages each have a switch; new nodes (off by default), radio disconnected (background only) and contact list full are
// notices that open a tab, never a chat.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/alert_coordinator.dart';
import 'package:meshsonar/alerts/alert_prefs.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart';
import 'package:meshsonar/platform/local_notifications.dart';

import '../chat/support.dart' show radioA;
import 'alert_coordinator_test.dart' show Rig, chText, dm, settle;

const newKey = 'c0ffee0000000000000000000000000000000000000000000000000000000001';

void main() {
  test('defaults: messages on, new nodes off, disconnected and contacts full on; saved and read back', () async {
    final dir = await Directory.systemTemp.createTemp('alert_types');
    final f = File('${dir.path}/alerts.json');
    final p = AlertPrefs(f, false);
    expect([p.contactMessages, p.channelMessages, p.roomMessages, p.newNodes, p.disconnected, p.contactsFull], [true, true, true, false, true, true]);
    await p.setChannelMessages(false);
    await p.setNewNodes(true);
    final q = AlertPrefs(f, false);
    await q.load();
    expect(q.channelMessages, isFalse);
    expect(q.newNodes, isTrue);
    expect(q.contactMessages, isTrue);
    await dir.delete(recursive: true);
  });

  test('channel messages off: a channel message is quiet, a direct message still alerts', () async {
    final r = Rig();
    r.h.bob();
    final ch = await r.h.channel(1, 'Ohio', ChannelKind.private);
    await r.prefs.setChannelMessages(false);
    await r.start();
    r.h.service.handleInbound(chText(ch.slot!, 100, 'Ann: hello all'));
    await settle();
    expect(r.n.shown, isEmpty);
    r.h.service.handleInbound(dm(101, 'hi'));
    await settle();
    expect(r.n.shown.single.payload, r.h.bobConv);
  });

  test('contact messages off: a direct message is quiet', () async {
    final r = Rig();
    r.h.bob();
    await r.prefs.setContactMessages(false);
    await r.start();
    r.h.service.handleInbound(dm(100, 'hi'));
    await settle();
    expect(r.n.shown, isEmpty);
  });

  test('new node: only when switched on, only the first time, and it opens Contacts', () async {
    final r = Rig();
    await r.start();
    r.h.service.handleInbound(const InboundAdvert(radioId: radioA, publicKey: newKey, name: 'Hilltop'));
    await settle();
    expect(r.n.shown, isEmpty, reason: 'off by default');
    await r.prefs.setNewNodes(true);
    r.h.service.handleInbound(const InboundAdvert(radioId: radioA, publicKey: newKey, name: 'Hilltop'));
    await settle();
    expect(r.n.shown, isEmpty, reason: 'heard before');
    r.h.service.handleInbound(InboundAdvert(radioId: radioA, publicKey: newKey.replaceFirst('c0', 'd0'), name: 'Ridge'));
    await settle();
    final s = r.n.shown.single;
    expect(s.title, 'New node nearby');
    expect(s.body, contains('Ridge'));
    expect(s.payload, NoticeKind.newNode.payload);
  });

  test('radio disconnected: a notification in the background, nothing on screen, nothing when switched off', () async {
    final r = Rig();
    await r.start(foreground: true);
    await r.c.linkLost('INNOVATEX');
    expect(r.n.shown, isEmpty);
    expect(r.c.bannersShown, 0, reason: 'on screen the app already shows it');
    r.c.setForeground(false);
    await r.c.linkLost('INNOVATEX');
    expect(r.n.shown.single.title, 'Radio disconnected');
    expect(r.n.shown.single.body, startsWith('INNOVATEX'));
    expect(r.n.shown.single.payload, 'tab:radio');
    await r.prefs.setDisconnected(false);
    await r.c.linkLost('INNOVATEX');
    expect(r.n.shown, hasLength(1));
  });

  test('notices obey the master switch and permission', () async {
    final r = Rig();
    await r.start();
    await r.prefs.setEnabled(false);
    await r.c.notice(NoticeKind.contactsFull, 'Contact list full', 'x');
    expect(r.n.shown, isEmpty);
    await r.prefs.setEnabled(true);
    r.n.state = NotificationPermission.denied;
    await r.c.refreshPermission();
    await r.c.notice(NoticeKind.contactsFull, 'Contact list full', 'x');
    expect(r.n.shown, isEmpty);
  });

  test('a reply that started the closed app becomes the draft, and says it was not sent', () async {
    final r = Rig();
    r.h.bob();
    r.n
      ..launch = r.h.bobConv
      ..launchReply = 'on my way';
    await r.start();
    await settle();
    expect(r.h.store.drafts.load(r.h.bobConv), 'on my way');
    expect(r.n.shown.single.title, 'Message not sent');
    expect(r.c.pendingOpen.value, r.h.bobConv);
  });

  test('a reaction reads as words in the in-app banner', () async {
    final r = Rig();
    r.h.bob();
    await r.start();
    r.c.setForeground(true);
    final seen = <String>[];
    r.c.banners.listen((b) => seen.add(b.body));
    r.h.service.handleInbound(dm(100, '👍\nzd3bpqv3'));
    await settle();
    expect(seen.single, 'Reacted 👍');
  });

  test('Sound and Vibrate work one without the other, and quiet hours hold both back', () async {
    Future<AlertNotification> alert({required bool sound, required bool vibrate, bool quiet = false}) async {
      final r = Rig();
      r.h.bob();
      await r.prefs.setSound(sound);
      await r.prefs.setVibrate(vibrate);
      if (quiet) await r.prefs.setQuiet(const QuietHours(enabled: true, startMinute: 0, endMinute: 24 * 60 - 1));
      await r.start();
      r.h.service.handleInbound(dm(100, 'hi'));
      await settle();
      return r.n.shown.single;
    }

    var a = await alert(sound: false, vibrate: true);
    expect([a.silent, a.vibrate], [true, true]);
    a = await alert(sound: true, vibrate: false);
    expect([a.silent, a.vibrate], [false, false]);
    a = await alert(sound: true, vibrate: true, quiet: true);
    expect([a.silent, a.vibrate], [true, false]);
  });

  test('Android: every sound and vibrate combination has its own channel, none the old one', () {
    final ids = {
      for (final s in [true, false])
        for (final v in [true, false]) androidMessageChannel(sound: s, vibrate: v).id,
    };
    expect(ids, hasLength(4));
    expect(ids, isNot(contains('messages')));
  });
}
