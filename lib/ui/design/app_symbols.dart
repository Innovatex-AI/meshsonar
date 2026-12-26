// AppSymbols: one name per icon the redesigned screens use (manifest: symbols_manifest.md).
//
// Spike S14 outcome (WP0): the plan wanted an icon font built from exported SF Symbols. The SF Symbols licence could not
// be verified here (SF Symbols.app is not installed on this machine, and Apple's text forbids using the glyphs outside
// Apple-platform apps and, in the common reading, shipping them in a font file), so the documented default is taken: every symbol
// resolves to an open-licence glyph, CupertinoIcons (MIT, already a dependency) on Apple platforms and Material Icons
// (Apache 2.0) on Android. The `AppSymbol` API is the seam: swapping to a bundled symbol font later changes this file only.
//
// Coordinator update (chat spikes, PR #132 S14): do not export SF Symbols into a font or SVG; open-licence Lucide/Phosphor SVGs may
// be added later behind this same API (record each licence in symbols_manifest.md). None are needed yet: CupertinoIcons covers every row.
//
// This file and app_surfaces.dart are the ONLY places allowed to name `Icons.` (the Android branch); the lint test
// (test/lint/widget_ban_test.dart) enforces that.
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';

/// One symbol: the SF Symbol name it stands for and the glyph used on each platform family.
@immutable
class AppSymbol {
  final String sfName;
  final IconData apple;
  final IconData material;
  const AppSymbol(this.sfName, this.apple, this.material);
}

abstract final class AppSymbols {
  // Tabs and places
  static const car = AppSymbol('car', CupertinoIcons.car, Icons.directions_car_outlined);
  static const carFill = AppSymbol('car.fill', CupertinoIcons.car_fill, Icons.directions_car);
  static const message = AppSymbol('message', CupertinoIcons.chat_bubble, Icons.chat_bubble_outline);
  static const checkmarkBubble = AppSymbol('checkmark.bubble', CupertinoIcons.checkmark_alt_circle, Icons.mark_chat_read_outlined);
  static const messageFill = AppSymbol('message.fill', CupertinoIcons.chat_bubble_fill, Icons.chat_bubble);
  static const chartBar = AppSymbol('chart.bar', CupertinoIcons.chart_bar, Icons.bar_chart);
  static const ellipsisCircle = AppSymbol('ellipsis.circle', CupertinoIcons.ellipsis_circle, Icons.more_horiz);
  static const map = AppSymbol('map', CupertinoIcons.map, Icons.map_outlined);
  static const mapFill = AppSymbol('map.fill', CupertinoIcons.map_fill, Icons.map);

  // People
  static const person = AppSymbol('person', CupertinoIcons.person, Icons.person_outline);
  static const personFill = AppSymbol('person.fill', CupertinoIcons.person_fill, Icons.person);
  static const person2 = AppSymbol('person.2', CupertinoIcons.person_2, Icons.people_outline);
  static const person2Fill = AppSymbol('person.2.fill', CupertinoIcons.person_2_fill, Icons.people);
  static const personBadgePlus = AppSymbol('person.badge.plus', CupertinoIcons.person_badge_plus, Icons.person_add_outlined);

  // Navigation and controls
  static const chevronRight = AppSymbol('chevron.right', CupertinoIcons.chevron_right, Icons.chevron_right);
  static const chevronLeft = AppSymbol('chevron.left', CupertinoIcons.chevron_left, Icons.chevron_left);
  static const chevronDown = AppSymbol('chevron.down', CupertinoIcons.chevron_down, Icons.expand_more);
  static const chevronUp = AppSymbol('chevron.up', CupertinoIcons.chevron_up, Icons.expand_less);
  static const plus = AppSymbol('plus', CupertinoIcons.plus, Icons.add);
  static const minus = AppSymbol('minus', CupertinoIcons.minus, Icons.remove);
  static const xmark = AppSymbol('xmark', CupertinoIcons.xmark, Icons.close);
  static const xmarkCircleFill = AppSymbol('xmark.circle.fill', CupertinoIcons.xmark_circle_fill, Icons.cancel);
  static const checkmark = AppSymbol('checkmark', CupertinoIcons.check_mark, Icons.check);
  static const checkmarkCircleFill = AppSymbol('checkmark.circle.fill', CupertinoIcons.check_mark_circled_solid, Icons.check_circle);
  static const arrowClockwise = AppSymbol('arrow.clockwise', CupertinoIcons.arrow_clockwise, Icons.refresh);
  /// Undo and Redo (build 77, Plan menu: they used the back and forward chevrons).
  static const undo = AppSymbol('arrow.uturn.backward', CupertinoIcons.arrow_uturn_left, Icons.undo);
  static const redo = AppSymbol('arrow.uturn.forward', CupertinoIcons.arrow_uturn_right, Icons.redo);
  static const ellipsis = AppSymbol('ellipsis', CupertinoIcons.ellipsis, Icons.more_horiz);
  static const magnifyingglass = AppSymbol('magnifyingglass', CupertinoIcons.search, Icons.search);
  static const lineDecrease = AppSymbol('line.3.horizontal.decrease', CupertinoIcons.line_horizontal_3_decrease, Icons.filter_list);
  static const layers = AppSymbol('square.stack.3d.up', CupertinoIcons.square_stack_3d_up, Icons.layers_outlined);
  static const squareAndArrowUp = AppSymbol('square.and.arrow.up', CupertinoIcons.share, Icons.ios_share);
  static const squareAndArrowDown = AppSymbol('square.and.arrow.down', CupertinoIcons.square_arrow_down, Icons.download_outlined);
  static const camera = AppSymbol('camera', CupertinoIcons.camera, Icons.photo_camera_outlined);
  static const photo = AppSymbol('photo', CupertinoIcons.photo, Icons.photo_outlined);
  static const docOnDoc = AppSymbol('doc.on.doc', CupertinoIcons.doc_on_doc, Icons.copy);
  static const circle = AppSymbol('circle', CupertinoIcons.circle, Icons.radio_button_unchecked);
  static const faceSmiling = AppSymbol('face.smiling', CupertinoIcons.smiley, Icons.add_reaction_outlined);
  static const arrowshapeTurnUpLeft = AppSymbol('arrowshape.turn.up.left', CupertinoIcons.reply, Icons.reply);
  static const trash = AppSymbol('trash', CupertinoIcons.trash, Icons.delete_outline);
  static const pin = AppSymbol('pin', CupertinoIcons.pin, Icons.push_pin_outlined);
  static const pinFill = AppSymbol('pin.fill', CupertinoIcons.pin_fill, Icons.push_pin);
  static const paperplaneFill = AppSymbol('paperplane.fill', CupertinoIcons.paperplane_fill, Icons.send);
  static const arrowUpCircleFill = AppSymbol('arrow.up.circle.fill', CupertinoIcons.arrow_up_circle_fill, Icons.arrow_circle_up);

  // Status
  static const star = AppSymbol('star', CupertinoIcons.star, Icons.star_border);
  static const starFill = AppSymbol('star.fill', CupertinoIcons.star_fill, Icons.star);
  static const bell = AppSymbol('bell', CupertinoIcons.bell, Icons.notifications_none);
  static const bellSlash = AppSymbol('bell.slash', CupertinoIcons.bell_slash, Icons.notifications_off_outlined);
  static const exclamationTriangle = AppSymbol('exclamationmark.triangle', CupertinoIcons.exclamationmark_triangle, Icons.warning_amber);
  static const exclamationCircle = AppSymbol('exclamationmark.circle', CupertinoIcons.exclamationmark_circle, Icons.error_outline);
  static const infoCircle = AppSymbol('info.circle', CupertinoIcons.info, Icons.info_outline);
  static const lock = AppSymbol('lock', CupertinoIcons.lock, Icons.lock_outline);
  static const lockFill = AppSymbol('lock.fill', CupertinoIcons.lock_fill, Icons.lock);
  static const clock = AppSymbol('clock', CupertinoIcons.clock, Icons.schedule);
  static const flag = AppSymbol('flag', CupertinoIcons.flag, Icons.flag_outlined);
  static const gear = AppSymbol('gearshape', CupertinoIcons.gear, Icons.settings_outlined);
  static const gearFill = AppSymbol('gearshape.fill', CupertinoIcons.gear_solid, Icons.settings);
  static const wrench = AppSymbol('wrench.and.screwdriver', CupertinoIcons.wrench, Icons.handyman_outlined);
  static const wrenchFill = AppSymbol('wrench.and.screwdriver.fill', CupertinoIcons.wrench_fill, Icons.handyman);

  // Radio and location
  static const location = AppSymbol('location', CupertinoIcons.location, Icons.near_me_outlined);
  static const locationFill = AppSymbol('location.fill', CupertinoIcons.location_fill, Icons.near_me);
  static const antenna = AppSymbol('antenna.radiowaves.left.and.right', CupertinoIcons.antenna_radiowaves_left_right, Icons.settings_input_antenna);
  static const wifi = AppSymbol('wifi', CupertinoIcons.wifi, Icons.wifi);
  static const bolt = AppSymbol('bolt', CupertinoIcons.bolt, Icons.bolt);
  static const battery = AppSymbol('battery.75', CupertinoIcons.battery_75_percent, Icons.battery_5_bar);
  static const thermometer = AppSymbol('thermometer', CupertinoIcons.thermometer, Icons.thermostat);
  static const tray = AppSymbol('tray', CupertinoIcons.tray, Icons.inbox_outlined);
  static const waveform = AppSymbol('waveform', CupertinoIcons.waveform, Icons.graphic_eq);

  // Contact profile tiles (Chat WP6a)
  static const route = AppSymbol('point.topleft.down.to.point.bottomright.curvepath.fill', CupertinoIcons.arrow_branch, Icons.route);
  static const gauge = AppSymbol('gauge.with.dots.needle.67percent', CupertinoIcons.gauge, Icons.speed);
  static const bubbles = AppSymbol('bubble.left.and.bubble.right.fill', CupertinoIcons.bubble_left_bubble_right_fill, Icons.forum);
  static const qrcode = AppSymbol('qrcode', CupertinoIcons.qrcode, Icons.qr_code_2);
  // Chat list (WP2)
  static const squareAndPencil = AppSymbol('square.and.pencil', CupertinoIcons.square_pencil, Icons.edit_square);
  static const globe = AppSymbol('globe', CupertinoIcons.globe, Icons.public);
  static const numberSign = AppSymbol('number', CupertinoIcons.number, Icons.tag);
  static const exclamationCircleFill = AppSymbol('exclamationmark.circle.fill', CupertinoIcons.exclamationmark_circle_fill, Icons.error);

  // Chat (messaging plan r2, MeshCore One flow)
  static const arrowUp = AppSymbol('arrow.up', CupertinoIcons.arrow_up, Icons.arrow_upward);
  static const arrowDown = AppSymbol('arrow.down', CupertinoIcons.arrow_down, Icons.arrow_downward);
  static const repeatArrows = AppSymbol('arrow.2.squarepath', CupertinoIcons.arrow_2_squarepath, Icons.repeat);
  static const clockAdjusted = AppSymbol('clock.badge.exclamationmark', CupertinoIcons.clock, Icons.history_toggle_off);
  static const door = AppSymbol('door.left.hand.open', CupertinoIcons.person_3, Icons.meeting_room_outlined);

  // Repeater login and admin
  static const dice = AppSymbol('dice', CupertinoIcons.shuffle, Icons.casino_outlined);
  static const eye = AppSymbol('eye', CupertinoIcons.eye, Icons.visibility_outlined);
  static const eyeSlash = AppSymbol('eye.slash', CupertinoIcons.eye_slash, Icons.visibility_off_outlined);
  static const key = AppSymbol('key', Icons.key_outlined, Icons.key_outlined);
  static const terminal = AppSymbol('chevron.left.forwardslash.chevron.right', CupertinoIcons.chevron_left_slash_chevron_right, Icons.terminal);
  static const shield = AppSymbol('shield', CupertinoIcons.shield, Icons.shield_outlined);
  static const mappin = AppSymbol('mappin.and.ellipse', CupertinoIcons.map_pin_ellipse, Icons.place_outlined);
  static const questionCircle = AppSymbol('questionmark.circle', CupertinoIcons.question_circle, Icons.help_outline);
  static const listBullet = AppSymbol('list.bullet', CupertinoIcons.list_bullet, Icons.list);
  static const square = AppSymbol('square', CupertinoIcons.square, Icons.check_box_outline_blank);
  static const checkmarkSquare = AppSymbol('checkmark.square.fill', CupertinoIcons.checkmark_square_fill, Icons.check_box);
  static const sliders = AppSymbol('slider.horizontal.3', CupertinoIcons.slider_horizontal_3, Icons.tune);
  static const arrowTurnDownRight = AppSymbol('arrow.turn.down.right', CupertinoIcons.arrow_turn_down_right, Icons.subdirectory_arrow_right);

  /// Every symbol, for the manifest test and the gallery.
  static const List<AppSymbol> all = [
    car, carFill, message, messageFill, chartBar, ellipsisCircle, map, mapFill, //
    person, personFill, person2, person2Fill, personBadgePlus, //
    chevronRight, chevronLeft, chevronDown, chevronUp, plus, minus, xmark, xmarkCircleFill, checkmark,
    checkmarkCircleFill, ellipsis, magnifyingglass, lineDecrease, layers, squareAndArrowUp, docOnDoc, trash, pin,
    pinFill, paperplaneFill, arrowUpCircleFill, //
    star, starFill, bell, bellSlash, exclamationTriangle, exclamationCircle, infoCircle, lock, lockFill, clock, flag,
    gear, gearFill, wrench, wrenchFill, //
    location, locationFill, antenna, wifi, bolt, battery, thermometer, tray, waveform, //
    route, gauge, bubbles, qrcode,
    squareAndPencil, globe, numberSign, exclamationCircleFill, checkmarkBubble, squareAndArrowDown, camera, photo, arrowClockwise,
    undo, redo, faceSmiling, arrowshapeTurnUpLeft, circle, arrowUp, arrowDown, repeatArrows, clockAdjusted, door, //
    dice, eye, eyeSlash, key, terminal, shield, mappin, questionCircle, listBullet, square, checkmarkSquare, sliders, arrowTurnDownRight,
  ];
}

/// Draws an [AppSymbol] at [size] in the text colour (or [color]). Scales with text when [scaleWithText] is set.
class AppSymbolIcon extends StatelessWidget {
  final AppSymbol symbol;
  final double size;
  final Color? color;
  final String? semanticLabel;
  final bool scaleWithText;
  const AppSymbolIcon(this.symbol, {super.key, this.size = 22, this.color, this.semanticLabel, this.scaleWithText = true});

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).platform;
    final apple = p == TargetPlatform.iOS || p == TargetPlatform.macOS;
    final s = scaleWithText ? MediaQuery.textScalerOf(context).scale(size) : size;
    return Icon(apple ? symbol.apple : symbol.material, size: s, color: color, semanticLabel: semanticLabel);
  }
}
