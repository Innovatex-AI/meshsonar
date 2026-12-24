// Settings > Messages. The section that was "Notifications" holds, in order: Message delivery (a page), Quick messages,
// Keep screen on in chats, Chat options (a page), then the alert rows (notifications_section.dart).
//
// Message delivery, as MeshCore One (lib/chat/delivery_settings.dart, messaging plan r2 4.4 rule 1): Attempts on path 1 to
// 4, Fall back to flood on or off, Flood attempts 1 to 4, read and written through ChatController.deliverySettings; a
// message already on its way keeps the plan it started with. Direct message acks 1 or 2 is the radio's own multi_acks,
// written to the radio and read back.
//
// Chat options: Jump to oldest unread, Save drafts, Show chat previews, the two optional message chips (off by default),
// and Link previews (off by default; with its privacy text).
import 'package:flutter/material.dart';

import '../../app/chat_controller.dart';
import '../../app/chat_wiring.dart';
import '../../chat/delivery_settings.dart';
import '../../chat/quick_replies.dart';
import '../chat/link_preview.dart' show linkPreviewPrivacyText;
import '../chat/quick_replies_sheet.dart';
import '../../radio/tools/device_settings.dart' show DeviceResult;
import '../design/app_surfaces.dart' show showAppToast, AppToastKind;
import '../tools/tools_host.dart';
import 'settings_index.dart';
import 'settings_pages.dart' show SettingsPageRow, SettingsPageScreen;
import 'settings_kit.dart';
import '../design/adaptive_tiles.dart';

const String deliveryHelp = 'How hard MeshSonar tries to deliver a direct message. A message already on its way keeps '
    'the tries it started with.';

/// Until a radio has connected once there is no chat database to keep these in.
const String chatNotReadyReason = 'Connect your radio once to set this.';

/// "4 on the path, then 4 by flood" / "2 on the path, no flood": the Message delivery row and the page's summary.
String deliveryCaption(DeliverySettings d) {
  final path = '${d.directTries} on the path';
  if (d.effectiveFloodTries == 0) return '$path, no flood.';
  return '$path, then ${d.effectiveFloodTries} by flood.';
}

/// The first rows of Messages: the delivery page and the three chat rows (one widget each, so the section draws its line
/// between them).
List<Widget> messagesChatRows(BuildContext context) => [
      for (final row in MessagesChatRows.rows)
        if (!MessagesChatRows.prefRows.containsKey(row)) MessagesChatRows(only: row),
      // The official app's Message page switches sit one level down, so the Messages page stays short.
      if (MessagesChatRows.prefRows.isNotEmpty) const SettingsPageRow('chat-options'),
    ];

/// Settings > Messages > Chat options: the official Message page switches.
List<Widget> chatOptionRows(BuildContext context) => [
      for (final row in MessagesChatRows.prefRows.keys) MessagesChatRows(only: row),
    ];

/// The delivery row and the chat rows, built against the chat controller of the moment (null until a radio connected
/// once). With [only] one of them ([rows]); without, all four in a column (tests).
class MessagesChatRows extends StatelessWidget {
  static const List<String> rows = [
    'page-delivery',
    'chat-quick-replies',
    'chat-keep-screen-on',
    // Chat options (one page down).
    'chat-jump-unread',
    'chat-save-drafts',
    'chat-previews',
    'chat-show-hops',
    'chat-show-hash-size',
    'chat-link-previews',
  ];

  static const Map<String, ChatPref> prefRows = {
    'chat-jump-unread': ChatPref.jumpToOldestUnread,
    'chat-save-drafts': ChatPref.saveDrafts,
    'chat-previews': ChatPref.showChatPreviews,
    'chat-show-hops': ChatPref.showHops,
    'chat-show-hash-size': ChatPref.showPathHashSize,
    'chat-link-previews': ChatPref.linkPreviews,
  };

  /// Tests inject a controller; the app reads [ChatWiring.controller].
  final ChatController? controller;
  final String? only;
  const MessagesChatRows({super.key, this.controller, this.only});

  Widget _row(BuildContext context, String id, ChatController? c) => switch (id) {
        'page-delivery' => SettingsAnchor(
            id: 'page-delivery',
            child: AppListTile(
              key: const Key('page-delivery'),
              leading: Icon(settingsPage('delivery').icon),
              title: Text(settingsPage('delivery').title),
              subtitle: Text(c == null ? settingsPage('delivery').summary : deliveryCaption(c.deliverySettings),
                  key: const Key('page-delivery-caption')),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsPageScreen(pageId: 'delivery'))),
            ),
          ),
        'chat-quick-replies' => SettingsAnchor(id: id, child: _QuickRepliesRow(controller: c)),
        'chat-keep-screen-on' => SettingsAnchor(id: id, child: _KeepScreenOnRow(controller: c)),
        // Each of its switches carries its own anchor; a second anchor here would reuse the same GlobalKey.
        'chat-link-previews' => _LinkPreviewRows(controller: c),
        _ => SettingsAnchor(id: id, child: _PrefRow(id: id, pref: prefRows[id]!, controller: c)),
      };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: ChatWiring.controller,
      builder: (context, _) {
        final c = controller ?? ChatWiring.controller.value;
        return ListenableBuilder(
          listenable: Listenable.merge([?c]),
          builder: (context, _) => only != null
              ? _row(context, only!, c)
              : Column(children: [for (final id in rows) if (!prefRows.containsKey(id)) _row(context, id, c)]),
        );
      },
    );
  }
}

/// Settings > Messages > Chat options > Show link previews (off by default), and when it is on: In direct messages, In
/// channels; with the privacy text under them (messaging plan r2, 4.8 rule 1).
class _LinkPreviewRows extends StatefulWidget {
  final ChatController? controller;
  const _LinkPreviewRows({required this.controller});
  @override
  State<_LinkPreviewRows> createState() => _LinkPreviewRowsState();
}

class _LinkPreviewRowsState extends State<_LinkPreviewRows> {
  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final t = Theme.of(context);
    final on = c != null && loadChatPref(c.store, ChatPref.linkPreviews);
    Widget sw(String id, ChatPref pref, IconData icon) {
      final e = settingsEntry(id);
      return SettingsAnchor(
        id: id,
        child: AppSwitchListTile(
          key: Key(id),
          secondary: Icon(icon),
          title: Text(e.title),
          subtitle: c == null ? const SettingsWhyNot(chatNotReadyReason) : Text(e.summary),
          value: c == null ? pref.byDefault : loadChatPref(c.store, pref),
          onChanged: c == null
              ? null
              : (v) {
                  saveChatPref(c.store, pref, v);
                  setState(() {});
                  c.refresh();
                },
        ),
      );
    }

    final main = sw('chat-link-previews', ChatPref.linkPreviews, Icons.link);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      // While previews are off the two kinds are hidden: a search result for either lands on the main switch.
      if (on) main else SettingsAnchor(id: 'chat-link-previews-dm', child: SettingsAnchor(id: 'chat-link-previews-channels', child: main)),
      if (on) sw('chat-link-previews-dm', ChatPref.linkPreviewsDm, Icons.person_outline),
      if (on) sw('chat-link-previews-channels', ChatPref.linkPreviewsChannels, Icons.tag),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Text(linkPreviewPrivacyText, key: const Key('link-previews-privacy'), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
      ),
    ]);
  }
}

class _QuickRepliesRow extends StatefulWidget {
  final ChatController? controller;
  const _QuickRepliesRow({required this.controller});
  @override
  State<_QuickRepliesRow> createState() => _QuickRepliesRowState();
}

class _QuickRepliesRowState extends State<_QuickRepliesRow> {
  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final replies = c == null ? defaultQuickReplies : loadQuickReplies(c.store);
    return AppListTile(
      key: const Key('chat-quick-replies'),
      leading: const Icon(Icons.bolt_outlined),
      title: Text(settingsEntry('chat-quick-replies').title),
      subtitle: c == null
          ? const SettingsWhyNot(chatNotReadyReason)
          : Text(replies.isEmpty ? 'None. Tap to add some.' : '${replies.length} saved. In a chat, + then Quick messages puts one in the box.'),
      trailing: c == null ? null : const Icon(Icons.chevron_right),
      onTap: c == null
          ? null
          : () async {
              await showQuickRepliesSheet(context, store: c.store);
              if (mounted) setState(() {});
            },
    );
  }
}

/// One of the official Message page switches, stored in the chat database.
class _PrefRow extends StatefulWidget {
  final String id;
  final ChatPref pref;
  final ChatController? controller;
  const _PrefRow({required this.id, required this.pref, required this.controller});
  @override
  State<_PrefRow> createState() => _PrefRowState();
}

class _PrefRowState extends State<_PrefRow> {
  static const _icons = {
    'chat-jump-unread': Icons.vertical_align_top,
    'chat-save-drafts': Icons.edit_note,
    'chat-previews': Icons.short_text,
    'chat-show-hops': Icons.route_outlined,
    'chat-show-hash-size': Icons.tag,
  };

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final e = settingsEntry(widget.id);
    return AppSwitchListTile(
      key: Key(widget.id),
      secondary: Icon(_icons[widget.id] ?? Icons.chat_outlined),
      title: Text(e.title),
      subtitle: c == null ? const SettingsWhyNot(chatNotReadyReason) : Text(e.summary),
      value: c == null ? widget.pref.byDefault : loadChatPref(c.store, widget.pref),
      onChanged: c == null
          ? null
          : (v) {
              saveChatPref(c.store, widget.pref, v);
              setState(() {});
              c.refresh(); // the Chats list and open chats read the new value
            },
    );
  }
}

class _KeepScreenOnRow extends StatefulWidget {
  final ChatController? controller;
  const _KeepScreenOnRow({required this.controller});
  @override
  State<_KeepScreenOnRow> createState() => _KeepScreenOnRowState();
}

class _KeepScreenOnRowState extends State<_KeepScreenOnRow> {
  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return AppSwitchListTile(
      key: const Key('chat-keep-screen-on'),
      secondary: const Icon(Icons.light_mode_outlined),
      title: Text(settingsEntry('chat-keep-screen-on').title),
      subtitle: c == null ? const SettingsWhyNot(chatNotReadyReason) : const Text('The screen stays on while a chat is open.'),
      value: c != null && loadKeepScreenOn(c.store),
      onChanged: c == null
          ? null
          : (v) {
              saveKeepScreenOn(c.store, v);
              setState(() {});
            },
    );
  }
}

/// Settings > Messages > Message delivery: the rows of that page (settings_pages.dart puts them on a SettingsPageScreen,
/// so search lands on each row).
class DeliveryRows extends StatelessWidget {
  /// Tests inject a controller; the app reads [ChatWiring.controller].
  final ChatController? controller;
  const DeliveryRows({super.key, this.controller});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ListenableBuilder(
      listenable: ChatWiring.controller,
      builder: (context, _) {
        final c = controller ?? ChatWiring.controller.value;
        return ListenableBuilder(
          listenable: Listenable.merge([?c]),
          builder: (context, _) {
            final d = c?.deliverySettings ?? DeliverySettings.defaults;
            void set(DeliverySettings v) => c?.deliverySettings = v;
            final why = c == null ? chatNotReadyReason : null;
            final divider = Divider(height: 1, indent: 56, color: t.colorScheme.outlineVariant.withValues(alpha: 0.5));
            return Column(key: const Key('delivery-rows'), children: [
              SettingsAnchor(
                id: 'delivery-direct',
                child: _CountRow(
                  id: 'delivery-direct',
                  icon: Icons.near_me_outlined,
                  caption: 'Sent the way your radio knows to reach the contact. 1 to 4, default 4.',
                  min: DeliverySettings.minDirectTries,
                  max: DeliverySettings.maxDirectTries,
                  value: d.directTries,
                  why: why,
                  onChanged: (v) => set(d.copyWith(directTries: v)),
                ),
              ),
              divider,
              SettingsAnchor(
                id: 'delivery-fallback',
                child: AppSwitchListTile(
                  key: const Key('delivery-fallback'),
                  secondary: const Icon(Icons.waves_outlined),
                  title: Text(settingsEntry('delivery-fallback').title),
                  subtitle: why != null ? SettingsWhyNot(why) : const Text('After the attempts on the path, the route is reset and the message goes to every repeater in range.'),
                  value: d.floodFallback,
                  onChanged: why != null ? null : (v) => set(d.copyWith(floodFallback: v)),
                ),
              ),
              if (d.floodFallback) ...[
                divider,
                SettingsAnchor(
                  id: 'delivery-flood',
                  child: _CountRow(
                    id: 'delivery-flood',
                    icon: Icons.repeat,
                    caption: 'Flood attempts after the reset. 1 to 4, default 4.',
                    min: DeliverySettings.minFloodTries,
                    max: DeliverySettings.maxFloodTries,
                    value: d.floodTries,
                    why: why,
                    onChanged: (v) => set(d.copyWith(floodTries: v)),
                  ),
                ),
              ],
              divider,
              const SettingsAnchor(id: 'delivery-confirm-twice', child: ConfirmTwiceTile()),
              divider,
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                child: Text('New messages: ${deliveryCaption(d)} Up to ${d.totalTries} ${d.totalTries == 1 ? 'try' : 'tries'} in all.',
                    key: const Key('delivery-total'), style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ),
            ]);
          },
        );
      },
    );
  }
}

/// A count from [min] to [max] (1 to 4, as MeshCore One) as a slider with the number beside the title. Disabled with
/// the reason when [why] is set.
class _CountRow extends StatelessWidget {
  final String id;
  final IconData icon;
  final String caption;
  final int min, max, value;
  final String? why;
  final ValueChanged<int> onChanged;
  const _CountRow(
      {required this.id, required this.icon, required this.caption, required this.min, required this.max, required this.value, required this.why, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    final e = settingsEntry(id);
    return AppListTile(
      key: Key(id),
      leading: Icon(icon),
      title: Text('${e.title}: $value', key: Key('$id-value')),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Slider(
          key: Key('$id-slider'),
          min: min.toDouble(),
          max: max.toDouble(),
          divisions: max - min,
          value: value.clamp(min, max).toDouble(),
          label: '$value',
          onChanged: why != null ? null : (v) => onChanged(v.round()),
        ),
        if (why != null) SettingsWhyNot(why!) else Text(caption),
      ]),
    );
  }
}

/// Direct message acks 1 or 2 (official name): the radio's multi_acks flag, written through the radio's device settings and read back. Shown
/// off with the reason while no radio is connected.
class ConfirmTwiceTile extends StatefulWidget {
  const ConfirmTwiceTile({super.key});
  @override
  State<ConfirmTwiceTile> createState() => _ConfirmTwiceTileState();
}

class _ConfirmTwiceTileState extends State<ConfirmTwiceTile> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final host = ToolsHostScope.of(context);
    final tools = host.tools;
    final title = Text(settingsEntry('delivery-confirm-twice').title);
    Widget tile({required int? acks, required String? why, ValueChanged<int>? onPick}) => AppListTile(
          key: const Key('delivery-confirm-twice'),
          leading: const Icon(Icons.done_all),
          title: title,
          subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.only(top: 6, bottom: 6),
              child: SegmentedButton<int>(
                key: const Key('delivery-acks-selector'),
                showSelectedIcon: false,
                emptySelectionAllowed: true,
                segments: [
                  ButtonSegment(value: 1, label: segmentLabel('1', key: const Key('delivery-acks-1'))),
                  ButtonSegment(value: 2, label: segmentLabel('2', key: const Key('delivery-acks-2'))),
                ],
                selected: {?acks},
                onSelectionChanged: onPick == null ? null : (v) => v.isEmpty ? null : onPick(v.first),
              ),
            ),
            if (why != null)
              SettingsWhyNot(why)
            else
              const Text('2: your radio sends each delivery confirmation twice. Helps on weak links; a little more airtime.'),
          ]),
        );
    if (tools == null) return tile(acks: null, why: 'A setting of your radio itself. Connect your radio to change it.');
    final d = tools.device;
    return StreamBuilder<void>(
      stream: d.changed,
      builder: (context, _) {
        final snap = d.snapshot;
        if (snap == null && !_busy) {
          _busy = true;
          d.read().whenComplete(() {
            if (mounted) setState(() => _busy = false);
          });
        }
        final acks = snap == null ? null : (snap.config.multiAcks != 0 ? 2 : 1);
        return tile(
          acks: acks,
          why: null,
          onPick: snap == null || _busy
              ? null
              : (n) async {
                  setState(() => _busy = true);
                  final DeviceResult r = await d.setMultiAcks(n == 2);
                  if (!mounted) return;
                  setState(() => _busy = false);
                  if (context.mounted) showAppToast(context, r.message, kind: r.ok ? AppToastKind.success : AppToastKind.error);
                },
        );
      },
    );
  }
}
