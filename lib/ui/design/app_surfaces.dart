// The four surface helpers (D46-D49, popup audit section 5). Every popup in the app goes through these:
//
//   showAppSheet        resizable bottom sheet (medium detent = custom route, large = showCupertinoSheet on Apple)
//   showAppAlert        rare, short, blocking confirmation (CupertinoAlertDialog on Apple, AlertDialog on Android)
//   showAppActionSheet  destructive choice or short choice list (CupertinoActionSheet on Apple)
//   showAppToast        non-blocking message; one visible at a time; bottom by default, top inside an [AppToastHost]
//                       that says so (the Drive tab)
//
// Apple platforms (iOS, macOS) get the Cupertino branch, everything else the Material branch. This file is one of the
// two places allowed to use Material dialogs / sheets / `Icons.` (the Android branch); test/lint/widget_ban_test.dart
// enforces that for the rest of lib/.
//
// Drive guard: a prompt the phone raised on its own (`userInitiated: false`) is queued while a drive is active and shown
// when it ends (drive_guard.dart). A prompt the person asked for is never held.
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

import 'app_haptics.dart';
import 'app_symbols.dart';
import 'drive_guard.dart';
import 'tokens.dart';
import 'adaptive_tiles.dart';

bool _apple(BuildContext context) {
  final p = Theme.of(context).platform;
  return p == TargetPlatform.iOS || p == TargetPlatform.macOS;
}

// ------------------------------------------------------------------------------------------------ action model

/// One row of an action sheet.
class AppAction<T> {
  final String label;
  final T value;
  final bool destructive;
  final bool isDefault;
  final AppSymbol? symbol;
  final bool checked;
  final Key? key;
  const AppAction(this.label, this.value, {this.destructive = false, this.isDefault = false, this.symbol, this.checked = false, this.key});
}

// ------------------------------------------------------------------------------------------------ sheet

/// Resizable iOS-style sheet. Replaces `showModalBottomSheet` and the "form" AlertDialogs.
///
/// [builder] gets the sheet's [ScrollController]: attach it to the scrollable content so dragging the content hands off
/// to dragging the sheet (use [AppSheetScaffold] for a pinned title and footer). [detents] are fractions of the available
/// height, first = initial. A single detent of 0.9 or more on an iPhone opens as a native stacked page sheet
/// (`showCupertinoSheet`); everything else uses the custom medium-detent route (spring, dim, velocity snap, keyboard
/// aware, drag-to-dismiss that yields to inner scroll). [modal] false = no barrier, the map behind stays interactive.
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required Widget Function(BuildContext context, ScrollController controller) builder,
  List<double> detents = const [0.45, 0.92],
  bool grabber = true,
  bool dismissible = true,
  bool modal = true,
  bool keyboardAware = true,
  bool useRootNavigator = true,
  bool userInitiated = true,
}) {
  assert(detents.isNotEmpty && detents.every((d) => d > 0 && d <= 1), 'detents are fractions in (0, 1]');
  final sorted = [...detents]..sort();
  return DriveGuard.instance.run<T>(
    () async {
      if (!context.mounted) return null;
      AppHaptics.light();
      final theme = Theme.of(context);
      // A page sheet fills the width, which suits a phone; a tablet gets the narrower sheet.
      final phone = MediaQuery.sizeOf(context).shortestSide < 600;
      final large = sorted.length == 1 && sorted.first >= 0.9 && modal && _apple(context) && phone;
      if (large) {
        return showCupertinoSheet<T>(
          context: context,
          enableDrag: dismissible,
          scrollableBuilder: (ctx, controller) => Theme(
            data: theme,
            child: Material(
              color: theme.colorScheme.surface,
              // The keyboard would cover what is pinned to the bottom, such as Log in.
              child: Builder(
                builder: (inner) => Padding(
                  key: const Key('app-sheet-keyboard'),
                  padding: EdgeInsets.only(bottom: keyboardAware ? MediaQuery.viewInsetsOf(inner).bottom : 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Ours, not showDragHandle: that one keeps its light color on a dark page, where nobody sees it.
                      if (grabber) const _Grabber(),
                      Expanded(child: builder(ctx, controller)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      }
      return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
        AppSheetRoute<T>(
          theme: theme,
          detents: sorted,
          grabber: grabber,
          dismissible: dismissible,
          modal: modal,
          keyboardAware: keyboardAware,
          builder: builder,
        ),
      );
    },
    userInitiated: userInitiated,
    stillValid: () => context.mounted,
  );
}

/// The small bar at the top of a sheet that says it can be pulled down.
class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 20,
        width: double.infinity,
        child: Center(
          child: Container(
            key: const Key('app-sheet-grabber'),
            width: 36,
            height: 5,
            decoration: BoxDecoration(color: Theme.of(context).colorScheme.outline, borderRadius: BorderRadius.circular(3)),
          ),
        ),
      );
}

/// Header + scrolling body + pinned footer for sheet content, so every sheet looks the same.
class AppSheetScaffold extends StatelessWidget {
  final ScrollController controller;
  final String? title;
  final List<Widget> children;
  final Widget? primaryAction;
  final Widget? secondaryAction;
  final EdgeInsetsGeometry padding;
  const AppSheetScaffold({
    super.key,
    required this.controller,
    this.title,
    required this.children,
    this.primaryAction,
    this.secondaryAction,
    this.padding = const EdgeInsets.symmetric(horizontal: Layout.screenMargin),
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    // The home indicator is under the keyboard while it is up, so the footer needs no room for it then.
    final bottom = MediaQuery.viewInsetsOf(context).bottom > 0 ? 0.0 : MediaQuery.viewPaddingOf(context).bottom;
    final heading = title == null
        ? null
        : Padding(
            padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.xs, Layout.screenMargin, Gap.s),
            child: Semantics(header: true, child: Text(title!, style: t.textTheme.titleLarge, textAlign: TextAlign.center)),
          );
    // At large text sizes a fixed title and the pinned button could take a short sheet's whole height on a small phone
    // (a medium sheet on an iPhone SE at AX5 overflowed): the title then scrolls with the body and only the button stays.
    final scrollTitle = heading != null && MediaQuery.textScalerOf(context).scale(10) > 16;
    final footer = primaryAction == null && secondaryAction == null
        ? null
        : Container(
            decoration: BoxDecoration(border: Border(top: BorderSide(color: t.colorScheme.outlineVariant))),
            padding: EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.s + bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [?primaryAction, ?secondaryAction],
            ),
          );
    return LayoutBuilder(builder: (context, box) {
      // Too short for a pinned title and footer (mid-animation while the keyboard opens, or a tiny window): everything
      // scrolls as one list so nothing overflows or gets squashed.
      if (box.maxHeight < Layout.sheetPinnedMinHeight) {
        return ListView(controller: controller, padding: EdgeInsets.zero, children: [
          ?heading,
          Padding(padding: padding, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children)),
          if (footer == null) SizedBox(height: bottom),
          ?footer,
        ]);
      }
      return Column(
        children: [
          if (heading != null && !scrollTitle) heading,
          Expanded(
            child: ListView(controller: controller, padding: padding, children: [
              if (scrollTitle) heading,
              ...children,
              if (footer == null) SizedBox(height: bottom),
            ]),
          ),
          ?footer,
        ],
      );
    });
  }
}

class _SpringCurve extends Curve {
  final SpringSimulation _sim;
  final double _seconds;
  _SpringCurve({double seconds = 0.3, double damping = Motion.sheetDamping})
    : _seconds = seconds,
      // settles in about [seconds]: omega = 4 / (zeta * seconds)
      _sim = SpringSimulation(
        SpringDescription.withDampingRatio(mass: 1, stiffness: _k(seconds, damping), ratio: damping),
        0,
        1,
        0,
      );
  static double _k(double seconds, double zeta) {
    final w = 4 / (zeta * seconds);
    return w * w;
  }

  @override
  double transformInternal(double t) => t >= 1 ? 1 : _sim.x(t * _seconds);
}

/// The custom medium-detent sheet route (spike S7 decision: custom for medium, `showCupertinoSheet` for large).
class AppSheetRoute<T> extends PopupRoute<T> {
  final ThemeData theme;
  final List<double> detents;
  final bool grabber, dismissible, modal, keyboardAware;
  final Widget Function(BuildContext, ScrollController) builder;

  AppSheetRoute({
    required this.theme,
    required this.detents,
    required this.grabber,
    required this.dismissible,
    required this.modal,
    required this.keyboardAware,
    required this.builder,
  });

  @override
  Color? get barrierColor => modal ? Colors.black.withValues(alpha: 0.32) : null;
  @override
  bool get barrierDismissible => modal && dismissible;
  @override
  String? get barrierLabel => 'Dismiss';
  @override
  Duration get transitionDuration => Motion.sheet;
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 220);
  @override
  bool get maintainState => true;

  @override
  Widget buildModalBarrier() => modal ? super.buildModalBarrier() : const SizedBox.shrink();

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    return Theme(
      data: theme,
      child: _AppSheetBody(
        detents: detents,
        grabber: grabber,
        dismissible: dismissible,
        keyboardAware: keyboardAware,
        builder: builder,
      ),
    );
  }

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    if (Motion.reduced(context)) return FadeTransition(opacity: animation, child: child);
    final curved = CurvedAnimation(parent: animation, curve: _SpringCurve(), reverseCurve: Curves.easeIn);
    return SlideTransition(position: Tween(begin: const Offset(0, 1), end: Offset.zero).animate(curved), child: child);
  }
}

class _AppSheetBody extends StatefulWidget {
  final List<double> detents;
  final bool grabber, dismissible, keyboardAware;
  final Widget Function(BuildContext, ScrollController) builder;
  const _AppSheetBody({
    required this.detents,
    required this.grabber,
    required this.dismissible,
    required this.keyboardAware,
    required this.builder,
  });

  @override
  State<_AppSheetBody> createState() => _AppSheetBodyState();
}

class _AppSheetBodyState extends State<_AppSheetBody> {
  final DraggableScrollableController _dsc = DraggableScrollableController();
  bool _grewForKeyboard = false, _closing = false;

  @override
  void dispose() {
    _dsc.dispose();
    super.dispose();
  }

  /// Pulled all the way down: the sheet is out of sight, so its route goes too. Left open, its dimmed backdrop stayed over the
  /// page and took the next tap (seen on an iPhone with build 155).
  bool _onExtent(DraggableScrollableNotification n) {
    if (_closing || !widget.dismissible || n.extent > n.minExtent + 0.001) return false;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context), nav = Navigator.of(context);
      if (route == null || !route.isActive) return;
      route.isCurrent ? nav.pop() : nav.removeRoute(route);
    });
    return false;
  }

  void _pull(DragUpdateDetails d) {
    if (!_dsc.isAttached || _closing) return;
    _dsc.jumpTo((_dsc.size - _dsc.pixelsToSize(d.delta.dy)).clamp(0.0, 1.0));
  }

  /// Let go: a flick goes to the next stop its way, else the nearest stop. Closed is a stop when the sheet can be closed.
  void _letGo(double velocity, List<double> snaps) {
    if (!_dsc.isAttached || _closing) return;
    final at = _dsc.size, stops = [if (widget.dismissible) 0.0, ...snaps]..sort();
    final double to;
    if (velocity > 500) {
      to = stops.lastWhere((s) => s < at - 0.001, orElse: () => stops.first);
    } else if (velocity < -500) {
      to = stops.firstWhere((s) => s > at + 0.001, orElse: () => stops.last);
    } else {
      to = stops.reduce((a, b) => (a - at).abs() <= (b - at).abs() ? a : b);
    }
    final time = Motion.of(context, Motion.sheet);
    time == Duration.zero ? _dsc.jumpTo(to) : unawaited(_dsc.animateTo(to, duration: time, curve: Curves.easeOut));
  }

  void _growForKeyboard(double inset) {
    if (!widget.keyboardAware) return;
    if (inset > 0 && !_grewForKeyboard) {
      _grewForKeyboard = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _dsc.isAttached) {
          // Full height above the keyboard: a short sheet (one 0.5 detent) squashed its field to a sliver between the
          // title and the pinned buttons once the keyboard took half the screen (Android report, Display name editor).
          _dsc.animateTo(1.0, duration: Motion.of(context, Motion.sheet), curve: Curves.easeOut);
        }
      });
    } else if (inset == 0) {
      _grewForKeyboard = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    _growForKeyboard(inset);
    final first = widget.detents.first;
    final keyboard = widget.keyboardAware && inset > 0;
    // While the keyboard is up the sheet may use all the height above it (see _growForKeyboard).
    final last = keyboard ? 1.0 : widget.detents.last;
    final snaps = keyboard ? {...widget.detents, 1.0}.toList() : widget.detents;
    final dark = t.brightness == Brightness.dark;
    // Android's button bar or a tablet's taskbar (48 and up) covers what is under it: whatever the sheet holds ends above it. A
    // swipe bar is thin and see-through: the content runs under it and leaves its own room after the last line.
    final bar = inset > 0 ? 0.0 : MediaQuery.viewPaddingOf(context).bottom, solidBar = bar >= 40;
    return Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: Layout.sheetMaxWidth),
        child: Padding(
          padding: EdgeInsets.only(bottom: widget.keyboardAware ? inset : 0),
          child: SafeArea(
            bottom: false,
            child: NotificationListener<DraggableScrollableNotification>(
              onNotification: _onExtent,
              child: DraggableScrollableSheet(
                controller: _dsc,
                initialChildSize: first,
                minChildSize: widget.dismissible ? 0.0 : first,
                maxChildSize: last,
                snap: true,
                snapSizes: snaps,
                shouldCloseOnMinExtent: widget.dismissible,
                builder: (context, controller) => Material(
                  key: const Key('app-sheet'),
                  color: t.colorScheme.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(Corners.card)),
                    side: dark ? BorderSide(color: t.colorScheme.outline) : BorderSide.none,
                  ),
                  clipBehavior: Clip.antiAlias,
                  // The bar, the title and whatever else does not scroll pull the sheet; what scrolls does it through [controller].
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onVerticalDragUpdate: _pull,
                    onVerticalDragEnd: (d) => _letGo(d.primaryVelocity ?? 0, snaps),
                    child: Column(
                      children: [
                        if (widget.grabber) const _Grabber(),
                        Expanded(
                          child: MediaQuery.removeViewPadding(
                            context: context,
                            removeBottom: solidBar,
                            child: Builder(builder: (context) => widget.builder(context, controller)),
                          ),
                        ),
                        if (solidBar) SizedBox(key: const Key('app-sheet-bar-room'), height: bar),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------ alert

/// Rare, short, blocking, 1-2 line confirmation (e.g. discard unsaved text). Everything else is a sheet or a toast.
/// Cancel on the left, the default action in bold; [destructive] draws the confirm in red. Returns true / false, or null
/// when dismissed. Keys are kept so tests keep finding the same buttons.
Future<bool?> showAppAlert(
  BuildContext context, {
  required String title,
  String? message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
  bool destructive = false,
  bool userInitiated = true,
  Key? dialogKey,
  Key? confirmKey,
  Key? cancelKey,
}) {
  return DriveGuard.instance.run<bool>(
    () async {
      if (!context.mounted) return null;
      final theme = Theme.of(context);
      if (_apple(context)) {
        return showCupertinoDialog<bool>(
          context: context,
          useRootNavigator: true,
          builder: (ctx) => Theme(
            data: theme,
            child: CupertinoAlertDialog(
              key: dialogKey,
              title: Text(title),
              content: message == null ? null : Text(message),
              actions: [
                CupertinoDialogAction(key: cancelKey, onPressed: () => Navigator.pop(ctx, false), child: Text(cancelLabel)),
                CupertinoDialogAction(
                  key: confirmKey,
                  isDefaultAction: !destructive,
                  isDestructiveAction: destructive,
                  onPressed: () => Navigator.pop(ctx, true),
                  child: Text(confirmLabel),
                ),
              ],
            ),
          ),
        );
      }
      return showDialog<bool>(
        context: context,
        useRootNavigator: true,
        builder: (ctx) => AlertDialog(
          key: dialogKey,
          title: Text(title),
          content: message == null ? null : Text(message),
          actions: [
            TextButton(key: cancelKey, onPressed: () => Navigator.pop(ctx, false), child: Text(cancelLabel)),
            TextButton(
              key: confirmKey,
              style: destructive ? TextButton.styleFrom(foregroundColor: theme.colorScheme.error) : null,
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(confirmLabel),
            ),
          ],
        ),
      );
    },
    userInitiated: userInitiated,
    stillValid: () => context.mounted,
  );
}

// ------------------------------------------------------------------------------------------------ action sheet

/// Keeps an iPhone style action sheet from filling a tablet's width; a phone is narrower than the limit.
class _SheetWidth extends StatelessWidget {
  final Widget child;
  const _SheetWidth({required this.child});

  @override
  Widget build(BuildContext context) => ConstrainedBox(constraints: const BoxConstraints(maxWidth: Layout.sheetMaxWidth), child: child);
}

/// The content of a page of forms or lists: centered and no wider than [Layout.columnMaxWidth], so buttons and fields do
/// not stretch across a tablet.
class PageColumn extends StatelessWidget {
  final Widget child;
  const PageColumn({super.key, required this.child});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: Layout.columnMaxWidth), child: child),
      );
}

/// A short choice list or a destructive choice. Actions appear in the order given; Cancel is always last and separate.
/// Returns the chosen action's value, or null when cancelled.
Future<T?> showAppActionSheet<T>(
  BuildContext context, {
  String? title,
  String? message,
  required List<AppAction<T>> actions,
  String cancelLabel = 'Cancel',
  Key? sheetKey,
  Key? cancelKey,
  bool userInitiated = true,
}) {
  return DriveGuard.instance.run<T>(
    () async {
      if (!context.mounted) return null;
      final theme = Theme.of(context);
      if (_apple(context)) {
        return showCupertinoModalPopup<T>(
          context: context,
          useRootNavigator: true,
          builder: (ctx) => Theme(
            data: theme,
            child: _SheetWidth(child: CupertinoActionSheet(
              key: sheetKey,
              title: title == null ? null : Text(title),
              message: message == null ? null : Text(message),
              actions: [
                for (final a in actions)
                  CupertinoActionSheetAction(
                    key: a.key,
                    isDestructiveAction: a.destructive,
                    isDefaultAction: a.isDefault,
                    onPressed: () => Navigator.pop(ctx, a.value),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (a.symbol != null) ...[AppSymbolIcon(a.symbol!, size: 20), const SizedBox(width: Gap.s)],
                        Flexible(child: Text(a.label, textAlign: TextAlign.center)),
                        if (a.checked) ...[const SizedBox(width: Gap.s), const AppSymbolIcon(AppSymbols.checkmark, size: 18)],
                      ],
                    ),
                  ),
              ],
              cancelButton: CupertinoActionSheetAction(key: cancelKey, onPressed: () => Navigator.pop(ctx), child: Text(cancelLabel)),
            )),
          ),
        );
      }
      return showModalBottomSheet<T>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        constraints: const BoxConstraints(maxWidth: Layout.sheetMaxWidth),
        builder: (ctx) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              key: sheetKey,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (title != null || message != null)
                  Padding(
                    padding: const EdgeInsets.all(Gap.l),
                    child: Column(
                      children: [
                        if (title != null) Text(title, style: theme.textTheme.titleMedium, textAlign: TextAlign.center),
                        if (message != null) Text(message, style: theme.textTheme.bodyMedium, textAlign: TextAlign.center),
                      ],
                    ),
                  ),
                for (final a in actions)
                  AppListTile(
                    key: a.key,
                    leading: a.symbol == null ? null : AppSymbolIcon(a.symbol!, size: 22),
                    title: Text(
                      a.label,
                      style: TextStyle(
                        color: a.destructive ? theme.colorScheme.error : null,
                        fontWeight: a.isDefault ? FontWeight.w700 : null,
                      ),
                    ),
                    trailing: a.checked ? const AppSymbolIcon(AppSymbols.checkmark, size: 20) : null,
                    onTap: () => Navigator.pop(ctx, a.value),
                  ),
                AppListTile(key: cancelKey, title: Text(cancelLabel), onTap: () => Navigator.pop(ctx)),
              ],
            ),
          ),
        ),
      );
    },
    userInitiated: userInitiated,
    stillValid: () => context.mounted,
  );
}

/// Yes / no built on the action sheet. [confirmLabel] is the one action (red when [destructive]); false on cancel.
Future<bool> showAppConfirm(
  BuildContext context, {
  required String title,
  String? message,
  required String confirmLabel,
  bool destructive = false,
  String cancelLabel = 'Cancel',
  Key? confirmKey,
  Key? cancelKey,
  Key? sheetKey,
  bool userInitiated = true,
}) async {
  final r = await showAppActionSheet<bool>(
    context,
    title: title,
    message: message,
    actions: [AppAction(confirmLabel, true, destructive: destructive, isDefault: !destructive, key: confirmKey)],
    cancelLabel: cancelLabel,
    cancelKey: cancelKey,
    sheetKey: sheetKey,
    userInitiated: userInitiated,
  );
  return r == true;
}

// ------------------------------------------------------------------------------------------------ toast

enum AppToastKind { info, success, error }

enum ToastAnchor { bottom, top }

/// Tells toasts shown from below it where to sit. Default (no host) is the bottom; the Drive tab wraps itself in a host
/// with [ToastAnchor.top] because its bottom is the dock, the controls and the attribution.
class AppToastHost extends InheritedWidget {
  final ToastAnchor anchor;

  /// Space to keep clear below the safe area at the top (the chip row) or above the safe area at the bottom (tab bar).
  final double inset;

  /// The Drive toast band (plan 4.18): left aligned, clear of the control column, at most 380 wide. Top anchor only.
  final bool band;
  const AppToastHost({super.key, this.anchor = ToastAnchor.bottom, this.inset = 0, this.band = false, required super.child});

  static AppToastHost? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppToastHost>();

  @override
  bool updateShouldNotify(AppToastHost old) => old.anchor != anchor || old.inset != inset || old.band != band;
}

/// Space the default bottom toast keeps clear for the tab bar when no [AppToastHost] says otherwise.
const double kDefaultBottomChrome = 72;

class _ActiveToast {
  final OverlayEntry entry;
  final Timer timer;
  _ActiveToast(this.entry, this.timer);
}

_ActiveToast? _activeToast;
final ValueNotifier<String?> appToastMessage = ValueNotifier(null);

/// Removes the toast on screen, if any.
void dismissAppToast() {
  final a = _activeToast;
  _activeToast = null;
  if (a == null) return;
  a.timer.cancel();
  final entry = a.entry;
  // An entry can be attached to the overlay yet not built (timer fires before the next frame), and Overlay.remove can
  // defer detaching; so always remove, and dispose only once the frame has detached it.
  entry.remove();
  WidgetsBinding.instance.addPostFrameCallback((_) => entry.dispose());
  WidgetsBinding.instance.ensureVisualUpdate();
  appToastMessage.value = null;
}

/// Non-blocking toast. At most one is visible: a new one replaces the old. Swipe it away. Does not block touches outside
/// itself. Pass friendly text, never a raw exception string.
void showAppToast(
  BuildContext context,
  String message, {
  AppToastKind kind = AppToastKind.info,
  Duration? duration,
  String? actionLabel,
  VoidCallback? onAction,
}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  dismissAppToast();
  final host = AppToastHost.maybeOf(context);
  // A page or sheet lies over the host (a drive report over the map): the host's place would be on top of that page's
  // headline, so the message goes to the bottom.
  final covered = host?.anchor == ToastAnchor.top && !(ModalRoute.of(context)?.isCurrent ?? true);
  final anchor = covered ? ToastAnchor.bottom : (host?.anchor ?? ToastAnchor.bottom);
  final inset = covered ? Gap.l : (host?.inset ?? (anchor == ToastAnchor.bottom ? kDefaultBottomChrome : 0));
  final band = !covered && (host?.band ?? false);
  final theme = Theme.of(context);
  final life = duration ?? (kind == AppToastKind.error || actionLabel != null ? const Duration(seconds: 5) : const Duration(milliseconds: 2500));
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (ctx) => _ToastView(
      theme: theme,
      message: message,
      kind: kind,
      anchor: anchor,
      inset: inset,
      band: band,
      actionLabel: actionLabel,
      onAction: onAction == null
          ? null
          : () {
              dismissAppToast();
              onAction();
            },
      onDismiss: () {
        if (_activeToast?.entry == entry) dismissAppToast();
      },
    ),
  );
  overlay.insert(entry);
  _activeToast = _ActiveToast(entry, Timer(life, () {
    if (_activeToast?.entry == entry) dismissAppToast();
  }));
  appToastMessage.value = message;
  if (kind == AppToastKind.error) AppHaptics.error();
}

class _ToastView extends StatefulWidget {
  final ThemeData theme;
  final String message;
  final AppToastKind kind;
  final ToastAnchor anchor;
  final double inset;
  final bool band;
  final String? actionLabel;
  final VoidCallback? onAction;
  final VoidCallback onDismiss;
  const _ToastView({
    required this.theme,
    required this.message,
    required this.kind,
    required this.anchor,
    required this.inset,
    required this.band,
    required this.actionLabel,
    required this.onAction,
    required this.onDismiss,
  });

  @override
  State<_ToastView> createState() => _ToastViewState();
}

class _ToastViewState extends State<_ToastView> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: Motion.toastIn)..forward();
  double _drag = 0;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final top = widget.anchor == ToastAnchor.top;
    final cs = widget.theme.colorScheme;
    final sym = switch (widget.kind) {
      AppToastKind.info => AppSymbols.infoCircle,
      AppToastKind.success => AppSymbols.checkmarkCircleFill,
      AppToastKind.error => AppSymbols.exclamationCircle,
    };
    final reduce = Motion.reduced(context);
    final card = Theme(
      data: widget.theme,
      child: Material(
        key: const Key('app-toast'),
        color: cs.inverseSurface,
        borderRadius: BorderRadius.circular(Corners.chip),
        elevation: 4,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: Hit.min, maxWidth: Layout.sheetMaxWidth),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Gap.m, vertical: Gap.s),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppSymbolIcon(sym, size: 20, color: cs.onInverseSurface),
                const SizedBox(width: Gap.s),
                Flexible(
                  child: Text(widget.message, style: widget.theme.textTheme.bodyMedium?.copyWith(color: cs.onInverseSurface)),
                ),
                if (widget.actionLabel != null)
                  CupertinoButton(
                    key: const Key('app-toast-action'),
                    padding: const EdgeInsets.only(left: Gap.m),
                    minimumSize: const Size(Hit.min, Hit.min),
                    onPressed: widget.onAction,
                    child: Text(widget.actionLabel!, style: TextStyle(color: cs.inversePrimary, fontWeight: FontWeight.w600)),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final animated = AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final v = Curves.easeOut.transform(_c.value);
        if (reduce) return Opacity(opacity: v, child: child);
        final dy = (1 - v) * 24 * (top ? -1 : 1) + _drag;
        return Opacity(opacity: v, child: Transform.translate(offset: Offset(0, dy), child: child));
      },
      child: GestureDetector(
        onVerticalDragUpdate: (d) => setState(() => _drag = top ? (_drag + d.delta.dy).clamp(-80, 0) : (_drag + d.delta.dy).clamp(0, 80)),
        onVerticalDragEnd: (d) {
          if (_drag.abs() > 24 || (d.primaryVelocity ?? 0).abs() > 600) {
            widget.onDismiss();
          } else {
            setState(() => _drag = 0);
          }
        },
        child: card,
      ),
    );
    // The top band (Drive, plan 4.18): left aligned at 16, right edge at least 72 pt from the screen edge so it clears the 48 pt
    // control column, at most 380 wide (iPad), and always in the top half, so it can never reach the dock or the tab bar.
    return Positioned(
      left: Layout.screenMargin,
      right: top && widget.band ? 72 : Layout.screenMargin,
      top: top ? mq.padding.top + widget.inset + Gap.s : null,
      bottom: top ? null : mq.padding.bottom + mq.viewInsets.bottom + widget.inset + Gap.s,
      child: Semantics(
        liveRegion: true,
        container: true,
        label: widget.message,
        child: top && widget.band ? Align(alignment: Alignment.topLeft, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 380), child: animated)) : Center(child: animated),
      ),
    );
  }
}

// ------------------------------------------------------------------------------------------------ menu from a button

/// A button that opens a short menu: the iOS pull-down menu (CupertinoMenuAnchor) on Apple platforms; on Android a
/// Material menu from the button, or the small bottom sheet when [sheetOnAndroid] (the composer's "+", messaging plan r2
/// 4.5 rule 5). [builder] draws the button and gets the opener. Tests and tools can open it with the button's key.
class AppMenuAnchor<T> extends StatefulWidget {
  final List<AppAction<T>> actions;
  final void Function(T value) onSelected;
  final Widget Function(BuildContext context, VoidCallback open) builder;
  final bool sheetOnAndroid;
  final Key? sheetKey;
  const AppMenuAnchor({super.key, required this.actions, required this.onSelected, required this.builder, this.sheetOnAndroid = false, this.sheetKey});

  @override
  State<AppMenuAnchor<T>> createState() => _AppMenuAnchorState<T>();
}

class _AppMenuAnchorState<T> extends State<AppMenuAnchor<T>> {
  final MenuController _menu = MenuController();

  void _pick(T v) {
    AppHaptics.selection();
    widget.onSelected(v);
  }

  Future<void> _sheet() async {
    final v = await showAppActionSheet<T>(context, sheetKey: widget.sheetKey, actions: widget.actions);
    if (v != null && mounted) _pick(v);
  }

  void _open() {
    AppHaptics.selection();
    if (_menu.isOpen) {
      _menu.close();
    } else {
      _menu.open();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_apple(context) && widget.sheetOnAndroid) return widget.builder(context, () => unawaited(_sheet()));
    if (_apple(context)) {
      return CupertinoMenuAnchor(
        key: widget.sheetKey,
        controller: _menu,
        menuChildren: [
          for (final a in widget.actions)
            CupertinoMenuItem(
              key: a.key,
              isDestructiveAction: a.destructive,
              leading: a.checked ? const AppSymbolIcon(AppSymbols.checkmark, size: 18) : null, // which one is on now
              trailing: a.symbol == null ? null : AppSymbolIcon(a.symbol!, size: 20),
              onPressed: () => _pick(a.value),
              child: Semantics(selected: a.checked ? true : null, child: Text(a.label)),
            ),
        ],
        builder: (context, controller, child) => widget.builder(context, _open),
      );
    }
    // The app centers the words on its buttons, and a menu's rows are buttons too: here they start at the left.
    return TextButtonTheme(
      data: TextButtonThemeData(style: (TextButtonTheme.of(context).style ?? const ButtonStyle()).copyWith(foregroundBuilder: (_, _, child) => child ?? const SizedBox.shrink())),
      child: MenuAnchor(
      key: widget.sheetKey,
      controller: _menu,
      menuChildren: [
        for (final a in widget.actions)
          MenuItemButton(
            key: a.key,
            leadingIcon: a.symbol == null ? null : AppSymbolIcon(a.symbol!, size: 22),
            trailingIcon: a.checked ? const AppSymbolIcon(AppSymbols.checkmark, size: 20) : null,
            style: MenuItemButton.styleFrom(minimumSize: const Size(180, Hit.minAndroid)),
            onPressed: () => _pick(a.value),
            child: Semantics(
              selected: a.checked ? true : null,
              child: Text(a.label, style: a.destructive ? TextStyle(color: Theme.of(context).colorScheme.error) : null),
            ),
          ),
      ],
      builder: (context, controller, child) => widget.builder(context, _open),
    ),
    );
  }
}
