// Works every screen instead of only looking at it: from one starting page it taps every row, button, switch, chip and
// tab it can reach, follows what opens, and says what each tap did. Run it on a simulator, an emulator or Linux desktop:
//   flutter test -d <device> integration_test/crawl_test.dart --dart-define=CRAWL_ROOT=settings
// CRAWL_ROOT: chats, contacts, map, tools, settings, or tools:<row> / settings:<section> for one page of those.
// Nothing leaves the phone but reads: every other HTTP request is refused here, and links to other apps are only noted.
// Prints one line per tap: ITEM <json> with screen, path, kind, label, result (opened / changed / nothing / error) and detail.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:meshsonar/main.dart' as app;
import 'package:meshsonar/ui/app.dart';

import 'chat_harness.dart' show closeAntennaSheet;
import 'read_only_http.dart';
import 'screens.dart';

final String _root = Platform.environment['CRAWL_ROOT'] ?? const String.fromEnvironment('CRAWL_ROOT', defaultValue: 'settings');
final int _minutes = int.tryParse(Platform.environment['CRAWL_MINUTES'] ?? const String.fromEnvironment('CRAWL_MINUTES', defaultValue: '25')) ?? 25;

/// Taps that would end the walk (the radio goes, the data goes, another app opens). They are listed, not tapped.
final _never = RegExp(
    r'disconnect|forget|erase|factory|reboot|restart|sign out|^delete|^remove|clear (all|everything|messages|chat)|reset to|wipe|power off|shut ?down|take a photo|camera|scan (a )?qr|choose (a )?(file|photo)|import|restore|show the intro',
    caseSensitive: false);

final _appScreen = RegExp(r'^_?[A-Z]\w*(Screen|Page|Sheet|Dialog|Tab|View|Panel|List|Editor|Form)$');

/// Keys of rows that differ only by which region, person or node they stand for.
final _rows = RegExp(r'^(region-option|region-near|region-recent|busy-region|conv|prefix-suggestion|node|contact|observer|packet|channel-row|session|repeater|driver)-');

/// Flutter's own widgets with such a name.
final _framework = RegExp(r'^(RawView|_MediaQueryFromView|MediaQueryFromView|ListView|GridView|PageView|SingleChildScrollView|CustomScrollView|BoxScrollView|NestedScrollView|TabBarView|InteractiveViewer|_?View|Dialog|AlertDialog|BottomSheet|_.*BottomSheet|Tab|FlutterView|SliverList|_ModalBottomSheet)$');
bool _isPage(Widget w) => _appScreen.hasMatch('${w.runtimeType}') && !_framework.hasMatch('${w.runtimeType}');

void _say(String s) {
  // ignore: avoid_print
  print(s);
}

/// Digits and ids out, so one row of a long list stands for all of them.
String _norm(String s) => s.replaceAll(RegExp(r'[0-9a-f]{6,}', caseSensitive: false), '#').replaceAll(RegExp(r'\d+'), '#');

class _Item {
  final String id, kind, label;
  final Offset center;
  final Element element;
  _Item(this.id, this.kind, this.label, this.center, this.element);
}

String _textsIn(Element root, {int max = 3}) {
  final out = <String>[];
  void visit(Element e) {
    if (out.length >= max) return;
    final w = e.widget;
    if (w is Text && (w.data ?? w.textSpan?.toPlainText() ?? '').trim().isNotEmpty) {
      out.add((w.data ?? w.textSpan!.toPlainText()).trim());
      return;
    }
    e.visitChildren(visit);
  }

  visit(root);
  return out.join(' | ');
}

String? _tooltipAround(Element e) {
  String? tip;
  var i = 0;
  e.visitAncestorElements((a) {
    final w = a.widget;
    if (w is Tooltip) tip = w.message;
    if (w is Semantics && (w.properties.label ?? '').isNotEmpty) tip ??= w.properties.label;
    return tip == null && ++i < 14;
  });
  return tip;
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

String? _kindOf(Widget w) {
  if (w is Switch && w.onChanged != null) return 'switch';
  if (w is Checkbox && w.onChanged != null) return 'checkbox';
  if (w is InkResponse && (w.onTap != null)) return 'tap';
  if (w is GestureDetector && w.onTap != null) return 'tap';
  return null;
}

/// What can be tapped now, top to bottom, on the page in front.
List<_Item> _items(WidgetTester t) {
  final out = <_Item>[];
  final counts = <String, int>{};
  final view = t.view.physicalSize / t.view.devicePixelRatio;
  for (final e in find.byWidgetPredicate((w) => _kindOf(w) != null).hitTestable().evaluate()) {
    final box = e.renderObject;
    if (box is! RenderBox || !box.hasSize || box.size.isEmpty) continue;
    final c = box.localToGlobal(box.size.center(Offset.zero));
    if (c.dx < 1 || c.dy < 1 || c.dx > view.width - 1 || c.dy > view.height - 1) continue;
    // Not the shell's own tab bar: every page has it, and it is walked as the roots.
    if (e.findAncestorWidgetOfExactType<NavigationBar>() != null) continue;
    final same = out.indexWhere((o) => (o.center - c).distance < 6);
    if (same >= 0) continue;
    final tip = _tooltipAround(e);
    final text = _textsIn(e);
    final label = text.isNotEmpty ? text : (tip ?? '');
    final key = _keyAround(e) ?? '';
    // A page-sized gesture layer (dismiss the keyboard, the map itself) is not an item.
    if (label.isEmpty && key.isEmpty && box.size.width > view.width * 0.95 && box.size.height > view.height * 0.4) continue;
    // The way back: every page has one, and the walk goes back by itself.
    if (label.isEmpty && key.isEmpty && c.dx < 60 && c.dy < 110) continue;
    if (tip == 'Back' || tip == 'Close' && key.isEmpty) continue;
    final base = _norm('$key~${text.split(' | ').first.isEmpty ? tip ?? '' : text.split(' | ').first}');
    // Rows of one list are one item: two are enough.
    final row = _rows.firstMatch(key)?.group(0) ?? base;
    final many = counts['*$row'] = (counts['*$row'] ?? 0) + 1;
    if (many > 2) continue;
    final n = counts[base] = (counts[base] ?? 0) + 1;
    out.add(_Item('$base~$n', _kindOf(e.widget)!, label, c, e));
  }
  out.sort((a, b) => a.center.dy == b.center.dy ? a.center.dx.compareTo(b.center.dx) : a.center.dy.compareTo(b.center.dy));
  return out;
}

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
  if (sheet.isNotEmpty) title = 'sheet: ${_textsIn(sheet.last, max: 1)}';
  final dialog = find.byWidgetPredicate((w) => w is Dialog || w is AlertDialog).evaluate();
  if (dialog.isNotEmpty) title = 'dialog: ${_textsIn(dialog.last, max: 1)}';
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

  Future<List<_Todo>> _list2(List<String> before) async {
    final out = <_Todo>[];
    final ids = <String>{};
    void take(double at) {
      for (final i in _items(t)) {
        if (ids.add(i.id)) out.add(_Todo(i, at, before));
      }
    }

    take(_list()?.pixels ?? 0);
    final p = _list();
    if (p != null) {
      for (var n = 0; n < 12 && p.hasPixels && p.pixels < p.maxScrollExtent - 1; n++) {
        final was = p.pixels;
        p.jumpTo((was + p.viewportDimension * 0.7).clamp(0, p.maxScrollExtent));
        await pumpFor(t, const Duration(milliseconds: 250));
        if (!p.hasPixels || (p.pixels - was).abs() < 1) break;
        take(p.pixels);
      }
      if (p.hasPixels) p.jumpTo(0);
      await pumpFor(t, const Duration(milliseconds: 200));
    }
    return out;
  }

  Future<_Item?> _find(String id, double scroll) async {
    _Item? hit() => _items(t).where((i) => i.id == id).firstOrNull;
    var i = hit();
    if (i != null) return i;
    final p = _list();
    if (p == null || !p.hasPixels) return null;
    p.jumpTo(scroll.clamp(0, p.maxScrollExtent));
    await pumpFor(t, const Duration(milliseconds: 250));
    return hit();
  }

  Future<bool> _step(String id, double scroll) async {
    final i = await _find(id, scroll);
    if (i == null) return false;
    await t.tapAt(i.center);
    await pumpFor(t, const Duration(milliseconds: 900));
    return true;
  }

  /// Back to the page at [path] from anywhere.
  Future<bool> _go(List<(String, double)> path) async {
    await popToRoots(t);
    await home();
    for (final (id, at) in path) {
      final from = _screenName(t);
      if (!await _step(id, at)) {
        lost = 'no $id on $from';
        return false;
      }
    }
    lost = 'on ${_screenName(t)}';
    return true;
  }

  /// Why the last way back did not end where it should.
  String lost = '';

  Future<void> walk(List<(String, double)> path, List<String> trail, int depth) async {
    final screen = _screenName(t);
    if (!seen.add(screen)) return;
    if (find.byType(CircularProgressIndicator).evaluate().isNotEmpty) await pumpFor(t, const Duration(seconds: 3));
    await shot(t, 'crawl-${_root.replaceAll(':', '-')}-${(++shots).toString().padLeft(3, '0')}');
    _say('PAGE ${jsonEncode({'root': _root, 'screen': screen, 'path': trail, 'shot': shots, 'words': _words()})}');
    final todo = await _list2(const []);
    final known = {for (final x in todo) x.item.id};
    final home0 = _routeDepth(t);
    for (var n = 0; n < todo.length && DateTime.now().isBefore(end); n++) {
      final x = todo[n];
      final where = {'root': _root, 'screen': screen, 'path': trail, 'kind': x.item.kind, 'label': x.item.label, 'id': x.item.id};
      if (_never.hasMatch(x.item.label.split(' | ').first) || _never.hasMatch(x.item.id.split('~').first.replaceAll('-', ' '))) {
        _say('ITEM ${jsonEncode({...where, 'result': 'skipped', 'detail': 'would end the walk'})}');
        continue;
      }
      var i = await _find(x.item.id, x.scroll);
      if (i == null || _screenName(t) != screen) {
        var ok = await _go(path);
        for (final b in x.before) {
          ok = ok && await _step(b, 0);
        }
        i = ok ? await _find(x.item.id, x.scroll) : null;
      }
      if (i == null) {
        _say('ITEM ${jsonEncode({...where, 'result': 'unreached', 'detail': 'not there again: $lost'})}');
        continue;
      }
      errors.clear();
      outside.clear();
      final face = _face(t), px = await _pixels(t), depth0 = _routeDepth(t), name0 = _screenName(t), tab0 = ShellController.active?.tab;
      taps++;
      await t.tapAt(i.center);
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
        if (!away && depth < 5 && !seen.contains(name1)) {
          await walk([...path, for (final b in x.before) (b, 0.0), (x.item.id, x.scroll)], [...trail, x.item.label.split(' | ').first], depth + 1);
        }
        await _go(path);
        continue;
      }
      if (x.item.kind == 'switch') {
        // Off and on again: both ways work, and the page is as it was.
        final again = await _find(x.item.id, x.scroll);
        if (again != null) {
          await t.tapAt(again.center);
          await pumpFor(t, const Duration(milliseconds: 600));
        }
      }
      if (changed && _routeDepth(t) == home0) {
        // A tab or a choice can bring up new rows on the same page.
        for (final y in await _list2([...x.before.take(2), x.item.id])) {
          if (known.length < 160 && known.add(y.item.id)) todo.add(y);
        }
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

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('crawl $_root', (t) async {
    final refused = <String>[], outside = <String>[], errors = <Object>[];
    HttpOverrides.global = ReadOnlyHttp(refused);
    for (final c in ['plugins.flutter.io/url_launcher', 'plugins.flutter.io/url_launcher_linux', 'dev.fluttercommunity.plus/share']) {
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(c), (m) async {
        outside.add('${m.method} ${m.arguments}');
        return true;
      });
    }
    await app.main();
    final prev = FlutterError.onError;
    FlutterError.onError = (d) => errors.add(d.exceptionAsString());
    addTearDown(() => FlutterError.onError = prev);

    if (await waitFor(t, find.text('Skip'), timeout: const Duration(seconds: 10))) {
      await t.tap(find.text('Skip'));
      await pumpFor(t, const Duration(seconds: 1));
    }
    for (final k in ['onboarding-look-around', 'setup-later']) {
      final f = find.byKey(Key(k));
      if (await waitFor(t, f, timeout: const Duration(seconds: 3))) {
        await t.tap(f);
        await pumpFor(t, const Duration(seconds: 1));
      }
    }
    expect(await waitFor(t, find.byKey(const Key('shell-tabs'))), isTrue, reason: 'home shell');
    final state = AppScope.of(t.element(find.byKey(const Key('shell-tabs'))));
    if (await state.connectSimulator()) {
      await pumpFor(t, const Duration(seconds: 3));
      // The first-time set-up page comes up over the tabs once a radio is there; CRAWL_ROOT=setup works that page.
      if (_root != 'setup' && await waitFor(t, find.text('Not now'), timeout: const Duration(seconds: 6))) {
        await t.tap(find.text('Not now').first);
        await pumpFor(t, const Duration(seconds: 1));
      }
      await closeAntennaSheet(t);
      if (_root != 'setup') await pumpFor(t, const Duration(seconds: 12)); // some traffic, so lists have rows
    }
    final parts = _root.split(':');
    final tab = '${parts.first[0].toUpperCase()}${parts.first.substring(1)}';
    Future<void> home() async {
      if (_root == 'setup') return;
      await openShellTab(t, tab);
      if (find.byTooltip('Back').hitTestable().evaluate().isNotEmpty) await openShellTab(t, tab);
      if (parts.length > 1) {
        final row = find.byKey(Key(parts.first == 'tools' ? 'tools-${parts[1]}' : 'section-nav-${parts[1]}'));
        await scrollToFind(t, row, find.byKey(Key(parts.first == 'tools' ? 'tools-list' : 'settings-list')));
        await t.tap(row);
        await pumpFor(t, const Duration(milliseconds: 1500));
      }
    }

    final c = _Crawler(t, home, errors, outside, DateTime.now().add(Duration(minutes: _minutes)));
    try {
      await home();
      await c.walk(const [], [_root], 0);
    } catch (e, st) {
      _say('CRAWL_STOPPED $e\n${st.toString().split('\n').take(12).join('\n')}');
    }
    _say('CRAWL_DONE $_root pages ${c.seen.length} taps ${c.taps} refused ${refused.toSet().length}: ${refused.toSet().take(30).join(', ')}');
    FlutterError.onError = prev;
  }, timeout: Timeout(Duration(minutes: _minutes + 10)));
}
