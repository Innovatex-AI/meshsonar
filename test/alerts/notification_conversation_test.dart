// A conversation's notification carries its unread messages (Android shows them as a conversation, like Signal or
// Messages) and Mark as read works from the notification (messaging round, 2026-12-11).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/alert_coordinator.dart';
import 'package:meshsonar/alerts/alert_prefs.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/radio_bridge.dart';
import 'package:meshsonar/platform/local_notifications.dart';

import '../chat/support.dart';
import 'fakes.dart';

InboundDirectText dm(int ts, String text) => InboundDirectText(radioId: radioA, senderPrefix: bobKey.substring(0, 12), timestamp: ts, text: text);
InboundChannelText ch(int ts, String text) => InboundChannelText(radioId: radioA, channelSlot: 1, timestamp: ts, text: text, snr: 4, pathLen: 1);
Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  late Harness h;
  late FakeLocalNotifications n;
  late AlertPrefs prefs;
  late AlertCoordinator c;

  Future<void> start({bool showText = true}) async {
    h = Harness();
    n = FakeLocalNotifications(state: NotificationPermission.granted);
    prefs = AlertPrefs();
    await prefs.setShowText(showText);
    c = AlertCoordinator(notifications: n, prefs: prefs, clock: () => DateTime(2026, 12, 11, 14));
    h.bob();
    await h.channel(1, 'Columbus Mesh', ChannelKind.hashtag);
    await c.init();
    c.attachChat(h.service);
    c.setForeground(false);
    await settle();
  }

  test('a DM notification carries every unread message, oldest first, no sender name on each', () async {
    await start();
    h.service.handleInbound(dm(100, 'are you there'));
    h.clock.advance(1000);
    h.service.handleInbound(dm(101, 'heading to the tower'));
    await settle();
    final last = n.shown.last;
    expect(last.group, isFalse);
    expect([for (final l in last.lines) l.text], ['are you there', 'heading to the tower']);
    expect(last.lines.every((l) => l.sender == null), isTrue);
  });

  test('a channel notification names each sender and is a group', () async {
    await start();
    h.service.handleInbound(ch(100, 'Ann: repeater is up'));
    h.clock.advance(1000);
    h.service.handleInbound(ch(101, 'Cal: copy that'));
    await settle();
    final last = n.shown.last;
    expect(last.group, isTrue);
    expect([for (final l in last.lines) l.sender], ['Ann', 'Cal']);
  });

  test('at most six lines; reading the conversation starts over', () async {
    await start();
    for (var i = 0; i < 9; i++) {
      h.service.handleInbound(dm(100 + i, 'msg $i'));
      h.clock.advance(1000);
    }
    await settle();
    expect(n.shown.last.lines, hasLength(AlertCoordinator.maxLines));
    expect(n.shown.last.lines.last.text, 'msg 8');
    c.markReadOutside(h.bobConv);
    h.service.handleInbound(dm(200, 'new one'));
    await settle();
    expect([for (final l in n.shown.last.lines) l.text], ['new one']);
  });

  test('previews off: no message text travels in the lines', () async {
    await start(showText: false);
    h.service.handleInbound(dm(100, 'secret words'));
    await settle();
    expect(n.shown.last.lines, isEmpty);
  });

  test('Mark as read on the notification clears the unread count and the notification', () async {
    await start();
    h.service.handleInbound(dm(100, 'hi'));
    await settle();
    expect(h.service.conversation(h.bobConv)!.unread, 1);
    n.onMarkRead!(h.bobConv);
    await settle();
    expect(h.service.conversation(h.bobConv)!.unread, 0);
    expect(n.cancelled, contains(notificationIdFor(h.bobConv)));
  });
}
