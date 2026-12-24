// Settings shell (eight sections, rare rows one level down on pages, see settings/settings_pages.dart; the sections are
// in lib/ui/settings/settings_index.dart). Build 83 (overhaul pass 1): on a phone the first level is a search field and
// one row per section, as iOS Settings does; a section opens as its own page (SettingsSectionScreen), and its rare rows
// one level further down (SettingsPageScreen). Wide screens (>= 840 dp, e.g. iPad landscape): sections on the left, the
// chosen section on the right. Search matches titles, explanations and keywords and opens the row's page, tinting it.
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'app.dart';
import 'map/legend_sheet.dart' show showMapLegend;
import 'settings/display_section.dart' show UnitsTile;
import 'settings/settings_index.dart';
import 'settings/settings_kit.dart';
import 'settings/settings_pages.dart';
import 'shell/more_help_screen.dart';
import 'design/adaptive_tiles.dart';
import 'radio/radio_bar_button.dart';

export 'settings/account_section.dart'
    show DriverKeyScreen, KeyStatusBadge, keyStatusLabel, keyStatusHelp, confirmServerChange;
export 'settings/settings_pages.dart' show settingsSectionRows, settingsSectionHelp, settingsPageRows, SettingsPageScreen, openSettingsPage;
export 'settings/settings_kit.dart'
    show SliderTile, intervalStops, distanceStops, holdStops, syncEveryStops, nearestStop;

/// Width from which Settings shows sections and content side by side (Material "expanded" window class; the app's
/// design plan uses the same 840 dp for iPad master-detail).
const double settingsTwoPaneWidth = 840;

class SettingsScreen extends StatefulWidget {
  /// Opens on this place: a section id from settings_index.dart ('privacy' from More > Privacy), a pre-76 section id
  /// (they still work: 'observer' opens Sharing & privacy > Sharing status and other sites), a page id or a row id.
  final String? initialSection;
  const SettingsScreen({super.key, this.initialSection});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  final _phoneScroll = ScrollController();
  final Map<String, GlobalKey> _anchors = {};
  String _query = '';
  String _selected = settingsSections.first.id;
  String? _highlight;

  @override
  void initState() {
    super.initState();
    UnitsTile.openPerQuantity = (c) => openSettingsPage(c, 'units');
    final id = widget.initialSection;
    final to = id == null ? null : resolveSettingsTarget(id);
    if (to != null) {
      _selected = to.section;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final row = to.page != null ? settingsPageRowAnchor(to.page!) : to.anchor;
        if (row == null) {
          _jumpTo('section-${to.section}', to.section, '${sectionInfo(to.section).title} section', tint: false);
        } else {
          _jumpTo(row, to.section, sectionInfo(to.section).title, tint: to.page == null);
        }
        if (to.page != null) openSettingsPage(context, to.page!, highlight: to.anchor);
      });
    }
  }

  @override
  void dispose() {
    _search.dispose();
    _searchFocus.dispose();
    _phoneScroll.dispose();
    super.dispose();
  }

  void _setQuery(String q) => setState(() => _query = q);

  bool get _isWide => MediaQuery.sizeOf(context).width >= settingsTwoPaneWidth;

  /// Opens [section], scrolls [anchorId] into view and tints it (unless [tint] is false, for whole sections); screen
  /// readers hear where focus went. On a phone the section opens as its own page.
  void _jumpTo(String anchorId, String section, String announcement, {bool tint = true}) {
    setState(() {
      _search.clear();
      _query = '';
      _selected = section;
      _highlight = tint ? anchorId : null;
    });
    FocusManager.instance.primaryFocus?.unfocus();
    if (!_isWide) {
      openSettingsSection(context, section, highlight: anchorId == 'section-$section' ? null : anchorId, tint: tint, announcement: announcement);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _anchors[anchorId]?.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx, alignment: 0.05, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
      }
      SemanticsService.sendAnnouncement(View.of(context), announcement, Directionality.of(context));
    });
  }

  /// A row on the first level is scrolled to and tinted; a row on a page opens that page with the row tinted (the
  /// list behind is left at the row that opens the page, so Back makes sense).
  void _openEntry(SettingsEntry e) {
    if (e.elsewhere != null) {
      _openElsewhere(e);
      return;
    }
    if (e.page == null) {
      _jumpTo(e.id, e.section, '${e.title}, in ${e.where}');
      return;
    }
    _jumpTo(settingsPageRowAnchor(e.page!), e.section, '${e.title}, in ${e.where}', tint: false);
    openSettingsPage(context, e.page!, highlight: e.id);
  }

  /// A row that is not in Settings: its search result opens it. The map legend and the terms open at once; the rest is in
  /// Help.
  void _openElsewhere(SettingsEntry e) {
    setState(() {
      _search.clear();
      _query = '';
    });
    FocusManager.instance.primaryFocus?.unfocus();
    if (e.id == 'map-legend') {
      showMapLegend(context);
      return;
    }
    if (e.id == 'terms-of-service-link') {
      AppScope.read(context).openWebPage('/terms');
      return;
    }
    final shell = ShellScope.maybeRead(context);
    if (shell != null) {
      shell.openMore(MoreItem.help);
      return;
    }
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => MoreHelpScreen(onOpen: (_) {})));
  }

  /// App bar Search: back to the top and into the field, from anywhere in the list.
  void _focusSearch() {
    if (_phoneScroll.hasClients) {
      _phoneScroll.animateTo(0, duration: const Duration(milliseconds: 250), curve: Curves.easeOutCubic);
    }
    _searchFocus.requestFocus();
  }

  Widget _section(BuildContext context, SettingsSectionInfo info) => SettingsSection(
        id: info.id,
        title: info.title,
        icon: info.icon,
        help: settingsSectionHelp(info.id),
        children: settingsSectionRows(context, info.id),
      );

  Widget _searchField() => Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: TextField(
          key: const Key('settings-search'),
          controller: _search,
          focusNode: _searchFocus,
          onChanged: _setQuery,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            labelText: 'Search settings',
            hintText: 'For example: upload, units, battery',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    key: const Key('settings-search-clear'),
                    tooltip: 'Clear search',
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      _search.clear();
                      _setQuery('');
                    },
                  ),
          ),
        ),
      );

  Widget _results(BuildContext context) {
    final t = Theme.of(context);
    final hits = searchSettings(_query, state: AppScope.of(context));
    return Column(key: const Key('settings-search-results'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
        child: Semantics(
          liveRegion: true,
          child: Text(
            hits.isEmpty
                ? 'No setting matches "${_query.trim()}". Try another word, such as upload, units or privacy.'
                : '${hits.length} setting${hits.length == 1 ? '' : 's'} match.',
            key: const Key('settings-search-count'),
            style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant),
          ),
        ),
      ),
      for (final e in hits)
        AppListTile(
          key: Key('search-result-${e.id}'),
          leading: Icon(sectionInfo(e.section).icon),
          title: Text(e.title),
          subtitle: Text(AppScope.unitsOf(context).prose('${e.summary}\n${e.where}')),
          isThreeLine: true,
          onTap: () => _openEntry(e),
        ),
    ]);
  }

  Widget _footer(BuildContext context) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      child: Text('Changes are saved as you make them.',
          style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
    );
  }

  Widget _phone(BuildContext context) => SingleChildScrollView(
        key: const Key('settings-list'),
        controller: _phoneScroll,
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _searchField(),
              if (_query.trim().isNotEmpty)
                _results(context)
              else ...[
                const SizedBox(height: 8),
                Card(
                  margin: const EdgeInsets.symmetric(horizontal: 12),
                  clipBehavior: Clip.antiAlias,
                  child: Column(children: [
                    for (final (i, info) in visibleSettingsSections(AppScope.of(context)).indexed) ...[
                      if (i > 0) Divider(height: 1, indent: 56, color: Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.5)),
                      AppListTile(
                        key: Key('section-nav-${info.id}'),
                        leading: Icon(info.icon),
                        title: Text(info.title),
                        subtitle: Text(settingsSectionSummary(info.id)),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => openSettingsSection(context, info.id),
                      ),
                    ],
                  ]),
                ),
                _footer(context),
              ],
            ]),
          ),
        ),
      );

  Widget _wide(BuildContext context) {
    final t = Theme.of(context);
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SizedBox(
        width: 320,
        child: ListView(key: const Key('settings-section-pane'), padding: const EdgeInsets.only(bottom: 24), children: [
          _searchField(),
          if (_query.trim().isNotEmpty)
            _results(context)
          else
            for (final info in visibleSettingsSections(AppScope.of(context)))
              AppListTile(
                key: Key('section-nav-${info.id}'),
                leading: Icon(info.icon),
                title: Text(info.title),
                selected: info.id == _selected,
                selectedTileColor: t.colorScheme.primary.withValues(alpha: 0.10),
                onTap: () => setState(() {
                  _selected = info.id;
                  _highlight = null;
                }),
              ),
        ]),
      ),
      const VerticalDivider(width: 1),
      Expanded(
        child: SingleChildScrollView(
          key: const Key('settings-list'),
          padding: const EdgeInsets.fromLTRB(0, 4, 0, 24),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _section(context, sectionInfo(_selected)),
                _footer(context),
              ]),
            ),
          ),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    AppScope.of(context); // rebuild with the app state
    return Scaffold(
      appBar: AppBar(title: const Text('Settings'), actions: [
        const RadioBarButton(),
        IconButton(
          key: const Key('settings-search-action'),
          tooltip: 'Search settings',
          icon: const Icon(Icons.search),
          onPressed: _focusSearch,
        ),
      ]),
      body: SafeArea(
        child: SettingsAnchors(
          keys: _anchors,
          highlighted: _highlight,
          child: LayoutBuilder(
            builder: (context, box) => box.maxWidth >= settingsTwoPaneWidth ? _wide(context) : _phone(context),
          ),
        ),
      ),
    );
  }
}

/// Opens Settings section [id] as its own page (the phone layout, build 83). [highlight] is a row to scroll to and,
/// with [tint], to tint; [announcement] is what screen readers hear (default: the section's name).
Future<void> openSettingsSection(BuildContext context, String id, {String? highlight, bool tint = true, String? announcement}) =>
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => SettingsSectionScreen(sectionId: id, highlight: highlight, tint: tint, announcement: announcement),
    ));

/// One Settings section on its own page: the same card of rows as on a wide screen, with its own anchors so search and
/// links land on a row.
class SettingsSectionScreen extends StatefulWidget {
  final String sectionId;
  final String? highlight;
  final bool tint;
  final String? announcement;
  const SettingsSectionScreen({super.key, required this.sectionId, this.highlight, this.tint = true, this.announcement});

  @override
  State<SettingsSectionScreen> createState() => _SettingsSectionScreenState();
}

class _SettingsSectionScreenState extends State<SettingsSectionScreen> {
  final Map<String, GlobalKey> _anchors = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final id = widget.highlight;
      final ctx = id == null ? null : _anchors[id]?.currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(ctx, alignment: 0.05, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic);
      }
      final said = widget.announcement;
      if (said != null) SemanticsService.sendAnnouncement(View.of(context), said, Directionality.of(context));
    });
  }

  @override
  Widget build(BuildContext context) {
    AppScope.of(context); // rebuild with the app state
    final info = sectionInfo(widget.sectionId);
    return Scaffold(
      key: Key('settings-section-${info.id}'),
      appBar: AppBar(title: Text(info.title)),
      body: SafeArea(
        child: SettingsAnchors(
          keys: _anchors,
          highlighted: widget.tint ? widget.highlight : null,
          child: SingleChildScrollView(
            // The same key as the Settings list: only the page in front is on stage.
            key: const Key('settings-list'),
            padding: const EdgeInsets.fromLTRB(0, 0, 0, 24),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: SettingsSection(
                  id: info.id,
                  title: info.title,
                  icon: info.icon,
                  help: settingsSectionHelp(info.id),
                  showHeading: false,
                  children: settingsSectionRows(context, info.id),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens Settings place [id] (a section, page or row id, as [SettingsScreen.initialSection] takes) on [nav], the
/// Settings tab's own Navigator whose first route is the Settings list: its section page, and its page over that.
void openSettingsTarget(NavigatorState nav, String id) {
  final to = resolveSettingsTarget(id);
  if (to == null) return;
  final row = to.page != null ? settingsPageRowAnchor(to.page!) : to.anchor;
  nav.push(MaterialPageRoute<void>(
    builder: (_) => SettingsSectionScreen(sectionId: to.section, highlight: row, tint: to.page == null),
  ));
  if (to.page != null) {
    nav.push(MaterialPageRoute<void>(builder: (_) => SettingsPageScreen(pageId: to.page!, highlight: to.anchor)));
  }
}
