import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/chat/models.dart';
import 'package:meshsonar/chat/reactions.dart';

ChatMessage msg(String id, String text,
        {ConvKind kind = ConvKind.channel, Direction dir = Direction.incoming, String? sender = 'Bob', int ts = 1733400000, int local = 0, MessageState state = MessageState.received}) =>
    ChatMessage(
      id: id,
      radioId: 'r',
      convKind: kind,
      convKey: 'k',
      direction: dir,
      senderName: sender,
      tsSender: ts,
      tsLocalMs: local,
      text: text,
      state: state,
      dedupeKey: id,
    );

void main() {
  test('hash matches the MeshCore One definition (checked against an independent Python implementation)', () {
    expect(reactionHash('Hello mesh', 1733400000), 'zd3bpqv3');
    expect(reactionHash('ok', 0), 'e1bsy6zx');
  });

  test('parses the three wire forms and refuses ordinary chat', () {
    final a = parseReaction('@[Bob]👍\nzd3bpqv3')!;
    expect((a.emoji, a.hash, a.targetSender), ('👍', 'zd3bpqv3', 'Bob'));
    final b = parseReaction('❤️@[Bob]\nZD3BPQV3')!;
    expect((b.emoji, b.hash, b.targetSender), ('❤️', 'zd3bpqv3', 'Bob'));
    final c = parseReaction('😂\nzd3bpqv3')!;
    expect(c.targetSender, isNull);
    for (final t in ['hello\nabcdefgh', '👍 nice\nzd3bpqv3', '👍', '@[Bob] hi', 'ok\nfine']) {
      expect(parseReaction(t), isNull, reason: t);
    }
  });

  test('encodes channel, own and DM reactions', () {
    expect(encodeReaction(msg('1', 'Hello mesh'), '👍'), '@[Bob]👍\nzd3bpqv3');
    expect(encodeReaction(msg('1', 'Hello mesh', dir: Direction.outgoing, sender: null), '👍', selfName: 'Me'), '@[Me]👍\nzd3bpqv3');
    expect(encodeReaction(msg('1', 'Hello mesh', kind: ConvKind.dm), '👍'), '👍\nzd3bpqv3');
  });

  test('folds reactions onto their message, counts each sender once, hides reactions', () {
    final target = msg('t', 'Hello mesh', local: 1);
    final msgs = [
      msg('r3', '@[Bob]👍\nzd3bpqv3', sender: 'Cy', local: 4),
      msg('r2', '@[Bob]👍\nzd3bpqv3', sender: 'Al', local: 3),
      msg('r1', '@[Bob]👍\nzd3bpqv3', sender: 'Al', local: 2), // repeat from Al
      msg('rx', '@[Zed]👍\nzd3bpqv3', sender: 'Al', local: 2), // names another sender: not ours
      msg('r4', '@[Bob]❤️\nzd3bpqv3', dir: Direction.outgoing, sender: null, local: 5, state: MessageState.sent),
      target,
    ];
    final f = foldReactions(msgs, selfName: 'Me');
    expect(f.messages.map((m) => m.id), ['t']);
    final r = f.byMessage['t']!;
    expect(r.map((x) => (x.emoji, x.count, x.mine)), [('👍', 2, false), ('❤️', 1, true)]);
    expect(r.last.from, ['You']);
  });

  test('previews read as "Reacted"; reply mentions the sender', () {
    expect(reactionReadable('@[Bob]👍\nzd3bpqv3'), 'Reacted 👍');
    expect(reactionReadable('hi'), isNull);
    expect(replyPrefix(msg('1', 'x')), '@[Bob] ');
    expect(replyPrefix(msg('1', 'x', kind: ConvKind.dm)), '');
  });
}
