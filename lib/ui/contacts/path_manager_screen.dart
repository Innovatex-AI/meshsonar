// The Route screen (chat plan 4.7), the official MeshCore app's "View Path". User-facing title "Route", never "Path".
// Shows how messages reach a contact (the phone's mirror of the route the radio holds), copies it or its reverse
// (official v1.52) and resets it. 2026-12-07: "Find a route now" and "Test this route" are gone (Andy: no find-a-path
// logic; the official app has neither on this screen). Ping and Trace stay in Tools.
//
// Build 77 (round 3, "Removed"): the mode picker (Automatic / Keep this route / Always search) and the Undo of a reset are gone.
// 2026-12-24 (Andy: "fully compatible with the official", names not ids "every tool and place where a user selects a path"): Set route is the
// official app's Set path with repeaters picked by name, and Find route works out the way to a repeater from here. Both write only on a tap;
// the radio still learns and replaces routes by itself, and sending a message never writes one.
import 'package:flutter/cupertino.dart' show CupertinoNavigationBar;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../chat/contact_manager.dart';
import '../../chat/models.dart';
import '../../core/time_format.dart' as tf;
import '../../radio/path_tools.dart';
import '../../radio/tools/radio_tools.dart';
import '../design/app_haptics.dart';
import '../design/app_surfaces.dart';
import '../design/app_type.dart';
import '../design/hop_chain.dart';
import '../design/tokens.dart';
import '../tools/contact_ref.dart';
import '../tools/ping_result_sheet.dart' show formatRtt;
import '../tools/trace_screen.dart';
import 'contact_widgets.dart' show routeCaption;
import 'profile_widgets.dart';
import 'route_edit_screen.dart';
import 'route_find_sheet.dart';
import 'route_nodes.dart';
import '../chat/hop_names.dart';

/// "just now", "2 min ago", "3 h ago", "5 d ago" (the one app time formatter); '' when unknown.
String agoText(int nowMs, int? thenMs) => thenMs == null
    ? ''
    : tf.relativeTime(DateTime.fromMillisecondsSinceEpoch(thenMs), now: DateTime.fromMillisecondsSinceEpoch(nowMs));

class PathManagerScreen extends StatefulWidget {
  final ContactManager manager;
  final String publicKey;

  /// Rebuilds the screen when the contact changes (ContactsController, ChatController...).
  final Listenable changes;

  /// Radio tools override (tests); default = the connected radio's.
  final RadioTools? tools;
  const PathManagerScreen({super.key, required this.manager, required this.publicKey, required this.changes, this.tools});

  static Future<void> open(BuildContext context, {required ContactManager manager, required String publicKey, required Listenable changes}) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PathManagerScreen(manager: manager, publicKey: publicKey, changes: changes)));

  @override
  State<PathManagerScreen> createState() => _PathManagerScreenState();
}

class _PathManagerScreenState extends State<PathManagerScreen> {
  bool _gone = false;

  ContactManager get _m => widget.manager;
  Contact? get _contact => _m.store.contacts.get(_m.radioId ?? '', widget.publicKey);

  /// Official app v1.52 "Copy reverse path": the route back from the contact is the same repeaters in reverse order.
  Future<void> _copy(Contact c, PathRoute route, {required bool reverse}) async {
    final hops = reverse ? route.hexHops.reversed.toList() : route.hexHops;
    await Clipboard.setData(ClipboardData(text: hops.join(',')));
    AppHaptics.selection();
    if (mounted) showAppToast(context, reverse ? 'Reverse route copied' : 'Route copied');
  }

  Future<void> _reset(Contact c) async {
    await _m.resetPath(c.publicKey);
    AppHaptics.success();
    if (!mounted) return;
    showAppToast(context, 'Route cleared. The next message goes to everyone nearby and your radio learns a new route.');
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.changes,
      builder: (context, _) {
        final c = _contact;
        final col = AppColors.of(context);
        if (c == null) {
          if (!_gone) {
            _gone = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
            });
          }
          return Scaffold(backgroundColor: col.bg, appBar: CupertinoNavigationBar(backgroundColor: col.bg, border: null));
        }
        return Scaffold(
          backgroundColor: col.bg,
          appBar: CupertinoNavigationBar(
            backgroundColor: col.bg,
            border: null,
            middle: Text('Route to ${c.displayName}', maxLines: 1, overflow: TextOverflow.ellipsis),
          ),
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: _content(context, c, col)),
            ),
          ),
        );
      },
    );
  }

  Widget _content(BuildContext context, Contact c, AppColors col) {
    final now = _m.nowMs();
    final repeaters = _m.store.contacts.list(_m.radioId ?? '');
    final route = decodePath(c.outPathLen, c.outPath ?? const []);
    final nodes = routeNodes(targetName: c.displayName, route: route, repeaters: repeaters, roster: rosterOf(context));
    final learned = c.pathLearnedMs;
    final caption = !c.hasPath
        ? 'Your next message goes to everyone nearby, and your radio learns the route from the reply.'
        : (learned == null ? routeCaption(c) : 'Learned ${agoText(now, learned)}');
    return ListView(
      padding: const EdgeInsets.only(bottom: Gap.xl),
      children: [
        ProfileGroup(rows: [
          Padding(
            key: const Key('route-card'),
            padding: const EdgeInsets.all(Layout.screenMargin),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (c.hasPath)
                HopChain(key: const Key('route-chain'), nodes: nodes)
              else
                Text('No route yet', style: AppType.headline.copyWith(color: col.textPrimary)),
              const SizedBox(height: Gap.s),
              Text(caption, key: const Key('route-caption'), style: AppType.footnote.copyWith(color: col.textMuted)),
            ]),
          ),
        ]),
        ProfileGroup(rows: [
          // Copy rows only when there is a route to copy (no route: Reset says why).
          if (route != null) ...[
          ProfileRow(
            key: const Key('route-copy'),
            label: 'Copy route',
            onTap: route.isEmpty ? null : () => _copy(c, route, reverse: false),
            value: route.isEmpty ? 'Direct' : null,
          ),
          ProfileRow(
            key: const Key('route-copy-reverse'),
            label: 'Copy reverse route',
            onTap: route.isEmpty ? null : () => _copy(c, route, reverse: true),
            value: route.isEmpty ? 'Direct' : null,
          ),
          ],
          if (_m.connected) ...[
            if (c.type == ContactType.repeater || c.type == ContactType.room)
              ProfileRow(
                key: const Key('route-find'),
                label: 'Find route',
                chevron: true,
                onTap: () => showRouteFindSheet(context, manager: _m, contact: c, tools: widget.tools),
              ),
            ProfileRow(
              key: const Key('route-set'),
              label: 'Set route',
              chevron: true,
              onTap: () => RouteEditScreen.open(context, manager: _m, contact: c),
            ),
          ],
          ProfileRow(
            key: const Key('route-reset'),
            label: 'Reset route',
            destructive: c.hasPath,
            onTap: c.hasPath ? () => _reset(c) : null,
            value: c.hasPath ? null : 'No route saved',
          ),
        ], footer: 'Your radio learns the route from replies and keeps it up to date, as in the official MeshCore app.'),
        ProfileGroup(rows: [
          ProfileRow(
            key: const Key('route-advanced'),
            label: 'Advanced',
            chevron: true,
            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => RouteAdvancedPage(manager: _m, publicKey: c.publicKey, changes: widget.changes, tools: widget.tools))),
          ),
        ]),
      ],
    );
  }
}

// ------------------------------------------------------------------ Advanced

/// Advanced: hash size, copy route, trace, recent deliveries, route history.
class RouteAdvancedPage extends StatelessWidget {
  final ContactManager manager;
  final String publicKey;
  final Listenable changes;
  final RadioTools? tools;
  const RouteAdvancedPage({super.key, required this.manager, required this.publicKey, required this.changes, this.tools});

  /// The last [limit] outgoing messages to the contact that ended (acked or failed), newest first.
  static List<ChatMessage> recentDeliveries(ContactManager m, Contact c, {int limit = 5}) {
    final conv = c.type == ContactType.room ? ConvKey.room(c.prefix) : ConvKey.dm(c.prefix);
    final out = <ChatMessage>[];
    for (final msg in m.store.messages.page(conv, limit: 100).messages) {
      if (msg.direction != Direction.outgoing) continue;
      if (msg.state == MessageState.acked || msg.state == MessageState.failed) out.add(msg);
      if (out.length >= limit) break;
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: changes,
      builder: (context, _) {
        final col = AppColors.of(context);
        final c = manager.store.contacts.get(manager.radioId ?? '', publicKey);
        if (c == null) return Scaffold(backgroundColor: col.bg, appBar: CupertinoNavigationBar(backgroundColor: col.bg, border: null));
        final route = decodePath(c.outPathLen, c.outPath ?? const []);
        final now = manager.nowMs();
        final deliveries = recentDeliveries(manager, c);
        final history = manager.store.pathHistory.list(c.publicKey, limit: 5);
        final size = route?.hashSize;
        return Scaffold(
          backgroundColor: col.bg,
          appBar: CupertinoNavigationBar(backgroundColor: col.bg, border: null, middle: const Text('Advanced')),
          body: SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: ListView(padding: const EdgeInsets.only(bottom: Gap.xl), children: [
                  ProfileGroup(rows: [
                    ProfileRow(key: const Key('adv-hash'), label: 'Hash size', value: size == null ? '1 byte (radio default)' : '$size ${size == 1 ? 'byte' : 'bytes'}'), // copy-ok: Advanced
                    ProfileRow(
                      key: const Key('adv-copy'),
                      label: 'Copy route as text',
                      onTap: route == null
                          ? null
                          : () async {
                              await Clipboard.setData(ClipboardData(text: 'Route to ${c.displayName}: You › ${route.isEmpty ? '' : '${hopResolverFor(manager.store, manager.radioId, rosterOf(context)).resolveAll(route.hexHops).map((n) => n.label).join(' › ')} › '}${c.displayName}'));
                              AppHaptics.selection();
                              if (context.mounted) showAppToast(context, 'Route copied');
                            },
                      value: route == null ? 'No route saved' : null,
                    ),
                  ], footer: 'The hash size is set in Radio settings.'), // copy-ok: Advanced
                  if (manager.connected)
                    ProfileGroup(rows: [
                      ProfileRow(
                        key: const Key('adv-trace'),
                        label: 'Trace along this route',
                        chevron: true,
                        onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => TraceScreen(contact: ContactRef.of(c)))),
                      ),
                    ]),
                  _label(col, 'RECENT DELIVERIES'),
                  ProfileGroup(rows: [
                    if (deliveries.isEmpty) const ProfileRow(label: 'Nothing delivered yet', key: Key('adv-no-deliveries')),
                    for (final m in deliveries)
                      ProfileRow(
                        label: agoText(now, m.tsLocalMs),
                        value: '${m.state == MessageState.acked ? 'Delivered' : 'Failed'}${m.state == MessageState.acked && m.ackMs != null ? ' · ${formatRtt(m.ackMs!)}' : ''}${m.pathLen != null ? ' · via ${m.pathLen! & 63} ${(m.pathLen! & 63) == 1 ? 'repeater' : 'repeaters'}' : ''}',
                      ),
                  ]),
                  if (history.isNotEmpty) ...[
                    _label(col, 'ROUTE HISTORY'),
                    ProfileGroup(rows: [
                      for (final h in history)
                        ProfileRow(
                          label: '${_kind(h.kind)} · ${agoText(now, h.tsMs)}',
                          value: h.hops.isEmpty ? (h.kind == 'reset' ? '' : 'Direct') : hopResolverFor(manager.store, manager.radioId, rosterOf(context)).resolveAll(h.hops).map((n) => n.label).join(' › '),
                        ),
                    ]),
                  ],
                ]),
              ),
            ),
          ),
        );
      },
    );
  }

  static String _kind(String k) => switch (k) {
        'learned' => 'Learned',
        'set' => 'Set by you',
        'reset' => 'Reset',
        'discovered' => 'Found',
        'test' => 'Tested',
        _ => k,
      };

  Widget _label(AppColors col, String t) => Padding(
        padding: const EdgeInsets.fromLTRB(Layout.screenMargin + Gap.l, 0, Layout.screenMargin, Gap.xs),
        child: Semantics(header: true, child: Text(t, style: AppType.footnote.copyWith(color: col.textMuted))),
      );
}
