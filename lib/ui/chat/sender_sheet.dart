// A received channel or room message: who wrote it and everything that can be done with them or the message. The name is all
// a channel message carries; what needs the person's key (Message, Add contact, Show on map) looks it up
// (lib/chat/sender_resolver.dart): several people with that name are shown to choose from, and when nobody is found the
// sheet says so and offers to ask for an advert, as text in the message box that the person sends, or not.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoButton;
import 'package:flutter/material.dart';

import '../../app/chat_controller.dart';
import '../../chat/models.dart';
import '../../chat/sender_resolver.dart';
import '../app.dart' show AppScope;
import '../contacts/contact_map_focus.dart';
import '../contacts/contact_widgets.dart';
import '../contacts/contacts_controller.dart';
import '../contacts/found_person.dart';
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/tokens.dart';
import 'chat_navigation.dart';
import 'message_menu.dart';

/// What to put in the message box to ask [name] for an advert.
String askForAdvertText(String name) => '@[$name] please send an advert';

/// Blocks or unblocks who writes under [name]: by key when this phone knows exactly one person with that name (then their
/// direct messages go too), by name otherwise. Unblocking clears both.
void setSenderBlocked(ChatController c, String name, bool on) {
  final m = c.service.contacts;
  final known = SenderResolver(store: c.store, radioId: () => m.radioId).known(name);
  if (!on) {
    c.service.blockedSenders.setBlocked(name, false);
    for (final k in known) {
      if (m.people.isBlocked(k.publicKey)) m.setBlocked(k.publicKey, false);
    }
    return;
  }
  if (known.length == 1) m.setBlocked(known.single.publicKey, true);
  // Another radio with that name would show again: then the name itself.
  if (!c.service.blockedSenders.isBlocked(name)) c.service.blockedSenders.setBlocked(name, true);
}

/// Opens the sheet for message [m]. [insert] puts text in the message box.
Future<void> showSenderSheet(BuildContext context, {required ChatController chat, required ChatNavigator nav, required ChatMessage m, required void Function(String text) insert, required VoidCallback onInfo}) {
  final fix = AppScope.maybeOf(context)?.lastKnownFix;
  if (fix != null) nav.contacts.here = (lat: fix.lat, lon: fix.lon);
  return showAppSheet<void>(
    context,
    detents: const [0.62, 0.95],
    builder: (_, scroll) => _SenderSheet(page: context, scroll: scroll, chat: chat, nav: nav, m: m, insert: insert, onInfo: onInfo),
  );
}

enum _Want { message, add, map }

class _SenderSheet extends StatefulWidget {
  /// The conversation's own context: what opens after the sheet closed opens from there.
  final BuildContext page;
  final ScrollController scroll;
  final ChatController chat;
  final ChatNavigator nav;
  final ChatMessage m;
  final void Function(String text) insert;
  final VoidCallback onInfo;
  const _SenderSheet({required this.page, required this.scroll, required this.chat, required this.nav, required this.m, required this.insert, required this.onInfo});
  @override
  State<_SenderSheet> createState() => _SenderSheetState();
}

class _SenderSheetState extends State<_SenderSheet> {
  _Want? _looking;
  _Want _want = _Want.message;
  List<SenderMatch>? _choose;
  bool _none = false, _siteFailed = false;

  ChatController get c => widget.chat;
  ContactsController get _contacts => widget.nav.contacts;
  ChatMessage get m => widget.m;
  String get _name => m.senderName!.trim();
  late final SenderResolver _resolver = senderResolverOf(context, _contacts.manager);

  void _close(VoidCallback then) {
    Navigator.of(context).pop();
    then();
  }

  Future<void> _find(_Want w) async {
    if (_looking != null) return;
    final known = _resolver.known(_name);
    if (known.length == 1) return _go(w, known.single);
    setState(() {
      _looking = w;
      _want = w;
      _none = false;
    });
    final a = known.isNotEmpty ? SenderAnswer(known) : await _resolver.resolve(_name);
    if (!mounted) return;
    setState(() => _looking = null);
    final one = a.single;
    if (one != null) return _go(w, one);
    setState(() {
      _choose = a.matches.isEmpty ? null : a.matches;
      _none = a.matches.isEmpty;
      _siteFailed = a.siteFailed;
    });
  }

  /// [s] is the person: do what was asked.
  Future<void> _go(_Want w, SenderMatch s) async {
    final page = widget.page;
    final manager = _contacts.manager;
    Navigator.of(context).pop();
    if (w == _Want.map) {
      showPersonOnMap(page, publicKey: s.publicKey, name: c.service.shownSender(s.name), lat: s.lat, lon: s.lon);
      return;
    }
    final have = _contacts.contact(s.publicKey);
    if (have != null) {
      if (!page.mounted) return;
      w == _Want.message ? widget.nav.openContact(page, have) : unawaited(widget.nav.openProfile(page, have));
      return;
    }
    final ok = await addFoundPerson(page, manager, s);
    final added = _contacts.contact(s.publicKey);
    if (ok && added != null && page.mounted && w == _Want.message) widget.nav.openContact(page, added);
  }

  void _block() => _close(() {
        setSenderBlocked(c, _name, true);
        if (widget.page.mounted) {
          showAppToast(widget.page, '${c.service.shownSender(_name)} is blocked.', actionLabel: 'Undo', onAction: () => setSenderBlocked(c, _name, false));
        }
      });

  @override
  Widget build(BuildContext context) {
    final choose = _choose;
    return AppSheetScaffold(
      key: const Key('sender-sheet'),
      controller: widget.scroll,
      padding: EdgeInsets.zero,
      children: choose != null ? _chooser(context, choose) : (_none ? _nobody(context) : _menu(context)),
    );
  }

  // ------------------------------------------------------------------ the menu

  List<Widget> _menu(BuildContext context) {
    final col = AppColors.of(context);
    final known = _resolver.known(_name);
    final one = known.length == 1 ? known.single : null;
    final contact = one != null && one.isContact;
    final shown = c.service.shownSender(_name);
    final facts = [
      if (shown != _name) _name,
      ?hopsWords(m.pathLen),
      'heard ${heardText(m.tsLocalMs, _contacts.nowMs()).replaceFirst('Heard ', '')}',
    ].join(' · ');
    final cells = [
      _cell('sender-message', AppSymbols.messageFill, 'Message', () => unawaited(_find(_Want.message)), primary: true, busy: _looking == _Want.message),
      _cell('sender-add', contact ? AppSymbols.person : AppSymbols.personBadgePlus, contact ? 'Contact' : 'Add contact', () => unawaited(_find(_Want.add)), busy: _looking == _Want.add),
      _cell('sender-mention', AppSymbols.person2, 'Mention', () => _close(() => widget.insert('@[$_name] '))),
      _cell('sender-reply', AppSymbols.arrowshapeTurnUpLeft, 'Reply', () => _close(() => widget.insert(replyQuote(m)))),
      _cell('sender-copy', AppSymbols.docOnDoc, 'Copy', () => _close(() => unawaited(copyText(widget.page, m.text)))),
      _cell('sender-map', AppSymbols.map, 'Show on map', () => unawaited(_find(_Want.map)), busy: _looking == _Want.map),
      _cell('sender-info', AppSymbols.infoCircle, 'Message info', () => _close(widget.onInfo)),
      _cell('sender-block', AppSymbols.eyeSlash, 'Block', _block, danger: true),
    ];
    final one1 = MediaQuery.textScalerOf(context).scale(10) > 16;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.l),
        child: Row(children: [
          PersonDisc(seed: one?.publicKey ?? _name, name: shown, size: 46),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Semantics(header: true, child: Text(shown, key: const Key('sender-name'), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.title2.copyWith(color: col.textPrimary))),
              Text(facts, style: AppType.subhead.copyWith(color: col.textMuted)),
            ]),
          ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
        child: one1
            ? Column(children: [for (final x in cells) Padding(padding: const EdgeInsets.only(bottom: Gap.s), child: x)])
            : Column(children: [
                for (var i = 0; i < cells.length; i += 2)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Gap.s),
                    child: IntrinsicHeight(
                      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(child: cells[i]), const SizedBox(width: Gap.s), Expanded(child: cells[i + 1])]),
                    ),
                  ),
              ]),
      ),
      Center(
        child: ContactTextButton('Delete message', key: const Key('sender-delete'), () => _close(() => deleteMessageWithUndo(widget.page, c.service, m.id)), color: col.danger),
      ),
      const SizedBox(height: Gap.s),
    ];
  }

  Widget _cell(String key, AppSymbol symbol, String label, VoidCallback onTap, {bool primary = false, bool danger = false, bool busy = false}) {
    final col = AppColors.of(context);
    final ink = primary ? col.onAccent : (danger ? col.danger : col.textPrimary);
    void tap() {
      AppHaptics.selection();
      onTap();
    }

    return Semantics(
      button: true,
      label: busy ? '$label, looking them up' : label,
      excludeSemantics: true,
      onTap: tap,
      child: GestureDetector(
        key: Key(key),
        behavior: HitTestBehavior.opaque,
        onTap: tap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
          decoration: BoxDecoration(color: primary ? col.accent : col.surfaceHigh, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            SizedBox(width: 24, child: busy ? CupertinoActivityIndicator(radius: 9, color: ink) : AppSymbolIcon(symbol, size: 21, color: primary || danger ? ink : col.accent, scaleWithText: false)),
            const SizedBox(width: Gap.s),
            Expanded(child: Text(label, style: AppType.body.copyWith(color: ink, fontWeight: FontWeight.w600))),
          ]),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ several, or nobody

  Widget _title(BuildContext context, String t, String body) {
    final col = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.m),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text(t, style: AppType.title2.copyWith(color: col.textPrimary))),
        const SizedBox(height: Gap.xs),
        Text(body, style: AppType.subhead.copyWith(color: col.textMuted)),
      ]),
    );
  }

  List<Widget> _chooser(BuildContext context, List<SenderMatch> all) => [
        _title(context, 'Which $_name?', '${all.length} radios use this name. The newest is first.'),
        for (final s in all)
          FoundRow(
            key: Key('choose-${s.publicKey.substring(0, 8)}'),
            publicKey: s.publicKey,
            name: _contacts.manager.people.nickOf(s.publicKey) ?? s.name,
            line: foundLine(context, _contacts, s),
            onTap: () => unawaited(_go(_want, s)),
            trailing: Padding(
              padding: const EdgeInsets.only(right: Gap.s),
              child: AppSymbolIcon(AppSymbols.chevronRight, size: 14, color: AppColors.of(context).textMuted),
            ),
          ),
        const SizedBox(height: Gap.l),
      ];

  List<Widget> _nobody(BuildContext context) => [
        KeyedSubtree(
          key: const Key('sender-none'),
          child: _title(
              context,
              '$_name was not found',
              'A channel message carries only a name. Your radio needs their key, which comes with their advert, and no advert from them was heard.'
              '${_siteFailed ? ' The website could not be reached to ask there.' : ''}'),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.l),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            CupertinoButton.filled(
              key: const Key('sender-ask'),
              minimumSize: const Size(Hit.min, Hit.minAndroid),
              onPressed: () => _close(() => widget.insert(askForAdvertText(_name))),
              child: const Text('Write “please send an advert”', textAlign: TextAlign.center),
            ),
            const SizedBox(height: Gap.xs),
            Text('It goes in the message box. You send it.', textAlign: TextAlign.center, style: AppType.footnote.copyWith(color: AppColors.of(context).textMuted)),
            ContactTextButton(_siteFailed ? 'Look again' : 'Back', key: const Key('sender-back'), () {
              setState(() => _none = false);
              if (_siteFailed) unawaited(_find(_want));
            }),
          ]),
        ),
      ];
}
