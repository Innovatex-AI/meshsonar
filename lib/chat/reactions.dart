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
// MeshCore Open writes a shorter one, in every kind of chat (its lib/helpers/reaction_helper.dart, read Dec 25 2026):
//   r:{hash}:{index}
// {hash} = 4 hex digits: the low 16 bits of the string hash of "{sender timestamp}{sender name}{first 5 characters of the text}"; a direct
// message leaves the name out. {index} = 2 hex digits, the place of the emoji in [shortReactionEmojis]. Checked on the air: "r:eb83:02"
// (Dec 25 2026, 8:54 PM ET) names the message CDPMobile sent at 8:54:27 PM.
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

/// The emoji of the short form in their fixed order. From MeshCore Open (MIT, THIRD_PARTY_NOTICES.md): the order is the wire format, never change it.
const shortReactionEmojis = [
  '👍', '❤️', '😂', '🎉', '👏', '🔥', '😀', '😃', '😄', '😁', '😅', '😂', '🤣', '😊', '😇', '🙂', '🙃', '😉', '😌', '😍', '🥰', '😘', '😗', '😙',
  '😚', '😋', '😛', '😝', '😜', '🤪', '🤨', '🧐', '🤓', '😎', '🥸', '🤩', '🥳', '😏', '😒', '😞', '😔', '😟', '😕', '🙁', '😣', '😖', '😫', '😩',
  '🥺', '😢', '😭', '😤', '😠', '😡', '🤬', '🤯', '😳', '🥵', '🥶', '😱', '😨', '😰', '😥', '😓', '🤗', '🤔', '🤭', '🤫', '🤥', '😶', '👍', '👎',
  '👊', '✊', '🤛', '🤜', '🤞', '✌️', '🤟', '🤘', '👌', '🤌', '🤏', '👈', '👉', '👆', '👇', '☝️', '👋', '🤚', '🖐️', '✋', '🖖', '👏', '🙌', '👐',
  '🤲', '🤝', '🙏', '✍️', '💅', '🤳', '💪', '❤️', '🧡', '💛', '💚', '💙', '💜', '🖤', '🤍', '🤎', '💔', '❤️‍🔥', '❤️‍🩹', '💕', '💞', '💓', '💗',
  '💖', '💘', '💝', '💟', '💌', '💢', '💥', '💫', '💦', '💨', '🕳️', '💬', '👁️‍🗨️', '🗨️', '🗯️', '💭', '🎉', '🎊', '🎈', '🎁', '🎀', '🪅', '🪆',
  '🏆', '🥇', '🥈', '🥉', '⚽', '⚾', '🥎', '🏀', '🏐', '🏈', '🏉', '🎾', '🥏', '🎳', '🏏', '🏑', '🏒', '🥍', '🏓', '🏸', '🥊', '🥋', '🥅', '⛳',
  '🔥', '⭐', '🌟', '✨', '⚡', '💡', '🔦', '🏮', '🪔', '📱', '💻', '⌚', '📷', '📺', '📻', '🎵', '🎶', '🚀',
];

/// The 4-digit hash of the short form. [sender] is null in a direct message.
String shortReactionHash(String text, int senderTimestamp, String? sender) {
  const mask = 0xFFFFFFFF;
  var h = 0;
  for (final unit in '$senderTimestamp${sender ?? ''}${text.length > 5 ? text.substring(0, 5) : text}'.codeUnits) {
    h = (h + unit) & mask;
    h = (h + (h << 10)) & mask;
    h ^= h >> 6;
  }
  h = (h + (h << 3)) & mask;
  h ^= h >> 11;
  h = (h + (h << 15)) & mask;
  return (h & 0xFFFF).toRadixString(16).padLeft(4, '0');
}

/// A reaction read from a message.
class ReactionWire {
  final String emoji;
  final String hash;

  /// The target's sender name (channels); null in a direct message.
  final String? targetSender;

  /// The short form: [hash] is a [shortReactionHash].
  final bool short;
  const ReactionWire({required this.emoji, required this.hash, this.targetSender, this.short = false});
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
final _short = RegExp(r'^r:([0-9a-f]{4}):([0-9a-f]{2})$');
final _plain = RegExp(r'^(.+?)\n([0-9A-Za-z]{8})$');

/// The reaction this text carries, or null when it is ordinary chat.
ReactionWire? parseReaction(String text) {
  var m = _short.firstMatch(text);
  if (m != null) {
    final i = int.parse(m.group(2)!, radix: 16);
    return i < shortReactionEmojis.length ? ReactionWire(emoji: shortReactionEmojis[i], hash: m.group(1)!, short: true) : null;
  }
  m = _nameFirst.firstMatch(text);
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
  // The short hash has only 16 bits. In a direct message a reaction is always to the other side's message, so each side has its own list.
  final direct = msgs.first.convKind == ConvKind.dm;
  String shortKey(String hash, bool targetOutgoing) => direct && targetOutgoing ? 'mine $hash' : hash;
  final byShort = <String, ChatMessage>{
    if (reactions.any((r) => r.$2.short))
      for (final m in ordered)
        shortKey(shortReactionHash(m.text, m.tsSender, direct ? null : (m.isOutgoing ? selfName : m.senderName) ?? ''), m.isOutgoing): m,
  };
  final out = <String, Map<String, (Set<String>, bool)>>{};
  // First seen first: the pills keep the order the reactions arrived in.
  reactions.sort((a, b) => a.$1.tsLocalMs != b.$1.tsLocalMs ? a.$1.tsLocalMs.compareTo(b.$1.tsLocalMs) : a.$1.seq.compareTo(b.$1.seq));
  for (final (msg, r) in reactions) {
    final target = r.short ? byShort[shortKey(r.hash, !msg.isOutgoing)] : byHash[r.hash];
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

/// Another person's text as people read it: a reaction as "Reacted 👍", anything else as it is.
String readableText(String text) => reactionReadable(text) ?? text;

/// Reactions among messages the mesh heard (the Channel log), oldest first: [on] is message id to its reactions, [folded] the ids of the
/// reactions that found their message and need no row. When two messages share a hash, the newest one before the reaction wins; an observer
/// may have heard the reaction first, so a message just after it still counts. The site folds the same way (src/lib/channels/reactions.ts).
({Map<String, List<ReactionCount>> on, Set<String> folded}) foldHeardReactions(List<({String id, String? text, String? sender, DateTime? sentAt})> rows) {
  final wires = [for (final r in rows) r.text == null ? null : parseReaction(r.text!)];
  if (wires.every((w) => w == null)) return (on: const {}, folded: const {});
  final byHash = <String, List<int>>{};
  for (final (i, r) in rows.indexed) {
    if (wires[i] != null || r.text == null || r.sentAt == null) continue;
    final ts = r.sentAt!.millisecondsSinceEpoch ~/ 1000;
    byHash.putIfAbsent(reactionHash(r.text!, ts), () => []).add(i);
    byHash.putIfAbsent(shortReactionHash(r.text!, ts, r.sender ?? ''), () => []).add(i);
  }
  final names = <String, Map<String, List<String>>>{};
  final folded = <String>{};
  for (final (i, w) in wires.indexed) {
    if (w == null) continue;
    final all = [
      for (final k in byHash[w.hash] ?? const <int>[])
        if (w.targetSender == null || rows[k].sender == null || rows[k].sender == w.targetSender) k,
    ];
    if (all.isEmpty) continue;
    final target = all.lastWhere((k) => k < i, orElse: () => all.first);
    folded.add(rows[i].id);
    final from = names.putIfAbsent(rows[target].id, () => {}).putIfAbsent(w.emoji, () => []);
    final who = rows[i].sender ?? 'Someone';
    if (!from.contains(who)) from.add(who);
  }
  return (
    on: {
      for (final e in names.entries) e.key: [for (final x in e.value.entries) ReactionCount(x.key, x.value)],
    },
    folded: folded,
  );
}
