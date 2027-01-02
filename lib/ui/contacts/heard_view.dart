// The Heard list: everybody the radio heard who is not a contact yet, the newest first. Add puts one on the radio; a tap
// shows more (nickname, map, key, ignore). New since the last look carry a dot, and their count stands on the tab.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';

import '../../chat/chat_copy.dart';
import '../../chat/contact_manager.dart';
import '../../chat/models.dart';
import '../../chat/sender_resolver.dart';
import '../app.dart' show AppScope;
import '../chat/network_radio.dart';
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/state_views.dart';
import '../design/tokens.dart';
import 'auto_add_sheet.dart';
import 'block_list_screen.dart' show ProfileRowWithButton;
import 'contact_map_focus.dart';
import 'contact_sheets.dart';
import 'contact_widgets.dart';
import 'contacts_controller.dart';
import 'contacts_view.dart' show ContactDivider;
import 'found_person.dart';
import 'profile_widgets.dart';

enum _HeardAction { discover, advert, ignored, adding }

class HeardView extends StatefulWidget {
  final ContactsController controller;
  final VoidCallback? onConnect;

  /// The connected radio; null = built from the app.
  final NetworkRadio? radio;
  const HeardView({super.key, required this.controller, this.onConnect, this.radio});
  @override
  State<HeardView> createState() => _HeardViewState();
}

class _HeardViewState extends State<HeardView> {
  final _search = TextEditingController();
  ContactType? _type;
  bool _busy = false;

  /// What was new when this list was opened stays marked until it is left.
  late final int _seen = _m.heardSeenMs;

  ContactsController get _c => widget.controller;
  ContactManager get _m => _c.manager;

  @override
  void initState() {
    super.initState();
    unawaited(_m.refreshHeard());
  }

  @override
  void dispose() {
    _search.dispose();
    // Not while the tree is being taken down: marking tells every list.
    final m = _m;
    scheduleMicrotask(m.markHeardSeen);
    super.dispose();
  }

  NetworkRadio? get _radio {
    final app = AppScope.maybeOf(context);
    return widget.radio ?? (app == null ? null : AppNetworkRadio(app));
  }

  Future<void> _run(Future<({bool ok, String message})> Function(NetworkRadio r) what) async {
    final r = _radio;
    if (_busy) return;
    if (r == null || !r.connected) {
      showAppToast(context, connectRadioFirst);
      return;
    }
    setState(() => _busy = true);
    try {
      final res = await what(r);
      if (mounted) showAppToast(context, res.message, kind: res.ok ? AppToastKind.success : AppToastKind.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _menu(_HeardAction a) {
    switch (a) {
      case _HeardAction.discover:
        unawaited(_run((r) => r.discover()));
      case _HeardAction.advert:
        unawaited(_run((r) => r.announce(wide: true)));
      case _HeardAction.ignored:
        unawaited(_ignored());
      case _HeardAction.adding:
        unawaited(showWhoGetsAdded(context, _m));
    }
  }

  void _ignore(AdvertSeen a) {
    _m.ignoreNearby(a.publicKey);
    showAppToast(context, '${_nameOf(a)} is ignored.', actionLabel: 'Undo', onAction: () => _m.restoreIgnored(a.publicKey));
  }

  String _nameOf(AdvertSeen a) => _m.people.nickOf(a.publicKey) ?? a.name;

  Future<void> _ignored() => showAppSheet<void>(
        context,
        detents: const [0.6, 0.95],
        builder: (_, scroll) => ListenableBuilder(
          listenable: _c,
          builder: (context, _) {
            final list = _m.ignored();
            return AppSheetScaffold(controller: scroll, title: 'Ignored', padding: EdgeInsets.zero, children: [
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(Gap.xl),
                  child: Text('Nobody.', textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: AppColors.of(context).textMuted)),
                )
              else
                ProfileGroup(rows: [
                  for (final a in list)
                    ProfileRowWithButton(label: a.name, button: ContactTextButton('Show again', key: Key('restore-${a.publicKey.substring(0, 8)}'), () => _m.restoreIgnored(a.publicKey))),
                ]),
            ]);
          },
        ),
      );

  SenderMatch _match(AdvertSeen a) => SenderMatch(
      publicKey: a.publicKey, name: a.name, source: SenderSource.heard, type: a.type ?? ContactType.companion, lastHeardMs: a.lastTsMs, hops: a.pathLen, lat: a.lat, lon: a.lon);

  String _line(AdvertSeen a) {
    final t = a.type ?? ContactType.companion;
    return [
      if (_nameOf(a) != a.name) a.name,
      if (t != ContactType.companion) contactTypeLabel(t),
      foundLine(context, _c, _match(a), key: false),
    ].join(' · ');
  }

  Future<void> _add(AdvertSeen a) async {
    final r = await _m.addNearby(a);
    if (!mounted) return;
    showAppToast(context, r.ok ? 'Added ${r.contact!.displayName}.${r.note == null ? '' : ' ${r.note}'}' : (r.error ?? 'That could not be added.'),
        kind: r.ok ? AppToastKind.success : AppToastKind.error);
  }

  Future<void> _open(AdvertSeen a) => showAppSheet<void>(
        context,
        detents: const [0.65, 0.95],
        builder: (sheet, scroll) => ListenableBuilder(
          listenable: _c,
          builder: (_, _) {
            final col = AppColors.of(sheet);
            void close(VoidCallback then) {
              Navigator.of(sheet).pop();
              then();
            }

            return AppSheetScaffold(
              controller: scroll,
              title: _nameOf(a),
              padding: EdgeInsets.zero,
              primaryAction: CupertinoButton.filled(
                  key: const Key('heard-sheet-add'), minimumSize: const Size(Hit.min, Hit.minAndroid), onPressed: () => close(() => unawaited(_add(a))), child: const Text('Add contact')),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.l),
                  child: Text('${contactTypeLabel(a.type ?? ContactType.companion)}\n${_line(a)}', textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: col.textMuted)),
                ),
                ProfileGroup(rows: [
                  ProfileRow(
                      key: const Key('heard-sheet-nick'),
                      label: 'Nickname',
                      value: _m.people.nickOf(a.publicKey) ?? 'Add',
                      chevron: true,
                      onTap: () => unawaited(showNicknameSheet(sheet, _m, publicKey: a.publicKey, name: a.name))),
                  if (a.lat != null && a.lon != null)
                    ProfileRow(
                        key: const Key('heard-sheet-map'),
                        label: 'Show on map',
                        chevron: true,
                        onTap: () => close(() => showPersonOnMap(context, publicKey: a.publicKey, name: _nameOf(a), lat: a.lat, lon: a.lon))),
                  ProfileRow(
                    key: const Key('heard-sheet-key'),
                    label: 'Key',
                    valueWidget: Text(middleEllipsis(a.publicKey), maxLines: 1, style: monoStyle.copyWith(color: col.textMuted)),
                    semanticsLabel: 'Key, ${middleEllipsis(a.publicKey)}. Tap to copy',
                    onTap: () {
                      AppHaptics.selection();
                      unawaited(Clipboard.setData(ClipboardData(text: a.publicKey)));
                      showAppToast(sheet, 'Key copied');
                    },
                  ),
                  ProfileRow(key: const Key('heard-sheet-ignore'), label: 'Ignore', destructive: true, onTap: () => close(() => _ignore(a))),
                ]),
              ],
            );
          },
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          final fix = AppScope.maybeOf(context)?.lastKnownFix;
          if (fix != null) _c.here = (lat: fix.lat, lon: fix.lon);
          final all = _m.nearby();
          if (all.isEmpty && !_m.connected) {
            return AppEmptyView(
              key: const Key('heard-no-radio'),
              symbol: AppSymbols.antenna,
              title: 'Connect a radio to hear who is around',
              actionLabel: widget.onConnect == null ? null : 'Connect radio',
              onAction: widget.onConnect,
            );
          }
          final q = _search.text.trim().toLowerCase();
          final rows = [
            for (final a in all)
              if ((_type == null || (a.type ?? ContactType.companion) == _type) && (q.isEmpty || a.name.toLowerCase().contains(q) || _nameOf(a).toLowerCase().contains(q) || a.publicKey.startsWith(q))) a,
          ];
          return CustomScrollView(
            key: const Key('heard-list'),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              CupertinoSliverRefreshControl(onRefresh: _m.refreshHeard),
              SliverToBoxAdapter(child: _searchField()),
              SliverToBoxAdapter(child: _chips()),
              SliverToBoxAdapter(child: _countLine(context, all.length)),
              if (all.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: AppEmptyView(
                    key: const Key('heard-none'),
                    symbol: AppSymbols.antenna,
                    title: 'Nobody new heard yet',
                    message: 'People and repeaters show here after their next advert.',
                    actionLabel: 'Discover nearby nodes',
                    onAction: () => _menu(_HeardAction.discover),
                  ),
                )
              else if (rows.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(Gap.xl),
                    child: Text(q.isEmpty ? 'Nobody of this kind.' : noMatchesTitle(_search.text), key: const Key('heard-no-match'), textAlign: TextAlign.center, style: AppType.headline.copyWith(color: AppColors.of(context).textPrimary)),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, i) {
                    final a = rows[i], k = rows[i].publicKey.substring(0, 8);
                    return Column(children: [
                      FoundRow(
                        key: Key('heard-$k'),
                        publicKey: a.publicKey,
                        name: _nameOf(a),
                        type: a.type ?? ContactType.companion,
                        line: _line(a),
                        isNew: a.firstTsMs > _seen,
                        onTap: () => unawaited(_open(a)),
                        onLongPress: () => unawaited(_open(a)),
                        trailing: ContactTextButton('Add', key: Key('heard-add-$k'), () => unawaited(_add(a)), bold: true),
                      ),
                      if (i < rows.length - 1) const ContactDivider(),
                    ]);
                  },
                ),
              const SliverToBoxAdapter(child: SizedBox(height: Gap.xl)),
            ],
          );
        },
      );

  Widget _searchField() => Padding(
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, 0),
        child: SizedBox(
          height: math.max(Hit.min, MediaQuery.textScalerOf(context).scale(17) * 1.3 + 16),
          child: CupertinoSearchTextField(
            key: const Key('heard-search'),
            controller: _search,
            placeholder: 'Name or key',
            onChanged: (_) => setState(() {}),
            onSuffixTap: () => setState(_search.clear),
          ),
        ),
      );

  Widget _chips() => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.xs),
        child: Row(children: [
          for (final (t, label) in const [
            (null, 'All'),
            (ContactType.companion, 'People'),
            (ContactType.repeater, 'Repeaters'),
            (ContactType.room, 'Rooms'),
            (ContactType.sensor, 'Sensors'),
          ])
            Padding(
              padding: const EdgeInsets.only(right: Gap.s),
              child: ContactChip(
                  key: Key('heard-filter-${t?.name ?? 'all'}'),
                  label: label,
                  selected: _type == t,
                  onTap: () {
                    AppHaptics.selection();
                    setState(() => _type = t);
                  }),
            ),
        ]),
      );

  Widget _countLine(BuildContext context, int n) {
    final col = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Gap.s, 0),
      child: Row(children: [
        Expanded(child: Text(n == 0 ? '' : '$n not in your contacts', key: const Key('heard-count'), style: AppType.footnote.copyWith(color: col.textMuted, fontWeight: FontWeight.w600))),
        if (_busy) const CupertinoActivityIndicator(radius: 8),
        AppMenuAnchor<_HeardAction>(
          sheetKey: const Key('heard-menu-sheet'),
          actions: const [
            AppAction('Discover nearby nodes', _HeardAction.discover, symbol: AppSymbols.antenna, key: Key('heard-discover')),
            AppAction('Send my advert', _HeardAction.advert, symbol: AppSymbols.globe, key: Key('heard-advert')),
            AppAction('Who gets added', _HeardAction.adding, symbol: AppSymbols.personBadgePlus, key: Key('heard-adding')),
            AppAction('Ignored', _HeardAction.ignored, symbol: AppSymbols.eyeSlash, key: Key('heard-ignored')),
          ],
          onSelected: _menu,
          builder: (context, open) => Semantics(
            button: true,
            label: 'More for heard nodes',
            excludeSemantics: true,
            onTap: open,
            child: CupertinoButton(
              key: const Key('heard-menu'),
              padding: EdgeInsets.zero,
              minimumSize: const Size(Hit.min, Hit.min),
              onPressed: open,
              child: AppSymbolIcon(AppSymbols.ellipsisCircle, size: 22, color: col.accent),
            ),
          ),
        ),
      ]),
    );
  }
}
