// Works every screen instead of only looking at it: from one starting page it taps every row, button, switch, chip and
// tab it can reach, follows what opens, and says what each tap did. Run it on a simulator, an emulator or Linux desktop:
//   flutter test -d <device> integration_test/crawl_test.dart --dart-define=CRAWL_ROOT=settings
// CRAWL_ROOT: chats, contacts, map, tools, settings, or tools:<row> / settings:<section> for one page of those.
// Nothing leaves the phone but reads: every other HTTP request is refused here, and links to other apps are only noted.
// CRAWL_LATE=1 also presses what the walk leaves alone (delete, reset, disconnect) at the end of each area; see [_lateOn].
// A row that answers a long press or a swipe is worked that way too: kinds hold, swipe-left and swipe-right.
// CRAWL_LOOK=ios on Linux desktop draws the iPhone's menus, questions and switches.
// CRAWL_TEXT=2.0 walks with the phone's text that much larger; CRAWL_DARK=1 walks in dark mode.
// COUNT <json> says how many controls and words a page has when it opens.
// Prints one line per tap: ITEM <json> with screen, path, kind, label, result (opened / changed / nothing / error) and detail;
// "unworked" is what an area had no time left for.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/cupertino.dart'
    show CupertinoActionSheet, CupertinoActionSheetAction, CupertinoAlertDialog, CupertinoButton, CupertinoContextMenu, CupertinoDialogAction, CupertinoMenuItem, CupertinoNavigationBarBackButton;
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_slidable/flutter_slidable.dart' show Slidable;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meshsonar/app/benign_errors.dart' show isBenignError;
import 'package:meshsonar/core/antenna_profile.dart';
import 'package:meshsonar/ui/design/map_panel.dart' show MapPanel;
import 'package:meshsonar/main.dart' as app;
import 'package:meshsonar/radio/simulator.dart' show SimulatedRadioScanner;
import 'package:meshsonar/ui/app.dart';
import 'package:meshsonar/ui/chat/conversation_screen.dart' show ConversationScreen;
import 'package:meshsonar/ui/contacts/contact_profile_screen.dart' show ContactProfileScreen;
import 'package:meshsonar/ui/network/network_sections.dart' show NetworkSectionStrip;
import 'package:meshsonar/ui/radios/repeater_admin/admin_common.dart' show AdminTabs;
import 'package:meshsonar/ui/radios/repeater_admin/repeater_dashboard_screen.dart' show RepeaterDashboardScreen;

// ignore: depend_on_referenced_packages, only the walk stands in for the phone's browser
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';
import 'chat_harness.dart' show closeAntennaSheet;
import '../test/ui/radios/admin_rig.dart' show makeRig;
import 'read_only_http.dart';
import 'screens.dart';

/// The pages to start from, comma separated ("settings:radio,contacts"), or "all" ([_every]): one build then walks the whole app.
final List<String> _roots = () {
  final v = Platform.environment['CRAWL_ROOT'] ?? const String.fromEnvironment('CRAWL_ROOT', defaultValue: 'settings');
  return v == 'all' ? _every : v.split(',');
}();
const _every = [
  'settings:display', 'settings:radio', 'settings:notifications', 'settings:wardriving', 'settings:privacy', 'settings:driver', //
  'settings:storage', 'settings:about-section', 'settings', 'map', 'map:layers', 'drive', 'contacts', 'chats', //
  'tools:planner', 'tools:planner:reach', 'tools:planner:link', 'tools:planner:coverage', 'tools:planner:findSites', 'tools:planner:whereToDrive', //
  'tools:network:live', //
  'tools:network:packets', 'tools:network:nodes', 'tools:network:channels', 'tools:network:observers', 'tools:network:analytics', 'tools:network:tools', //
  'tools:my-repeaters', 'tools:drives', 'tools:trace', 'tools:discover', 'tools:regions', 'tools:adverts', 'tools:rxLog', //
  'tools:noiseFloor', 'tools:telemetry', 'tools:observerJoin', 'tools:leaderboard', 'tools:conditions', 'tools', //
  'msradio', // Settings > Radio once more, with the simulated MeshSonar radio and its own pages
  'account', // Settings > Account once more, with a made-up account
  'admin', 'admin:guest', 'admin:room', // a repeater's Dashboard behind its password, with the pretend repeater of the unit tests
];
String _root = _roots.first;
final int _minutes = int.tryParse(Platform.environment['CRAWL_MINUTES'] ?? const String.fromEnvironment('CRAWL_MINUTES', defaultValue: '25')) ?? 25;

/// CRAWL_LATE=1: when every page is done, the taps of [_never] are made too, on the simulated radio and a made-up account:
/// disconnect, delete, reset and the rest, each with its question answered yes. Items that had gone from a page get their
/// second try then as well.
final bool _lateOn = (Platform.environment['CRAWL_LATE'] ?? const String.fromEnvironment('CRAWL_LATE')) == '1';

/// Of those, what only opens a page: with CRAWL_LATE it is walked like any other.
final _opens = RegExp(r'scan (a )?qr|^import|choose (a )?(file|photo)|delete my data and account', caseSensitive: false);

/// The answer that goes ahead, and the order: what empties the most comes last.
final _yes = RegExp(r'^(yes|ok|delete|clear|remove|reset|reboot|restart|erase|forget|disconnect|stop|leave|wipe|continue|show)', caseSensitive: false);
int _harm(String l) => RegExp(r'my account|remove (this )?.*key|remove key|delete.channel|remove contact', caseSensitive: false).hasMatch(l)
    ? (RegExp('account', caseSensitive: false).hasMatch(l) ? 5 : 4)
    : RegExp(r'factory|erase|on this phone|all drives|on the server', caseSensitive: false).hasMatch(l)
        ? 3
        : RegExp(r'intro|disconnect|forget|reboot', caseSensitive: false).hasMatch(l)
            ? 2
            : 1;

class _Late {
  final String root, screen;
  final _Todo x;
  final List<(String, double)> path;
  final List<String> trail;
  final List<(String, double)> changers; // what changed its page, to bring it back
  final bool ask; // one of [_never]; false: an item that had gone
  _Late(this.root, this.screen, this.x, this.path, this.trail, this.changers, this.ask);
  int get order => ask ? _harm('${x.item.label} ${x.item.id}') : 0;
}

/// Taps that would end the walk (the radio goes, the data goes, another app opens). They are listed, not tapped.
final _never = RegExp(
    r'disconnect|forget|erase|factory|reboot|restart|sign out|^delete|^remove|clear (all|everything|messages|chat)|reset to|wipe|power off|shut ?down|take a photo|camera|scan (a )?qr|choose (a )?(file|photo)|import|restore|show the intro',
    caseSensitive: false);

final _appScreen = RegExp(r'^_?[A-Z]\w*(Screen|Page|Sheet|Dialog|Tab|View|Panel|List|Editor|Form)$');

/// Keys of rows that differ only by which region, person or node they stand for.
final _rows = RegExp(r'^(region-option|region-near|region-recent|busy-region|conv|prefix-suggestion|node|contact|observer|packet|channel-row|session|repeater|driver|mqtt-preset|map-ping-tap|setup-community|plan-list-node|plan-drag|link-[ab]|quick-delete)-');

/// The Layers and Legend panels are the same ones on every map: what one map's walk pressed there, the others leave.
final _panels = RegExp(r'^(legend-|layers?-|map-look-|base-map-|map-colour-|map-panel-drive\.|~(Names|Repeaters|This region|Everywhere|Map guide|This drive|Ping dots|Friends|Observers)~|standard~|colour_blind~)');
final _maps = RegExp(r'^(map|map:layers|drive|tools:planner.*)$');
final _panelDone = <String, String>{};

/// Flutter's own widgets with such a name.
final _framework = RegExp(r'^(RawView|_MediaQueryFromView|MediaQueryFromView|ListView|GridView|PageView|SingleChildScrollView|CustomScrollView|BoxScrollView|NestedScrollView|TabBarView|InteractiveViewer|_?View|Dialog|AlertDialog|BottomSheet|_.*BottomSheet|Tab|FlutterView|SliverList|_ModalBottomSheet|DisplayFeatureSubScreen|CupertinoAlertDialog)$');
bool _isPage(Widget w) => _appScreen.hasMatch('${w.runtimeType}') && !_framework.hasMatch('${w.runtimeType}');

void _say(String s) {
  // ignore: avoid_print
  print(s);
}

/// Digits and ids out, so one row of a long list stands for all of them.
String _norm(String s) => s.replaceAll(RegExp(r'[0-9a-f]{6,}', caseSensitive: false), '#').replaceAll(RegExp(r'\d+'), '#');

/// Rows told apart only by a number are one kind of row.
String _numbered(String id) => id.contains('#') ? id.replaceFirst(RegExp(r'~\d+$'), '') : id;

/// "packet-row-" of "packet-row-9f3ac2d1~1": a row whose key ends in an id. The planner's spots have ids of their own kind.
String? _idRow(String id) => RegExp(r'^(.*-)[0-9a-f]{8,}~\d+$').firstMatch(id)?.group(1) ?? RegExp(r'^plan-(list-node|drag)-').firstMatch(id)?.group(0);

/// The kind of row an item is: a key that ends in an id ("trace-recent-b2dffc2d82187ff9") or names a contact is one of many alike.
String _rowOf(String id) {
  final move = RegExp(r'^(hold|swipe-left|swipe-right):').firstMatch(id)?.group(0);
  if (move != null) return '$move${_rowOf(id.substring(move.length))}';
  final known = _rows.firstMatch(id)?.group(0);
  if (known != null) return known;
  final kind = _idRow(id);
  if (kind != null) return kind;
  return id.startsWith('~Ask ') ? '~Ask ' : _numbered(id);
}

class _Item {
  final String id, kind, label;
  final Offset center;
  final String around;
  _Item(this.id, this.kind, this.label, this.center, this.around);
}

String _textsIn(Element root, {int max = 3}) {
  final out = <String>[];
  void visit(Element e) {
    if (out.length >= max) return;
    final w = e.widget;
    if (w is Icon) return; // its glyph is text to Flutter, not a word
    if (w is Text && (w.data ?? w.textSpan?.toPlainText() ?? '').trim().isNotEmpty) {
      out.add((w.data ?? w.textSpan!.toPlainText()).trim());
      return;
    }
    e.visitChildren(visit);
  }

  visit(root);
  return out.join(' | ');
}

/// Pages an earlier walk worked (CRAWL_SEEN, base64, one name a line; walk_phone.sh reads them from SEEN="its logs"): not worked again.
final Set<String> _seenBefore = utf8.decode(base64.decode(const String.fromEnvironment('CRAWL_SEEN'))).split('\n').where((l) => l.isNotEmpty).toSet();

/// What an earlier walk pressed on this kind of phone and what led nowhere else: switches, links, choices (CRAWL_PRESSED, base64,
/// "screen|item" a line; walk_phone.sh reads them from PRESSED="its logs"). The pages are opened again for the rest.
final Set<String> _pressed = utf8.decode(base64.decode(const String.fromEnvironment('CRAWL_PRESSED'))).split('\n').where((l) => l.isNotEmpty).toSet();

/// Several walks at once share the pages: the first to open one works it (CRAWL_CLAIMS: a folder they all see).
bool _claim(String screen) {
  if (_seenBefore.contains(screen)) return false;
  final dir = Platform.environment['CRAWL_CLAIMS'];
  // The radio icon on most pages opens these: Settings > Radio works them, so the page with the icon spends its time on itself.
  // Also when this run has no Settings > Radio: the iPhone's Contacts used all its time there and never got to the contacts.
  if (RegExp(r'^(ConnectScreen|RadioPage) ').hasMatch(screen) && _root != 'settings:radio' && _root != 'msradio' && _root != 'setup') return false;
  // And the tools a contact or the radio page offers have an area of their own each.
  if (RegExp(r'^(RxLog|Trace|Adverts|Telemetry|Discover|NoiseFloor|Regions)\w*Screen ').hasMatch(screen) && !_root.startsWith('tools')) return false;
  // A page that closes (Log out) can leave the Tools list behind: that is an area of its own too.
  if (screen.startsWith('ToolsList ') && _root != 'tools') return false;
  if (dir == null) return _roots.length == 1 || _claimed.putIfAbsent(screen, () => _root) == _root;
  final f = File('$dir/${screen.replaceAll(RegExp(r'[^\w ]'), '_')}');
  try {
    f.createSync(exclusive: true);
    f.writeAsStringSync(_root, flush: true);
    return true;
  } catch (_) {
    return f.existsSync() && f.readAsStringSync() == _root; // this walk's own page, met again after a restart
  }
}

/// What an earlier run of this walk already worked (CRAWL_RESUME: a file). A walk the graphics driver of a container ends goes on after
/// the item it died on: "T" is written before a tap, "O" when it goes on into the page that opened (tapped again, to reach
/// the page), "W" when that page is done.
final File? _resume = Platform.environment['CRAWL_RESUME'] == null ? null : File(Platform.environment['CRAWL_RESUME']!);
final Set<String> _before = () {
  final lines = _resume != null && _resume!.existsSync() ? _resume!.readAsLinesSync() : const <String>[];
  final opened = {for (final l in lines) if (l.startsWith('O ')) l.substring(2)}..removeAll({for (final l in lines) if (l.startsWith('W ')) l.substring(2)});
  return {for (final l in lines) if (l.startsWith('T ')) l.substring(2)}..removeAll(opened);
}();
void _note(String kind, String key) => _resume?.writeAsStringSync('$kind $key\n', mode: FileMode.append, flush: true);

final Map<String, String> _claimed = {};

String? _tooltipAround(Element e) {
  String? tip;
  var i = 0;
  e.visitAncestorElements((a) {
    final w = a.widget;
    if (w is Tooltip && (w.message ?? '').isNotEmpty) tip ??= w.message;
    if (w is Semantics && (w.properties.label ?? '').isNotEmpty) tip ??= w.properties.label;
    return tip == null && ++i < 14;
  });
  return tip;
}

/// The words of the row an item without words sits in (a switch, an icon button).
String _rowWords(Element e) {
  var out = '', i = 0;
  e.visitAncestorElements((a) {
    out = _textsIn(a, max: 1);
    return out.isEmpty && ++i < 40;
  });
  if (RegExp(r'^\d+ spots?\b').hasMatch(out)) out = 'spots'; // the plan's line counts them and says whether it is saved
  return out.isEmpty ? '' : '(by ${out.length > 40 ? out.substring(0, 40) : out})';
}

/// The key of the row button an item without words is ("packet-row-expand-9f3ac2d1"), when it names a thing by its id.
String? _rowButton(Element e) {
  String? k;
  var i = 0;
  e.visitAncestorElements((a) {
    if (a.widget.key case ValueKey<String>(:final value)) k = value;
    return k == null && ++i < 40;
  });
  return k != null && _idRow('$k~1') != null ? k : null;
}

/// The widgets around an item, to find it in the code.
String _in(Element e) {
  final out = <String>[];
  e.visitAncestorElements((a) {
    final n = '${a.widget.runtimeType}';
    if (!RegExp(r'^(_|Listener|Raw|Semantics|MouseRegion|Focus|Actions|Shortcuts|Padding|Default|Builder|Gesture|Ink|Material|Constrained|Center|Align|Icon|Decorated|Column|Row|Notification|Clip|Physical|Animated|Custom|Repaint|KeyedSubtree|Sized|Transform|Expanded|Merge|Exclude|Intrinsic|Tap|Tooltip|Container|Safe|Media|Automatic|Sliver|Stack|Positioned|Flex|Layout|Undo|Text)').hasMatch(n)) out.add(n);
    return out.length < 3;
  });
  return out.join(' < ');
}

String? _keyAround(Element e) {
  String? own(Widget w) => w.key is ValueKey<String> ? (w.key! as ValueKey<String>).value : null;
  var k = own(e.widget);
  var i = 0;
  if (k == null) {
    e.visitAncestorElements((a) {
      k = own(a.widget);
      return k == null && ++i < 14;
    });
  }
  return k;
}

/// A key within the item's own few widgets.
String? _own(Element e) {
  String? k;
  var i = 0;
  bool look(Element a) {
    final w = a.widget;
    if (w.key is ValueKey<String> && !(w is ListView || w is ScrollView)) k = (w.key! as ValueKey<String>).value;
    return k == null && ++i < 5;
  }

  if (look(e)) e.visitAncestorElements(look);
  return k;
}

String? _kindOf(Widget w) {
  if (w is Switch && w.onChanged != null) return 'switch';
  if (w is Checkbox && w.onChanged != null) return 'checkbox';
  if (w is InkResponse && (w.onTap != null)) return 'tap';
  if (w is GestureDetector && w.onTap != null) return 'tap';
  // The iPhone style buttons and their segments: they listen by themselves, with no GestureDetector or InkWell inside.
  if (w is CupertinoButton && w.onPressed != null) return 'tap';
  if (w is CupertinoActionSheetAction || w is CupertinoDialogAction && w.onPressed != null || w is CupertinoMenuItem && w.onPressed != null) return 'tap';
  if (w is StatefulWidget && w.runtimeType.toString().startsWith('_Segment<')) return 'tap';
  return null;
}

/// What else than a tap a widget answers: a long press, a swipe to either side.
List<String> _movesOf(Widget w) => [
      if (w is InkResponse && w.onLongPress != null || w is GestureDetector && w.onLongPress != null || w is CupertinoContextMenu) 'hold',
      if (w is Slidable && w.enabled) ...[if (w.endActionPane != null) 'swipe-left', if (w.startActionPane != null) 'swipe-right'],
    ];

/// Whether a finger at [at] reaches [box] or something in it. A row that slides aside is itself in no hit test, only its contents are.
bool _reaches(WidgetTester t, RenderBox box, Offset at) {
  final hit = HitTestResult();
  t.binding.hitTestInView(hit, at, t.view.viewId);
  for (final h in hit.path) {
    for (var o = h.target is RenderObject ? h.target as RenderObject : null; o != null; o = o.parent) {
      if (o == box) return true;
    }
  }
  return false;
}

/// What can be tapped now, top to bottom, on the page in front.
List<_Item> _items(WidgetTester t) {
  final out = <_Item>[];
  final counts = <String, int>{};
  final view = t.view.physicalSize / t.view.devicePixelRatio;
  final inLayers = _root == 'map:layers' && find.byKey(const Key('layers-done')).hitTestable().evaluate().isNotEmpty;
  for (final e in find.byWidgetPredicate((w) => _kindOf(w) != null).hitTestable().evaluate()) {
    final box = e.renderObject;
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
    final c = box.localToGlobal(box.size.center(Offset.zero));
    if (c.dx < 1 || c.dy < 1 || c.dx > view.width - 1 || c.dy > view.height - 1) continue;
    // Not the shell's own tab bar: every page has it, and it is walked as the roots.
    if ((e.findAncestorWidgetOfExactType<NavigationBar>() != null && e.findAncestorWidgetOfExactType<AdminTabs>() == null) || e.findAncestorWidgetOfExactType<NavigationRail>() != null) continue;
    // The map around the Layers panel is worked by the map's own walk.
    if (inLayers && e.findAncestorWidgetOfExactType<MapPanel>() == null) continue;
    final same = out.indexWhere((o) => (o.center - c).distance < 6);
    if (same >= 0) continue;
    if (e.findAncestorWidgetOfExactType<CupertinoNavigationBarBackButton>() != null || e.widget is CupertinoNavigationBarBackButton) continue;
    // The Network sections are roots of their own (tools:network:packets): the strip that switches them is worked with the first one.
    if (_root.split(':').length > 2 && !_root.endsWith(':live') && e.findAncestorWidgetOfExactType<AppBar>() != null && find.byType(NetworkSectionStrip).evaluate().isNotEmpty) continue;
    if (_root.startsWith('tools:planner:') && (_keyAround(e) ?? '').startsWith('planner-mode-')) continue; // each mode is a root of its own
    final tip = _tooltipAround(e);
    final text = _textsIn(e);
    final label = text.isNotEmpty ? text : (tip ?? _rowWords(e));
    final key = _keyAround(e) ?? '';
    // A page-sized gesture layer (dismiss the keyboard, the map itself) is not an item.
    if (text.isEmpty && tip == null && box.size.width > view.width * 0.95 && box.size.height > view.height * 0.4) continue;
    // The way back: every page has one, and the walk goes back by itself.
    if (text.isEmpty && c.dx < 60 && c.dy < 110 && tip == null) continue;
    if (tip == 'Back' || tip == 'Close') continue;
    // The words can change with a tap (the region's name on its button), a key does not.
    final base = _own(e) ?? (text.isEmpty && tip == null ? _rowButton(e) : null) ?? _norm('$key~${label.split(' | ').first}').replaceFirst(RegExp(r' \(#\)$'), ''); // "Filters (1)" is still "Filters"
    final n = counts[base] = (counts[base] ?? 0) + 1;
    out.add(_Item('$base~$n', _kindOf(e.widget)!, label, c, _in(e)));
  }
  // The long presses and swipes of a row, after everything that is tapped: each is one more item of the row, under the row's own id.
  final moves = <_Item>[];
  for (final e in find.byWidgetPredicate((w) => _movesOf(w).isNotEmpty).evaluate()) {
    final box = e.renderObject;
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
    if (box.size.height > view.height * 0.4) continue; // the map's own long press
    final c = box.localToGlobal(box.size.center(Offset.zero));
    if (c.dx < 1 || c.dy < 1 || c.dx > view.width - 1 || c.dy > view.height - 1) continue;
    if (!_reaches(t, box, c)) continue;
    final text = _textsIn(e), label = text.isNotEmpty ? text : (_tooltipAround(e) ?? _rowWords(e));
    final row = _own(e) ?? _norm(label.split(' | ').first);
    for (final kind in _movesOf(e.widget)) {
      if (moves.any((o) => o.kind == kind && (o.center - c).distance < 6)) continue;
      moves.add(_Item('$kind:$row~1', kind, label, c, _in(e)));
    }
  }
  out.sort((a, b) => a.center.dy == b.center.dy ? a.center.dx.compareTo(b.center.dx) : a.center.dy.compareTo(b.center.dy));
  return [...out, ...moves];
}

/// Does what [i] is there for: a tap, a long press or a swipe.
Future<void> _press(WidgetTester t, _Item i) async {
  switch (i.kind) {
    case 'hold':
      final finger = await t.startGesture(i.center);
      await pumpFor(t, const Duration(milliseconds: 1300)); // the iPhone's menu takes 0.8 s to grow out of the row
      await finger.up();
    case 'swipe-left' || 'swipe-right':
      await t.timedDragFrom(i.center, Offset(i.kind == 'swipe-left' ? -220 : 220, 0), const Duration(milliseconds: 300));
    default:
      await t.tapAt(i.center);
  }
}

/// A pull-down menu lies over the page without being a page: [_items] then has its rows, and a tap anywhere else only closes it.
Iterable<Element> _menu() => find.byWidgetPredicate((w) => w is CupertinoMenuItem || w is MenuItemButton).hitTestable().evaluate();

int _routeDepth(WidgetTester t) {
  var n = 0;
  for (final nav in t.stateList<NavigatorState>(find.byType(Navigator, skipOffstage: false))) {
    nav.popUntil((r) {
      if (!r.isFirst) n++;
      return true; // looks, does not pop
    });
  }
  return n;
}

/// A sheet's own words: "Cancel" at its top left is not its name.
String _heading(Element e) {
  final words = _textsIn(e, max: 4).split(' | ');
  return words.firstWhere((w) => !const {'Cancel', 'Done', 'Back', 'Close'}.contains(w), orElse: () => words.first);
}

/// The name of the page in front: the innermost app page widget that is on screen, and the title it shows.
String _screenName(WidgetTester t) {
  Element? front;
  for (final e in find.byWidgetPredicate(_isPage).evaluate()) {
    final r = ModalRoute.of(e);
    if (r != null && !r.isCurrent) continue;
    front ??= e;
    final depth = e.depth;
    final fr = ModalRoute.of(front);
    if (r != null && fr != null && r != fr && depth > front.depth) front = e;
  }
  String title = '';
  for (final e in find.byType(AppBar).hitTestable().evaluate()) {
    title = _textsIn(e, max: 1);
  }
  final sheet = find.byType(BottomSheet).evaluate();
  if (sheet.isNotEmpty) title = 'sheet: ${_heading(sheet.last)}';
  final dialog = find.byWidgetPredicate((w) => w is Dialog || w is AlertDialog).evaluate();
  if (dialog.isNotEmpty) title = 'dialog: ${_textsIn(dialog.last, max: 1)}';
  final ask = find.byWidgetPredicate((w) => w is CupertinoAlertDialog || w is CupertinoActionSheet).evaluate();
  if (ask.isNotEmpty) title = 'dialog: ${_textsIn(ask.last, max: 1)}';
  // The app's own sheets are no BottomSheet: named by their heading, so each is a page of its own and not "a sheet, seen already".
  if (title.isEmpty) {
    final own = find.byType(DraggableScrollableSheet).evaluate().where((e) => ModalRoute.of(e) is PopupRoute && (ModalRoute.of(e)?.isCurrent ?? false));
    if (own.isNotEmpty) title = 'sheet: ${_heading(own.last)}';
  }
  // A person, a repeater and a room have the same page with other buttons on it, and so have a channel, a direct message and a room.
  if (title.isEmpty) {
    title = switch (front?.widget) {
      ConversationScreen(:final convKey) => switch (convKey.split(':').first) { 'c' => 'channel', 'd' => 'direct message', _ => 'room' },
      ContactProfileScreen() => [for (final e in find.byType(Text).evaluate()) RegExp(r'^(\w[\w ]*) · ').firstMatch((e.widget as Text).data ?? '')?.group(1)].nonNulls.firstOrNull ?? '',
      _ => '',
    };
  }
  // A page without a widget of its own to name it (New Chat, the packet filters): its top line. All of them used to be one page, "Shell".
  if (front == null && title.isEmpty) {
    final box = [
      for (final e in find.byType(Text).hitTestable().evaluate())
        if (((e.widget as Text).data ?? '').trim().isNotEmpty) (((e.renderObject! as RenderBox).localToGlobal(Offset.zero)).dy, (e.widget as Text).data!.trim()),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    title = box.isEmpty ? '' : box.first.$2;
  }
  return _norm('${front?.widget.runtimeType ?? 'Shell'} $title');
}

/// Everything on screen that a tap could change: words, switches, selections, scroll positions.
String _face(WidgetTester t) {
  final b = StringBuffer();
  for (final e in find.byWidgetPredicate((w) => w is Text || w is Switch || w is Checkbox || w is Icon || w is EditableText || w is SegmentedButton || w is RawChip || w is AnimatedContainer || w is LinearProgressIndicator).evaluate()) {
    final w = e.widget;
    b.write(switch (w) {
      Text() => '${w.data ?? w.textSpan?.toPlainText()}/${w.style?.color?.toARGB32()}',
      Switch() => 'S${w.value}',
      Checkbox() => 'C${w.value}',
      Icon() => 'I${w.icon?.codePoint}/${w.color?.toARGB32()}',
      EditableText() => 'E${w.controller.text}${w.focusNode.hasFocus}',
      SegmentedButton() => 'G${(w as dynamic).selected}',
      RawChip() => 'R${w.selected}',
      _ => '${w.runtimeType}',
    });
    b.write(';');
  }
  for (final s in t.stateList<ScrollableState>(find.byType(Scrollable))) {
    b.write('@${s.position.hasPixels ? s.position.pixels.round() : 0}');
  }
  return b.toString();
}

Future<int> _pixels(WidgetTester t) async {
  final v = t.binding.renderViews.first;
  // ignore: invalid_use_of_protected_member
  final layer = v.layer;
  if (layer is! OffsetLayer) return 0;
  final img = await layer.toImage(v.paintBounds, pixelRatio: 0.5);
  final d = await img.toByteData();
  img.dispose();
  return d == null ? 0 : Object.hashAll(d.buffer.asUint32List());
}

class _Todo {
  final _Item item;
  final double scroll;
  final List<String> before; // taps on the same page that brought this item up
  _Todo(this.item, this.scroll, this.before);
}

/// Notes the links that would open the phone's browser or mail, so the app under test stays in front.
class _Links extends UrlLauncherPlatform {
  final List<String> opened;
  _Links(this.opened);
  @override
  get linkDelegate => null;
  @override
  Future<bool> canLaunch(String url) async => true;
  @override
  Future<bool> supportsMode(PreferredLaunchMode mode) async => true;
  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add('launch $url');
    return true;
  }
}

class _Crawler {
  final WidgetTester t;
  final Future<void> Function() home;
  final List<Object> errors;
  final List<String> outside;
  final DateTime end;
  _Crawler(this.t, this.home, this.errors, this.outside, this.end);
  final seen = <String>{};
  int taps = 0, shots = 0;

  ScrollPosition? _list() {
    final l = t
        .stateList<ScrollableState>(find.byType(Scrollable).hitTestable())
        .where((s) => s.axisDirection == AxisDirection.down && s.position.hasContentDimensions && s.position.maxScrollExtent > 0)
        .toList();
    return l.isEmpty ? null : l.last.position;
  }

  /// Every word the list read on its way down, for the count of the page.
  final _read = <String>{};

  Future<List<_Todo>> _list2(List<String> before) async {
    final out = <_Todo>[];
    final ids = <String>{};
    final rows = <String, int>{};
    void take(double at) {
      _read.addAll(_words());
      for (final i in _items(t)) {
        if (!ids.add(i.id)) continue;
        // Rows of one list are one item: two are enough.
        final row = _rowOf(i.id);
        if ((rows[row] = (rows[row] ?? 0) + 1) <= 2) out.add(_Todo(i, at, before));
      }
    }

    take(_list()?.pixels ?? 0);
    final p = _list();
    if (p != null) {
      for (var n = 0; n < 12 && p.hasPixels && p.pixels < p.maxScrollExtent - 1; n++) {
        final was = p.pixels;
        p.jumpTo((was + p.viewportDimension * 0.7).clamp(0, p.maxScrollExtent));
        await pumpFor(t, const Duration(milliseconds: 250));
        if (_list() != p || !p.hasPixels || (p.pixels - was).abs() < 1) break;
        take(p.pixels);
      }
      if (_list() == p && p.hasPixels) p.jumpTo(0);
      await pumpFor(t, const Duration(milliseconds: 200));
    }
    return out;
  }

  /// Another row of the same kind as [id], now on screen.
  _Item? _alike(String id) {
    final kind = _idRow(id);
    return kind == null ? null : _items(t).where((x) => _idRow(x.id) == kind).firstOrNull;
  }

  Future<_Item?> _find(String id, double scroll, {int seconds = 8}) async {
    _Item? hit() => _items(t).where((i) => i.id == id).firstOrNull;
    var i = hit();
    if (i != null) return i;
    // The list is asked for again after every wait: a page can drop it meanwhile (a log cleared a moment ago).
    var p = _list();
    // On a map another pin has come to lie over that one: any pin is the same control.
    if (p == null || !p.hasPixels) return _alike(id);
    p.jumpTo(scroll.clamp(0, p.maxScrollExtent));
    await pumpFor(t, const Duration(milliseconds: 250));
    i = hit();
    // A live list has moved on and that packet is gone: the row now in its place is the same control.
    i ??= _alike(id);
    // The list grew or shrank since: look through it. A list that loads more at its end (packets) has no end: 40 steps or [seconds].
    final since = Stopwatch()..start();
    for (var at = 0.0, n = 0; n < 40 && since.elapsed.inSeconds < seconds && i == null && (p = _list()) != null && p!.hasPixels; at += p.viewportDimension * 0.6, n++) {
      p.jumpTo(at.clamp(0, p.maxScrollExtent));
      if (at >= p.maxScrollExtent || p.viewportDimension < 1) at = double.infinity;
      await pumpFor(t, const Duration(milliseconds: 150));
      i = hit();
      if (at.isInfinite) break;
    }
    return i;
  }

  Future<bool> _step(String id, double scroll, {bool wait = false, int seconds = 8}) async {
    var i = await _find(id, scroll, seconds: seconds);
    // On the way back in a page may still wait for its list.
    for (var n = 0; wait && i == null && n < 4; n++) {
      await pumpFor(t, const Duration(milliseconds: 700));
      i = await _find(id, scroll);
    }
    if (i == null) return false;
    await _press(t, i);
    await pumpFor(t, const Duration(milliseconds: 900));
    // A page without a name yet is still on its way in.
    for (var n = 0; n < 6 && _screenName(t) == 'Shell '; n++) {
      await pumpFor(t, const Duration(milliseconds: 500));
    }
    return true;
  }

  /// Items not found again, one after the other: after three, each further one gets seconds instead of a minute.
  int _lostRun = 0;

  /// The page kept what an earlier tap chose (a mode, a filter) and the item went with it: the way back, then the other choices again.
  Future<_Item?> _undo(List<(String, double)> changers, _Todo x, List<(String, double)> path) async {
    final screen = _screenName(t);
    // The way back closes the Layers panel itself.
    for (var n = 0; n < 2 && _root != 'map:layers'; n++) {
      await t.binding.handlePopRoute();
      await pumpFor(t, const Duration(milliseconds: 500));
      if (_screenName(t) != screen) break;
      final i = await _find(x.item.id, x.scroll, seconds: _lostRun < 3 ? 8 : 2);
      if (i != null) return i;
    }
    // The way back left the page: in again, and through its choices.
    if (_screenName(t) != screen && (!await _go(path) || _screenName(t) != screen)) return null;
    final since = Stopwatch()..start(); // one lost item must not hold up the walk
    for (final (id, at) in changers.take(16).toList()) {
      if (since.elapsed.inSeconds > (_lostRun < 3 ? 45 : 10)) return null;
      if (!await _step(id, at, seconds: 2) || _screenName(t) != screen) continue;
      for (var n = 0; n < 5 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty; n++) {
        await pumpFor(t, const Duration(seconds: 1)); // its list is on the way
      }
      final i = await _find(x.item.id, x.scroll, seconds: 2);
      if (i == null) continue;
      // The choice that brought it back brings back its neighbours too.
      changers.remove((id, at));
      changers.insert(0, (id, at));
      return i;
    }
    return null;
  }

  /// Panels that lie on a page (the map's legend) have a Close button and stay open.
  Future<void> _closePanels() async {
    for (var n = 0; n < 3; n++) {
      final f = find.byTooltip('Close').hitTestable();
      if (f.evaluate().isEmpty) return;
      await t.tap(f.first);
      await pumpFor(t, const Duration(milliseconds: 500));
    }
  }

  /// Back to the page at [path] from anywhere.
  Future<bool> _go(List<(String, double)> path) async {
    await popToRoots(t);
    if (_menu().isNotEmpty) MenuController.maybeOf(_menu().first)?.close();
    await home();
    if (_root != 'map:layers') await _closePanels();
    for (final (id, at) in path) {
      final from = _screenName(t);
      // Below zero: a choice made on the way, which the page may no longer need or have.
      if (at < 0) {
        await _step(id, 0, seconds: 3);
        if (_screenName(t) == from) continue;
        lost = '$id left $from';
        return false;
      }
      if (!await _step(id, at, wait: true)) {
        lost = 'no $id on $from';
        if (_lostShots++ < 5) await shot(t, 'crawl-${_root.replaceAll(':', '-')}-lost-${(++shots).toString().padLeft(3, '0')}');
        return false;
      }
      // The first tap may only have closed something: a row slid aside, a menu.
      if (_screenName(t) == from) await _step(id, at);
    }
    lost = 'on ${_screenName(t)}';
    return true;
  }

  int _lostShots = 0;

  /// Why the last way back did not end where it should.
  String lost = '';

  Future<void> walk(List<(String, double)> path, List<String> trail, int depth) async {
    final screen = _screenName(t);
    if (!seen.add(screen)) return;
    if (find.byType(CircularProgressIndicator).evaluate().isNotEmpty) await pumpFor(t, const Duration(seconds: 3));
    await shot(t, 'crawl-${_root.replaceAll(':', '-')}-${(++shots).toString().padLeft(3, '0')}');
    _say('PAGE ${jsonEncode({'root': _root, 'screen': screen, 'path': trail, 'shot': shots, 'words': _words()})}');
    _read.clear();
    final todo = await _list2(const []);
    if (_root == 'setup' && screen.startsWith('SetupScreen')) {
      // Done and "Not now" leave this page for good: the rest first, and of the two only Done ("Not now" starts every other walk).
      todo.removeWhere((x) => x.item.label == 'Not now');
      final last = todo.where((x) => x.item.label == 'Done').toList();
      todo.removeWhere(last.contains);
      todo.addAll(last);
    }
    // What the walk sends pushes the messages out of sight: they are pressed and held first.
    if (screen.startsWith('ConversationScreen')) {
      final held = todo.where((x) => x.item.kind == 'hold').toList();
      todo.removeWhere(held.contains);
      todo.insertAll(0, held);
    }
    // This map keeps its filter: the pins first, and "All" last.
    if (screen.startsWith('ContactsMapScreen')) {
      int order(_Todo x) => x.item.id.startsWith('contacts-map-pin') ? 0 : x.item.label.startsWith('All') ? 2 : 1;
      final sorted = [for (var o = 0; o < 3; o++) ...todo.where((x) => order(x) == o)];
      todo.setAll(0, sorted);
    }
    // How much there is on the page as it opens, top to bottom.
    _say('COUNT ${jsonEncode({'root': _root, 'screen': screen, 'path': trail, 'controls': todo.length, 'words': _read.join(' ').split(RegExp(r'\s+')).length})}');
    final known = {for (final x in todo) x.item.id};
    final home0 = _routeDepth(t);
    final changers = <(String, double)>[]; // what changed this page so far, to put it back
    for (var n = 0; n < todo.length; n++) {
      if (!DateTime.now().isBefore(end)) {
        for (final x in todo.skip(n)) {
          _say('ITEM ${jsonEncode({'root': _root, 'screen': screen, 'path': trail, 'kind': x.item.kind, 'label': x.item.label, 'id': x.item.id, 'in': x.item.around, 'result': 'unworked', 'detail': 'no time left'})}');
        }
        return;
      }
      try {
        await _work(todo[n], todo, known, changers, home0, screen, path, trail, depth);
        trippedRun = 0;
      } catch (e) {
        trippedRun++;
        // One item that trips the walk does not end it.
        _say('ITEM ${jsonEncode({'root': _root, 'screen': screen, 'path': trail, 'kind': todo[n].item.kind, 'label': todo[n].item.label, 'id': todo[n].item.id, 'in': todo[n].item.around, 'result': 'tripped', 'detail': '$e'.split('\n').first})}');
        if (trippedRun >= 3) return; // nothing works any more: [broken]
        try {
          await _go(path);
        } catch (_) {}
      }
    }
  }

  /// Items that tripped the walk one after the other.
  int trippedRun = 0;
  bool get broken => trippedRun >= 3 || taps == 0 && seen.isEmpty;

  Future<void> _work(_Todo x, List<_Todo> todo, Set<String> known, List<(String, double)> changers, int home0, String screen, List<(String, double)> path, List<String> trail, int depth) async {
    {
      final where = {'root': _root, 'screen': screen, 'path': trail, 'kind': x.item.kind, 'label': x.item.label, 'id': x.item.id, 'in': x.item.around};
      final words = x.item.label.split(' | ').first, idWords = x.item.id.split('~').first.replaceAll('-', ' ');
      if ((_never.hasMatch(words) || _never.hasMatch(idWords) || (_root == 'drive' && words.startsWith('Stop'))) && !(_lateOn && _opens.hasMatch(words))) {
        if (_lateOn) {
          later.add(_Late(_root, screen, x, path, trail, changers, true));
          return;
        }
        _say('ITEM ${jsonEncode({...where, 'result': 'skipped', 'detail': 'would end the walk'})}');
        return;
      }
      final key = '$screen|${x.item.id}';
      if (_before.contains(key) || _pressed.contains(key)) return;
      final panel = _maps.hasMatch(_root) && _panels.hasMatch(x.item.id);
      if (panel && (_panelDone[x.item.id] ?? _root) != _root) return;
      // A menu left open lies over the page. Its own rows are pressed in it, and each of them closes it.
      if (_menu().isNotEmpty && !_items(t).any((y) => y.id == x.item.id && x.before.isNotEmpty)) {
        MenuController.maybeOf(_menu().first)?.close();
        await pumpFor(t, const Duration(milliseconds: 600));
      }
      var i = await _find(x.item.id, x.scroll, seconds: _lostRun < 3 ? 8 : 2);
      if (i == null || _screenName(t) != screen) {
        var ok = await _go(path);
        for (final b in x.before) {
          if (ok) await _step(b, 0, seconds: 3);
        }
        i = ok ? await _find(x.item.id, x.scroll, seconds: _lostRun < 3 ? 8 : 2) ?? await _undo(changers, x, path) : null;
      }
      _lostRun = i == null ? _lostRun + 1 : 0;
      if (i == null && _lateOn) {
        later.add(_Late(_root, screen, x, path, trail, changers, false));
        return;
      }
      if (i == null) {
        _say('ITEM ${jsonEncode({...where, 'result': 'unreached', 'detail': 'not there again: $lost'})}');
        return;
      }
      errors.clear();
      outside.clear();
      final inside = find.byKey(const Key('in-place-back')).hitTestable().evaluate().isNotEmpty;
      final face = _face(t), px = await _pixels(t), depth0 = _routeDepth(t), name0 = _screenName(t), tab0 = ShellController.active?.tab;
      taps++;
      if (panel) _panelDone[x.item.id] ??= _root;
      _note('T', key);
      await _press(t, i);
      await pumpFor(t, const Duration(milliseconds: 1100));
      final away = ShellController.active?.tab != tab0;
      final name1 = _screenName(t), depth1 = _routeDepth(t);
      final moved = away || name1 != name0 || depth1 != depth0;
      final changed = moved || _face(t) != face;
      final painted = changed || await _pixels(t) != px;
      final err = [...errors.map((e) => '$e'.split('\n').first)];
      final result = err.isNotEmpty
          ? 'error'
          : outside.isNotEmpty
              ? 'outside'
              : moved
                  ? 'opened'
                  : changed
                      ? 'changed'
                      : painted
                          ? 'painted'
                          : 'nothing';
      _say('ITEM ${jsonEncode({...where, 'result': result, 'detail': err.isNotEmpty ? err.join(' / ') : outside.isNotEmpty ? outside.join(' ') : moved ? '${away ? '${ShellController.active?.tab.name} tab: ' : ''}$name1' : ''})}');
      if (moved) {
        if (!away && depth < 5 && !seen.contains(name1) && _claim(name1)) {
          _note('O', key);
          await walk([...path, for (final b in x.before) (b, -1.0), (x.item.id, x.scroll)], [...trail, x.item.label.split(' | ').first], depth + 1);
          _note('W', key);
        }
        await _go(path);
        return;
      }
      if (changed) {
        changers.add((x.item.id, x.scroll));
      } else {
        // The choice that was already made (the first tab): the way back once another one is picked, so it is tried first.
        changers.insert(0, (x.item.id, x.scroll));
      }
      if (x.item.kind == 'switch' || (changed && x.item.around.startsWith('AppSwitchTile'))) {
        // Off and on again: both ways work, and the page is as it was.
        final again = await _find(x.item.id, x.scroll);
        if (again != null) {
          await t.tapAt(again.center);
          await pumpFor(t, const Duration(milliseconds: 600));
        }
      }
      if (changed && !inside && find.byKey(const Key('in-place-back')).hitTestable().evaluate().isNotEmpty) {
        // An Analytics or Tools page opened in place: a page of its own, though the route is the same.
        await pumpFor(t, const Duration(seconds: 3));
        await shot(t, 'crawl-${_root.replaceAll(':', '-')}-${(++shots).toString().padLeft(3, '0')}');
        _say('PAGE ${jsonEncode({'root': _root, 'screen': '$screen: ${x.item.label.split(' | ').first}', 'path': trail, 'shot': shots, 'words': _words()})}');
      }
      if (changed && _routeDepth(t) == home0) {
        // A tab or a choice can bring up new rows on the same page.
        for (final y in await _list2([...x.before.take(2), x.item.id])) {
          if (known.length < 160 && known.add(y.item.id)) todo.add(y);
        }
      }
    }
  }

  /// What waited for the end: [_Late].
  final later = <_Late>[];

  Future<void> workLate(Future<void> Function() ready) async {
    final own = later.where((l) => l.root == _root).toList()..sort((a, b) => a.order.compareTo(b.order));
    later.clear();
    for (final l in own) {
      final where = {'root': l.root, 'screen': l.screen, 'path': l.trail, 'kind': l.x.item.kind, 'label': l.x.item.label, 'id': l.x.item.id, 'in': l.x.item.around, 'late': true};
      try {
        await ready();
        var ok = false;
        _Item? i;
        // A switch on the way opens its sheet only when it goes off, and a panel may be open already: the second time round it is the
        // other way about.
        for (var n = 0; n < 2 && i == null; n++) {
          ok = await _go(l.path);
          for (final b in l.x.before) {
            if (ok) await _step(b, 0, seconds: 3);
          }
          i = ok ? await _find(l.x.item.id, l.x.scroll, seconds: n == 0 ? 8 : 3) : null;
        }
        for (var n = 0; ok && i == null && n < 1; n++) {
          await pumpFor(t, const Duration(seconds: 1));
          i = await _find(l.x.item.id, l.x.scroll);
        }
        if (ok && i == null) i = await _undo(l.changers, l.x, l.path);
        if (i == null) {
          _say('ITEM ${jsonEncode({...where, 'result': 'unreached', 'detail': 'not there again: $lost'})}');
          continue;
        }
        errors.clear();
        outside.clear();
        final face = _face(t), name0 = _screenName(t);
        final said = <String>[];
        taps++;
        await _press(t, i);
        await pumpFor(t, const Duration(milliseconds: 1200));
        final opened = _screenName(t);
        // Its question, answered yes; a word to type is typed.
        var last = name0;
        for (var n = 0; l.ask && n < 3 && _screenName(t) != name0 && _screenName(t) != last; n++) {
          last = _screenName(t);
          await shot(t, 'crawl-${_root.replaceAll(':', '-')}-ask-${(++shots).toString().padLeft(3, '0')}');
          said.addAll(_words().take(12));
          final typed = find.byType(EditableText).hitTestable();
          if (typed.evaluate().isNotEmpty) {
            // Every text, not _words(): a field's label takes no taps.
            final word = RegExp(r'Type (\w+) to confirm').firstMatch([for (final e in find.byType(Text).evaluate()) (e.widget as Text).data ?? ''].join('\n'))?.group(1);
            if (word != null) {
              await t.enterText(typed.first, word);
              FocusManager.instance.primaryFocus?.unfocus();
              await pumpFor(t, const Duration(milliseconds: 900));
            }
          }
          final yes = _items(t).where((y) => _yes.hasMatch(y.label)).lastOrNull;
          if (yes == null) break;
          said.add('PRESSED ${yes.label}');
          await t.tapAt(yes.center);
          await pumpFor(t, const Duration(milliseconds: 2500));
        }
        final err = [...errors.map((e) => '$e'.split('\n').first)];
        final changed = _screenName(t) != name0 || _face(t) != face;
        await shot(t, 'crawl-${_root.replaceAll(':', '-')}-late-${(++shots).toString().padLeft(3, '0')}');
        _say('ITEM ${jsonEncode({...where, 'result': err.isNotEmpty ? 'error' : said.any((w) => w.startsWith('PRESSED')) ? 'done' : outside.isNotEmpty ? 'outside' : opened != name0 ? 'opened' : changed ? 'changed' : 'nothing', 'detail': err.isNotEmpty ? err.join(' / ') : [if (opened != name0) opened, ...outside, ...said].join(' | '), 'after': _words().take(14).toList()})}');
      } catch (e) {
        _say('ITEM ${jsonEncode({...where, 'result': 'tripped', 'detail': '$e'.split('\n').first})}');
      }
    }
  }

  List<String> _words() {
    final out = <String>{};
    for (final e in find.byType(Text).hitTestable().evaluate()) {
      final w = e.widget as Text;
      final s = (w.data ?? w.textSpan?.toPlainText() ?? '').trim();
      if (s.isNotEmpty) out.add(s);
    }
    return out.toList();
  }
}

/// The app's own tabs: a bar on a phone, a rail on a tablet.
final _shellBar = find.byWidgetPredicate((w) => w.key == const Key('shell-tabs') || w.key == const Key('shell-rail'));

void main() {
  // A page that opens under a finger still down cancels that finger. The test binding takes this for a touch from outside and drops it, and
  // the row under it answers nothing any more: long presses need it let through.
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().shouldPropagateDevicePointerEvents = true;

  testWidgets('crawl ${_roots.join(' ')}', (t) async {
    final errors = <Object>[];
    // One failed read is reported again each time a page that shows it is drawn, because the page and the walk have separate zones.
    final noted = Set<Object>.identity();
    void note(Object e, StackTrace? st) {
      if (!noted.add(e)) return;
      if (isBenignError(e, st)) return _say('ERR harmless ${'$e'.split('\n').first}');
      errors.add(e);
      _say('ERR ${e.runtimeType} ${'$e'.split('\n').take(4).join(' / ')}\n${'${st ?? ''}'.split('\n').take(14).join('\n')}');
    }

    // Set before the app starts, so that the app's own filter for harmless errors lies over it.
    if (Platform.environment['CRAWL_LOOK'] == 'ios') debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final text = double.tryParse(Platform.environment['CRAWL_TEXT'] ?? const String.fromEnvironment('CRAWL_TEXT'));
    if (text != null) t.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    if ((Platform.environment['CRAWL_DARK'] ?? const String.fromEnvironment('CRAWL_DARK')) == '1') t.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
    final prev = FlutterError.onError;
    FlutterError.onError = (d) {
      note(d.exception, d.stack);
      // Which widget did not fit, and the line that made it.
      if ('${d.exception}'.contains('overflowed')) _say('ERR where ${d.toString().split('\n').where((l) => l.contains('.dart:') || l.contains('creator:')).take(4).join(' | ')}');
    };
    // An error nobody awaits (a request cancelled when its page closes) ends a test at once. The app runs on after it, and so does
    // the walk: it has its own zone, which notes the error against what was tapped.
    final done = Completer<(Object, StackTrace)?>();
    runZonedGuarded(() async {
      try {
        await _crawl(t, errors);
        done.complete();
      } catch (e, st) {
        done.complete((e, st));
      }
    }, note);
    final failed = await done.future;
    debugDefaultTargetPlatformOverride = null;
    FlutterError.onError = prev; // else the test framework reports that instead of the reason
    if (failed != null) Error.throwWithStackTrace(failed.$1, failed.$2);
  }, timeout: Timeout(Duration(minutes: _minutes * _roots.length + (_lateOn ? 60 : 10))));
}

Future<void> _crawl(WidgetTester t, List<Object> errors) async {
  final refused = <String>[], outside = <String>[];
  HttpOverrides.global = ReadOnlyHttp(refused);
  UrlLauncherPlatform.instance = _Links(outside);
  // Back on a tab closes the app on Android and on a desktop, and with it the walk: that one call goes nowhere.
  final messenger = t.binding.defaultBinaryMessenger, platform = SystemChannels.platform;
  messenger.setMockMessageHandler(platform.name, (m) async {
    if (platform.codec.decodeMethodCall(m).method == 'SystemNavigator.pop') return platform.codec.encodeSuccessEnvelope(null);
    return messenger.delegate.send(platform.name, m);
  });
  // The phone's own Settings would cover the app, and the walk stands still behind it: noted as opened, nothing else.
  for (final name in ['flutter.baseflow.com/geolocator_apple', 'flutter.baseflow.com/geolocator_android', 'app.meshsonar/alerts']) {
    messenger.setMockMessageHandler(name, (m) async {
      const codec = StandardMethodCodec();
      final call = codec.decodeMethodCall(m);
      if (!RegExp(r'^open\w*Settings$').hasMatch(call.method)) return messenger.delegate.send(name, m);
      outside.add('phone settings: ${call.method}');
      return codec.encodeSuccessEnvelope(true);
    });
  }
  for (final c in ['dev.fluttercommunity.plus/share']) {
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(c), (m) async {
      outside.add('${m.method} ${m.arguments}');
      return m.method.startsWith('share') ? '' : true; // the share plugin answers in words
    });
  }
  await app.main();
  // A cold simulator needs a minute or two for its first page: the intro, or the tabs when the app was set up before. Each intro page
  // comes when it comes, so whichever is up is answered until the tabs are there.
  final tabs = _shellBar;
  final since = Stopwatch()..start();
  while (tabs.evaluate().isEmpty && since.elapsed < const Duration(minutes: 5)) {
    for (final f in [find.text('Skip'), find.byKey(const Key('onboarding-look-around')), find.byKey(const Key('setup-later')), find.text('Not now')]) {
      if (f.hitTestable().evaluate().isNotEmpty) await t.tap(f.hitTestable().first);
    }
    await pumpFor(t, const Duration(seconds: 1));
  }
  if (tabs.evaluate().isEmpty) {
    final words = [for (final e in find.byType(Text).evaluate()) (e.widget as Text).data ?? ''].take(30).join(' | ');
    fail('No tabs after 5 minutes. On screen: $words. Errors: ${errors.take(3).join(' / ')}');
  }
  await pumpFor(t, const Duration(seconds: 1));
  final state = AppScope.of(t.element(_shellBar));
  if (await state.connectSimulator()) {
    await pumpFor(t, const Duration(seconds: 3));
    // The first-time set-up page comes up over the tabs once a radio is there; CRAWL_ROOT=setup works that page.
    if (_root != 'setup' && await waitFor(t, find.text('Not now'), timeout: const Duration(seconds: 6))) {
      await t.tap(find.text('Not now').first);
      await pumpFor(t, const Duration(seconds: 1));
    }
    await closeAntennaSheet(t);
    // A chat without a message has nothing to press and hold: one comes in on a channel and one from a person.
    final radio = (state.services.simulatorScanner as SimulatedRadioScanner).lastTransport;
    if (_root != 'setup') {
      radio?.injectChannelMessage(0, 'Maya', 'Net check-in at 8, anyone near the bridge?');
      radio?.injectDirectMessage('Ann KE8ANN', 'Yes! Up there by 10. Bring the long antenna.');
    }
    if (_root != 'setup') await pumpFor(t, const Duration(seconds: 12)); // some traffic, so lists have rows
  }
  /// A radio is there, no question lies over the tabs: what a late tap may have taken away comes back.
  Future<void> ready({bool meshSonar = false}) async {
    await popToRoots(t);
    for (final k in ['onboarding-look-around', 'setup-later']) {
      final f = find.byKey(Key(k)).hitTestable();
      if (find.text('Skip').hitTestable().evaluate().isNotEmpty) await t.tap(find.text('Skip').hitTestable().first);
      await pumpFor(t, const Duration(milliseconds: 300));
      if (f.evaluate().isNotEmpty) await t.tap(f.first);
      await pumpFor(t, const Duration(milliseconds: 300));
    }
    if (ReadOnlyHttp.madeUpAccount && !state.hasKey) await state.requestKey(name: 'Test driver'); // a removed key never comes back by itself
    if (!state.connected) {
      await state.connectSimulator(meshSonar: meshSonar);
      await pumpFor(t, const Duration(seconds: 3));
      if (find.text('Not now').hitTestable().evaluate().isNotEmpty) await t.tap(find.text('Not now').hitTestable().first);
      await closeAntennaSheet(t, wait: const Duration(seconds: 2));
    }
  }

  _say('CRAWL_AREAS ${_roots.join(',')}');
  for (final root in _roots) {
    _root = root;
    final parts = (const {'msradio': 'settings:radio', 'account': 'settings:driver', 'drive': 'map', 'admin': 'tools', 'admin:guest': 'tools', 'admin:room': 'tools'}[root] ?? root).split(':');
    if (root == 'msradio') {
      await popToRoots(t);
      await state.disconnect();
      await ready(meshSonar: true);
    }
    if (root == 'account') {
      ReadOnlyHttp.madeUpAccount = true;
      await state.ensureKey();
      await pumpFor(t, const Duration(seconds: 2));
    }
    if (root == 'drive') {
      await popToRoots(t);
      await ready();
      if (state.needsAntennaSetup) await state.saveAntennaProfile(AntennaProfile.unknown(updatedAt: DateTime.now().toUtc()));
      await state.startDrive();
      await pumpFor(t, const Duration(seconds: 20)); // some pings
      _say('DRIVE recording: ${state.driving}');
    }
    final tab = '${parts.first[0].toUpperCase()}${parts.first.substring(1)}';
    var started = false;
    Future<void> home() async {
      if (_root == 'setup') return;
      // A set-up question may still be over the tabs, and no way back closes it: answer it "later".
      for (var n = 0; n < 4 && _shellBar.hitTestable().evaluate().isEmpty; n++) {
        await closeAntennaSheet(t, wait: const Duration(seconds: 1));
        final later = find.text('Not now').hitTestable();
        if (later.evaluate().isNotEmpty) await t.tap(later.first);
        await pumpFor(t, const Duration(seconds: 2));
        if (_shellBar.hitTestable().evaluate().isEmpty) await popToRoots(t);
      }
      await openShellTab(t, tab);
      if (find.byTooltip('Back').hitTestable().evaluate().isNotEmpty) await openShellTab(t, tab);
      // Contacts keeps the list it was left on: the walk starts on its first one.
      final people = find.byKey(const Key('segment-contacts')).hitTestable();
      if (_root == 'contacts' && people.evaluate().isNotEmpty) {
        await t.tap(people);
        await pumpFor(t, const Duration(milliseconds: 500));
      }
      if (_root.startsWith('admin')) {
        // Each way back starts at a fresh login: what a tap before it changed on the repeater is undone with it.
        final rig = await makeRig(room: _root == 'admin:room', gateByFirmware: true);
        await rig.controller.login(_root == 'admin:guest' ? 'guest' : 'secret');
        unawaited(Navigator.of(t.element(find.byKey(const Key('tools-list')))).push(MaterialPageRoute<void>(
            builder: (_) => RepeaterDashboardScreen(controller: rig.controller, keyHex: rig.rep.keyHex, routeLine: 'Direct', resetRoute: () async {}))));
        await pumpFor(t, const Duration(milliseconds: 1500));
      } else if (_root == 'map:layers') {
        if (find.byKey(const Key('layers-done')).hitTestable().evaluate().isEmpty) {
          // Another panel (a tapped repeater, the legend) may lie over the button.
          for (var n = 0; n < 3 && find.byTooltip('Close').hitTestable().evaluate().isNotEmpty; n++) {
            await t.tap(find.byTooltip('Close').hitTestable().first);
            await pumpFor(t, const Duration(milliseconds: 500));
          }
          final open = find.byKey(const Key('drive-map-layers')).hitTestable();
          if (open.evaluate().isNotEmpty) await t.tap(open);
        }
        await pumpFor(t, const Duration(milliseconds: 900));
      } else if (parts.length > 1) {
        final list = find.byKey(Key(parts.first == 'tools' ? 'tools-list' : 'settings-list'));
        for (var n = 0; n < 3 && list.hitTestable().evaluate().isEmpty; n++) {
          final back = find.byWidgetPredicate((w) => w is Tooltip && (w.message ?? '') == 'Back to Tools').hitTestable();
          back.evaluate().isEmpty ? await t.binding.handlePopRoute() : await t.tap(back.first);
          await pumpFor(t, const Duration(milliseconds: 900));
          await openShellTab(t, tab);
        }
        final row = find.byKey(Key(parts.first == 'tools' ? 'tools-${parts[1]}' : 'section-nav-${parts[1]}'));
        await scrollToFind(t, row, find.byKey(Key(parts.first == 'tools' ? 'tools-list' : 'settings-list')));
        await t.tap(row);
        await pumpFor(t, const Duration(milliseconds: 1500));
        if (parts.length > 2 && parts[1] == 'planner') {
          final mode = find.byKey(Key('planner-mode-${parts[2]}'));
          // The modes are out of sight while one of them is open, and that is this one.
          if (await waitFor(t, mode, timeout: Duration(seconds: started ? 3 : 10))) {
            await t.ensureVisible(mode);
            await t.tap(mode);
            await pumpFor(t, const Duration(milliseconds: 1500));
          }
          started = true;
        } else if (parts.length > 2) {
          final strip = find.descendant(of: find.byType(NetworkSectionStrip), matching: find.text(NetworkSection.byName(parts[2])!.label), skipOffstage: false);
          // A phone with no position starts on All regions, which has no live map, packets or nodes: pick one.
          if (!await waitFor(t, strip, timeout: const Duration(seconds: 8))) {
            ShellController.active!.openNetwork(NetworkRequest.section(NetworkSection.byName(parts[2])!, region: 'cmh'));
            await waitFor(t, strip);
          }
          await t.ensureVisible(strip);
          await pumpFor(t, const Duration(milliseconds: 300));
          await t.tap(strip);
          await pumpFor(t, const Duration(milliseconds: 1500));
          // A page that opened inside the section (an Analytics page, a channel) stays open: back to the section's list.
          final header = find.byKey(const Key('in-place-back')).hitTestable();
          final list = header.evaluate().isNotEmpty ? header : find.byKey(const Key('channel-back')).hitTestable();
          if (list.evaluate().isNotEmpty) {
            await t.tap(list.first);
            await pumpFor(t, const Duration(milliseconds: 800));
          }
        }
      }
    }

    final c = _Crawler(t, home, errors, outside, DateTime.now().add(Duration(minutes: _minutes)));
    try {
      await home();
      await c.walk(const [], [_root], 0);
      if (_lateOn && !c.broken) await c.workLate(() => ready(meshSonar: root == 'msradio'));
    } catch (e, st) {
      _say('CRAWL_STOPPED $e\n${st.toString().split('\n').take(12).join('\n')}');
    }
    if (root == 'drive' && state.driving) await state.stopDrive(); // tools:drives has a drive to show now
    // A page that broke (a duplicate key, say) can leave the app unable to draw anything: the areas after it would be "done" with
    // nothing pressed. The walk ends here instead, and scripts/walk_phone.sh starts the app again for the areas left.
    if (c.broken) fail('CRAWL_BROKEN $_root');
    _say('CRAWL_DONE $_root pages ${c.seen.length} taps ${c.taps} refused ${refused.toSet().length}: ${refused.toSet().take(30).join(', ')}');
  }
}
