// Somebody found outside the contacts: on the radio's heard list, in adverts or on the website. One line about them (when
// heard, how far, the start of the key) and the one way to add them.
import 'package:flutter/material.dart';

import '../../chat/contact_manager.dart';
import '../../chat/models.dart';
import '../../chat/people.dart' show RadioHeard;
import '../../chat/sender_resolver.dart';
import '../../core/v1/nodes_api.dart';
import '../app.dart' show AppScope;
import '../design/app_surfaces.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';
import '../my_repeaters/my_repeaters_common.dart' show hubUrlOf;
import 'contact_widgets.dart';
import 'contacts_controller.dart';

/// People on the website whose name has [q] in it. Throws when the website cannot be reached.
typedef SiteSearch = Future<List<SenderMatch>> Function(String q);

/// Tests put their own in place of the website.
@visibleForTesting
SiteSearch? debugSiteSearch;

/// The website the app uses; null without the app around it (widget tests). Only the name goes out, nothing about the phone
/// or the radio.
SiteSearch? siteSearchOf(BuildContext context) {
  if (debugSiteSearch != null) return debugSiteSearch;
  if (AppScope.maybeOf(context) == null) return null;
  final api = nodesApiFactory(hubUrlOf(context));
  return (q) async {
    final page = await api.nodes(NodeQuery(roles: const {'companion'}, q: q), limit: 50);
    return [
      for (final r in page.rows)
        if (r.key.length == 64 && (r.name ?? '').trim().isNotEmpty)
          SenderMatch(publicKey: r.key.toLowerCase(), name: r.name!.trim(), source: SenderSource.site, lastHeardMs: r.lastHeardAt?.millisecondsSinceEpoch, lat: r.position?.lat, lon: r.position?.lon),
    ];
  };
}

/// Finds who wrote under a name, with everything this app can ask.
SenderResolver senderResolverOf(BuildContext context, ContactManager m) =>
    SenderResolver(store: m.store, radioId: () => m.radioId, radioHeard: (name) async => m.connected ? await m.people.radioHeard(name: name) : const <RadioHeard>[], site: siteSearchOf(context));

/// "Heard 2 min ago · 3 hops · 4.1 mi · key a1b2c3d4".
String foundLine(BuildContext context, ContactsController controller, SenderMatch s, {bool key = true}) => [
      // Under "Heard" the word itself is not said again.
      key ? heardText(s.lastHeardMs, controller.nowMs()) : heardText(s.lastHeardMs, controller.nowMs()).replaceFirst('Heard ', ''),
      ?hopsWords(hopsOfAdvert(s.hops)),
      if (controller.distanceTo(s.lat, s.lon) case final d?) AppScope.unitsOf(context).distance(d),
      if (key) 'key ${s.publicKey.substring(0, 8)}',
    ].join(' · ');

/// Adds [s] to the contacts and says so. True when it is a contact now.
Future<bool> addFoundPerson(BuildContext context, ContactManager m, SenderMatch s) async {
  final r = await m.addFound(
      publicKey: s.publicKey, name: s.name, type: s.type, lat: s.lat, lon: s.lon, heardMs: s.lastHeardMs, source: s.source == SenderSource.site ? ContactSource.manual : ContactSource.discovered);
  if (!context.mounted) return r.ok;
  final name = r.contact?.displayName ?? s.name;
  showAppToast(context, r.ok ? 'Added $name.${r.note == null ? '' : ' ${r.note}'}' : (r.error ?? 'That could not be added.'), kind: r.ok ? AppToastKind.success : AppToastKind.error);
  return r.ok;
}

/// One found person: disc, name, [line], and [trailing].
class FoundRow extends StatelessWidget {
  final String publicKey, name, line;
  final ContactType type;
  final Widget? trailing;
  final VoidCallback? onTap, onLongPress;

  /// Turned up since the person last looked.
  final bool isNew;
  const FoundRow({super.key, required this.publicKey, required this.name, required this.line, this.type = ContactType.companion, this.trailing, this.onTap, this.onLongPress, this.isNew = false});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true, // the text below says and does it
      onTap: onTap,
      onLongPress: onLongPress,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Gap.s, Gap.s),
          child: Row(children: [
            ExcludeSemantics(child: PersonDisc(seed: publicKey, name: name, type: type, size: 46)),
            const SizedBox(width: 12),
            Expanded(
              child: Semantics(
                button: onTap != null,
                label: '${isNew ? 'New. ' : ''}$name. $line',
                excludeSemantics: true,
                onTap: onTap,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Flexible(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.headline.copyWith(color: c.textPrimary))),
                    if (isNew) ...[
                      const SizedBox(width: 6),
                      Container(width: 8, height: 8, decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle)),
                    ],
                  ]),
                  Text(wholeFacts(line), maxLines: 3, overflow: TextOverflow.ellipsis, style: AppType.subhead.copyWith(color: c.textMuted)),
                ]),
              ),
            ),
            ?trailing,
          ]),
        ),
      ),
    );
  }
}
