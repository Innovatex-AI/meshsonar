// The words after a ping without an answer. Found on two real radios: a person's radio that shares no telemetry never answers
// a path search (MeshCore's onContactRequest), while messages both ways arrive.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/radio/tools/ping_tool.dart';
import 'package:meshsonar/ui/tools/ping_result_sheet.dart';

void main() {
  PingResult none(PingMethod k) => PingResult(kind: k, status: PingStatus.noReply, at: DateTime(2026), waitedMs: 8000);

  test('a person: silence may be the telemetry setting of their radio', () {
    expect(pingFailureBody(none(PingMethod.discovery), type: ContactType.companion), contains('shares telemetry'));
  });
  test('a repeater: not heard; a room: says when it answers', () {
    expect(pingFailureBody(none(PingMethod.discovery), type: ContactType.repeater), endsWith('a repeater answers a wider search only from people who are logged in.'));
    expect(pingFailureBody(none(PingMethod.trace), type: ContactType.repeater), startsWith('Not heard.'));
    expect(pingFailureBody(none(PingMethod.trace), type: ContactType.room), contains('a room answers only'));
  });
}
