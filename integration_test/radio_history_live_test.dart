// The real app against a real radio, over Wi-Fi or over Bluetooth through tools/ble_bridge.py of the computer: connects, waits until the waiting messages and the radio's own history are
// read, prints every chat in the order the app shows it, and holds the newest chat on screen. Development only: it prints
// message text to the test log of the computer that runs it.
//
//   flutter test integration_test/radio_history_live_test.dart -d <udid> --dart-define=RADIO_HOST=192.168.1.50
//
// Optional: --dart-define=RADIO_PORT=5000, --dart-define=CHAT=<part of the chat's title> to show that chat instead of the
// newest one, --dart-define=RECONNECT_AFTER=60 to disconnect for that many seconds (send messages meanwhile) and
// connect again. Screenshots on each "SCREEN <name>" line, as in messaging_round_visual_test.dart.
// --dart-define=GIVE=true (with RECONNECT_AFTER, radio firmware 2.4.3+): while disconnected, puts messages the radio does not
// have into a private channel of this test, and checks after the reconnect that the radio has them, once and at their times.
// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/app/chat_controller.dart';
import 'package:meshsonar/app/chat_wiring.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/main.dart' as app;
import 'package:meshsonar/radio/companion_link.dart';
import 'package:meshsonar/radio/radio_api.dart';
import 'package:meshsonar/ui/app.dart' show AppScope, AppTab, ShellController;
import 'package:meshsonar/ui/chat/conversation_screen.dart';

import 'chat_harness.dart';
import 'screens.dart';

const _host = String.fromEnvironment('RADIO_HOST');
const _port = int.fromEnvironment('RADIO_PORT', defaultValue: 5000);
const _chat = String.fromEnvironment('CHAT');
const _reconnectAfter = int.fromEnvironment('RECONNECT_AFTER');
const _give = bool.fromEnvironment('GIVE');
final _hold = Duration(seconds: int.tryParse(Platform.environment['HOLD_SECONDS'] ?? '') ?? 25);

Future<void> _screen(WidgetTester t, String name) async {
  await pumpFor(t, const Duration(milliseconds: 800));
  print('SCREEN $name');
  await pumpFor(t, _hold);
}

Future<void> _skipIntro(WidgetTester t) async {
  if (await waitFor(t, find.text('Skip'), timeout: const Duration(seconds: 10))) {
    for (var i = 0; i < 4; i++) {
      await t.tap(find.byKey(const Key('onboarding-next')));
      await pumpFor(t, const Duration(milliseconds: 600));
    }
  }
  final keep = find.byKey(const Key('telemetry-keep'));
  if (await waitFor(t, keep, timeout: const Duration(seconds: 6))) {
    await t.tap(keep);
    await pumpFor(t, const Duration(seconds: 1));
  }
}

/// Connects and waits until the waiting messages and the history are read.
Future<ChatController> _connect(WidgetTester t, AppState state) async {
  final device = RadioDevice(id: 'tcp:$_host:$_port', name: 'Radio at $_host');
  if (!await state.connect(device, RadioKind.bluetooth)) throw StateError('no connection: ${state.connectError}');
  final up = DateTime.now();
  await closeAntennaSheet(t);
  final link = state.radioSessions.link! as MeshCoreCompanionLink;
  final ctl = ChatWiring.controller.value!;
  final end = up.add(const Duration(minutes: 3));
  while (DateTime.now().isBefore(end)) {
    await pumpFor(t, const Duration(milliseconds: 250));
    if (!link.sync.caughtUp) continue;
    final h = ctl.history;
    if (state.radioSessions.session!.hasMessageHistory ? (h != null && h.synced && !h.running) : true) break;
  }
  final h = ctl.history;
  note('firmware ${link.deviceInfo?.firmwareVersion}, waiting messages taken: ${link.sync.caughtUp}, '
      'history: ${h == null ? 'none on this radio' : '${h.synced ? 'read' : 'NOT READ'}, ${h.applied} records'}, '
      '${DateTime.now().difference(up).inSeconds} s');
  if (!link.sync.caughtUp || (h != null && !h.synced)) throw StateError('the radio was not read to the end');
  return ctl;
}

String _time(int ms) => DateTime.fromMillisecondsSinceEpoch(ms).toString().substring(0, 19);

void _printChats(ChatController ctl, String when) {
  print('CHATS $when');
  for (final c in ctl.service.conversations(radioId: ctl.radioId)) {
    print('CHAT ${c.title} (unread ${c.unread})');
    var last = 0;
    for (final m in ctl.store.messages.page(c.key, limit: 60).messages.reversed) {
      final who = m.isOutgoing ? (m.onRadio ? 'me, on the radio' : 'me') : (m.senderName ?? '?');
      print('  ${_time(m.tsLocalMs)}  sender ${_time(m.tsSender * 1000)}  ${m.filed.name.padRight(6)} ${m.state.name.padRight(8)} $who: ${m.text}');
      if (m.tsLocalMs < last) print('STEPFAIL order: this message is older than the one above it');
      last = m.tsLocalMs;
    }
  }
}

const _givenTexts = ['only on the phone 1', 'my answer from the phone', 'only on the phone 2'];

/// Three messages of the last hour that the radio never saw.
void _onlyHere(ChatController ctl, Channel ch) {
  final now = DateTime.now().millisecondsSinceEpoch;
  for (var i = 0; i < 3; i++) {
    final at = now - (60 - i * 10) * 60000;
    ctl.store.messages.insert(ChatMessage(
      id: ctl.service.newId(),
      radioId: ctl.radioId!,
      convKind: ConvKind.channel,
      convKey: ch.convKey,
      direction: i == 1 ? Direction.outgoing : Direction.incoming,
      senderName: i == 1 ? null : 'Test phone',
      tsSender: at ~/ 1000,
      tsLocalMs: at,
      text: _givenTexts[i],
      state: i == 1 ? MessageState.heard : MessageState.received,
      dedupeKey: 'live-test-$at',
      read: true,
    ));
  }
}

Future<void> _checkGiven(WidgetTester t, ChatController ctl, Channel ch) async {
  final end = DateTime.now().add(const Duration(minutes: 1));
  while (DateTime.now().isBefore(end) && (ctl.history!.running || ctl.history!.given == 0)) {
    await pumpFor(t, const Duration(milliseconds: 250));
  }
  final rows = ctl.store.messages.page(ch.convKey).messages.reversed.toList();
  final onRadio = rows.where((m) => m.historyId != null).length;
  final ok = ctl.history!.given == 3 && onRadio == 3 && rows.length == 3 && [for (final m in rows) m.text].join('|') == _givenTexts.join('|');
  print('${ok ? 'NOTE' : 'STEPFAIL'} phone to radio: the radio took ${ctl.history!.given} of 3, read back from the radio $onRadio, shown here ${rows.length}');
}

/// The whole run against the radio, in a started app.
Future<void> liveRadio(WidgetTester t) async {
  final state = AppScope.of(t.element(find.byType(Scaffold).first));
  var ctl = await _connect(t, state);
  _printChats(ctl, 'after connecting');
  Channel? giveChannel;
  if (_give) giveChannel = await ctl.admin.createPrivate(ctl.radioId!, 'ms-test').then((j) => j.channel);
  if (_reconnectAfter > 0) {
    await state.disconnect();
    print('NOTE disconnected for $_reconnectAfter s');
    if (_give) _onlyHere(ctl, giveChannel!);
    await pumpFor(t, const Duration(seconds: _reconnectAfter));
    ctl = await _connect(t, state);
    if (_give) await _checkGiven(t, ctl, giveChannel!);
    _printChats(ctl, 'after reconnecting');
    if (_give) await ctl.admin.delete(ctl.store.channels.getById(giveChannel!.id!)!);
  }
  Navigator.of(t.element(find.byType(Scaffold).first)).popUntil((r) => r.isFirst); // the setup page of a first connect
  ShellController.active!.select(AppTab.chat);
  await _screen(t, 'chats');
  final all = ctl.service.conversations(radioId: ctl.radioId);
  final ConversationSummary? c = _chat.isEmpty ? all.firstOrNull : all.where((c) => c.title.toLowerCase().contains(_chat.toLowerCase())).firstOrNull;
  if (c == null) {
    note('no chat to show');
    return;
  }
  unawaited(ConversationScreen.open(t.element(find.byType(Scaffold).first), controller: ctl, convKey: c.key));
  await _screen(t, 'chat');
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('chats of a real radio', (t) async {
    if (_host.isEmpty) {
      print('NOTE no RADIO_HOST given, nothing to do');
      print('VERIFY_DONE');
      return;
    }
    await runHarness('radio history', () async {
      await app.main();
      await _skipIntro(t);
      await liveRadio(t);
    }, limit: const Duration(minutes: 20));
  }, timeout: const Timeout(Duration(minutes: 25)));
}
