// Small pieces every Contacts screen shares: the avatar, the type words and icons, the "heard 5 min ago" text.
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../../chat/models.dart';
import '../../core/time_format.dart' as tf;
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/avatar_style.dart';
import '../design/tokens.dart';

String contactTypeLabel(ContactType t) => switch (t) {
      ContactType.companion => 'Person',
      ContactType.repeater => 'Repeater',
      ContactType.room => 'Room server',
      ContactType.sensor => 'Sensor',
    };

AppSymbol contactTypeSymbol(ContactType t) => switch (t) {
      ContactType.companion => AppSymbols.personFill,
      ContactType.repeater => AppSymbols.antenna,
      ContactType.room => AppSymbols.person2Fill,
      ContactType.sensor => AppSymbols.thermometer,
    };

/// How messages reach the contact, in the app-wide words (plan 2.1): "Direct" (no repeater between), "Via 2 repeaters"
/// (the route the radio holds), "No route yet". The radio decides direct or flood for each message (build 77).
String routeCaption(Contact c) {
  if (!c.hasPath) return 'No path yet';
  final n = c.pathHops ?? 0;
  if (n == 0) return 'Direct';
  return 'Via $n ${n == 1 ? 'repeater' : 'repeaters'}';
}

/// "Heard just now", "Heard 5 min ago", "Heard 3 h ago", "Heard 12 d ago", "Not heard yet" (the one app time formatter).
String heardText(int? ms, int nowMs) {
  if (ms == null || ms <= 0) return 'Not heard yet';
  return 'Heard ${tf.relativeTime(DateTime.fromMillisecondsSinceEpoch(ms), now: DateTime.fromMillisecondsSinceEpoch(nowMs))}';
}

/// A line of facts breaks between them, never inside one.
String wholeFacts(String line) => line.split(' · ').map((f) => f.length > 24 ? f : f.replaceAll(' ', '\u00a0')).join(' · ');

/// What a row says for a contact never heard.
const String notHeardYet = 'Not heard yet';

/// When [c] was last heard, for the end of a row: "just now", "5 min ago", "3 d ago", or [notHeardYet].
String heardWords(Contact c, int nowMs) {
  final ms = c.heardAtMs;
  if (ms == null || ms <= 0) return notHeardYet;
  return tf.relativeTime(DateTime.fromMillisecondsSinceEpoch(ms), now: DateTime.fromMillisecondsSinceEpoch(nowMs));
}

/// "Direct", "1 hop", "3 hops"; null when no path is known.
String? hopsWords(int? hops) => hops == null ? null : (hops == 0 ? 'Direct' : '$hops ${hops == 1 ? 'hop' : 'hops'}');

/// The hops in an advert's path length byte; null when it did not say.
int? hopsOfAdvert(int? pathLen) => pathLen == null || pathLen == 0xFF || pathLen < 0 ? null : pathLen & 63;

/// The name as their radio says it, when a nickname stands in its place.
String? realNameOf(Contact c) => c.displayName == c.name ? null : c.name;

/// A round filter chip of the Contacts lists.
class ContactChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const ContactChip({super.key, required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Hit.min, minWidth: Hit.min),
          child: Center(
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(color: selected ? c.selected : c.surfaceHigh, borderRadius: BorderRadius.circular(18)),
              child: Text(label, maxLines: 1, style: AppType.subhead.copyWith(color: selected ? c.onSelected : c.textPrimary, fontWeight: FontWeight.w600)),
            ),
          ),
        ),
      ),
    );
  }
}

/// A card with a few words and what to do about them.
class ContactNotice extends StatelessWidget {
  final AppSymbol symbol;
  final String text;
  final List<Widget> actions;
  const ContactNotice({super.key, required this.symbol, required this.text, this.actions = const []});

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(Gap.m, Gap.m, Gap.m, Gap.xs),
      decoration: BoxDecoration(color: col.surface, borderRadius: BorderRadius.circular(Corners.card), border: Border.all(color: col.warning.withValues(alpha: 0.5))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          AppSymbolIcon(symbol, size: 20, color: col.warning),
          const SizedBox(width: Gap.m),
          Expanded(child: Text(text, style: AppType.subhead.copyWith(color: col.textPrimary))),
        ]),
        if (actions.isEmpty)
          const SizedBox(height: Gap.s)
        else
          Align(alignment: Alignment.centerRight, child: Wrap(spacing: Gap.s, children: actions)),
      ]),
    );
  }
}

/// A plain text button with a full-size target.
class ContactTextButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final bool bold;
  final Color? color;
  const ContactTextButton(this.label, this.onPressed, {super.key, this.bold = false, this.color});

  @override
  Widget build(BuildContext context) => CupertinoButton(
        padding: const EdgeInsets.symmetric(horizontal: Gap.s),
        minimumSize: const Size(Hit.min, Hit.min),
        onPressed: onPressed,
        child: Text(label, style: TextStyle(color: onPressed == null ? null : color, fontWeight: bold ? FontWeight.w600 : FontWeight.w400)),
      );
}

/// Initials on a coloured disc (colour from the key via [avatarStyle], so a contact keeps its colour and the initials
/// always read at 4.5:1); repeaters, rooms and sensors show their type symbol instead.
class PersonDisc extends StatelessWidget {
  final String seed, name;
  final ContactType type;
  final double size;
  const PersonDisc({super.key, required this.seed, required this.name, this.type = ContactType.companion, this.size = 44});

  @override
  Widget build(BuildContext context) {
    final style = avatarStyle(seed, AppColors.of(context));
    final n = name.trim();
    final letter = n.isEmpty ? '?' : n.characters.first.toUpperCase();
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: style.fill, shape: BoxShape.circle),
        child: type == ContactType.companion
            ? Text(letter, textScaler: TextScaler.noScaling, style: TextStyle(fontSize: size * 0.42, fontWeight: FontWeight.w600, color: style.initials))
            : AppSymbolIcon(contactTypeSymbol(type), size: size * 0.5, color: style.initials, scaleWithText: false),
      ),
    );
  }
}

class ContactAvatar extends StatelessWidget {
  final Contact contact;
  final double size;
  const ContactAvatar(this.contact, {super.key, this.size = 44});

  @override
  Widget build(BuildContext context) => PersonDisc(seed: contact.publicKey, name: contact.displayName, type: contact.type, size: size);
}
