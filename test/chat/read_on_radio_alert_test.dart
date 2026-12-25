// A message that arrives in a chat left open on the radio's own screen counts as read there at once. The locked phone still
// has to alert, and the alert has to stay (Andy's iPhone and V4, Dec 25 2026).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/alerts/alert_coordinator.dart';
import 'package:meshsonar/alerts/alert_prefs.dart';
import 'package:meshsonar/platform/local_notifications.dart';
import 'package:meshsonar/radio/radio_history.dart';

import '../alerts/fakes.dart';
import '../support/history_radio.dart';
import 'radio_history_e2e_test.dart' show Phone, radioWith, until;

void main() {
  late Phone p;
  late FakeLocalNotifications n;
  late AlertCoordinator c;
  late HistoryRadio r;
  late String conv;
  var now = DateTime.now();

  setUp(() async {
    now = DateTime.now();
    p = Phone();
    n = FakeLocalNotifications(state: NotificationPermission.granted);
    c = AlertCoordinator(notifications: n, prefs: AlertPrefs(), clock: () => now);
    await c.init();
    c.attachChat(p.service);
    r = radioWith();
    await p.sync(r);
    conv = p.channelConv(r, 1);
    c.setForeground(false);
    n.cancelled.clear();
  });
  tearDown(() async => p.ctl.onSession(null));

  Future<void> readOnRadio() async {
    await until(() => p.store.messages.conversation(conv)?.unread == 0 && p.texts(conv).isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }

  test('the message comes in and is read on the radio at once: the alert is shown and stays until the app is opened', () async {
    r.channel(1, 'ForestPark', 'ack', at: nowSecs(), flags: HistFlag.read);
    await readOnRadio();
    expect(n.shown.map((e) => e.payload), [conv]);
    expect(n.cancelled, isEmpty);
    c.setForeground(true);
    expect(n.cancelled, [notificationIdFor(conv)]);
  });

  test('the phone gets it only from the history of the radio, already read there: it still alerts', () async {
    r.channel(1, 'ForestPark', 'ack', at: nowSecs(), flags: HistFlag.read, taken: true);
    await readOnRadio();
    expect(n.shown.map((e) => e.payload), [conv]);
    expect(n.cancelled, isEmpty);
  });

  test('read on the radio later on: the alert goes away', () async {
    final id = r.channel(1, 'ForestPark', 'ack', at: nowSecs());
    await until(() => n.shown.isNotEmpty && ctlQuiet(p));
    now = now.add(const Duration(minutes: 2));
    r.edit(id, flags: HistFlag.read);
    await readOnRadio();
    expect(n.cancelled, [notificationIdFor(conv)]);
  });
}

bool ctlQuiet(Phone p) => p.ctl.history?.synced == true && !p.ctl.history!.running;
