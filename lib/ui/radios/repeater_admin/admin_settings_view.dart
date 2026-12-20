// Settings, laid out like MeshCore One's repeater settings: closed sections, each read from the repeater only when the person
// opens it (one `get` per setting in it), with a refresh arrow after that. A tap on a row opens the editor sheet, which is the
// only way anything is written. Device shows the firmware line (`ver`) on request; the observer uplink is read-only.
import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator, CupertinoButton;
import 'package:flutter/material.dart';

import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_settings.dart';
import '../../design/app_symbols.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import 'admin_common.dart';
import 'admin_controller.dart';
import 'dashboard_widgets.dart';
import 'setting_editor_sheet.dart';

class AdminSettingsView extends StatefulWidget {
  final RepeaterAdminController controller;
  const AdminSettingsView({super.key, required this.controller});

  @override
  State<AdminSettingsView> createState() => _AdminSettingsViewState();
}

class _AdminSettingsViewState extends State<AdminSettingsView> {
  RepeaterAdminController get c => widget.controller;

  /// Open sections. All start closed: nothing is read until one is opened.
  final Set<String> _open = {};

  static const _sections = [
    ('identity', 'Name and location'),
    ('radio', 'Radio'),
    ('behaviour', 'Repeating and announces'),
    ('advanced', 'Advanced'),
  ];

  void _toggle(String id) {
    setState(() => _open.contains(id) ? _open.remove(id) : _open.add(id));
    if (_open.contains(id)) c.loadSection(id);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        if (!c.isAdmin) {
          return const Padding(
            padding: EdgeInsets.all(Gap.xl),
            child: Center(child: Text('You are logged in as a guest. Log in with the admin password to change settings.', key: Key('settings-guest'), textAlign: TextAlign.center)),
          );
        }
        return Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: ListView(
              key: const Key('admin-settings'),
              padding: const EdgeInsets.fromLTRB(Layout.screenMargin, Gap.s, Layout.screenMargin, Gap.xl),
              children: [
                if (c.notices['settings'] != null) NoticeBanner(c.notices['settings']!, bannerKey: const Key('settings-notice')),
                if (c.session.pendingReboot.isNotEmpty) _rebootBanner(context),
                for (final (id, title) in _sections)
                  if (c.section(id).isNotEmpty) _section(context, id, title),
                _deviceGroup(context),
                if (c.isObserverBuild) _observer(context),
                Padding(
                  padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, 0),
                  child: Text('A section asks the repeater for its values when you open it. Passwords are under Passwords and access.',
                      style: AppType.footnote.copyWith(color: AppColors.of(context).textMuted)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ---- one section: header row (open / close, refresh), then its rows when open

  Widget _section(BuildContext context, String id, String title) {
    final colors = AppColors.of(context);
    final open = _open.contains(id);
    final loading = c.loadingSections.contains(id);
    final defs = c.section(id);
    final header = Semantics(
      button: true,
      label: '$title, ${open ? 'open' : 'closed'}',
      excludeSemantics: true,
      onTap: () => _toggle(id),
      child: GestureDetector(
        key: Key('section-$id'),
        behavior: HitTestBehavior.opaque,
        onTap: () => _toggle(id),
        child: Container(
          constraints: const BoxConstraints(minHeight: Hit.min),
          padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.s, Gap.s),
          child: Row(children: [
            Expanded(child: Text(title, style: AppType.body.copyWith(fontWeight: FontWeight.w600, color: colors.textPrimary))),
            if (loading) const Padding(padding: EdgeInsets.only(right: Gap.s), child: CupertinoActivityIndicator(radius: 8)),
            if (open && !loading && c.readSections.contains(id))
              CupertinoButton(
                key: Key('section-refresh-$id'),
                minimumSize: const Size(Hit.min, Hit.min),
                padding: EdgeInsets.zero,
                onPressed: () => c.loadSection(id, force: true),
                child: AppSymbolIcon(AppSymbols.arrowClockwise, size: 18, color: colors.accent),
              ),
            Padding(
              padding: const EdgeInsets.only(left: Gap.xs, right: Gap.s),
              child: AppSymbolIcon(open ? AppSymbols.chevronDown : AppSymbols.chevronRight, size: 14, color: colors.textMuted),
            ),
          ]),
        ),
      ),
    );
    return InsetGroup(
      groupKey: Key('group-$id'),
      footer: open ? _footer(id) : null,
      rows: [header, if (open) for (final d in defs) _row(context, d)],
    );
  }

  String? _footer(String id) => switch (id) {
        'radio' => _radioFooter(),
        'advanced' => 'Most repeaters never need these.',
        _ => null,
      };

  String _radioFooter() {
    final cur = c.settings['radio']?.value;
    final params = cur == null ? null : parseRadioParams(cur);
    final preset = c.regionPreset;
    final parts = <String>[];
    if (params != null && preset != null) {
      final matches = (params.freqMhz - preset.freqMhz).abs() <= 0.0011 && (params.bwKhz - preset.bwKhz).abs() <= 0.051 && params.sf == preset.sf && params.cr == preset.cr;
      parts.add(matches
          ? 'Matches the region preset (${preset.name}).'
          : 'Differs from the region preset (${preset.name}: ${preset.freqMhz} MHz, ${preset.bwKhz} kHz, SF${preset.sf}, CR${preset.cr}).');
    }
    parts.add('Radio changes need a typed confirmation and take effect after a reboot. A wrong value takes the repeater off the air.');
    return parts.join(' ');
  }

  Widget _row(BuildContext context, SettingDef d) {
    final v = c.settings[d.key];
    final applied = c.lastApplied[d.key];
    String value;
    var enabled = true;
    if (v == null) {
      value = c.loadingSections.isNotEmpty || c.loadingKeys.contains(d.key) ? 'Reading…' : '—';
    } else {
      switch (v.state) {
        case ReadState.ok:
          value = d.key == 'radio' ? (parseRadioParams(v.value ?? '')?.toString() ?? d.display(v.value)) : d.display(v.value);
        case ReadState.unsupported:
          value = 'Not on this firmware';
          enabled = false;
        case ReadState.silent:
          value = 'No answer';
        case ReadState.error:
          value = 'Could not read';
      }
    }
    final mark = switch (applied?.outcome) {
      ApplyOutcome.verified => ' ✓',
      ApplyOutcome.mismatch => ' (different)',
      ApplyOutcome.unverified => ' (not checked)',
      _ => '',
    };
    return KeyedSubtree(
      key: Key('setting-${d.key}'),
      child: GroupRow(
        title: d.danger.index >= Danger.disruptive.index ? '${d.label} ⚠' : d.label,
        value: '$value$mark',
        valueKey: Key('setting-value-${d.key}'),
        onTap: enabled && c.stage == AdminStage.ready ? () => showSettingEditor(context, c, d) : null,
      ),
    );
  }

  // ---- device: firmware line on request, reboot

  Widget _deviceGroup(BuildContext context) {
    final fw = c.snapshot?.identity.firmware;
    final colors = AppColors.of(context);
    return InsetGroup(
      groupKey: const Key('group-device'),
      header: 'Device',
      rows: [
        GroupRow(
          rowKey: const Key('device-firmware'),
          valueKey: const Key('v-firmware'),
          title: 'Firmware',
          value: fw ?? (c.loadingFirmware ? 'Reading…' : 'Tap to read'),
          onTap: c.loadingFirmware ? null : c.loadFirmware,
        ),
        GroupRow(rowKey: const Key('reboot-tile'), title: 'Reboot repeater', action: true, actionColor: colors.danger, onTap: () => _reboot(context)),
      ],
    );
  }

  Widget _rebootBanner(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      key: const Key('reboot-banner'),
      margin: const EdgeInsets.only(top: Gap.s),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: Color.alphaBlend(colors.warning.withValues(alpha: 0.14), colors.surface), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(
          child: Text('Saved, used after a reboot: ${c.session.pendingReboot.join(', ')}.', style: AppType.subhead.copyWith(color: colors.textPrimary)),
        ),
        CupertinoButton(
          key: const Key('reboot-banner-go'),
          minimumSize: const Size(Hit.min, Hit.min),
          padding: const EdgeInsets.only(left: Gap.s),
          onPressed: () => _reboot(context),
          child: const Text('Reboot now'),
        ),
      ]),
    );
  }

  Future<void> _reboot(BuildContext context) async {
    final typed = await typedConfirm(context,
        title: 'Reboot this repeater?',
        body: 'It stops repeating for the time it takes to restart. If its radio settings were changed they take effect now, and any mistake in them leaves it off the air.',
        phrase: 'REBOOT',
        confirmLabel: 'Reboot');
    if (typed == null || !context.mounted) return;
    try {
      final r = await c.reboot(typed);
      if (context.mounted) showSnack(context, r.message);
    } on AdminException catch (e) {
      if (context.mounted) showSnack(context, e.message);
    }
  }

  Widget _observer(BuildContext context) {
    final colors = AppColors.of(context);
    final o = c.observer;
    return InsetGroup(
      groupKey: const Key('group-uplink'),
      header: 'Observer uplink (read only)',
      footer: 'Where this observer sends what it hears. Passwords and tokens are never read or shown.',
      rows: [
        if (o == null)
          GroupRow(rowKey: const Key('load-uplink'), title: c.loadingObserver ? 'Reading the uplink…' : 'Read the uplink status', action: true, onTap: c.loadingObserver ? null : c.loadObserver)
        else ...[
          for (final s in o.slots) GroupRow(title: 'Slot ${s.number}: ${s.name}', value: s.ok ? 'Connected' : s.state),
          if (o.slots.isEmpty) const GroupRow(title: 'No slot reported'),
          GroupRow(title: 'Waiting to send', value: '${o.queueLen} of ${o.queueMax}'),
          GroupRow(title: 'Dropped / failed', value: '${o.drops} / ${o.failed}'),
          GroupRow(title: 'Reconnects since start', value: '${o.disconnects}'),
          if (o.ntpOk != null) GroupRow(title: 'Network time', value: o.ntpOk! ? 'Working' : 'Not answering'),
          GroupRow(rowKey: const Key('reload-uplink'), title: 'Read again', action: true, actionColor: colors.accent, onTap: c.loadObserver),
        ],
      ],
    );
  }
}
