// List rows that fit a small phone at the largest accessibility text sizes (build 91, phones first: Andy 2026-12-06).
//
// On an iPhone SE at AX5, a ListTile keeps its leading icon column and its chevron, so the title gets a few letters per
// line and words break in the middle ("Leaderbo / ard", "Telemetr / y", "Auto-connec / t"). Apple's own lists drop
// decoration at those sizes. [AppListTile] and [AppSwitchListTile] are drop-in replacements for ListTile and
// SwitchListTile that do the same from AX2 up (text 1.9x and more):
//  - a leading icon goes (an icon alone, maybe padded or in a badge); a status dot, a number, an avatar or a control stays;
//  - a trailing chevron goes (the whole row is still the tap); any other trailing (a value, a switch, a button) stays;
//  - a switch row keeps its switch and drops its secondary icon.
// Below AX2 they are exactly ListTile / SwitchListTile. The [key] is passed to the inner tile, so finders and
// `tester.widget<ListTile>(find.byKey(..))` see the same tile as before.
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';

import 'app_symbols.dart';

/// True from about AX2 (body text 1.9x) up: the size where icon columns cost more than they help on a phone.
bool largeAccessibilityText(BuildContext context) => MediaQuery.textScalerOf(context).scale(17) >= 17 * 1.9;

/// [name] with places to break at the largest text: "OH.FRA.KnollsRepeater" then wraps after a dot, not inside "Knolls".
/// Other sizes get the name as it is.
String nameToWrap(BuildContext context, String name) =>
    largeAccessibilityText(context) ? name.replaceAllMapped(RegExp(r'[._/&-](?=\S)'), (m) => '${m[0]}\u200B') : name;

bool _isChevron(Widget? w) {
  if (w is CupertinoListTileChevron) return true;
  if (w is AppSymbolIcon) return w.symbol == AppSymbols.chevronRight;
  if (w is Icon) {
    final i = w.icon;
    return i == Icons.chevron_right ||
        i == Icons.chevron_right_rounded ||
        i == Icons.arrow_forward_ios ||
        i == Icons.arrow_forward_ios_rounded ||
        i == CupertinoIcons.chevron_right ||
        i == CupertinoIcons.chevron_forward;
  }
  return false;
}

/// A leading widget that is only an icon (maybe padded, sized, centred or labelled): decoration the row can lose. Anything
/// else (a status dot, a numbered badge, an avatar, a checkbox) carries meaning and stays.
bool _isIconOnly(Widget? w, [int depth = 0]) {
  if (w == null || depth > 3) return false;
  if (w is Icon || w is AppSymbolIcon) return true;
  final child = switch (w) {
    Padding(:final child) => child,
    SizedBox(:final child) => child,
    Center(:final child) => child,
    Align(:final child) => child,
    Container(:final child) => child,
    Semantics(:final child) => child,
    ExcludeSemantics(:final child) => child,
    IconTheme(:final child) => child,
    _ => null,
  };
  return _isIconOnly(child, depth + 1);
}

class AppListTile extends StatelessWidget {
  final Key? tileKey;
  final Widget? leading, title, subtitle, trailing;
  final bool? isThreeLine, dense, enableFeedback;
  final VisualDensity? visualDensity;
  final ShapeBorder? shape;
  final ListTileStyle? style;
  final Color? selectedColor, iconColor, textColor, focusColor, hoverColor, splashColor, tileColor, selectedTileColor;
  final TextStyle? titleTextStyle, subtitleTextStyle, leadingAndTrailingTextStyle;
  final EdgeInsetsGeometry? contentPadding;
  final bool enabled, selected, autofocus;
  final GestureTapCallback? onTap;
  final GestureLongPressCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;
  final MouseCursor? mouseCursor;
  final FocusNode? focusNode;
  final double? horizontalTitleGap, minVerticalPadding, minLeadingWidth, minTileHeight;
  final ListTileTitleAlignment? titleAlignment;

  const AppListTile({
    Key? key,
    this.leading,
    this.title,
    this.subtitle,
    this.trailing,
    this.isThreeLine,
    this.dense,
    this.visualDensity,
    this.shape,
    this.style,
    this.selectedColor,
    this.iconColor,
    this.textColor,
    this.titleTextStyle,
    this.subtitleTextStyle,
    this.leadingAndTrailingTextStyle,
    this.contentPadding,
    this.enabled = true,
    this.onTap,
    this.onLongPress,
    this.onFocusChange,
    this.mouseCursor,
    this.selected = false,
    this.focusColor,
    this.hoverColor,
    this.splashColor,
    this.focusNode,
    this.autofocus = false,
    this.tileColor,
    this.selectedTileColor,
    this.enableFeedback,
    this.horizontalTitleGap,
    this.minVerticalPadding,
    this.minLeadingWidth,
    this.minTileHeight,
    this.titleAlignment,
  })  : tileKey = key,
        super(key: null);

  @override
  Widget build(BuildContext context) {
    final large = largeAccessibilityText(context);
    final lead = large && _isIconOnly(leading) ? null : leading;
    final trail = large && _isChevron(trailing) ? null : trailing;
    return ListTile(
      key: tileKey,
      leading: lead,
      title: title,
      subtitle: subtitle,
      trailing: trail,
      isThreeLine: isThreeLine,
      dense: dense,
      visualDensity: visualDensity,
      shape: shape,
      style: style,
      selectedColor: selectedColor,
      iconColor: iconColor,
      textColor: textColor,
      titleTextStyle: titleTextStyle,
      subtitleTextStyle: subtitleTextStyle,
      leadingAndTrailingTextStyle: leadingAndTrailingTextStyle,
      contentPadding: contentPadding,
      enabled: enabled,
      onTap: onTap,
      onLongPress: onLongPress,
      onFocusChange: onFocusChange,
      mouseCursor: mouseCursor,
      selected: selected,
      focusColor: focusColor,
      hoverColor: hoverColor,
      splashColor: splashColor,
      focusNode: focusNode,
      autofocus: autofocus,
      tileColor: tileColor,
      selectedTileColor: selectedTileColor,
      enableFeedback: enableFeedback,
      horizontalTitleGap: horizontalTitleGap,
      minVerticalPadding: minVerticalPadding,
      minLeadingWidth: minLeadingWidth,
      minTileHeight: minTileHeight,
      titleAlignment: titleAlignment,
    );
  }
}

class AppSwitchListTile extends StatelessWidget {
  final Key? tileKey;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeThumbColor, activeTrackColor, inactiveThumbColor, inactiveTrackColor, tileColor, selectedTileColor, hoverColor;
  final WidgetStateProperty<Color?>? thumbColor, trackColor, trackOutlineColor;
  final WidgetStateProperty<Icon?>? thumbIcon;
  final MaterialTapTargetSize? materialTapTargetSize;
  final DragStartBehavior dragStartBehavior;
  final MouseCursor? mouseCursor;
  final WidgetStateProperty<Color?>? overlayColor;
  final double? splashRadius, horizontalTitleGap, minVerticalPadding, minLeadingWidth, minTileHeight;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;
  final bool autofocus, selected;
  final Widget? title, subtitle, secondary;
  final bool? isThreeLine, dense, enableFeedback;
  final EdgeInsetsGeometry? contentPadding;
  final ListTileControlAffinity? controlAffinity;
  final ShapeBorder? shape;
  final VisualDensity? visualDensity;

  /// Built with SwitchListTile.adaptive.
  final bool adaptive;

  const AppSwitchListTile({
    Key? key,
    required this.value,
    required this.onChanged,
    this.activeThumbColor,
    this.activeTrackColor,
    this.inactiveThumbColor,
    this.inactiveTrackColor,
    this.thumbColor,
    this.trackColor,
    this.trackOutlineColor,
    this.thumbIcon,
    this.materialTapTargetSize,
    this.dragStartBehavior = DragStartBehavior.start,
    this.mouseCursor,
    this.overlayColor,
    this.splashRadius,
    this.focusNode,
    this.onFocusChange,
    this.autofocus = false,
    this.tileColor,
    this.title,
    this.subtitle,
    this.isThreeLine,
    this.dense,
    this.contentPadding,
    this.secondary,
    this.selected = false,
    this.controlAffinity,
    this.shape,
    this.selectedTileColor,
    this.visualDensity,
    this.enableFeedback,
    this.horizontalTitleGap,
    this.minVerticalPadding,
    this.minLeadingWidth,
    this.minTileHeight,
    this.hoverColor,
  })  : tileKey = key,
        adaptive = false,
        super(key: null);

  const AppSwitchListTile.adaptive({
    Key? key,
    required this.value,
    required this.onChanged,
    this.activeThumbColor,
    this.activeTrackColor,
    this.inactiveThumbColor,
    this.inactiveTrackColor,
    this.thumbColor,
    this.trackColor,
    this.trackOutlineColor,
    this.thumbIcon,
    this.materialTapTargetSize,
    this.dragStartBehavior = DragStartBehavior.start,
    this.mouseCursor,
    this.overlayColor,
    this.splashRadius,
    this.focusNode,
    this.onFocusChange,
    this.autofocus = false,
    this.tileColor,
    this.title,
    this.subtitle,
    this.isThreeLine,
    this.dense,
    this.contentPadding,
    this.secondary,
    this.selected = false,
    this.controlAffinity,
    this.shape,
    this.selectedTileColor,
    this.visualDensity,
    this.enableFeedback,
    this.horizontalTitleGap,
    this.minVerticalPadding,
    this.minLeadingWidth,
    this.minTileHeight,
    this.hoverColor,
  })  : tileKey = key,
        adaptive = true,
        super(key: null);

  @override
  Widget build(BuildContext context) {
    final sec = largeAccessibilityText(context) ? null : secondary;
    if (adaptive) {
      return SwitchListTile.adaptive(
        key: tileKey,
        value: value,
        onChanged: onChanged,
        activeThumbColor: activeThumbColor,
        // An iPhone switch is green unless told: the app's switches are orange.
        activeTrackColor: activeTrackColor ?? Theme.of(context).colorScheme.primary,
        inactiveThumbColor: inactiveThumbColor,
        inactiveTrackColor: inactiveTrackColor,
        thumbColor: thumbColor,
        trackColor: trackColor,
        trackOutlineColor: trackOutlineColor,
        thumbIcon: thumbIcon,
        materialTapTargetSize: materialTapTargetSize,
        dragStartBehavior: dragStartBehavior,
        mouseCursor: mouseCursor,
        overlayColor: overlayColor,
        splashRadius: splashRadius,
        focusNode: focusNode,
        onFocusChange: onFocusChange,
        autofocus: autofocus,
        tileColor: tileColor,
        title: title,
        subtitle: subtitle,
        isThreeLine: isThreeLine,
        dense: dense,
        contentPadding: contentPadding,
        secondary: sec,
        selected: selected,
        controlAffinity: controlAffinity,
        shape: shape,
        selectedTileColor: selectedTileColor,
        visualDensity: visualDensity,
        enableFeedback: enableFeedback,
        horizontalTitleGap: horizontalTitleGap,
        minVerticalPadding: minVerticalPadding,
        minLeadingWidth: minLeadingWidth,
        minTileHeight: minTileHeight,
        hoverColor: hoverColor,
      );
    }
    return SwitchListTile(
      key: tileKey,
      value: value,
      onChanged: onChanged,
      activeThumbColor: activeThumbColor,
      activeTrackColor: activeTrackColor,
      inactiveThumbColor: inactiveThumbColor,
      inactiveTrackColor: inactiveTrackColor,
      thumbColor: thumbColor,
      trackColor: trackColor,
      trackOutlineColor: trackOutlineColor,
      thumbIcon: thumbIcon,
      materialTapTargetSize: materialTapTargetSize,
      dragStartBehavior: dragStartBehavior,
      mouseCursor: mouseCursor,
      overlayColor: overlayColor,
      splashRadius: splashRadius,
      focusNode: focusNode,
      onFocusChange: onFocusChange,
      autofocus: autofocus,
      tileColor: tileColor,
      title: title,
      subtitle: subtitle,
      isThreeLine: isThreeLine,
      dense: dense,
      contentPadding: contentPadding,
      secondary: sec,
      selected: selected,
      controlAffinity: controlAffinity,
      shape: shape,
      selectedTileColor: selectedTileColor,
      visualDensity: visualDensity,
      enableFeedback: enableFeedback,
      horizontalTitleGap: horizontalTitleGap,
      minVerticalPadding: minVerticalPadding,
      minLeadingWidth: minLeadingWidth,
      minTileHeight: minTileHeight,
      hoverColor: hoverColor,
    );
  }
}
