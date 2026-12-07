// Official MeshCore app v1.41: "keep screen on in conversations". Settings > Messages > Keep screen on in chats holds
// the screen on while a conversation is open and lets it go when the conversation closes. Off by default.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/quick_replies.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart';
import 'package:meshsonar/ui/device_feedback.dart';

import 'chat_kit.dart';

class _Feedback implements DeviceFeedback {
  final List<bool> awake = [];
  @override
  Future<void> keepAwake(bool on) async => awake.add(on);
  @override
  Future<void> pingResult({required bool heard}) async {}
}

void main() {
  late ChatKit kit;
  setUp(() => kit = ChatKit());
  tearDown(() => kit.dispose());

  Future<void> open(WidgetTester tester, _Feedback fb) async {
    setSize(tester);
    final ch = await kit.channel(1, 'Ohio');
    await tester.pumpWidget(DeviceFeedbackScope(feedback: fb, child: host(ConversationScreen(controller: kit.controller, convKey: ch.convKey))));
    await tester.pump();
  }

  testWidgets('off (the default): opening a chat leaves the screen alone', (tester) async {
    final fb = _Feedback();
    await open(tester, fb);
    await tester.pumpWidget(const SizedBox());
    expect(fb.awake, isEmpty);
  });

  testWidgets('on: the screen stays on while the chat is open and is let go when it closes', (tester) async {
    saveKeepScreenOn(kit.store, true);
    final fb = _Feedback();
    await open(tester, fb);
    expect(fb.awake, [true]);
    await tester.pumpWidget(const SizedBox());
    expect(fb.awake, [true, false]);
  });
}
