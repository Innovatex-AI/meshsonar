// The Settings tab: what the repeater is set to, one card per subject with its own Pull (a `get` per setting on it). A tap on a
// pulled row opens the editor sheet, the only way a setting is written. Below the cards: Regions, Passwords and access and
// Advanced as pages, then the actions. In Advanced each setting has its own Pull: nobody needs all of them at once.
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter/material.dart';

import '../../../radio/repeater_admin.dart';
import '../../../radio/repeater_settings.dart';
import '../../design/app_surfaces.dart';
import '../../design/app_type.dart';
import '../../design/tokens.dart';
import '../../repeaters/location_picker.dart' show pickLocation;
import 'admin_access_view.dart';
import 'admin_common.dart';
import 'admin_controller.dart';
import 'admin_regions_view.dart';
import 'dashboard_widgets.dart';
import 'pull_card.dart';
import 'setting_editor_sheet.dart';

class AdminSettingsView extends StatelessWidget {
  final RepeaterAdminController controller;
  const AdminSettingsView({super.key, required this.controller});

  RepeaterAdminController get c => controller;

  static const _cards = [
    ('name', 'Name', 'Name and owner note'),
    ('radio', 'Radio', 'Frequency, bandwidth, SF, CR, TX power'),
    ('position', 'Position', 'Latitude, longitude, what adverts carry'),
    ('announces', 'Advert intervals', 'How often it sends an advert'),
    ('repeating', 'Repeating', 'On or off, hop limit, path hash size'),
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final colors = AppColors.of(context);
        return AdminPageList(listKey: const Key('admin-settings'), children: [
          if (c.session.pendingReboot.isNotEmpty) _rebootBanner(context),
          for (final (id, title, hint) in _cards)
            if (c.section(id).isNotEmpty) _card(id, title, hint),
          PullCard(controller: c, id: 'firmware', title: 'Firmware', hint: 'The version it runs', onPull: c.loadFirmware, rows: [
            if (c.snapshot?.identity.firmware case final fw?) GroupRow(rowKey: const Key('device-firmware'), valueKey: const Key('v-firmware'), title: 'Version', value: fw),
          ]),
          if (c.isObserverBuild) _observer(),
          InsetGroup(groupKey: const Key('group-more'), rows: [
            if (c.hasRegions) GroupRow(rowKey: const Key('row-regions'), title: 'Regions', onTap: () => openAdminPage(context, 'Regions', AdminRegionsView(controller: c))),
            GroupRow(rowKey: const Key('row-access'), title: 'Passwords and access', onTap: () => openAdminPage(context, 'Passwords and access', AdminAccessView(controller: c))),
            if (c.section('advanced').isNotEmpty) GroupRow(rowKey: const Key('row-advanced'), title: 'Advanced', onTap: () => openAdminPage(context, 'Advanced', AdminAdvancedView(controller: c))),
          ]),
          InsetGroup(groupKey: const Key('group-manage'), header: 'Actions', rows: [
            GroupRow(rowKey: const Key('act-advert-local'), title: 'Zero-hop advert', action: true, onTap: () => _advert(context, flood: false)),
            GroupRow(rowKey: const Key('act-advert-flood'), title: 'Flood advert', action: true, onTap: () => _advert(context, flood: true)),
            GroupRow(rowKey: const Key('act-sync-clock'), valueKey: const Key('v-clock-action'), title: 'Sync clock', value: clockText(c.snapshot?.clock), action: true, onTap: () => _syncClock(context)),
            GroupRow(rowKey: const Key('dash-reboot'), title: 'Reboot repeater', action: true, actionColor: colors.danger, onTap: () => confirmAndReboot(context, c)),
          ]),
        ]);
      },
    );
  }

  Widget _card(String id, String title, String hint) {
    final defs = c.section(id);
    // Rows once something was read: a pull that got no answer at all says so on the card, without a list of blanks.
    final any = defs.any((d) => c.settings[d.key]?.state == ReadState.ok || c.settings[d.key]?.state == ReadState.unsupported);
    return PullCard(
      controller: c,
      id: id,
      title: title,
      hint: hint,
      onPull: () => c.loadSection(id),
      rows: [
        if (any) for (final d in defs) SettingRow(controller: c, def: d),
        if (id == 'position') Builder(builder: (context) => GroupRow(rowKey: const Key('position-map'), title: 'Set on the map', action: true, onTap: () => _pickPosition(context))),
      ],
      footer: id == 'radio' && any ? _presetLine() : null,
    );
  }

  /// The map opens where the repeater is now, as far as anyone knows, and has a button for where the phone is.
  Future<void> _pickPosition(BuildContext context) async {
    final at = c.position ?? c.placeForPrefix?.call(c.session.keyHex);
    final p = await pickLocation(context, lat: at?.lat, lon: at?.lon, name: c.snapshot?.identity.name ?? c.title);
    if (p == null || !context.mounted) return;
    showAppToast(context, 'Saving the position…');
    try {
      final why = await c.setPosition(p.latitude, p.longitude);
      if (!context.mounted) return;
      if (why != null) return showAppToast(context, why, kind: AppToastKind.error);
    } on AdminException catch (e) {
      if (context.mounted) showAppToast(context, e.message, kind: AppToastKind.error);
      return;
    }
    final flood = await showAppActionSheet<bool>(
      context,
      title: 'Position saved',
      message: 'Others see it after the next advert. Send one now?',
      actions: const [
        AppAction('Flood advert', true, isDefault: true, key: Key('position-advert-flood')),
        AppAction('Zero-hop advert', false, key: Key('position-advert-local')),
      ],
    );
    if (flood != null && context.mounted) await _sendAdvert(context, flood: flood);
  }

  String? _presetLine() {
    final cur = c.settings['radio']?.value;
    final p = cur == null ? null : parseRadioParams(cur);
    final preset = c.regionPreset;
    if (p == null || preset == null) return null;
    final same = (p.freqMhz - preset.freqMhz).abs() <= 0.0011 && (p.bwKhz - preset.bwKhz).abs() <= 0.051 && p.sf == preset.sf && p.cr == preset.cr;
    return same
        ? 'Matches the region preset: ${preset.name}.'
        : 'Differs from the region preset ${preset.name}: ${preset.freqMhz} MHz, ${preset.bwKhz} kHz, SF${preset.sf}, CR${preset.cr}.';
  }

  Widget _rebootBanner(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      key: const Key('reboot-banner'),
      margin: const EdgeInsets.only(top: Gap.m),
      padding: const EdgeInsets.all(Gap.m),
      decoration: BoxDecoration(color: Color.alphaBlend(colors.warning.withValues(alpha: 0.14), colors.surface), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Expanded(
          child: Text('Saved, used after a reboot: ${[for (final k in c.session.pendingReboot) settingFor(k)?.label ?? k].join(', ')}.', style: AppType.subhead.copyWith(color: colors.textPrimary)),
        ),
        CupertinoButton(
          key: const Key('reboot-banner-go'),
          minimumSize: const Size(Hit.min, Hit.min),
          padding: const EdgeInsets.only(left: Gap.s),
          onPressed: () => confirmAndReboot(context, c),
          child: const Text('Reboot now'),
        ),
      ]),
    );
  }

  Widget _observer() {
    final o = c.observer;
    return PullCard(controller: c, id: 'observer', title: 'Observer uplink', hint: 'Where it sends what it hears', onPull: c.loadObserver, rows: [
      if (o != null) ...[
        for (final s in o.slots) GroupRow(title: 'Slot ${s.number}: ${s.name}', value: s.ok ? 'Connected' : s.state),
        if (o.slots.isEmpty) const GroupRow(title: 'No slot reported'),
        GroupRow(title: 'Waiting to send', value: '${o.queueLen} of ${o.queueMax}'),
        GroupRow(title: 'Dropped / failed', value: '${o.drops} / ${o.failed}'),
        GroupRow(title: 'Reconnects since start', value: '${o.disconnects}'),
        if (o.ntpOk != null) GroupRow(title: 'Network time', value: o.ntpOk! ? 'Working' : 'Not answering'),
      ],
    ]);
  }

  // ---- actions (the official app's Advert, Sync clock and Reboot buttons)

  Future<void> _advert(BuildContext context, {required bool flood}) async {
    final go = await showAppActionSheet<bool>(
      context,
      title: flood ? 'Send a flood advert?' : 'Send a zero-hop advert?',
      message: flood ? 'Every repeater passes it on.' : 'Only radios that hear this repeater directly get it.',
      actions: [AppAction('Send', true, isDefault: true, key: Key(flood ? 'act-advert-flood-confirm' : 'act-advert-local-confirm'))],
    );
    if (go == true && context.mounted) await _sendAdvert(context, flood: flood);
  }

  Future<void> _sendAdvert(BuildContext context, {required bool flood}) async {
    try {
      final r = await c.sendAdvert(flood: flood);
      if (context.mounted) showAppToast(context, r.ok ? 'Advert sent.' : r.message, kind: r.ok ? AppToastKind.success : AppToastKind.error);
    } on AdminException catch (e) {
      if (context.mounted) showAppToast(context, e.message, kind: AppToastKind.error);
    }
  }

  /// Sends at once: setting the clock right harms nothing. Only the restart a clock that is ahead needs is asked about.
  Future<void> _syncClock(BuildContext context) async {
    try {
      var r = await c.syncClock();
      if (!context.mounted) return;
      final clock = c.snapshot?.clock;
      // A repeater refuses every time that is not later than its own, so also when its clock is already right.
      if (identical(r, RepeaterAdminSession.clockIsAhead) && clock != null && clock.isRight) {
        showAppToast(context, 'The clock is already right.', kind: AppToastKind.success);
        return;
      }
      if (identical(r, RepeaterAdminSession.clockIsAhead)) {
        final back = await showAppActionSheet<bool>(
          context,
          title: 'Restart it to set the clock back?',
          message: 'Its clock is ${clockText(clock) ?? 'ahead'}, and a repeater only sets it back with a restart. It stops repeating for a few seconds.',
          actions: const [AppAction('Restart and set the clock', true, destructive: true, key: Key('act-clock-back-confirm'))],
        );
        if (back != true || !context.mounted) return;
        showAppToast(context, 'Restarting the repeater. This takes up to a minute and a half.');
        r = await c.setClockBack();
      }
      if (context.mounted) showAppToast(context, r.ok ? 'Clock set.' : r.message, kind: r.ok ? AppToastKind.success : AppToastKind.error);
    } on AdminException catch (e) {
      if (context.mounted) showAppToast(context, e.message, kind: AppToastKind.error);
    }
  }
}

/// Advanced: the settings few repeaters need, each pulled on its own.
class AdminAdvancedView extends StatelessWidget {
  final RepeaterAdminController controller;
  const AdminAdvancedView({super.key, required this.controller});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: controller,
        builder: (context, _) => AdminPageList(listKey: const Key('admin-advanced'), children: [
          InsetGroup(
            footer: 'Most repeaters never need these.',
            rows: [for (final d in controller.section('advanced')) SettingRow(controller: controller, def: d)],
          ),
        ]),
      );
}

/// One setting. Pulled: its value, and a tap edits it. Not pulled, or no answer: its own Pull button.
class SettingRow extends StatelessWidget {
  final RepeaterAdminController controller;
  final SettingDef def;
  const SettingRow({super.key, required this.controller, required this.def});

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final v = c.settings[def.key];
    final reading = c.isReading(def);
    final known = v != null && (v.state == ReadState.ok || v.state == ReadState.unsupported);
    if (known) {
      final ok = v.state == ReadState.ok;
      final mark = switch (c.lastApplied[def.key]?.outcome) {
        ApplyOutcome.mismatch => ' (different)',
        ApplyOutcome.unverified => ' (not checked)',
        _ => '',
      };
      return GroupRow(
        rowKey: Key('setting-${def.key}'),
        valueKey: Key('setting-value-${def.key}'),
        title: def.label,
        // the radio numbers a line each, not broken inside "62.5 kHz"
        value: ok ? '${shownValue(def, v.value).replaceFirst(' MHz, ', ' MHz\n').replaceFirst(', SF', '\nSF')}$mark' : 'Not on this firmware',
        onTap: ok ? () => showSettingEditor(context, c, def) : null,
      );
    }
    final colors = AppColors.of(context);
    final note = c.notices['setting:${def.key}']?.text ?? (v == null || reading ? null : (v.state == ReadState.silent ? 'No answer' : 'Could not read it'));
    return Container(
      key: Key('setting-${def.key}'),
      constraints: const BoxConstraints(minHeight: Hit.min),
      padding: const EdgeInsets.fromLTRB(Gap.l, 2, Gap.s, 2),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(def.label, style: AppType.body.copyWith(color: colors.textPrimary)),
            if (note != null) Text(note, style: AppType.footnote.copyWith(color: colors.danger)),
          ]),
        ),
        const SizedBox(width: Gap.s),
        PullButton(buttonKey: Key('pull-setting-${def.key}'), what: def.label, busy: reading, onTap: () => c.loadSetting(def), onCancel: () => c.cancelPull('setting:${def.key}')),
      ]),
    );
  }
}
