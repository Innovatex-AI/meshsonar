// Settings > My radios: the radios this driver key manages. List, remove a radio, change its name / whether its
// position is public / notes; start "Claim my radio" or "Claim a repeater"; finish a name restore still owed. The full
// same list is on the website (/me/radios). Observer claims show their health (hearing, quiet, deaf, offline) and battery.
// Nothing here decides whether a radio's data counts.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/time_format.dart' as tf;
import '../../app/app_state.dart';
import '../../app/messages.dart';
import '../../core/api.dart';
import '../../core/claim_flow.dart';
import '../../core/map_off.dart';
import '../../core/node_claim.dart';
import '../../core/person_observers.dart' show FixedObserver, ObserverPosition;
import '../../core/person_identity.dart' show PersonNotice;
import '../../core/v1/favourites_store.dart' show FavouriteKind;
import '../app.dart';
import '../widgets.dart' show SetUpPhoneFirst;
import '../settings/account_card.dart' show FollowAccount, LinkForMyRadios;
import '../settings/settings_kit.dart' show confirmSettingsChange;
import 'claim_radio_screen.dart';
import '../account/person_observers_screen.dart';
import '../my_repeaters/my_repeaters_common.dart' show myRepeaterAlertsOf;
import '../network/network_context.dart' show networkFavourites;
import 'claim_proof_label.dart';
import 'claim_repeater_screen.dart';
import 'claim_repeaters_screen.dart';
import 'claim_widgets.dart';
import 'manage_spot.dart';
import '../design/app_surfaces.dart';
import '../design/adaptive_tiles.dart';

/// Removes a radio of yours after a confirm: the claim ends (existing release call), and it leaves My repeaters with its star and
/// its alert. My radios, My repeaters and Claim several repeaters share it. True when it was removed.
Future<bool> removeRadio(BuildContext context, AppState s, NodeClaim c) async {
  final relay = c.nodeType == ClaimNodeType.repeater || c.nodeType == ClaimNodeType.room;
  final ok = await confirmSettingsChange(context,
      dialogKey: 'remove-radio',
      title: 'Remove ${c.label}?',
      body: 'It leaves ${relay ? 'My radios and My repeaters' : 'My radios'}. Its name and position go back to the defaults. '
          'Its data stays. To add it back, claim it again.',
      confirmLabel: 'Remove',
      destructive: true);
  if (!ok || !context.mounted) return false;
  final stars = networkFavourites(context), alerts = myRepeaterAlertsOf(context);
  try {
    await s.claims.release(c.pubkey);
  } on CmatException catch (e) {
    if (context.mounted) showAppToast(context, 'Could not remove it. ${serverReason(e)}', kind: AppToastKind.error);
    return false;
  }
  await stars.removeFavourite(FavouriteKind.node, c.pubkey);
  await alerts.removeFromList(c.pubkey);
  if (context.mounted) showAppToast(context, '${c.label} removed.');
  return true;
}

/// Take a claimed radio off every MeshSonar map, or put it back (site 0203, claim PATCH {onMap}). Nothing is deleted.
Future<void> setRadioOnMap(BuildContext context, AppState s, NodeClaim c, bool onMap, {bool ask = true}) async {
  if (!onMap && ask) {
    final ok = await confirmSettingsChange(context,
        dialogKey: 'remove-from-maps',
        title: 'Remove ${c.label} from the maps?',
        body: 'It leaves every MeshSonar map, in the app and on the website. Nothing is deleted, and you can put it back any time.',
        confirmLabel: removeFromMapsLabel);
    if (!ok || !context.mounted) return;
  }
  try {
    await s.claims.update(c.pubkey, {'onMap': onMap});
  } on CmatException catch (e) {
    if (!context.mounted) return;
    showAppToast(context, 'Could not save. ${serverReason(e)}', kind: AppToastKind.error);
  }
}

/// Why a radio is off the maps: the line on its card.
class _OffMapLine extends StatelessWidget {
  final NodeClaim claim;
  final OffMap off;
  const _OffMapLine({required this.claim, required this.off});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final byOwner = off.by == 'owner';
    final words = off.removed && isManagedRepeater(claim)
        ? (byOwner ? 'Taken down. $takenDownText' : 'Taken down by an admin. $adminTookDownText')
        : (off.removed && byOwner ? 'Not on the maps: you removed it. MeshSonar still records it.' : '$offMapTitle. ${offMapReason(off)}') +
            (off.removed && off.stale ? ' It also has had no traffic lately, so it stays off until it is heard again.' : '');
    return Padding(
      padding: const EdgeInsets.only(top: Gap.xs),
      child: Text(
        words,
        key: ValueKey('off-map-${claim.pubkey}'),
        style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.primary, fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// The one map button that applies to a radio, on its Manage sheet.
class RadioMapButton extends StatelessWidget {
  final NodeClaim claim;
  final AppState state;
  const RadioMapButton({super.key, required this.claim, required this.state});
  @override
  Widget build(BuildContext context) {
    final c = claim, off = c.offMap;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (c.onMap == true)
        TextButton.icon(
          key: ValueKey('remove-from-maps-${c.pubkey}'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.location_off_outlined),
          label: const Text(removeFromMapsLabel),
          onPressed: () => setRadioOnMap(context, state, c, false),
        )
      else if (off?.removed == true)
        TextButton.icon(
          key: ValueKey('put-back-on-maps-${c.pubkey}'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          icon: const Icon(Icons.location_on_outlined),
          label: const Text(putBackOnMapsLabel),
          onPressed: () => setRadioOnMap(context, state, c, true),
        ),
    ]);
  }
}

/// A repeater or room server: its owner manages it (site 0306). Observers and companions keep the switch and the map button.
bool isManagedRepeater(NodeClaim c) => c.nodeType == ClaimNodeType.repeater || c.nodeType == ClaimNodeType.room;

/// The Manage sheet of one radio of yours, from its card and from its own page.
Future<void> showManageRadio(BuildContext context, AppState s, NodeClaim c) => showAppSheet<void>(
      context,
      detents: const [0.7, 0.92],
      builder: (_, controller) => EditRadioSheet(claim: c, state: s, controller: controller),
    );

/// The Manage button in the bar of a repeater's page; nothing for anyone but its owner.
class ManageRepeaterButton extends StatelessWidget {
  final String nodeKey;
  const ManageRepeaterButton({super.key, required this.nodeKey});
  @override
  Widget build(BuildContext context) {
    final s = AppScope.maybeOf(context);
    if (s == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: s.claims,
      builder: (context, _) {
        final c = s.claims.claimFor(nodeKey);
        if (c == null || c.ended || !isManagedRepeater(c)) return const SizedBox.shrink();
        return TextButton(key: const Key('node-manage'), onPressed: () => showManageRadio(context, s, c), child: const Text('Manage'));
      },
    );
  }
}

/// Take down for a repeater that is gone, or Put back. Acts at once: it can be undone with the same button.
class _TakeDown extends StatelessWidget {
  final NodeClaim claim;
  final AppState state;
  const _TakeDown({required this.claim, required this.state});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final off = claim.offMap?.removed == true ? claim.offMap : null;
    final byAdmin = off != null && off.by != 'owner';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(off == null ? 'Gone for good?' : (byAdmin ? 'Taken down by an admin' : 'Taken down'), style: t.textTheme.titleSmall),
      Text(off == null ? takeDownText : (byAdmin ? adminTookDownText : takenDownText), style: t.textTheme.bodySmall),
      if (!byAdmin) ...[
        const SizedBox(height: Gap.s),
        OutlinedButton(
          key: ValueKey('${off == null ? 'take-down' : 'put-back'}-${claim.pubkey}'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => setRadioOnMap(context, state, claim, off != null, ask: false),
          child: Text(off == null ? takeDownLabel : putBackLabel),
        ),
      ],
    ]);
  }
}

class MyRadiosScreen extends StatefulWidget {
  const MyRadiosScreen({super.key});
  @override
  State<MyRadiosScreen> createState() => _MyRadiosScreenState();
}

class _MyRadiosScreenState extends State<MyRadiosScreen> {
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    final c = AppScope.read(context).claims;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      c.refresh();
      c.loadPending();
      final st = AppScope.read(context);
      if (st.radioProofCapable) {
        // ID step 6: the transfer notice reads the person's notices and the observers that name one of their radios
        st.personDevices.refresh();
        st.personObservers.refresh();
      }
    });
  }

  String _typeWord(ClaimNodeType t) => switch (t) {
        ClaimNodeType.repeater => 'Repeater',
        ClaimNodeType.room => 'Room server',
        ClaimNodeType.observer => 'Observer',
        ClaimNodeType.companion => 'Companion radio',
        ClaimNodeType.unknown => 'Radio',
      };

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final c = s.claims;
    final t = Theme.of(context);
    final enabled = s.nodeClaimsEnabled;
    final v6 = s.radioProofCapable; // ID step 6; off = this screen is exactly build 74
    return Scaffold(
      appBar: AppBar(title: const Text('My radios')),
      body: SafeArea(
        child: FollowAccount(child: PageColumn(child: RefreshIndicator(
          onRefresh: c.refresh,
          child: ListView(
            key: const Key('my-radios-screen'),
            padding: const EdgeInsets.all(Gap.l),
            children: [
              Text(claimNeverGates, key: const Key('my-radios-intro')),
              const SizedBox(height: Gap.m),
              if (!enabled)
                Card(
                  key: const Key('my-radios-unavailable'),
                  child: Padding(
                    padding: const EdgeInsets.all(Gap.m),
                    child: s.hasKey
                        ? const Text('This server does not offer radio claims yet, or has not confirmed this phone.')
                        : SetUpPhoneFirst(s),
                  ),
                ),
              if (enabled) ...[
                Wrap(spacing: Gap.s, runSpacing: Gap.s, children: [
                  // Only a connected radio can be claimed: the filled button is for when it can work now.
                  (s.connected ? FilledButton.icon : FilledButton.tonalIcon)(
                    key: const Key('my-radios-claim-radio'),
                    style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                    icon: const Icon(Icons.settings_input_antenna),
                    label: const Text('Claim my radio'),
                    onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ClaimRadioScreen())),
                  ),
                  if (s.repeaterBatchEnabled)
                    OutlinedButton.icon(
                      key: const Key('my-radios-claim-several'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                      icon: const Icon(Icons.playlist_add_check),
                      label: const Text('Claim repeaters'),
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ClaimRepeatersScreen())),
                    ),
                  // Where the server takes several, that page claims one as well.
                  if (!s.repeaterBatchEnabled) OutlinedButton.icon(
                    key: const Key('my-radios-claim-repeater'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
                    icon: const Icon(Icons.cell_tower),
                    label: const Text('Claim a repeater'),
                    onPressed: s.repeaterClaimEnabled
                        ? () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ClaimRepeaterScreen()))
                        : null,
                  ),
                ]),
                if (!s.repeaterClaimEnabled)
                  Padding(
                    padding: const EdgeInsets.only(top: Gap.s),
                    child: Text('Claiming a repeater is not on this server yet. Claiming your own radio works now.',
                        key: const Key('my-radios-repeater-soon'), style: t.textTheme.bodySmall),
                  ),
                const SizedBox(height: Gap.l),
                if (v6) ...[for (final n in _movedNotices(s)) _MovedCard(notice: n), if (s.personObservers.offers.isNotEmpty) _OfferedCard(count: s.personObservers.offers.length)],
                for (final p in c.pending) _PendingRestoreCard(pending: p),
                if (c.loading && !c.loadedOnce) const Center(child: Padding(padding: EdgeInsets.all(Gap.l), child: CircularProgressIndicator())),
                if (c.error != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Gap.s),
                    child: Text(c.error!, key: const Key('my-radios-error'), style: TextStyle(color: t.colorScheme.error)),
                  ),
                if (c.loadedOnce && c.active.isEmpty && c.past.isEmpty && c.error == null) ...[
                  Text('No radios yet.', key: const Key('my-radios-empty'), style: t.textTheme.bodyMedium),
                  const LinkForMyRadios(),
                ],
                for (final claim in c.active)
                  Card(
                    key: ValueKey('radio-${claim.pubkey}'),
                    child: Padding(
                      padding: const EdgeInsets.all(Gap.m),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(claim.label, style: t.textTheme.titleMedium),
                        const SizedBox(height: Gap.xs),
                        Wrap(spacing: Gap.s, runSpacing: Gap.xs, children: [
                          _Chip(_typeWord(claim.nodeType), Icons.cell_tower),
                          if (!v6) ClaimProofLabel(claim.method, style: ClaimProofStyle.legacyChip),
                          if (claim.health != null) _Chip(claim.health!.words, _healthIcon(claim.health!)),
                          if (claim.health?.batteryMv != null)
                            _Chip(
                                'Battery ${(claim.health!.batteryMv! / 1000).toStringAsFixed(2)} V${claim.health!.batteryLow ? ' (low)' : ''}'
                                '${claim.health!.batteryTrend == null || claim.health!.batteryTrend == 'unknown' ? '' : ', ${claim.health!.batteryTrend}'}',
                                claim.health!.batteryLow ? Icons.battery_alert : Icons.battery_full),
                          _Chip(
                            switch (claim.observerPosition) {
                              ObserverPosition.exact => 'Exact position',
                              ObserverPosition.rounded1km =>
                                'Position to about ${AppScope.unitsOf(context).about(1000)}',
                              ObserverPosition.hidden => 'Position hidden',
                              null => claim.positionPublic == null
                                  ? 'Position as the radio sends it'
                                  : (claim.positionPublic! ? 'Position shown' : 'Position hidden'),
                            },
                            claim.positionPublic != false && claim.observerPosition != ObserverPosition.hidden
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ]),
                        if (v6) ...[
                          const SizedBox(height: Gap.xs),
                          ClaimProofLabel(claim.method, style: ClaimProofStyle.chipOnly),
                        ],
                        if (claim.notes != null) Padding(padding: const EdgeInsets.only(top: Gap.xs), child: Text(claim.notes!, style: t.textTheme.bodySmall)),
                        if (claim.onMap != null && claim.nodeType != ClaimNodeType.companion && claim.offMap != null) _OffMapLine(claim: claim, off: claim.offMap!),
                        const SizedBox(height: Gap.xs),
                        // Manage: the name, position, notes and maps are on its sheet. Remove stands on the card, where people look for it.
                        Wrap(spacing: Gap.s, children: [
                          TextButton.icon(
                            key: ValueKey('edit-${claim.pubkey}'),
                            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('Manage'),
                            onPressed: () => showManageRadio(context, s, claim),
                          ),
                          TextButton.icon(
                            key: ValueKey('remove-${claim.pubkey}'),
                            style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: t.colorScheme.error),
                            icon: const Icon(Icons.delete_outline),
                            label: const Text('Remove'),
                            onPressed: () => removeRadio(context, s, claim),
                          ),
                        ]),
                      ]),
                    ),
                  ),
                if (c.past.isNotEmpty)
                  ExpansionTile(
                    key: const Key('past-radios'),
                    tilePadding: EdgeInsets.zero,
                    title: Text('Past radios (${c.past.length})', style: t.textTheme.titleMedium),
                    children: [
                      for (final p in c.past)
                        AppListTile(
                          key: ValueKey('past-${p.pubkey}'),
                          contentPadding: EdgeInsets.zero,
                          minVerticalPadding: Gap.s,
                          leading: const Icon(Icons.history),
                          title: Text(p.label),
                          subtitle: Text((v6 ? claimEndTextWithChange(p.endReason ?? ClaimEndReason.unknown) : claimEndText(p.endReason ?? ClaimEndReason.unknown)) +
                              (p.releasedAt == null ? '' : ' · ${tf.dateOnly(p.releasedAt)}')),
                        ),
                    ],
                  ),
                const SizedBox(height: Gap.l),
                AppListTile(
                  key: const Key('my-radios-website'),
                  minVerticalPadding: Gap.s,
                  leading: const Icon(Icons.open_in_new),
                  title: const Text('Open on the website'),
                  onTap: () => s.openWebPage('/me/radios'),
                ),
              ],
            ],
          ),
        ))),
      ),
    );
  }
}

/// A claim of yours that another owner's newer proof took over, in the words of the website: the radio alone moved.
String claimEndTextWithChange(ClaimEndReason r) => r == ClaimEndReason.replaced
    ? 'Another owner proved they control it, so it moved to them. Your drives and devices were not touched'
    : claimEndText(r);

/// Unread "a radio of yours was taken over" notices (`person-notices`, kind `radio_taken`).
List<PersonNotice> _movedNotices(AppState s) => [
      for (final n in s.personDevices.notices)
        if (n.kind == 'radio_taken' && !n.read) n,
    ];

class _MovedCard extends StatelessWidget {
  final PersonNotice notice;
  const _MovedCard({required this.notice});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      key: ValueKey('moved-${notice.id}'),
      color: t.colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(Gap.m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('A radio of yours moved to another owner', style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.onTertiaryContainer)),
          const SizedBox(height: Gap.xs),
          Text(notice.words, style: TextStyle(color: t.colorScheme.onTertiaryContainer)),
          const SizedBox(height: Gap.xs),
          Text('If that was not expected, claim it again with a stronger proof: a signature beats a login at once.',
              style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onTertiaryContainer)),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              key: ValueKey('moved-ok-${notice.id}'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () async {
                final st = AppScope.read(context);
                try {
                  await st.personDevices.noticeAct(notice.id, 'read');
                } on CmatException catch (e) {
                  if (context.mounted) showAppToast(context, 'Could not mark it read. ${serverReason(e)}', kind: AppToastKind.error);
                }
              },
              child: const Text('Got it'),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Observers whose login names one of your radios as their owner wait for your answer on More > Observers.
class _OfferedCard extends StatelessWidget {
  final int count;
  const _OfferedCard({required this.count});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      key: const Key('offered-card'),
      child: AppListTile(
        minVerticalPadding: Gap.s,
        leading: const Icon(Icons.mark_email_unread_outlined),
        title: Text(count == 1 ? 'An observer says it is yours' : '$count observers say they are yours'),
        subtitle: Text('Its login names one of your radios as its owner. Say yes or no under Observers.', style: t.textTheme.bodySmall),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const PersonObserversScreen())),
      ),
    );
  }
}

IconData _healthIcon(ObserverHealth h) => switch (h.state) {
      'ok' => Icons.hearing,
      'deaf' => Icons.hearing_disabled,
      'offline' => Icons.cloud_off_outlined,
      _ => Icons.volume_mute_outlined,
    };

class _Chip extends StatelessWidget {
  final String text;
  final IconData icon;
  const _Chip(this.text, this.icon);
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: Gap.s, vertical: 4),
        decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(Corners.chip)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 16),
          const SizedBox(width: 4),
          Flexible(child: Text(text, style: t.textTheme.labelMedium)),
        ]),
      ),
    );
  }
}

class _PendingRestoreCard extends StatelessWidget {
  final PendingRestore pending;
  const _PendingRestoreCard({required this.pending});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      key: ValueKey('pending-${pending.pubkey}'),
      color: t.colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(Gap.m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('A repeater\'s name still needs to be put back', style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.onErrorContainer)),
          const SizedBox(height: Gap.xs),
          Text('Its name was "${pending.originalName}" before the claim code was added. Log in again to restore it, or type these in the MeshCore app: ${restoreCommands(pending.originalName).join('  then  ')}',
              style: TextStyle(color: t.colorScheme.onErrorContainer)),
          const SizedBox(height: Gap.s),
          Wrap(spacing: Gap.s, children: [
            FilledButton(
              key: ValueKey('restore-${pending.pubkey}'),
              style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ClaimRepeaterScreen(restore: pending))),
              child: const Text('Put the name back'),
            ),
            TextButton(
              key: ValueKey('restore-dismiss-${pending.pubkey}'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => AppScope.read(context).claims.dismissPending(pending.pubkey),
              child: const Text('I fixed it myself'),
            ),
            TextButton(
              key: ValueKey('restore-copy-${pending.pubkey}'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => Clipboard.setData(ClipboardData(text: restoreCommands(pending.originalName).join('\n'))),
              child: const Text('Copy commands'),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// Everything to do with one radio of yours: its name, whether its position is public, notes (Save sends only what
/// changed), then on or off the maps, its key and its proof. Remove is on its card.
class EditRadioSheet extends StatefulWidget {
  final NodeClaim claim;
  final AppState state;
  final ScrollController? controller;
  const EditRadioSheet({super.key, required this.claim, required this.state, this.controller});
  @override
  State<EditRadioSheet> createState() => _EditRadioSheetState();
}

class _EditRadioSheetState extends State<EditRadioSheet> {
  late final _name = TextEditingController(text: widget.claim.displayName ?? '');
  late final _notes = TextEditingController(text: widget.claim.notes ?? '');
  // On or off, as on the website: the server takes no third answer. Not chosen yet = shown.
  late bool _shown = widget.claim.positionPublic != false;
  // An observer has three settings; null while the observer list has no word on this one.
  late ObserverPosition? _at = _listed();
  late ObserverPosition? _pick = _at;
  // Asking for the list now: until it answers the sheet offers no position rather than the wrong switch.
  bool _asking = false;
  bool _saving = false;
  String? _error;

  ObserverPosition? _listed() => widget.claim.nodeType == ClaimNodeType.observer
      ? widget.claim.observerPosition ??
          widget.state.personObservers.observers.whereType<FixedObserver>().where((o) => o.key == widget.claim.pubkey).firstOrNull?.position
      : null;

  @override
  void initState() {
    super.initState();
    if (widget.claim.nodeType == ClaimNodeType.observer && _at == null && widget.state.radioProofCapable) {
      _asking = true;
      unawaited(_ask());
    }
  }

  Future<void> _ask() async {
    await widget.state.personObservers.refresh();
    if (!mounted) return;
    setState(() {
      _asking = false;
      _pick = _at = _listed();
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final c = widget.claim;
    final changes = <String, Object?>{};
    final name = _name.text.trim(), notes = _notes.text.trim();
    if (name != (c.displayName ?? '')) changes['displayName'] = name.isEmpty ? null : name;
    if (notes != (c.notes ?? '')) changes['notes'] = notes.isEmpty ? null : notes;
    if (_pick != null && _pick != _at) changes.addAll(_pick!.change);
    if (_shown != (c.positionPublic != false)) changes['positionPublic'] = _shown;
    if (changes.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.state.claims.update(c.pubkey, changes);
      if (_at != null) unawaited(widget.state.personObservers.refresh());
      if (mounted) Navigator.of(context).pop();
    } on CmatException catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Could not save. ${serverReason(e)}';
        });
      }
    }
  }

  /// What acts at once, under Save and apart from it.
  Widget _more(BuildContext context) {
    final t = Theme.of(context);
    final c = widget.state.claims.claimFor(widget.claim.pubkey) ?? widget.claim;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (widget.state.radioProofCapable) KeyedSubtree(key: ValueKey('proof-${c.pubkey}'), child: ClaimProofLabel(c.method)),
      const SizedBox(height: Gap.xs),
      Text(c.pubkey.substring(0, 16), style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
      if (c.verifiedAt != null) Text('Claimed ${tf.dateOnly(c.verifiedAt)}', style: t.textTheme.bodySmall),
      const SizedBox(height: Gap.xs),
      if (c.onMap != null && isManagedRepeater(c))
        Padding(padding: const EdgeInsets.only(top: Gap.s), child: _TakeDown(claim: c, state: widget.state))
      else if (c.onMap != null && c.nodeType != ClaimNodeType.companion) RadioMapButton(claim: c, state: widget.state),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom, bar = keyboard > 0 ? 0.0 : MediaQuery.viewPaddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, keyboard),
      child: SingleChildScrollView(
        controller: widget.controller,
        padding: EdgeInsets.only(bottom: Gap.l + bar),
        child: Column(
          key: const Key('edit-radio-sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.claim.label, style: t.textTheme.titleLarge),
            const SizedBox(height: Gap.m),
            TextField(
              key: const Key('edit-radio-name'),
              controller: _name,
              maxLength: 60,
              decoration: const InputDecoration(labelText: 'Name to show', helperText: 'Empty uses the name in its advert.'),
            ),
            const SizedBox(height: Gap.s),
            if (isManagedRepeater(widget.claim)) ...[
              Text('On the map', style: t.textTheme.titleSmall),
              if (_shown && widget.claim.positionPublic != false && widget.claim.offMap == null)
                ManageSpot(pubkey: widget.claim.pubkey, name: widget.claim.label, role: widget.claim.nodeType == ClaimNodeType.room ? 'room' : 'repeater'),
              RadioGroup<bool>(
                groupValue: _shown,
                onChanged: (v) => setState(() => _shown = v ?? _shown),
                child: const Column(mainAxisSize: MainAxisSize.min, children: [
                  RadioListTile<bool>(
                    key: Key('manage-shown'),
                    value: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text('Where the repeater says'),
                    subtitle: Text('To move it, set the position on the repeater'),
                  ),
                  RadioListTile<bool>(
                    key: Key('manage-hidden'),
                    value: false,
                    contentPadding: EdgeInsets.zero,
                    title: Text('Hidden'),
                    subtitle: Text('Still in lists and packet paths'),
                  ),
                ]),
              ),
            ] else if (_pick case final pick?)
              ObserverPositionPick(value: pick, onChanged: (v) => setState(() => _pick = v))
            else if (_asking)
              const Padding(key: Key('edit-radio-asking'), padding: EdgeInsets.symmetric(vertical: Gap.m), child: LinearProgressIndicator())
            else AppSwitchListTile(
              key: const Key('edit-radio-position'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Show its position in public'),
              subtitle: const Text('Off: hidden everywhere. It is still listed and counted.'),
              value: _shown,
              onChanged: (v) => setState(() => _shown = v),
            ),
            const SizedBox(height: Gap.s),
            TextField(
              key: const Key('edit-radio-notes'),
              controller: _notes,
              maxLength: 500,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Notes (only you see them)'),
            ),
            if (_error != null) Padding(padding: const EdgeInsets.only(bottom: Gap.s), child: Text(_error!, key: const Key('edit-radio-error'), style: TextStyle(color: t.colorScheme.error))),
            FilledButton(
              key: const Key('edit-radio-save'),
              style: FilledButton.styleFrom(minimumSize: const Size(48, 52)),
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save'),
            ),
            const SizedBox(height: Gap.m),
            ListenableBuilder(listenable: widget.state.claims, builder: (context, _) => _more(context)),
          ],
        ),
      ),
    );
  }
}
