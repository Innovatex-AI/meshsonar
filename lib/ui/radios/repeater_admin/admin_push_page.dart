// Stats push: what the repeater sends about itself over LoRa, with the same switches as meshsonar.com/tools/repeater. It loads when the page
// opens. Nothing is sent before the check mark, which sends only what changed: every command is a packet on the air.
import 'package:flutter/material.dart';

import '../../../radio/repeater_push.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/app_widgets.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';

class StatsPushPage extends StatefulWidget {
  final RepeaterAdminController controller;
  const StatsPushPage({super.key, required this.controller});

  @override
  State<StatsPushPage> createState() => _StatsPushPageState();
}

class _StatsPushPageState extends State<StatsPushPage> {
  RepeaterAdminController get c => widget.controller;
  final _hops = TextEditingController();

  /// As changed here; null while it is what the repeater has.
  PushSettings? _edited;
  String? _problem;
  bool _saving = false, _sending = false;

  @override
  void initState() {
    super.initState();
    _hops.addListener(_typed);
    WidgetsBinding.instance.addPostFrameCallback((_) => c.loadPush());
  }

  @override
  void dispose() {
    _hops.dispose();
    super.dispose();
  }

  void _typed() => setState(() => _problem = null);

  void _edit(PushSettings s) => setState(() {
        _edited = s;
        _problem = null;
      });

  Future<void> _save(PushSettings from, PushSettings next) async {
    FocusManager.instance.primaryFocus?.unfocus();
    final why = next.problem(from, _hops.text);
    if (why != null) return setState(() => _problem = why);
    setState(() => _saving = true);
    final ok = await runAndSay(context, () => c.savePush(next, hops: _hops.text));
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (ok) {
        _edited = null;
        _hops.clear();
      }
    });
  }

  Future<void> _sendNow() async {
    setState(() => _sending = true);
    await runAndSay(context, c.sendPushNow);
    if (mounted) setState(() => _sending = false);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final has = c.push, s = _edited ?? has, problem = c.notices['push'];
          final changed = has != null && s != null && has.changesTo(s, hops: _hops.text).isNotEmpty || has != null && s?.route == PushRoute.path && has.route != PushRoute.path;
          return AdminPage(
            controller: c,
            title: 'Stats push',
            saysWaiting: has == null,
            actions: [
              if (_saving)
                const SizedBox(width: 48, child: AdminBusy())
              else if (has != null && s != null)
                AdminIcon(
                    key: const Key('page-save'),
                    symbol: AppSymbols.checkmark,
                    label: 'Save',
                    color: AppColors.of(context).accent,
                    onTap: changed && !_sending ? () => _save(has, s) : null),
            ],
            body: has == null || s == null
                ? AdminEmpty(
                    symbol: AppSymbols.antenna,
                    title: c.loadingPush ? 'Loading its settings' : (c.pushMissing ? 'This firmware does not have it' : 'The settings did not load'),
                    text: c.pushMissing
                        ? 'With MeshSonar\'s repeater firmware it sends its own battery, signal and neighbors over LoRa, and you see them without logging in. Get it at meshsonar.com/firmware/repeater.'
                        : (problem?.text ?? ''),
                    busy: c.loadingPush,
                    waiting: c.waitingLine,
                    button: 'Retry',
                    buttonKey: const Key('push-retry'),
                    onTap: c.loadPush)
                : _form(context, has, s, problem?.text),
          );
        },
      );

  Widget _form(BuildContext context, PushSettings has, PushSettings s, String? problem) {
    final edit = _saving ? null : _edit;
    Widget title(String t) => Padding(
          padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.l, Layout.screenMargin, Gap.xs),
          child: Semantics(header: true, child: Text(t, style: AppType.headline.copyWith(color: AppColors.of(context).textPrimary))),
        );
    List<int> withNow(List<int> usual, int now) => usual.contains(now) ? usual : ([...usual, now]..sort());
    return SingleChildScrollView(
      key: const Key('admin-push'),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.only(bottom: Gap.xl),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (problem != null) AdminBanner(problem, key: const Key('push-problem'), kind: BannerKind.warning),
        const AdminBanner('It sends its own signed stats over LoRa. Observers that hear it pass them to MeshSonar. Passwords, keys, contacts and position are never sent.'),
        AppSwitchTile(
            key: const Key('push-on'),
            title: 'Send stats',
            subtitle: s.fields.isEmpty ? 'Choose something to send first' : null,
            value: s.on && s.fields.isNotEmpty,
            onChanged: edit == null || s.fields.isEmpty ? null : (v) => edit(s.copyWith(on: v))),
        AppSwitchTile(
            key: const Key('push-alerts'),
            title: 'Alerts',
            subtitle: 'Restart, low battery, noise jump. 3 an hour at most',
            value: s.alerts,
            onChanged: edit == null ? null : (v) => edit(s.copyWith(alerts: v))),
        AdminPicker<int>(
            fieldKey: const Key('push-interval'),
            label: 'Send every',
            value: s.intervalMinutes,
            choices: withNow(pushIntervals, s.intervalMinutes),
            text: pushMinutesText,
            onPick: (v) => edit?.call(s.copyWith(intervalMinutes: v))),
        AdminPicker<int>(
            fieldKey: const Key('push-slow'),
            label: 'Neighbors and radio every',
            value: s.slowHours,
            choices: withNow(pushSlowHours, s.slowHours),
            text: pushHoursText,
            onPick: (v) => edit?.call(s.copyWith(slowHours: v))),
        AdminPicker<PushRoute>(
            fieldKey: const Key('push-route'),
            label: 'How it travels',
            value: s.route,
            choices: PushRoute.values,
            text: (r) => r.label,
            onPick: (v) => edit?.call(s.copyWith(route: v))),
        if (s.route == PushRoute.path)
          AdminField(
              fieldKey: const Key('push-hops'),
              label: 'Repeater IDs, up to 3',
              text: _hops,
              hint: has.route == PushRoute.path ? 'Empty keeps the saved path' : 'a1b2,c3d4',
              problem: _problem),
        title('What is sent'),
        for (final (id, name, what) in pushFields)
          AppSwitchTile(
              key: Key('push-field-$id'),
              title: name,
              subtitle: what,
              value: s.fields.contains(id),
              onChanged: edit == null ? null : (v) => edit(s.copyWith(fields: v ? {...s.fields, id} : s.fields.difference({id})))),
        if (has.on)
          Padding(
            padding: const EdgeInsets.all(Layout.screenMargin),
            child: AdminButton(key: const Key('push-now'), label: 'Send now', plain: true, busy: _sending, onTap: _saving || _sending ? null : _sendNow),
          ),
      ]),
    );
  }
}
