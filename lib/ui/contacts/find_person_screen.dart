// Find somebody by name: among everybody the radio heard, then on the website. Contacts already there open instead of Add.
import 'dart:async';

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoSearchTextField;
import 'package:flutter/material.dart';

import '../../chat/chat_copy.dart';
import '../../chat/models.dart';
import '../../chat/sender_resolver.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/state_views.dart';
import '../design/tokens.dart';
import 'contact_widgets.dart';
import 'contacts_controller.dart';
import 'contacts_page.dart';
import 'found_person.dart';

class FindPersonScreen extends StatefulWidget {
  final ContactsController controller;
  const FindPersonScreen({super.key, required this.controller});

  static Future<void> open(BuildContext context, ContactsController controller) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FindPersonScreen(controller: controller)));

  @override
  State<FindPersonScreen> createState() => _FindPersonScreenState();
}

class _FindPersonScreenState extends State<FindPersonScreen> {
  final _text = TextEditingController();
  Timer? _wait;
  int _asked = 0;
  String _q = '';
  List<SenderMatch> _site = const [];
  bool _loading = false, _failed = false;

  ContactsController get _c => widget.controller;

  @override
  void dispose() {
    _wait?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _typed(String v) {
    _wait?.cancel();
    final q = v.trim();
    _asked++;
    setState(() {
      _q = q;
      _site = const [];
      _failed = false;
      _loading = q.length >= 2;
    });
    if (_loading) _wait = Timer(const Duration(milliseconds: 450), () => unawaited(_ask(q)));
  }

  Future<void> _ask(String q) async {
    final site = siteSearchOf(context);
    final mine = ++_asked;
    if (site == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _failed = false;
    });
    var found = const <SenderMatch>[];
    var failed = false;
    try {
      found = await site(q);
    } catch (_) {
      failed = true;
    }
    if (!mounted || mine != _asked) return;
    setState(() {
      _site = found;
      _failed = failed;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          final col = AppColors.of(context);
          final m = _c.manager;
          final own = m.radioId;
          final low = _q.toLowerCase();
          final heard = [
            if (_q.isNotEmpty)
              for (final a in m.nearby())
                if (a.name.toLowerCase().contains(low))
                  SenderMatch(publicKey: a.publicKey, name: a.name, source: SenderSource.heard, type: a.type ?? ContactType.companion, lastHeardMs: a.lastTsMs, hops: a.pathLen, lat: a.lat, lon: a.lon),
          ];
          final there = {for (final h in heard) h.publicKey};
          final site = [for (final s in _site) if (s.publicKey != own && !there.contains(s.publicKey)) s];
          final nothing = _q.length >= 2 && !_loading && heard.isEmpty && site.isEmpty;
          return ContactsPage(
            title: 'Find by name',
            child: ListView(key: const Key('find-person'), padding: const EdgeInsets.only(bottom: Gap.xl), children: [
              Padding(
                padding: const EdgeInsets.all(Layout.screenMargin),
                child: CupertinoSearchTextField(key: const Key('find-field'), controller: _text, autofocus: true, placeholder: 'Name', onChanged: _typed, onSuffixTap: () {
                  _text.clear();
                  _typed('');
                }),
              ),
              if (heard.isNotEmpty) ...[_title(col, 'Heard by your radio'), for (final s in heard) _row(s)],
              if (site.isNotEmpty) ...[_title(col, 'On meshsonar.com'), for (final s in site) _row(s)],
              if (_loading) const Padding(padding: EdgeInsets.all(Gap.xl), child: Center(child: CupertinoActivityIndicator())),
              if (_failed)
                Padding(
                  padding: const EdgeInsets.all(Layout.screenMargin),
                  child: ContactNotice(
                    key: const Key('find-failed'),
                    symbol: AppSymbols.exclamationCircle,
                    text: 'The website could not be reached. Only what your radio heard is shown.',
                    actions: [ContactTextButton('Ask again', () => unawaited(_ask(_q)), bold: true)],
                  ),
                )
              else if (nothing)
                AppEmptyView(
                  key: const Key('find-none'),
                  symbol: AppSymbols.magnifyingglass,
                  title: noMatchesTitle(_q),
                  message: 'Ask them to send an advert, or scan their code.',
                ),
            ]),
          );
        },
      );

  Widget _title(AppColors col, String t) => Padding(
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.m, Layout.screenMargin, Gap.xs),
        child: Semantics(header: true, child: Text(t, style: AppType.footnote.copyWith(color: col.textMuted, fontWeight: FontWeight.w600))),
      );

  Widget _row(SenderMatch s) {
    final k = s.publicKey.substring(0, 8);
    final have = _c.contact(s.publicKey) != null;
    return FoundRow(
      key: Key('found-$k'),
      publicKey: s.publicKey,
      name: s.name,
      type: s.type,
      line: foundLine(context, _c, s),
      trailing: have
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: Gap.s),
              child: Text('Contact', style: AppType.subhead.copyWith(color: AppColors.of(context).textMuted)),
            )
          : ContactTextButton('Add', key: Key('found-add-$k'), () => unawaited(addFoundPerson(context, _c.manager, s)), bold: true),
    );
  }
}
