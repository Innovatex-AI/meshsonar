// Emoji reactions in the MeshCore One wire format: READ ONLY. MeshSonar no longer sends reactions (messaging plan r2, D3);
// reactions others send keep folding onto their message. Spec: MeshCoreOne docs/Reactions.md.
//
// A reaction is an ordinary text message:
//   channel:        @[{target sender name}]{emoji}\n{hash}   (older clients: {emoji}@[{name}]\n{hash})
//   direct message: {emoji}\n{hash}
//   room post:      @[{target author key prefix}]{emoji}\n{hash}
// {hash} = Crockford base32 (lower case) of the first 5 bytes of SHA-256(UTF-8(text) + LE32(sender timestamp)); for a room
// post (no sender timestamp) SHA-256(0x01 + UTF-8(text)).
//
// Reactions stay stored as messages (nothing to migrate, and a backup keeps them). The conversation folds them onto
// the message they target ([foldReactions]); one whose message is not loaded reads "Reacted 👍".
import 'dart:convert';
import 'dart:typed_data';

import 'package:characters/characters.dart';
import 'package:crypto/crypto.dart';

import 'models.dart';

const _crockford = '0123456789abcdefghjkmnpqrstvwxyz';

String _base32(List<int> bytes) {
  final out = StringBuffer();
  var buffer = 0, bits = 0;
  for (final b in bytes) {
    buffer = (buffer << 8) | b;
    bits += 8;
    while (bits >= 5) {
      out.write(_crockford[(buffer >> (bits - 5)) & 31]);
      bits -= 5;
    }
  }
  if (bits > 0) out.write(_crockford[(buffer << (5 - bits)) & 31]);
  return out.toString();
}

/// The 8-character hash that names one message.
String reactionHash(String text, int senderTimestamp) {
  final ts = ByteData(4)..setUint32(0, senderTimestamp & 0xFFFFFFFF, Endian.little);
  final digest = sha256.convert([...utf8.encode(text), ...ts.buffer.asUint8List()]).bytes;
  return _base32(digest.sublist(0, 5));
}

/// The hash that names a room post (no sender timestamp): SHA-256(0x01 + text).
String roomReactionHash(String text) {
  final digest = sha256.convert([0x01, ...utf8.encode(text)]).bytes;
  return _base32(digest.sublist(0, 5));
}

/// A reaction read from a message.
class ReactionWire {
  final String emoji;
  final String hash;

  /// The target's sender name (channels); null in a direct message.
  final String? targetSender;
  const ReactionWire({required this.emoji, required this.hash, this.targetSender});
}

/// Normalises what Crockford allows readers to accept (O as 0, I and L as 1).
String _normHash(String h) => h.toLowerCase().replaceAll('o', '0').replaceAll(RegExp('[il]'), '1');

bool _isEmoji(String s) {
  if (s.isEmpty || s.characters.length != 1) return false;
  final r = s.runes;
  return r.first >= 0x2000 || r.any((c) => c == 0xFE0F || c == 0x20E3);
}

final _nameFirst = RegExp(r'^@\[(.*)\](.+?)\n([0-9A-Za-z]{8})$');
final _emojiFirst = RegExp(r'^(.+?)@\[(.*)\]\n([0-9A-Za-z]{8})$');
final _plain = RegExp(r'^(.+?)\n([0-9A-Za-z]{8})$');

/// The reaction this text carries, or null when it is ordinary chat.
ReactionWire? parseReaction(String text) {
  var m = _nameFirst.firstMatch(text);
  if (m != null && _isEmoji(m.group(2)!)) return ReactionWire(emoji: m.group(2)!, hash: _normHash(m.group(3)!), targetSender: m.group(1));
  m = _emojiFirst.firstMatch(text);
  if (m != null && _isEmoji(m.group(1)!)) return ReactionWire(emoji: m.group(1)!, hash: _normHash(m.group(3)!), targetSender: m.group(2));
  m = _plain.firstMatch(text);
  if (m != null && _isEmoji(m.group(1)!)) return ReactionWire(emoji: m.group(1)!, hash: _normHash(m.group(2)!));
  return null;
}

/// One emoji on a message, with who sent it.
class ReactionCount {
  final String emoji;
  final List<String> from;

  /// We sent one of these.
  final bool mine;
  const ReactionCount(this.emoji, this.from, {this.mine = false});
  int get count => from.length;
}

/// Messages with their reactions folded on.
class FoldedReactions {
  /// The messages that are not reactions, in the order given.
  final List<ChatMessage> messages;

  /// Message id to its reactions, in first-seen order.
  final Map<String, List<ReactionCount>> byMessage;
  const FoldedReactions(this.messages, this.byMessage);
}

/// Splits [msgs] (any order) into chat and reactions, and puts each reaction on the message it names. A room uses the
/// no-timestamp hash. A reaction counts once per sender and emoji.
FoldedReactions foldReactions(List<ChatMessage> msgs, {String? selfName}) {
  if (msgs.isEmpty) return FoldedReactions(msgs, const {});
  final room = msgs.first.convKind == ConvKind.room;
  final keep = <ChatMessage>[];
  final reactions = <(ChatMessage, ReactionWire)>[];
  for (final m in msgs) {
    final r = parseReaction(m.text);
    if (r == null) {
      keep.add(m);
    } else {
      reactions.add((m, r));
    }
  }
  if (reactions.isEmpty) return FoldedReactions(msgs, const {});
  final loose = <String, String>{}; // reactions to a message that is not here, as words
  // Newest copy wins when two messages share a hash (the MC1 rule).
  final byHash = <String, ChatMessage>{};
  final ordered = List.of(keep)..sort((a, b) => a.tsLocalMs.compareTo(b.tsLocalMs));
  for (final m in ordered) {
    byHash[room ? roomReactionHash(m.text) : reactionHash(m.text, m.tsSender)] = m;
  }
  final out = <String, Map<String, (Set<String>, bool)>>{};
  // First seen first: the pills keep the order the reactions arrived in.
  reactions.sort((a, b) => a.$1.tsLocalMs != b.$1.tsLocalMs ? a.$1.tsLocalMs.compareTo(b.$1.tsLocalMs) : a.$1.seq.compareTo(b.$1.seq));
  for (final (msg, r) in reactions) {
    final target = byHash[r.hash];
    if (target == null) {
      loose[msg.id] = 'Reacted ${r.emoji}';
      continue;
    }
    if (r.targetSender != null && target.convKind == ConvKind.channel) {
      final want = target.isOutgoing ? (selfName ?? '') : (target.senderName ?? '');
      if (want.isNotEmpty && r.targetSender != want) continue;
    }
    final who = msg.isOutgoing ? 'You' : (msg.senderName ?? 'Someone');
    final perEmoji = out.putIfAbsent(target.id, () => {});
    final cur = perEmoji[r.emoji] ?? (<String>{}, false);
    cur.$1.add(who);
    perEmoji[r.emoji] = (cur.$1, cur.$2 || msg.isOutgoing);
  }
  final kept = loose.isEmpty
      ? keep
      : [
          for (final m in msgs)
            if (loose[m.id] case final words?) m.shownAs(words) else if (parseReaction(m.text) == null) m,
        ];
  return FoldedReactions(kept, {
    for (final e in out.entries)
      e.key: [for (final x in e.value.entries) ReactionCount(x.key, x.value.$1.toList(), mine: x.value.$2)],
  });
}

/// "Reply" puts a mention of the sender in front of the text (MeshCore One MentionUtilities), in a direct message too.
String replyPrefix(ChatMessage m) {
  final n = m.senderName?.trim();
  if (m.isOutgoing || n == null || n.isEmpty) return '';
  return '@[$n] ';
}

/// How a reaction reads in a preview or a notification ("Reacted 👍"); null when [text] is not a reaction.
String? reactionReadable(String text) {
  final r = parseReaction(text);
  return r == null ? null : 'Reacted ${r.emoji}';
}
