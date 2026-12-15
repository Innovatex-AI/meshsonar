// The optional chips on incoming channel and room messages (Settings > Messages, off by default; MeshCore One path chips).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/quick_replies.dart' show ChatPref;
import 'package:meshsonar/ui/chat/message_bubble.dart';

ChatMessage _m(ConvKind kind, {int? hops, bool out = false, int? hashSize}) => ChatMessage(
      id: 'x',
      radioId: 'r',
      convKind: kind,
      convKey: kind == ConvKind.channel ? 'c:1' : 'd:abcdefabcdef',
      direction: out ? Direction.outgoing : Direction.incoming,
      tsSender: 1,
      tsLocalMs: 1000,
      text: 'hi',
      state: out ? MessageState.sent : MessageState.received,
      dedupeKey: 'k',
      pathLen: hops,
      hashSize: hashSize,
    );

void main() {
  test('both chips are off by default', () {
    expect(ChatPref.showHops.byDefault, isFalse);
    expect(ChatPref.showPathHashSize.byDefault, isFalse);
  });

  test('hop chip: "Direct", "1 hop", "3 hops"; nothing for DMs, own messages, or when the radio did not say', () {
    expect(hopsChipText(_m(ConvKind.channel, hops: 0)), 'Direct');
    expect(hopsChipText(_m(ConvKind.channel, hops: 1)), '1 hop');
    expect(hopsChipText(_m(ConvKind.room, hops: 3)), '3 hops');
    expect(hopsChipText(_m(ConvKind.dm, hops: 2)), isNull);
    expect(hopsChipText(_m(ConvKind.channel, hops: 2, out: true)), isNull);
    expect(hopsChipText(_m(ConvKind.channel)), isNull);
  });

  test('hash size chip: 1 to 3 bytes only (MeshCore), only through repeaters', () {
    expect(hashSizeChipText(_m(ConvKind.channel, hops: 2, hashSize: 2)), '2-byte');
    expect(hashSizeChipText(_m(ConvKind.channel, hops: 0, hashSize: 2)), isNull);
    expect(hashSizeChipText(_m(ConvKind.channel, hops: 2, hashSize: 4)), isNull);
  });
}
