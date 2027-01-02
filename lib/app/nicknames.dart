// The nicknames of the radio on screen for the parts of the app that do not know the chat store: the map, its sheets and
// the drive lists. Chat and Contacts ask the store itself (lib/chat/people.dart). Set by ChatWiring.
import 'package:flutter/foundation.dart';

/// By the first 12 hex of the key, lower case. A new map only when something in it changed.
final ValueNotifier<Map<String, String>> nicknames = ValueNotifier(const {});

/// What to show for somebody only known by name (a channel message, a position in a group).
String Function(String name) shownPersonName = (name) => name;

String? nicknameOf(String key) {
  final all = nicknames.value;
  return all.isEmpty || key.length < 12 ? null : all[key.substring(0, 12).toLowerCase()];
}

void setNicknames(Map<String, String> now) {
  if (!mapEquals(now, nicknames.value)) nicknames.value = Map.unmodifiable(now);
}

/// The name somebody gave their own radio, when this phone knows it.
String? Function(String key) knownOwnName = (key) => null;

/// [shown] as it may go to a radio: a nickname is only for this person, so the radio gets the node's own name, or none (its
/// next advert brings it).
String nameForRadio(String key, String shown) => nicknameOf(key) == shown ? (knownOwnName(key) ?? '') : shown;
