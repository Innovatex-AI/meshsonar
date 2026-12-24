// "Failed" notices (messaging round, 2026-12-11; words from messaging plan r2, slice 4): a message of yours that was given
// up on while you were not looking at its conversation is told about, with Send again; sends from outside the chat screen say why they did not go.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/alert_coordinator.dart';
import 'package:meshsonar/alerts/alert_prefs.dart';
import 'package:meshsonar/chat/chat_service.dart' show ChatService;
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/platform/local_notifications.dart';

import '../chat/support.dart';
import 'fakes.dart';

Future<void> settle() => Future<void>.delayed(Duration.zero);

class Rig {
  final h = Harness();
  final n = FakeLocalNotifications(state: NotificationPermission.granted);
  final prefs = AlertPrefs();
  late final AlertCoordinator c;
  Rig() {
    // The coordinator's clock follows the chat's, so "how long ago was it written" is measured on one clock.
    c = AlertCoordinator(notifications: n, prefs: prefs, clock: () => DateTime.fromMillisecondsSinceEpoch(h.clock()));
  }
  Future<void> start({bool foreground = false}) async {
    h.bob();
    h.store.db.putSetting(ChatService.lastRadioSetting, radioA);
    await c.init();
    c.attachChat(h.service);
    c.setForeground(foreground);
    await settle();
  }

  /// Sends to Bob and lets every try run out with no confirmation.
  Future<String> sendAndFail(String text) async {
    final m = h.service.send(radioId: radioA, convKey: h.bobConv, text: text);
    for (var i = 0; i < 30; i++) {
      await h.service.pump();
      h.clock.advance(6000);
    }
    await h.service.pump();
    await settle();
    expect(h.store.messages.get(m.id)!.state, MessageState.failed);
    return m.id;
  }

  List<AlertNotification> get failedShown => [for (final s in n.shown) if (s.canRetry) s];
}

void main() {
  test('in the background: one "Failed" notification with Send again, apart from the new-message slot', () async {
    final r = Rig();
    await r.start();
    await r.sendAndFail('meet at the tower');
    final s = r.failedShown.single;
    expect(s.title, 'Bob · Failed');
    expect(s.body, 'Your message failed.', reason: 'message text stays hidden unless previews are on');
    expect(s.payload, r.h.bobConv);
    expect(s.id, failedNotificationIdFor(r.h.bobConv));
    expect(s.id, isNot(notificationIdFor(r.h.bobConv)));
    expect(s.canReply, isFalse);
  });

  test('previews on: the notification shows the message text', () async {
    final r = Rig();
    await r.prefs.setShowText(true);
    await r.start();
    await r.sendAndFail('meet at the tower');
    expect(r.failedShown.single.body, 'meet at the tower');
  });

  test('Send again on the notification sends it again as a new send and clears the notice', () async {
    final r = Rig();
    await r.start();
    final id = await r.sendAndFail('hello');
    final before = r.h.sink.directs.length;
    r.n.onRetry!(r.h.bobConv);
    await r.h.service.pump();
    expect(r.h.sink.directs.length, greaterThan(before), reason: 'a new try went to the radio');
    expect(r.h.store.messages.get(id)!.state, isNot(MessageState.failed));
    expect(r.n.cancelled, contains(failedNotificationIdFor(r.h.bobConv)));
    expect(r.c.pendingOpen.value, isNull);
  });

  test('Send again with the radio gone opens the conversation so the person sees why', () async {
    final r = Rig();
    await r.start();
    await r.sendAndFail('hello');
    r.h.sink.connected = false;
    r.n.onRetry!(r.h.bobConv);
    expect(r.c.pendingOpen.value, r.h.bobConv);
  });

  test('one notice per failure, not one per state update', () async {
    final r = Rig();
    await r.start();
    final id = await r.sendAndFail('hello');
    await r.c.handleUpdated(id);
    await r.c.handleUpdated(id);
    expect(r.failedShown, hasLength(1));
  });

  test('in the app on another screen: a banner, no OS notification; on its own conversation: nothing', () async {
    final r = Rig();
    await r.start(foreground: true);
    final banners = [];
    r.c.banners.listen(banners.add);
    await r.sendAndFail('first');
    await settle();
    expect(r.failedShown, isEmpty);
    expect(banners, hasLength(1));
    expect((banners.single as InAppBanner).title, 'Bob · Failed');

    r.c.setVisibleConversation(r.h.bobConv);
    await r.sendAndFail('second');
    await settle();
    expect(banners, hasLength(1), reason: 'the bubble already shows it failed');
  });

  test('opening the conversation removes its notice', () async {
    final r = Rig();
    await r.start();
    await r.sendAndFail('hello');
    r.c.setVisibleConversation(r.h.bobConv);
    expect(r.n.cancelled, contains(failedNotificationIdFor(r.h.bobConv)));
  });

  test('a message cancelled by the person, or written long ago, is not told about', () async {
    final r = Rig();
    await r.start();
    final m = r.h.service.send(radioId: radioA, convKey: r.h.bobConv, text: 'stop this');
    await r.h.service.pump();
    r.h.service.cancel(m.id);
    await r.h.service.pump();
    await settle();
    expect(r.failedShown, isEmpty);

    final old = r.h.service.send(radioId: radioA, convKey: r.h.bobConv, text: 'old one');
    r.h.clock.advance(const Duration(hours: 1).inMilliseconds);
    r.h.store.messages.update(old.id, state: MessageState.failed, failReason: FailReason.expired);
    await r.c.handleUpdated(old.id);
    expect(r.failedShown, isEmpty);
  });

  test('alerts switched off: no notice', () async {
    final r = Rig();
    await r.prefs.setEnabled(false);
    await r.start();
    await r.sendAndFail('hello');
    expect(r.failedShown, isEmpty);
  });

  group('sendOutside says why', () {
    test('queued: the message id', () async {
      final r = Rig();
      await r.start();
      final s = r.c.sendOutside(r.h.bobConv, 'on my way');
      expect(s.ok, isTrue);
      expect(r.h.store.messages.get(s.messageId!)!.text, 'on my way');
    });

    test('too long: the bytes over, not "no radio"', () async {
      final r = Rig();
      await r.start();
      final s = r.c.sendOutside(r.h.bobConv, 'x' * 400);
      expect(s.ok, isFalse);
      expect(s.error, 'too long');
      expect(s.message, startsWith('Too long for one radio message by '));
      expect(s.message, endsWith('Say it shorter.'));
    });

    test('no radio known', () async {
      final r = Rig();
      await r.c.init();
      r.c.attachChat(r.h.service);
      final s = r.c.sendOutside(r.h.bobConv, 'hi');
      expect(s.error, 'no radio');
      expect(s.message, 'No radio is connected to your phone.');
    });
  });

  test('previews never split an emoji or accented letter', () {
    final t = '${'a' * 139}👍 more';
    expect(clipPreview(t, 140), '${'a' * 139}👍…');
    expect(clipPreview('short', 140), 'short');
  });
}
