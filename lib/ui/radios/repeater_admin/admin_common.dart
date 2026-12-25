// Small pieces the repeater admin screens share.
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import 'package:flutter/material.dart';

import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_settings.dart';
import '../../design/app_surfaces.dart';
import '../../design/tokens.dart' show AppColors, Layout;
import '../../../core/time_format.dart' as tf;
import '../../theme.dart';
import 'admin_controller.dart';

/// "just now", "5 min ago", "2 h ago", "3 d ago" for [secs] seconds: the app's one wording (lib/core/time_format.dart).
String agoText(int secs) => tf.relativeDuration(Duration(seconds: secs < 0 ? 0 : secs));

/// 149365 -> "1 d 17 h", 3600 -> "1 h 0 min".
String uptimeText(int secs) {
  final d = secs ~/ 86400, h = (secs % 86400) ~/ 3600, m = (secs % 3600) ~/ 60;
  if (d > 0) return '$d d $h h';
  if (h > 0) return '$h h $m min';
  if (m > 0) return '$m min';
  return '${secs}s';
}

/// Min 48 x 48 target for tappable rows and buttons.
const Size kTarget = Size(48, 48);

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

/// A setting's value as a person reads it. The radio line comes back from the firmware as `910.5250244,62.5,7,5`.
String shownValue(SettingDef d, String? v) => d.kind == SettingKind.radio ? (parseRadioParams(v ?? '')?.toString() ?? d.display(v)) : d.display(v);

/// Asks once, then reboots. The same question everywhere a repeater can be rebooted.
Future<void> confirmAndReboot(BuildContext context, RepeaterAdminController c) async {
  final pending = c.session.pendingReboot;
  final go = await showAppActionSheet<bool>(
    context,
    title: 'Reboot ${c.snapshot?.identity.name ?? c.title}?',
    message: '${pending.isEmpty ? '' : 'The changes you saved take effect. '}It stops repeating for a few seconds, then comes back. Nothing is erased.',
    actions: const [AppAction('Reboot repeater', true, destructive: true, key: Key('dash-reboot-confirm'))],
  );
  if (go != true || !context.mounted) return;
  try {
    final r = await c.reboot('REBOOT');
    if (context.mounted) showAppToast(context, r.message);
  } on AdminException catch (e) {
    if (context.mounted) showAppToast(context, e.message, kind: AppToastKind.error);
  }
}

void showSnack(BuildContext context, String text) => showAppToast(context, text);

/// A page opened from the Settings tab (Regions, Passwords and access, Advanced).
class AdminSubPage extends StatelessWidget {
  final String title;
  final Widget child;
  const AdminSubPage({super.key, required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: Key('subpage-${title.toLowerCase().replaceAll(' ', '-')}'),
      backgroundColor: AppColors.of(context).bg,
      appBar: AppBar(title: Text(title, overflow: TextOverflow.ellipsis)),
      body: SafeArea(
        top: false,
        child: Align(alignment: Alignment.topCenter, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 720), child: child)),
      ),
    );
  }
}

/// Opens a page from the Settings tab.
Future<void> openAdminPage(BuildContext context, String title, Widget body) =>
    Navigator.of(context).push(CupertinoPageRoute<void>(builder: (_) => AdminSubPage(title: title, child: body)));

/// The scrolling body every admin page has: the same margins and width.
class AdminPageList extends StatelessWidget {
  final Key listKey;
  final List<Widget> children;
  const AdminPageList({super.key, required this.listKey, required this.children});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(key: listKey, padding: const EdgeInsets.fromLTRB(Layout.screenMargin, 0, Layout.screenMargin, Gap.xl), children: children),
        ),
      );
}

/// The repeater's clock against the phone's: "Right", "3 min behind". Null when it is not known.
String? clockText(ClockCheck? ck) {
  if (ck == null) return null;
  if (ck.isRight) return 'Right';
  final off = ck.skewSecs.abs();
  final amount = off >= 86400 ? '${off ~/ 86400} d' : (off >= 3600 ? '${off ~/ 3600} h' : (off >= 120 ? '${off ~/ 60} min' : '$off s'));
  return '$amount ${ck.skewSecs > 0 ? 'ahead' : 'behind'}';
}
