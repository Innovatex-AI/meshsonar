// The hop count under channel and room messages (official MeshCore app v1.51 shows it by default; the V4 does too).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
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
  test('channel and room messages say how far they came, in the app\'s plain words', () {
    expect(hopsCaption(_m(ConvKind.channel, hops: 0)), 'Direct');
    expect(hopsCaption(_m(ConvKind.channel, hops: 1)), 'via 1 repeater');
    expect(hopsCaption(_m(ConvKind.room, hops: 3)), 'via 3 repeaters');
  });

  test('nothing for direct messages, my own messages, or when the radio did not say', () {
    expect(hopsCaption(_m(ConvKind.dm, hops: 2)), isNull);
    expect(hopsCaption(_m(ConvKind.channel, hops: 2, out: true)), isNull);
    expect(hopsCaption(_m(ConvKind.channel)), isNull);
  });

  test('Settings > Messages switches: hops off hides it; path hash size adds "· 2-byte"', () {
    expect(hopsCaption(_m(ConvKind.channel, hops: 2, hashSize: 2), hops: false), isNull);
    expect(hopsCaption(_m(ConvKind.channel, hops: 2, hashSize: 2), hashSize: true), 'via 2 repeaters · 2-byte');
    expect(hopsCaption(_m(ConvKind.channel, hops: 2, hashSize: 2)), 'via 2 repeaters');
    expect(hopsCaption(_m(ConvKind.channel, hops: 0, hashSize: 2), hashSize: true), 'Direct');
    expect(hopsCaption(_m(ConvKind.channel, hops: 2, hashSize: 4), hashSize: true), 'via 2 repeaters', reason: 'MeshCore hashes are 1 to 3 bytes');
  });
}
