// Read-only traffic of the wardrive channel: what other drivers' pings put on it. Opened from Tools > Wardrive channel
// (it left the Chats list in 1.0.22, messaging plan r2 R10).
import '../design/app_surfaces.dart' show PageColumn;
import 'package:flutter/material.dart';

import '../../app/chat_controller.dart';
import '../../chat/models.dart';
import '../theme.dart';
import '../design/app_symbols.dart';
import '../design/state_views.dart';
import 'message_bubble.dart';
import 'message_format.dart' show dayLineLabel;

/// Read-only list of what others posted on the wardrive channel (other drivers' pings).
class SystemTrafficScreen extends StatefulWidget {
  final ChatController controller;
  final Channel channel;
  const SystemTrafficScreen({super.key, required this.controller, required this.channel});
  @override
  State<SystemTrafficScreen> createState() => _SystemTrafficScreenState();
}

class _SystemTrafficScreenState extends State<SystemTrafficScreen> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_r);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_r);
    super.dispose();
  }

  void _r() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final page = widget.controller.service.systemTraffic(widget.channel.id!, limit: 100);
    final t = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text('${widget.channel.name} traffic', maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: PageColumn(child: SafeArea(
        child: Column(children: [
          // One short line, and only when there is a list under it (the empty state says the same thing).
          if (page.messages.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, Gap.s),
              child: Text(
                'Pings from other drivers. Read-only, newest ${page.messages.length}, kept on this phone.',
                key: const Key('traffic-intro'),
                style: t.textTheme.bodySmall,
              ),
            ),
          Expanded(
            child: page.messages.isEmpty
                ? const AppEmptyView(symbol: AppSymbols.waveform, title: 'Nothing heard yet', message: 'Pings from other drivers show here while your radio is connected.')
                : ListView.builder(
                    key: const Key('traffic-list'),
                    itemCount: page.messages.length,
                    itemBuilder: (context, i) {
                      final m = page.messages[i], day = dayLineLabel(m.tsLocalMs);
                      final bubble = MessageBubble.single(message: m, showSender: true);
                      if (i > 0 && dayLineLabel(page.messages[i - 1].tsLocalMs) == day) return bubble;
                      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [DayLine(text: day), bubble]);
                    },
                  ),
          ),
        ]),
      )),
    );
  }
}
