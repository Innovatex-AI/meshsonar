// The Contacts list: who is on the radio. Search, chips for the kind, one line with how full the radio's list is, and rows
// with the nickname first and the radio's own name under it. Everything that changes the list as a whole is in the "..."
// menu (Select, Clean up, Who gets added, Blocked, Export). Who was heard and is not a contact yet is the other list
// (heard_view.dart). No Scaffold of its own: it sits inside the Contacts tab's.
//
// A tap opens the contact. Swipe: leading Message (Log in for a repeater) and Favorite, trailing Ping and Delete. A long
// press starts picking several.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter_slidable/flutter_slidable.dart';

import '../../chat/chat_copy.dart';
import '../../chat/contact_manager.dart';
import '../../chat/models.dart';
import '../../core/units.dart';
import '../app.dart' show AppScope;
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart';
import '../design/app_symbols.dart';
import '../design/app_type.dart';
import '../design/app_widgets.dart';
import '../design/state_views.dart';
import '../design/tokens.dart';
import '../drive/drive_controls.dart' show openConnect;
import '../my_repeaters/my_repeaters_row.dart';
import '../tools/ping_result_sheet.dart' show showPingSheet;
import 'add_contact_screen.dart';
import 'auto_add_sheet.dart';
import 'block_list_screen.dart';
import 'cleanup_screen.dart';
import 'contact_export.dart';
import 'contact_profile_screen.dart';
import 'contact_remove.dart';
import 'contact_widgets.dart';
import 'contacts_controller.dart';
import 'profile_tiles.dart';
import 'qr_scan_screen.dart';
import 'radio_caps_of.dart';

const double kContactAvatar = 46;
const double _kRowMin = 68;
const double _kDividerInset = Layout.screenMargin + kContactAvatar + 12;

/// From this much of the radio's list in use, the list says so and offers Clean up.
const double kListNearlyFull = 0.9;

enum _Manage { select, cleanUp, adding, blocked, export }

class ContactsView extends StatefulWidget {
  final ContactsController controller;

  /// "Connect radio" buttons. Default: the app's connect sheet.
  final void Function(BuildContext context)? onConnect;

  /// Tests inject a fake camera for the Add contact screen.
  final ScannerBuilder? scannerBuilder;

  /// Opens the Heard list (the empty state offers it).
  final VoidCallback? onSeeHeard;
  const ContactsView({super.key, required this.controller, this.onConnect, this.scannerBuilder, this.onSeeHeard});

  @override
  State<ContactsView> createState() => _ContactsViewState();
}

class _ContactsViewState extends State<ContactsView> {
  late final _search = TextEditingController(text: widget.controller.query);

  ContactsController get _c => widget.controller;
  ContactManager get _m => _c.manager;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _connect() => (widget.onConnect ?? openConnect)(context);

  void _add() => Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => AddContactScreen(controller: _c, scannerBuilder: widget.scannerBuilder)));

  void _profile(Contact c) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ContactProfileScreen(controller: _c, publicKey: c.publicKey)));

  void _message(Contact c) => _c.openConversation?.call(context, c);

  bool _canMessage(Contact c) =>
      _c.openConversation != null && !c.blocked && (c.type == ContactType.companion || (c.type == ContactType.room && _c.canOpenRooms));
  bool _canLogIn(Contact c) => _c.openAdmin != null && c.type == ContactType.repeater;

  void _favourite(Contact c) {
    AppHaptics.selection();
    _m.setFavourite(c.publicKey, !c.favourite);
  }

  Future<void> _ping(Contact c) async {
    final tile = profileTiles(c, connected: _m.connected, caps: radioCapsOf(context), canMessage: false, canAdmin: false).where((t) => t.id == ProfileTileId.ping).firstOrNull;
    if (tile != null && !tile.enabled) {
      showAppToast(context, tile.reason ?? 'Not available right now.');
      return;
    }
    await showPingSheet(context, contact: c, manager: _m);
  }

  // ------------------------------------------------------------------ picking several

  bool _selecting = false;
  final Set<String> _picked = {};

  void _toggle(Contact c) {
    AppHaptics.selection();
    setState(() {
      _selecting = true;
      if (!_picked.remove(c.publicKey)) _picked.add(c.publicKey);
    });
  }

  void _endSelect() => setState(() {
        _selecting = false;
        _picked.clear();
      });

  List<Contact> get _shown => [for (final r in _c.rows) r.contact, for (final r in _c.phoneOnly) r.contact];
  List<Contact> get _pickedContacts => [for (final c in _shown) if (_picked.contains(c.publicKey)) c];

  void _favouritePicked() {
    final list = _pickedContacts;
    final makeFav = list.any((c) => !c.favourite);
    for (final c in list) {
      if (c.favourite != makeFav) _m.setFavourite(c.publicKey, makeFav);
    }
    _endSelect();
  }

  void _deletePicked() {
    final list = _pickedContacts;
    if (list.isEmpty) return;
    deleteWithUndo(context, _c, list);
    _endSelect();
  }

  Future<void> _exportPicked() async {
    final list = _pickedContacts;
    _endSelect();
    await exportContacts(context, _m, list);
  }

  Widget _selectBar(BuildContext context) {
    final col = AppColors.of(context);
    final list = _pickedContacts;
    final all = _shown;
    final some = list.isNotEmpty;
    final every = some && list.length == all.length;
    final big = MediaQuery.textScalerOf(context).scale(10) > 15;
    final count = Text('${list.length} selected', style: AppType.headline.copyWith(color: col.textPrimary));
    final pick = [
      ContactTextButton(every ? 'None' : 'All', key: const Key('contacts-select-all'), () => setState(() {
            _picked.clear();
            if (!every) _picked.addAll([for (final c in all) c.publicKey]);
          })),
      ContactTextButton('Done', key: const Key('contacts-select-done'), _endSelect, bold: true),
    ];
    return Container(
      key: const Key('contacts-select-bar'),
      color: col.surface,
      padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.xs),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (big) count,
        if (big) Wrap(alignment: WrapAlignment.end, children: pick) else Row(children: [Expanded(child: count), ...pick]),
        Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, children: [
          ContactTextButton(some && list.every((c) => c.favourite) ? 'Unfavorite' : 'Favorite', key: const Key('contacts-select-favourite'), some ? _favouritePicked : null),
          ContactTextButton('Export', key: const Key('contacts-select-export'), some ? () => unawaited(_exportPicked()) : null),
          ContactTextButton('Delete', key: const Key('contacts-select-remove'), some ? _deletePicked : null, color: col.danger),
        ]),
      ]),
    );
  }

  // ------------------------------------------------------------------ the menu

  void _manage(_Manage what) {
    switch (what) {
      case _Manage.select:
        setState(() => _selecting = true);
      case _Manage.cleanUp:
        unawaited(CleanupScreen.open(context, _c));
      case _Manage.adding:
        unawaited(showWhoGetsAdded(context, _m));
      case _Manage.blocked:
        unawaited(BlockListScreen.open(context, _c));
      case _Manage.export:
        unawaited(exportContacts(context, _m, _shown));
    }
  }

  void _clearSearch() {
    _search.clear();
    _c.setQuery('');
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final fix = AppScope.maybeOf(context)?.lastKnownFix;
    _c.here = fix == null ? null : (lat: fix.lat, lon: fix.lon);
    // Swiping one row closes the row that was open.
    return SlidableAutoCloseBehavior(
      child: ListenableBuilder(
        listenable: _c,
        builder: (context, _) {
          final total = _c.totalContacts;
          final connected = _m.connected;
          if (total == 0 && !connected) return _noRadio(context);
          final rows = _c.rows, away = _c.phoneOnly;
          final now = _c.nowMs();
          return CustomScrollView(
            key: const Key('contacts-list'),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              CupertinoSliverRefreshControl(
                  onRefresh: () => Future.wait([_m.syncNow(full: true), _m.people.sync()])),
              if (_selecting) PinnedHeaderSliver(child: _selectBar(context)) else SliverToBoxAdapter(child: _searchField()),
              if (!_selecting) SliverToBoxAdapter(child: _chips()),
              SliverToBoxAdapter(child: _banner(context)),
              if (!_selecting) const SliverToBoxAdapter(child: MyRepeatersRow()),
              if (!_selecting && total > 0) SliverToBoxAdapter(child: _capacityLine(context)),
              if (total == 0)
                SliverFillRemaining(hasScrollBody: false, child: _empty(context))
              else if (rows.isEmpty && away.isEmpty)
                SliverFillRemaining(hasScrollBody: false, child: _noMatch(context))
              else ...[
                _list(rows, now),
                if (away.isNotEmpty) ...[
                  SliverToBoxAdapter(child: _phoneOnlyHeader(context)),
                  _list(away, now),
                ],
              ],
              const SliverToBoxAdapter(child: SizedBox(height: Gap.xl)),
            ],
          );
        },
      ),
    );
  }

  Widget _list(List<ContactRow> rows, int now) => SliverList.builder(
        itemCount: rows.length,
        itemBuilder: (context, i) => Column(children: [
          _tile(rows[i], now),
          if (i < rows.length - 1) const ContactDivider(),
        ]),
      );

  // ------------------------------------------------------------------ pieces

  Widget _noRadio(BuildContext context) => AppEmptyView(
        key: const Key('contacts-no-radio'),
        symbol: AppSymbols.person2,
        title: 'Connect a radio to see your contacts',
        message: 'The radio keeps the list. This phone shows a copy.',
        actionLabel: 'Connect radio',
        onAction: _connect,
      );

  Widget _searchField() => Padding(
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, 0),
        child: SizedBox(
          // Grows with the text size, so the words in the field are never cut off.
          height: math.max(Hit.min, MediaQuery.textScalerOf(context).scale(17) * 1.3 + 16),
          child: CupertinoSearchTextField(
            key: const Key('contacts-search'),
            controller: _search,
            placeholder: 'Name, note or key',
            onChanged: (v) {
              _c.setQuery(v);
              setState(() {});
            },
            onSuffixTap: _clearSearch,
          ),
        ),
      );

  Widget _chips() => SingleChildScrollView(
        key: const Key('contacts-chips'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: Layout.screenMargin, vertical: Gap.xs),
        child: Row(children: [
          for (final f in ContactFilter.values)
            Padding(
              padding: const EdgeInsets.only(right: Gap.s),
              child: ContactChip(
                key: Key('filter-${f.name}'),
                label: f.label,
                selected: _c.filter == f,
                onTap: () {
                  AppHaptics.selection();
                  _c.setFilter(f);
                },
              ),
            ),
        ]),
      );

  /// "48 of 350 on your radio", the bar, the sort and the menu.
  Widget _capacityLine(BuildContext context) {
    final col = AppColors.of(context);
    final s = _m.state;
    final n = s.radioCount ?? _c.onRadio, cap = s.capacity;
    final used = cap == null || cap == 0 ? null : (n / cap).clamp(0.0, 1.0).toDouble();
    final high = used != null && used >= kListNearlyFull;
    final usage = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(cap == null ? '$n on your radio' : '$n of $cap on your radio',
                key: const Key('contacts-usage'), style: AppType.footnote.copyWith(color: high ? col.warning : col.textMuted, fontWeight: FontWeight.w600)),
            if (used != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: ExcludeSemantics(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(value: used, minHeight: 4, color: high ? col.warning : col.accent, backgroundColor: col.outline.withValues(alpha: 0.3)),
                  ),
                ),
              ),
          ]);
    final sort = AppMenuAnchor<ContactSort>(
          sheetKey: const Key('contacts-sort-menu'),
          actions: [for (final v in ContactSort.values) AppAction(v.label, v, checked: v == _c.sort, key: Key('sort-${v.name}'))],
          onSelected: _c.setSort,
          builder: (context, open) => Semantics(
            button: true,
            label: 'Sort: ${_c.sort.label}',
            excludeSemantics: true,
            onTap: open,
            child: CupertinoButton(
              key: const Key('contacts-sort'),
              padding: const EdgeInsets.symmetric(horizontal: Gap.s),
              minimumSize: const Size(Hit.min, Hit.min),
              onPressed: open,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(child: Text(_c.sort.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.footnote.copyWith(color: col.accent, fontWeight: FontWeight.w600))),
                const SizedBox(width: 2),
                AppSymbolIcon(AppSymbols.chevronDown, size: 13, color: col.accent),
              ]),
            ),
          ),
        );
    final manage = AppMenuAnchor<_Manage>(
          sheetKey: const Key('contacts-manage-menu'),
          actions: const [
            AppAction('Select', _Manage.select, symbol: AppSymbols.checkmarkCircleFill, key: Key('manage-select')),
            AppAction('Clean up', _Manage.cleanUp, symbol: AppSymbols.trash, key: Key('manage-cleanup')),
            AppAction('Who gets added', _Manage.adding, symbol: AppSymbols.personBadgePlus, key: Key('manage-adding')),
            AppAction('Blocked', _Manage.blocked, symbol: AppSymbols.eyeSlash, key: Key('manage-blocked')),
            AppAction('Export', _Manage.export, symbol: AppSymbols.squareAndArrowUp, key: Key('manage-export')),
          ],
          onSelected: _manage,
          builder: (context, open) => Semantics(
            button: true,
            label: 'Manage contacts',
            excludeSemantics: true,
            onTap: open,
            child: CupertinoButton(
              key: const Key('contacts-manage'),
              padding: EdgeInsets.zero,
              minimumSize: const Size(Hit.min, Hit.min),
              onPressed: open,
              child: AppSymbolIcon(AppSymbols.ellipsisCircle, size: 22, color: col.accent),
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Gap.s, 0),
      // Large text: the count on its own line, the two buttons under it.
      child: MediaQuery.textScalerOf(context).scale(10) > 15
          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [usage, Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Flexible(child: sort), manage])])
          : Row(children: [Expanded(child: usage), const SizedBox(width: Gap.m), sort, manage]),
    );
  }

  /// One banner at a time (failed, then syncing) and one card (nearly full or full, else the ask-first offer). Offline is
  /// the tab's own banner above this list.
  Widget _banner(BuildContext context) {
    final s = _m.state;
    final col = AppColors.of(context);
    Widget? banner;
    if (s.phase == SyncPhase.failed) {
      banner = ChatStatusBanner(
        key: const Key('banner-failed'),
        kind: StatusBannerKind.error,
        message: s.error ?? 'The contact list could not be read from the radio.',
        actionLabel: 'Try again',
        onAction: () => _m.syncNow(),
      );
    } else if (s.phase == SyncPhase.syncing) {
      banner = Column(key: const Key('banner-syncing'), children: [
        ChatStatusBanner(message: s.total > 0 ? 'Loading contacts: ${s.received} of ${s.total}' : 'Loading contacts from your radio'),
        if (s.total > 0)
          LinearProgressIndicator(value: (s.received / s.total).clamp(0, 1).toDouble(), minHeight: 2, color: col.accent, backgroundColor: col.outline.withValues(alpha: 0.3)),
      ]);
    }
    Widget? card;
    final n = s.radioCount, cap = s.capacity;
    final full = s.tableFull || (n != null && cap != null && cap > 0 && n >= cap);
    if (_m.connected && (full || (n != null && cap != null && cap > 0 && n / cap >= kListNearlyFull))) {
      card = ContactNotice(
        key: const Key('banner-full'),
        symbol: AppSymbols.exclamationTriangle,
        text: full ? '$radioContactListFullText. Nobody new can be added.' : 'Your radio\'s contact list is nearly full.',
        actions: [ContactTextButton('Clean up', key: const Key('banner-free'), () => unawaited(CleanupScreen.open(context, _c)), bold: true)],
      );
    } else if (_m.shouldOfferAskFirst) {
      card = ContactNotice(
        key: const Key('ask-first'),
        symbol: AppSymbols.personBadgePlus,
        text: 'Your radio adds everyone it hears, strangers too.',
        actions: [
          ContactTextButton('Keep it', key: const Key('ask-keep'), () => _m.answerPolicyPrompt('keep')),
          ContactTextButton('Choose who', key: const Key('ask-yes'), () {
            _m.answerPolicyPrompt('ask');
            unawaited(showWhoGetsAdded(context, _m));
          }, bold: true),
        ],
      );
    }
    if (banner == null && card == null) return const SizedBox.shrink();
    return Column(children: [
      ?banner,
      if (card != null) Padding(padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, Gap.s), child: card),
    ]);
  }

  Widget _phoneOnlyHeader(BuildContext context) {
    final col = AppColors.of(context);
    return Padding(
      key: const Key('phone-only-header'),
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xl, Layout.screenMargin, Gap.xs),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Semantics(header: true, child: Text('Only on this phone', style: AppType.headline.copyWith(color: col.textPrimary))),
        Text('Not on your radio. Open one to put it there.', style: AppType.footnote.copyWith(color: col.textMuted)),
      ]),
    );
  }

  Widget _empty(BuildContext context) => AppEmptyView(
        key: const Key('contacts-empty'),
        symbol: AppSymbols.person2,
        title: 'No contacts yet',
        message: 'Add somebody your radio heard, or scan their code.',
        actionLabel: widget.onSeeHeard == null ? 'Add contact' : 'See who was heard',
        onAction: widget.onSeeHeard ?? _add,
      );

  Widget _noMatch(BuildContext context) {
    final col = AppColors.of(context);
    final q = _c.query.trim();
    return Padding(
      key: const Key('contacts-no-match'),
      padding: const EdgeInsets.all(Gap.xl),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text(q.isEmpty ? 'Nobody here' : noMatchesTitle(q), style: AppType.headline.copyWith(color: col.textPrimary), textAlign: TextAlign.center),
        const SizedBox(height: Gap.s),
        CupertinoButton.tinted(
          key: const Key('contacts-clear-search'),
          minimumSize: const Size(Hit.min, Hit.min),
          onPressed: () {
            _clearSearch();
            _c.setFilter(ContactFilter.all);
          },
          child: const Text('Show all'),
        ),
      ]),
    );
  }

  Widget _tile(ContactRow r, int now) {
    final c = r.contact;
    final col = AppColors.of(context);
    final k = c.publicKey.substring(0, 8);
    final canMessage = _canMessage(c), canLogIn = _canLogIn(c);
    final tile = _ContactTile(
      key: Key('contact-$k'),
      row: r,
      nowMs: now,
      units: AppScope.unitsOf(context),
      onTap: () => _selecting ? _toggle(c) : _profile(c),
      onLongPress: () => _toggle(c),
      picked: _selecting ? _picked.contains(c.publicKey) : null,
      onMessage: !_selecting && canMessage ? () => _message(c) : null,
      actions: {
        const CustomSemanticsAction(label: 'Select'): () => _toggle(c),
        if (canMessage) const CustomSemanticsAction(label: 'Message'): () => _message(c),
        if (canLogIn) const CustomSemanticsAction(label: 'Log in'): () => _c.openAdmin!(context, c),
        CustomSemanticsAction(label: c.favourite ? 'Remove from favorites' : 'Add to favorites'): () => _favourite(c),
        const CustomSemanticsAction(label: 'Ping'): () => unawaited(_ping(c)),
        const CustomSemanticsAction(label: 'Delete'): () => unawaited(removeContactFlow(context, _c, c)),
      },
    );
    if (_selecting) return tile;
    return Slidable(
      key: ValueKey('slide-${c.publicKey}'),
      startActionPane: ActionPane(motion: const DrawerMotion(), extentRatio: canMessage || canLogIn ? 0.5 : 0.28, children: [
        if (canMessage) _SwipeAction(key: Key('swipe-message-$k'), color: col.accent, symbol: AppSymbols.message, label: 'Message', onTap: () => _message(c)),
        if (canLogIn) _SwipeAction(key: Key('swipe-login-$k'), color: col.accent, symbol: AppSymbols.key, label: 'Log in', onTap: () => _c.openAdmin!(context, c)),
        _SwipeAction(
          key: Key('swipe-favourite-$k'),
          color: col.warning,
          symbol: c.favourite ? AppSymbols.star : AppSymbols.starFill,
          label: c.favourite ? 'Unfavorite' : 'Favorite',
          onTap: () => _favourite(c),
        ),
      ]),
      endActionPane: ActionPane(motion: const DrawerMotion(), extentRatio: 0.5, children: [
        _SwipeAction(key: Key('swipe-ping-$k'), color: col.textMuted, symbol: AppSymbols.antenna, label: 'Ping', onTap: () => unawaited(_ping(c))),
        _SwipeAction(key: Key('swipe-remove-$k'), color: col.danger, symbol: AppSymbols.trash, label: 'Delete', onTap: () => unawaited(removeContactFlow(context, _c, c))),
      ]),
      child: tile,
    );
  }
}

// ------------------------------------------------------------------ rows

/// The second line of a row: the radio's own name when a nickname stands above it, the kind unless it is a person, then how
/// far away on the mesh and on the ground.
String contactLine(ContactRow r, Units units) {
  final c = r.contact;
  return [
    ?realNameOf(c),
    if (c.type != ContactType.companion) contactTypeLabel(c.type),
    hopsWords(c.pathHops) ?? 'No path yet',
    if (r.distanceM case final d?) units.distance(d),
  ].join(' · ');
}

class _ContactTile extends StatelessWidget {
  final ContactRow row;
  final int nowMs;
  final Units units;
  final VoidCallback onTap;

  /// Opens the conversation: the visible message button at the end of the row (people and rooms).
  final VoidCallback? onMessage;
  final Map<CustomSemanticsAction, VoidCallback> actions;

  /// Long-press starts picking several contacts.
  final VoidCallback? onLongPress;

  /// Picking: null = not picking; true/false = this row is picked or not (a check circle shows).
  final bool? picked;
  const _ContactTile({super.key, required this.row, required this.nowMs, required this.units, required this.onTap, this.onMessage, required this.actions, this.onLongPress, this.picked});

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final c = row.contact;
    final k = c.publicKey.substring(0, 8);
    final heard = heardWords(c, nowMs);
    final line = contactLine(row, units);
    final unread = row.unread;
    // At the largest text sizes the words go under the line instead of beside it, so the row never runs off the screen.
    final stacked = MediaQuery.textScalerOf(context).scale(17) > 17 * 1.5;
    final heardText = Text(heard, key: Key('contact-heard-$k'), maxLines: stacked ? 2 : 1, style: AppType.footnote.copyWith(color: col.textMuted));
    final star = c.favourite ? AppSymbolIcon(AppSymbols.starFill, key: Key('contact-star-$k'), size: 15, color: col.accent) : null;
    final label = '${c.displayName}${c.favourite ? ', favorite' : ''}${c.blocked ? ', blocked' : ''}, $line, '
        '${heard == notHeardYet ? 'not heard yet' : 'heard $heard'}${unread > 0 ? ', $unread unread' : ''}';
    final pick = picked;
    return Semantics(
      button: true,
      container: true,
      selected: pick ?? false,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      customSemanticsActions: actions,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPress: onLongPress,
        child: Container(
          color: col.bg,
          constraints: const BoxConstraints(minHeight: _kRowMin),
          padding: EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, onMessage == null ? Layout.screenMargin : Gap.s, Gap.s),
          child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            if (pick != null) ...[
              AppSymbolIcon(pick ? AppSymbols.checkmarkCircleFill : AppSymbols.circle, key: Key('contact-pick-$k'), size: 24, color: pick ? col.accent : col.textMuted),
              const SizedBox(width: 12),
            ],
            Opacity(opacity: c.blocked ? 0.5 : 1, child: ContactAvatar(c, size: kContactAvatar)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.displayName, maxLines: stacked ? 2 : 1, overflow: TextOverflow.ellipsis, style: AppType.headline.copyWith(color: col.textPrimary)),
                Text(wholeFacts(line), key: Key('contact-line-$k'), maxLines: 2, overflow: TextOverflow.ellipsis, style: AppType.subhead.copyWith(color: col.textMuted)),
                if (c.blocked) Text('Blocked', key: Key('contact-blocked-$k'), style: AppType.footnote.copyWith(color: col.danger)),
                if (stacked) Row(children: [Flexible(child: heardText), if (star != null) ...[const SizedBox(width: Gap.s), star]]),
              ]),
            ),
            if (!stacked) ...[
              const SizedBox(width: Gap.s),
              Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                heardText,
                if (star != null) Padding(padding: const EdgeInsets.only(top: 4), child: star),
              ]),
            ],
            if (unread > 0) ...[
              const SizedBox(width: Gap.s),
              Container(key: Key('contact-unread-$k'), width: 10, height: 10, decoration: BoxDecoration(color: col.accent, shape: BoxShape.circle)),
            ],
            if (onMessage != null)
              CupertinoButton(
                key: Key('contact-message-$k'),
                padding: EdgeInsets.zero,
                minimumSize: const Size(Hit.min, Hit.min),
                onPressed: onMessage,
                child: AppSymbolIcon(AppSymbols.message, size: 21, color: col.accent),
              ),
          ]),
        ),
      ),
    );
  }
}

class ContactDivider extends StatelessWidget {
  const ContactDivider({super.key});
  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: _kDividerInset),
      child: SizedBox(height: 0.5, width: double.infinity, child: ColoredBox(color: col.outline.withValues(alpha: 0.35))),
    );
  }
}

class _SwipeAction extends StatelessWidget {
  final Color color;
  final AppSymbol symbol;
  final String label;
  final VoidCallback onTap;
  const _SwipeAction({super.key, required this.color, required this.symbol, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return CustomSlidableAction(
      onPressed: (_) => onTap(),
      backgroundColor: color,
      foregroundColor: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Semantics(
        label: label,
        button: true,
        excludeSemantics: true,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          AppSymbolIcon(symbol, size: 22, color: Colors.white),
          const SizedBox(height: 4),
          Text(label, maxLines: 1, style: AppType.footnote.copyWith(color: Colors.white, fontWeight: FontWeight.w600), textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3)),
        ]),
      ),
    );
  }
}
