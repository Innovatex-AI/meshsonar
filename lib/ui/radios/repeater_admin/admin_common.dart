// Pieces the repeater admin pages share, laid out as in the official MeshCore app: the page with the repeater's name under its title, the
// banner, a heading with its refresh and check mark, the fields and the tool rows.
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoPageRoute, CupertinoTextField;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show TextInputFormatter;

import '../../../core/time_format.dart' as tf;
import '../../../radio/repeater_admin.dart';
import '../../design/app_haptics.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_controller.dart';

/// "just now", "5 min ago", "2 h ago", "3 d ago" for [secs] seconds: the app's one wording (lib/core/time_format.dart).
String agoText(int secs) => tf.relativeDuration(Duration(seconds: secs < 0 ? 0 : secs));

/// 433921 -> "5 days 0h 32m 1s".
String uptimeText(int secs) {
  final d = secs ~/ 86400;
  return '$d ${d == 1 ? 'day' : 'days'} ${(secs % 86400) ~/ 3600}h ${(secs % 3600) ~/ 60}m ${secs % 60}s';
}

/// A plain "are you sure" alert that says what will happen. True when confirmed.
Future<bool> confirmAction(BuildContext context, {required String title, required String body, required String confirmLabel, bool danger = false, Key? confirmKey}) async {
  final r = await showAppAlert(
    context,
    title: title,
    message: body,
    confirmLabel: confirmLabel,
    destructive: danger,
    cancelKey: const Key('confirm-cancel'),
    confirmKey: confirmKey ?? const Key('confirm-ok'),
  );
  return r ?? false;
}

/// Runs [what] and says how it went. The message of an answer that is no success, or [done], or the answer's own words.
Future<bool> runAndSay(BuildContext context, Future<ActionResult> Function() what, {String? done}) async {
  ActionResult r;
  try {
    r = await what();
  } on AdminException catch (e) {
    r = ActionResult(false, e.message);
  }
  if (!context.mounted) return r.ok;
  r.ok ? AppHaptics.success() : AppHaptics.error();
  // Five seconds: an answer such as the firmware version is there to be read.
  showAppToast(context, r.ok ? (done ?? r.message) : r.message, kind: r.ok ? AppToastKind.success : AppToastKind.error, duration: const Duration(seconds: 5));
  return r.ok;
}

/// Asks once, then reboots. The same question everywhere a repeater can be rebooted. True when the reboot was sent.
Future<bool> confirmAndReboot(BuildContext context, RepeaterAdminController c) async {
  final go = await confirmAction(context,
      title: 'Reboot the ${c.kind}?',
      body: 'It is off the air for a few seconds and does not confirm the reboot.',
      confirmLabel: 'Reboot',
      danger: true,
      confirmKey: const Key('dash-reboot-confirm'));
  return go && context.mounted && await runAndSay(context, () => c.reboot('REBOOT'));
}

/// Number with thousands separators: 8214 -> "8,214".
String groupedInt(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// The repeater's clock against the phone's: "Right", "3 min behind". Null when it is not known.
String? clockText(ClockCheck? ck) {
  if (ck == null) return null;
  if (ck.isRight) return 'Right';
  final off = ck.skewSecs.abs();
  final amount = off >= 86400 ? '${off ~/ 86400} d' : (off >= 3600 ? '${off ~/ 3600} h' : (off >= 120 ? '${off ~/ 60} min' : '$off s'));
  return '$amount ${ck.skewSecs > 0 ? 'ahead' : 'behind'}';
}

/// The page's title with the repeater's name under it. With a [controller] an answer that takes long stands there while it lasts.
class AdminTitle extends StatelessWidget {
  final String title, name;
  final RepeaterAdminController? controller;
  const AdminTitle(this.title, this.name, {super.key, this.controller});

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.headline),
        ListenableBuilder(
          listenable: controller ?? const AlwaysStoppedAnimation(0),
          builder: (context, _) => Text(controller?.slowLine ?? name,
              key: const Key('admin-name'), maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.footnote.copyWith(color: AppColors.of(context).textMuted)),
        ),
      ]);
}

/// A 48 pt button in a page's bar or beside a heading.
class AdminIcon extends StatelessWidget {
  final AppSymbol symbol;
  final String label;
  final VoidCallback? onTap;
  final Color? color;
  const AdminIcon({super.key, required this.symbol, required this.label, required this.onTap, this.color});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: label,
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        icon: AppSymbolIcon(symbol, size: 22, color: onTap == null ? null : color, scaleWithText: false),
        onPressed: onTap,
      );
}

/// A page opened from Settings: title, the repeater's name, what stands in the bar, and a body no wider than a column.
class AdminPage extends StatelessWidget {
  final RepeaterAdminController controller;
  final String title;
  final List<Widget> actions;
  final Widget body;
  final Widget? bottomBar, floating;

  /// False for a map, which takes the whole width.
  final bool column;

  /// True while the page itself says how long it has waited.
  final bool saysWaiting;
  const AdminPage(
      {super.key,
      required this.controller,
      required this.title,
      this.actions = const [],
      required this.body,
      this.bottomBar,
      this.floating,
      this.column = true,
      this.saysWaiting = false});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: AppColors.of(context).bg,
        appBar: AppBar(toolbarHeight: 60, title: AdminTitle(title, controller.name, controller: saysWaiting ? null : controller), actions: actions),
        body: SafeArea(top: false, bottom: bottomBar == null, child: column ? PageColumn(child: body) : body),
        bottomNavigationBar: bottomBar,
        floatingActionButton: floating,
      );
}

Future<T?> openAdminPage<T>(BuildContext context, Widget page) => Navigator.of(context).push<T>(CupertinoPageRoute<T>(builder: (_) => page));

enum BannerKind { info, good, warning }

/// The strip under the title: who you are logged in as, or how a page is used.
class AdminBanner extends StatelessWidget {
  final String text;
  final BannerKind kind;
  final Widget? action;
  const AdminBanner(this.text, {super.key, this.kind = BannerKind.info, this.action});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final (tone, symbol) = switch (kind) {
      BannerKind.info => (c.textMuted, AppSymbols.infoCircle),
      BannerKind.good => (c.ok, AppSymbols.checkmark),
      BannerKind.warning => (c.warning, AppSymbols.exclamationTriangle),
    };
    return Container(
      width: double.infinity,
      color: Color.alphaBlend(tone.withValues(alpha: kind == BannerKind.info ? 0.10 : 0.16), c.surface),
      padding: EdgeInsets.fromLTRB(Layout.screenMargin, action == null ? Gap.s : 0, action == null ? Layout.screenMargin : Gap.s, action == null ? Gap.s : 0),
      child: Row(children: [
        AppSymbolIcon(symbol, size: 18, color: tone),
        const SizedBox(width: Gap.s),
        // Pinned over a page that scrolls, so the largest text may not fill the screen with it.
        Expanded(child: MediaQuery.withClampedTextScaling(maxScaleFactor: 1.6, child: Text(text, style: AppType.footnote.copyWith(color: c.textPrimary)))),
        ?action,
      ]),
    );
  }
}

/// A heading with its own refresh and check mark. The refresh turns into a spinner that stops the request when tapped; what went wrong
/// stands under the heading.
class ToolHeader extends StatefulWidget {
  final RepeaterAdminController controller;
  final String title;

  /// The pull this heading refreshes; its key is `refresh-<id>`, the check mark's `save-<id>`.
  final String id;
  final VoidCallback? onRefresh;
  final Future<void> Function()? onSave;
  final Widget? menu;
  const ToolHeader({super.key, required this.controller, required this.title, required this.id, this.onRefresh, this.onSave, this.menu});

  @override
  State<ToolHeader> createState() => _ToolHeaderState();
}

class _ToolHeaderState extends State<ToolHeader> {
  bool _saving = false;

  Future<void> _save() async {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _saving = true);
    try {
      await widget.onSave!();
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context), ctl = widget.controller;
    final busy = ctl.isPending(widget.id), problem = ctl.notices[widget.id]?.text;
    return Padding(
      padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Gap.xs, Gap.xs),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Semantics(header: true, child: Text(widget.title, style: AppType.headline.copyWith(color: c.textPrimary)))),
          ?widget.menu,
          if (widget.onRefresh != null) RefreshIcon(controller: ctl, id: widget.id, what: widget.title, onRefresh: widget.onRefresh!),
          if (widget.onSave != null)
            _saving
                ? const AdminSpinner(label: 'Saving')
                : AdminIcon(key: Key('save-${widget.id}'), symbol: AppSymbols.checkmark, label: 'Save ${widget.title}', color: c.accent, onTap: busy ? null : _save),
        ]),
        if (problem != null && !busy)
          Padding(padding: const EdgeInsets.only(right: Gap.m, bottom: Gap.xs), child: Text(problem, key: Key('problem-${widget.id}'), style: AppType.footnote.copyWith(color: c.danger))),
      ]),
    );
  }
}

/// A spinner as big as the button it stands in for.
class AdminSpinner extends StatelessWidget {
  final String label;
  const AdminSpinner({super.key, required this.label});
  @override
  Widget build(BuildContext context) => Semantics(label: label, child: const SizedBox(width: 48, height: 48, child: Center(child: CupertinoActivityIndicator())));
}

/// Refresh, or while its request is out a spinner; a tap on that stops waiting.
class RefreshIcon extends StatelessWidget {
  final RepeaterAdminController controller;
  final String id, what;
  final VoidCallback onRefresh;
  const RefreshIcon({super.key, required this.controller, required this.id, required this.what, required this.onRefresh});

  @override
  Widget build(BuildContext context) => controller.isPending(id)
      ? Semantics(
          button: true,
          label: 'Stop loading $what',
          excludeSemantics: true,
          child: GestureDetector(key: Key('stop-$id'), behavior: HitTestBehavior.opaque, onTap: () => controller.cancelPull(id), child: const AdminSpinner(label: 'Loading')),
        )
      : AdminIcon(key: Key('refresh-$id'), symbol: AppSymbols.arrowClockwise, label: 'Refresh $what', onTap: onRefresh);
}

/// A labeled text field across the page. [counter] is the most characters it takes. [hint] stands in it while it is empty. In a [search] field
/// the label itself is the hint.
class AdminField extends StatefulWidget {
  final Key fieldKey;
  final String label;
  final TextEditingController text;
  final AppSymbol? symbol;
  final Widget? trailing;
  final String? hint, problem;
  final bool secret, readOnly, autofocus, search;
  final int? counter;
  final int lines;
  final TextInputType? keyboard;
  final List<TextInputFormatter>? formatters;
  final ValueChanged<String>? onSubmitted;
  const AdminField(
      {super.key, required this.fieldKey, required this.label, required this.text, this.symbol, this.trailing, this.secret = false, this.readOnly = false, this.autofocus = false, this.search = false, this.hint, this.problem, this.counter, this.lines = 1, this.keyboard, this.formatters, this.onSubmitted});

  @override
  State<AdminField> createState() => _AdminFieldState();
}

class _AdminFieldState extends State<AdminField> {
  bool _show = false;

  @override
  void initState() {
    super.initState();
    widget.text.addListener(_changed);
  }

  @override
  void didUpdateWidget(AdminField old) {
    super.didUpdateWidget(old);
    if (old.text == widget.text) return;
    old.text.removeListener(_changed);
    widget.text.addListener(_changed);
  }

  @override
  void dispose() {
    widget.text.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context), w = widget;
    return Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
      FieldBox(
        symbol: w.symbol,
        trailing: w.secret
            ? Row(mainAxisSize: MainAxisSize.min, children: [
                AdminIcon(
                    key: Key('${(w.fieldKey as ValueKey<String>).value}-eye'),
                    symbol: _show ? AppSymbols.eyeSlash : AppSymbols.eye,
                    label: _show ? 'Hide ${w.label.toLowerCase()}' : 'Show ${w.label.toLowerCase()}',
                    onTap: () => setState(() => _show = !_show)),
                ?w.trailing,
              ])
            : w.trailing,
        // The label lies over the top of the field, so the whole box is the field to tap.
        child: Stack(children: [
          Semantics(
            label: w.label,
            child: CupertinoTextField(
              key: w.fieldKey,
              controller: w.text,
              readOnly: w.readOnly,
              autofocus: w.autofocus,
              obscureText: w.secret && !_show,
              autocorrect: false,
              enableSuggestions: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              keyboardType: w.keyboard,
              inputFormatters: w.formatters,
              minLines: w.lines == 1 ? null : 2,
              maxLines: w.lines,
              onSubmitted: w.onSubmitted,
              decoration: null,
              placeholder: w.search ? w.label : w.hint,
              placeholderStyle: AppType.body.copyWith(color: c.textMuted),
              padding: w.search
                  ? const EdgeInsets.symmetric(vertical: Gap.l)
                  : EdgeInsets.only(top: Gap.s + MediaQuery.textScalerOf(context).scale(AppType.caption.fontSize ?? 12) * 1.35, bottom: Gap.s),
              style: AppType.body.copyWith(color: c.textPrimary),
            ),
          ),
          if (!w.search) IgnorePointer(
            child: ExcludeSemantics(
              child: Padding(padding: const EdgeInsets.only(top: Gap.xs), child: Text(w.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppType.caption.copyWith(color: c.textMuted))),
            ),
          ),
        ]),
      ),
      if (w.counter != null)
        Padding(padding: const EdgeInsets.fromLTRB(Gap.l, Gap.xs, Gap.l, 0), child: Text('${w.text.text.length}/${w.counter}', style: AppType.caption.copyWith(color: c.textMuted))),
      if (w.problem != null) FieldProblem(w.problem!),
    ]);
  }
}

/// What is wrong with the field above it. It stays until the next try.
class FieldProblem extends StatelessWidget {
  final String text;
  const FieldProblem(this.text, {super.key});

  @override
  Widget build(BuildContext context) => Semantics(
        liveRegion: true,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, 0),
          child: Text(text, key: const Key('field-problem'), style: AppType.footnote.copyWith(color: AppColors.of(context).danger)),
        ),
      );
}

/// The box a field stands in: an icon, the field, a button, and a line under it.
class FieldBox extends StatelessWidget {
  final AppSymbol? symbol;
  final Widget child;
  final Widget? trailing;
  const FieldBox({super.key, this.symbol, required this.child, this.trailing});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      constraints: const BoxConstraints(minHeight: 56),
      decoration: BoxDecoration(color: c.surface, border: Border(bottom: BorderSide(color: c.outline.withValues(alpha: 0.6)))),
      padding: EdgeInsets.fromLTRB(Layout.screenMargin, 0, trailing == null ? Layout.screenMargin : Gap.xs, 0),
      child: Row(children: [
        if (symbol != null) ...[AppSymbolIcon(symbol!, size: 22, color: c.textMuted), const SizedBox(width: Gap.m)],
        Expanded(child: child),
        ?trailing,
      ]),
    );
  }
}

/// A field whose value is picked from a list.
class AdminPicker<T> extends StatelessWidget {
  final Key fieldKey;
  final String label;

  /// The name of the list and of the field for a screen reader, when [label] alone does not say what is picked.
  final String? title;
  final T? value;
  final List<T> choices;
  final String Function(T) text;
  final ValueChanged<T> onPick;
  const AdminPicker({super.key, required this.fieldKey, required this.label, this.title, required this.value, required this.choices, required this.text, required this.onPick});

  Future<void> _pick(BuildContext context) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final v = await showAppActionSheet<T>(context, title: title ?? label, actions: [for (final x in choices) AppAction(text(x), x, checked: x == value, key: Key('pick-${text(x)}'))]);
    if (v != null) onPick(v);
  }

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context), v = value;
    return Semantics(
      button: true,
      label: '${title ?? label}, ${v == null ? 'not loaded' : text(v)}',
      excludeSemantics: true,
      onTap: () => _pick(context),
      child: GestureDetector(
        key: fieldKey,
        behavior: HitTestBehavior.opaque,
        onTap: () => _pick(context),
        child: FieldBox(
          trailing: Padding(padding: const EdgeInsets.only(right: Gap.m), child: AppSymbolIcon(AppSymbols.chevronDown, size: 16, color: c.textMuted)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: AppType.caption.copyWith(color: c.textMuted)),
            Padding(padding: const EdgeInsets.only(top: 2, bottom: Gap.xs), child: Text(v == null ? '' : text(v), style: AppType.body.copyWith(color: c.textPrimary))),
          ]),
        ),
      ),
    );
  }
}

/// A tool: what it is, one line about it, and a tap that opens or does it.
class ToolRow extends StatelessWidget {
  final AppSymbol symbol;
  final String title, detail;
  final VoidCallback? onTap;

  /// It is being done: a spinner in place of the arrow.
  final bool busy;
  const ToolRow({super.key, required this.symbol, required this.title, required this.detail, required this.onTap, this.busy = false});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(Gap.m, 0, Gap.m, Gap.s),
      child: Semantics(
        button: true,
        label: '$title, $detail',
        excludeSemantics: true,
        onTap: busy ? null : onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: busy ? null : onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 60),
            decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(10)),
            padding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.s),
            child: Row(children: [
              AppSymbolIcon(symbol, size: 22, color: c.accent),
              const SizedBox(width: Gap.l),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: AppType.body.copyWith(color: c.textPrimary)),
                  Text(detail, style: AppType.footnote.copyWith(color: c.textMuted)),
                ]),
              ),
              const SizedBox(width: Gap.s),
              busy ? const CupertinoActivityIndicator() : AppSymbolIcon(AppSymbols.chevronRight, size: 14, color: c.textMuted),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The boxed note at the top of a page that changes something.
class AdminNote extends StatelessWidget {
  final String text;
  const AdminNote(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Container(
      margin: const EdgeInsets.all(Gap.m),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(10)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        AppSymbolIcon(AppSymbols.infoCircle, size: 18, color: c.textMuted),
        const SizedBox(width: Gap.s),
        Expanded(child: Text(text, style: AppType.subhead.copyWith(color: c.textPrimary))),
      ]),
    );
  }
}

/// The middle of a page with nothing on it yet: an icon, a heading, one sentence and a button. While [busy], a spinner.
class AdminEmpty extends StatelessWidget {
  final AppSymbol symbol;
  final String title, text;
  final String? button;
  final Key? buttonKey;
  final VoidCallback? onTap;
  final bool busy;
  final String? waiting;
  const AdminEmpty({super.key, required this.symbol, required this.title, required this.text, this.button, this.buttonKey, this.onTap, this.busy = false, this.waiting});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Gap.xl),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          AppSymbolIcon(symbol, size: 44, color: c.textMuted, scaleWithText: false),
          const SizedBox(height: Gap.m),
          Text(title, textAlign: TextAlign.center, style: AppType.headline.copyWith(color: c.textPrimary)),
          const SizedBox(height: Gap.xs),
          Text(busy ? (waiting ?? 'Waiting for an answer…') : text, textAlign: TextAlign.center, style: AppType.subhead.copyWith(color: c.textMuted)),
          const SizedBox(height: Gap.l),
          if (busy) const SizedBox(height: 48, child: CupertinoActivityIndicator()) else if (button != null) AdminButton(key: buttonKey, label: button!, onTap: onTap),
        ]),
      ),
    );
  }
}

/// The filled button of these pages; [plain] is the outlined one beside it.
class AdminButton extends StatelessWidget {
  final String label;
  final VoidCallback? onTap;
  final bool plain, busy, wide;
  const AdminButton({super.key, required this.label, required this.onTap, this.plain = false, this.busy = false, this.wide = false});

  @override
  Widget build(BuildContext context) {
    final c = AppColors.of(context);
    final on = onTap != null && !busy;
    return Semantics(
      button: true,
      enabled: on,
      label: label,
      excludeSemantics: true,
      onTap: on ? onTap : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: on ? onTap : null,
        child: Opacity(
          opacity: on || busy ? 1 : 0.5,
          child: Container(
            width: wide ? double.infinity : null,
            constraints: const BoxConstraints(minHeight: 48, minWidth: 140),
            padding: const EdgeInsets.symmetric(horizontal: Gap.xl, vertical: Gap.s),
            decoration: BoxDecoration(color: plain ? null : c.accent, border: plain ? Border.all(color: c.accent) : null, borderRadius: BorderRadius.circular(24)),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: wide ? MainAxisSize.max : MainAxisSize.min, children: [
              busy
                  ? CupertinoActivityIndicator(color: plain ? c.accent : c.onAccent)
                  : Flexible(child: Text(label, textAlign: TextAlign.center, style: AppType.headline.copyWith(color: plain ? c.accent : c.onAccent))),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The tabs at the bottom of the admin page and of Neighbors.
class AdminTabs extends StatelessWidget {
  final int index;
  final List<(String key, String label, AppSymbol symbol)> tabs;
  final ValueChanged<int> onPick;
  const AdminTabs({super.key, required this.index, required this.tabs, required this.onPick});

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.3,
        child: NavigationBar(
          backgroundColor: AppColors.of(context).surface,
          selectedIndex: index,
          onDestinationSelected: onPick,
          destinations: [
            for (final (key, label, symbol) in tabs) NavigationDestination(key: Key('tab-$key'), icon: AppSymbolIcon(symbol, scaleWithText: false), label: label),
          ],
        ),
      );
}

/// The menu at the right of a page's bar, or of a row.
class AdminMenu extends StatelessWidget {
  final List<AppAction<String>> actions;
  final ValueChanged<String> onSelected;
  final String label;
  final Key buttonKey;
  const AdminMenu({super.key, required this.actions, required this.onSelected, this.label = 'More', this.buttonKey = const Key('admin-menu')});

  @override
  Widget build(BuildContext context) => TextButtonTheme(
        // The app centers the words on its buttons, and a menu's rows are buttons too: here they start at the left, after the icon.
        data: TextButtonThemeData(style: (TextButtonTheme.of(context).style ?? const ButtonStyle()).copyWith(foregroundBuilder: (_, _, child) => child ?? const SizedBox.shrink())),
        child: AppMenuAnchor<String>(
          actions: actions,
          onSelected: onSelected,
          builder: (context, open) => AdminIcon(key: buttonKey, symbol: AppSymbols.ellipsis, label: label, onTap: open),
        ),
      );
}

/// A spinner where a button was.
class AdminBusy extends StatelessWidget {
  const AdminBusy({super.key});
  @override
  Widget build(BuildContext context) => const Center(child: CupertinoActivityIndicator());
}
