// The composer's "+" pickers (messaging plan r2, 4.5 rule 5): Share contact picks one contact; the result goes into the
// box as the same link the official app sends, so any MeshCore app can read it:
//   contact / my info   meshcore://contact/add?name=..&public_key=..&type=..  (lib/chat/mesh_links.dart)
// Channel sharing is in Channel info; the map-spot picker was removed with "Share Location from Map" (R13, R17).
//
// Keys: 'share-contact-sheet', 'share-contact-search', 'share-contact-<first 8 hex>'.
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../chat/models.dart';
import '../design/adaptive_tiles.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';

/// Contacts the person can share: people, repeaters, rooms and sensors on this radio, never blocked ones; favourites first,
/// then by name.
List<Contact> shareableContacts(List<Contact> all) {
  final list = [for (final c in all) if (!c.blocked) c];
  list.sort((a, b) {
    if (a.favourite != b.favourite) return a.favourite ? -1 : 1;
    return a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase());
  });
  return list;
}

/// Pick one contact to share. Null when cancelled.
Future<Contact?> pickContactToShare(BuildContext context, List<Contact> contacts) {
  return showAppSheet<Contact>(
    context,
    detents: const [0.6, 0.92],
    builder: (context, scroll) => _ContactPicker(contacts: contacts, scroll: scroll),
  );
}

class _ContactPicker extends StatefulWidget {
  final List<Contact> contacts;
  final ScrollController scroll;
  const _ContactPicker({required this.contacts, required this.scroll});
  @override
  State<_ContactPicker> createState() => _ContactPickerState();
}

class _ContactPickerState extends State<_ContactPicker> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final q = _q.trim().toLowerCase();
    final shown = [for (final x in widget.contacts) if (q.isEmpty || x.displayName.toLowerCase().contains(q)) x];
    return Material(
      key: const Key('share-contact-sheet'),
      color: Colors.transparent,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.m, Layout.screenMargin, Gap.xs),
          child: Text('Share a contact', style: AppType.headline.copyWith(color: c.textPrimary)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.s),
          child: Text('Puts their contact link in the message. Anyone who gets it can add them with one tap.',
              style: AppType.footnote.copyWith(color: c.textMuted)),
        ),
        if (widget.contacts.length > 6)
          Padding(
            padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.s),
            child: CupertinoSearchTextField(
              key: const Key('share-contact-search'),
              placeholder: 'Search contacts',
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
        Expanded(
          child: shown.isEmpty
              ? Center(child: Text(widget.contacts.isEmpty ? 'No contacts yet.' : 'No contact matches.', style: AppType.body.copyWith(color: c.textMuted)))
              : ListView.builder(
                  controller: widget.scroll,
                  itemCount: shown.length,
                  itemBuilder: (context, i) {
                    final x = shown[i];
                    return AppListTile(
                      key: Key('share-contact-${x.publicKey.substring(0, 8)}'),
                      leading: AppSymbolIcon(x.type == ContactType.companion ? AppSymbols.person : AppSymbols.antenna, color: c.textMuted),
                      title: Text(x.displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(_typeWord(x.type), style: AppType.footnote.copyWith(color: c.textMuted)),
                      onTap: () => Navigator.of(context).pop(x),
                    );
                  },
                ),
        ),
      ]),
    );
  }

  static String _typeWord(ContactType t) => switch (t) {
        ContactType.companion => 'Person',
        ContactType.repeater => 'Repeater',
        ContactType.room => 'Room server',
        _ => 'Sensor',
      };
}
