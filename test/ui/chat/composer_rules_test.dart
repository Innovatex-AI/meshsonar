// The composer's pure rules (messaging plan r2, 4.5; MeshCore One ChatInputBar): the counter shows within 20 bytes of the
// limit and reads used/limit; the placeholders; bytes are UTF-8 of the trimmed text.
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/ui/chat/composer.dart';

void main() {
  test('counter: hidden until 20 bytes are left, then used/limit; over the limit it keeps counting', () {
    expect(counterText(129, 150), isNull);
    expect(counterText(130, 150), '130/150');
    expect(counterText(150, 150), '150/150');
    expect(counterText(163, 150), '163/150');
  });

  test('bytes: accents 2, emoji 4, flags 8, joined emoji count every part; the ends are trimmed', () {
    expect(composerBytes('abc', 150).used, 3);
    expect(composerBytes('é' * 10, 150).used, 20);
    expect(composerBytes('😀', 150).used, 4);
    expect(composerBytes('🇺🇸', 150).used, 8);
    expect(composerBytes('👨‍👩‍👧', 150).used, 18);
    expect(composerBytes('  hi  ', 150).used, 2);
  });

  test('placeholders by kind', () {
    expect(composerPlaceholder(ConvKind.dm), 'Message');
    expect(composerPlaceholder(ConvKind.channel, publicChannel: true), 'Public channel');
    expect(composerPlaceholder(ConvKind.channel), 'Private channel');
    expect(composerPlaceholder(ConvKind.room), 'Room post');
  });
}
