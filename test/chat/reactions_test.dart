import 'dart:io';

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

  test('the short form: the hash and the emoji order, checked with a reaction heard on the air', () {
    // Public, Columbus, Dec 25 2026: CDPMobile's message of 8:54:27 PM ET and the reaction Joan-Pocket's app sent to it.
    final at = DateTime.utc(2026, 12, 26, 1, 54, 27).millisecondsSinceEpoch ~/ 1000;
    expect(shortReactionHash("HO's everywhere tonight for some reason", at, 'CDPMobile'), 'eb83');
    expect(shortReactionEmojis, hasLength(184));
    expect(['r:0000:00', 'r:0000:01', 'r:eb83:02', 'r:0000:05', 'r:0000:06'].map((t) => parseReaction(t)!.emoji), ['👍', '❤️', '😂', '🔥', '😀']);
    for (final t in ['r:eb83:b8', 'r:eb83:2', 'r:EB83:02', 'r:eb83:02 ok', 'r: 02']) {
      expect(parseReaction(t), isNull, reason: t);
    }
    final f = foldReactions([
      msg('t', "HO's everywhere tonight for some reason", sender: 'CDPMobile', ts: at, local: 1),
      msg('r', 'r:eb83:02', sender: 'Joan-Pocket', ts: at + 30, local: 2),
    ]);
    expect(f.messages.map((m) => m.id), ['t']);
    expect((f.byMessage['t']!.single.emoji, f.byMessage['t']!.single.from.single), ('😂', 'Joan-Pocket'));
    expect(reactionReadable('r:eb83:02'), 'Reacted 😂');
    expect(foldReactions([msg('r', 'r:eb83:02')]).messages.single.text, 'Reacted 😂', reason: 'its message is not here');
  });

  test('the short form on my own channel message, and in a direct message only on the other side', () {
    final mine = shortReactionHash('Test 1', 1733400000, 'Me');
    final f = foldReactions([
      msg('t', 'Test 1', dir: Direction.outgoing, sender: null, local: 1, state: MessageState.sent),
      msg('r', 'r:$mine:00', sender: 'Al', local: 2),
    ], selfName: 'Me');
    expect(f.byMessage['t']!.single.emoji, '👍');

    final h = shortReactionHash('Hi', 1733400000, null);
    final d = foldReactions([
      msg('out', 'Hi', kind: ConvKind.dm, dir: Direction.outgoing, sender: null, local: 1, state: MessageState.sent),
      msg('in', 'Hi', kind: ConvKind.dm, local: 2),
      msg('r', 'r:$h:03', kind: ConvKind.dm, local: 3),
    ]);
    expect(d.messages.map((m) => m.id), ['out', 'in']);
    expect(d.byMessage.keys, ['out'], reason: 'the other side reacts to what I sent');
    expect(d.byMessage['out']!.single.emoji, '🎉');
  });

  test('no send path remains: MeshSonar only reads reactions (messaging plan r2, D3)', () {
    final src = File('lib/chat/reactions.dart').readAsStringSync();
    expect(src.contains('encodeReaction'), isFalse);
    expect(File('lib/ui/chat/reaction_picker.dart').existsSync(), isFalse);
  });

  test('room posts: the no-timestamp hash (SHA-256 of 0x01 + text) and the key-prefix form fold onto the post', () {
    final post = msg('p', 'Meet at the tower', kind: ConvKind.room, local: 1, sender: 'Ann');
    final h = roomReactionHash('Meet at the tower');
    expect(h.length, 8);
    expect(h, isNot(reactionHash('Meet at the tower', post.tsSender)), reason: 'a room post has no sender timestamp in its hash');
    final f = foldReactions([
      msg('r1', '@[A1B2C3D4]👍\n$h', kind: ConvKind.room, sender: 'Cy', local: 2),
      msg('r2', '@[A1B2C3D4]👍\n$h', kind: ConvKind.room, sender: 'Cy', local: 3), // the same person twice
      post,
    ]);
    expect(f.messages.map((m) => m.id), ['p'], reason: 'a room reaction is never shown as a text bubble');
    expect(f.byMessage['p']!.single.count, 1);
  });

  test('a reaction whose target is not loaded reads as words, never as its wire text', () {
    final f = foldReactions([msg('r', '@[Bob]👍\nzd3bpqv3'), msg('x', 'other')]);
    expect(f.messages.map((m) => (m.id, m.text)), [('r', 'Reacted 👍'), ('x', 'other')]);
    expect(f.byMessage, isEmpty);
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
    expect(replyPrefix(msg('1', 'x', kind: ConvKind.dm)), '@[Bob] ', reason: 'MeshCore One: Reply in a DM mentions too');
    expect(replyPrefix(msg('1', 'x', dir: Direction.outgoing)), '');
  });
}
