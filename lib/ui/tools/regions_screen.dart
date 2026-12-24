// Tools > Discover regions: which regions the repeaters around you serve (lib/radio/tools/discover_regions_tool.dart).
// The answer is what a channel's Region or the radio's Default region should be set to for messages to be repeated here.
//
// Keys: 'regions-list', 'regions-run', 'regions-progress', 'regions-none', 'region-<name>', 'regions-repeater-<first 8 hex>'.
import 'package:flutter/material.dart';

import '../../radio/tools/discover_regions_tool.dart';
import '../../radio/tools/radio_tools.dart';
import '../design/tokens.dart';
import 'tool_kit.dart';
import 'tools_host.dart';

/// What a repeater passes on, in words. "*" is MeshCore's wildcard region: messages sent without a region.
String servedWords(List<String> regions) => regions.isEmpty
    ? 'Passes on no channel messages'
    : [for (final r in regions) if (r != '*') '#$r', if (regions.contains('*')) 'messages without a region'].join(', ');

class RegionsScreen extends StatefulWidget {
  const RegionsScreen({super.key});
  @override
  State<RegionsScreen> createState() => _RegionsScreenState();
}

class _RegionsScreenState extends State<RegionsScreen> {
  RadioTools? _for;
  DiscoverRegionsTool? _tool;

  ToolsHost? _host;

  DiscoverRegionsTool _toolFor(RadioTools t, ToolsHost host) {
    _host = host;
    if (!identical(_for, t)) {
      _tool?.dispose();
      _for = t;
      // Each answer goes to the server in the background (driver key and privacy zones permitting).
      _tool = DiscoverRegionsTool(t.radio, discover: t.discover, onAnswer: (a) => _host?.reportRegionAnswer(a.keyHex, a.regions));
    }
    return _tool!;
  }

  @override
  void dispose() {
    _tool?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ToolPage(
      id: 'regions',
      title: 'Discover regions',
      about: 'Asks the repeaters around you which regions they serve.',
      builder: (context, host, tools) {
        final tool = _toolFor(tools, host);
        return ToolListener(sources: [tool.changed], builder: (context) => _body(context, tool));
      },
    );
  }

  Widget _body(BuildContext context, DiscoverRegionsTool tool) {
    final t = Theme.of(context);
    final finding = tool.state == RegionsState.finding;
    final asking = finding || tool.state == RegionsState.asking;
    final regions = tool.byRegion;
    return ListView(
      key: const Key('regions-list'),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, Gap.xl),
      children: [
        Text(
          'Repeaters can pass on messages for some regions only. Set your channels or your radio’s default region to one listed here.',
          style: t.textTheme.bodyMedium,
        ),
        const SizedBox(height: Gap.m),
        FilledButton.icon(
          key: const Key('regions-run'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(kToolTarget)),
          onPressed: asking ? null : tool.run,
          icon: const Icon(Icons.travel_explore),
          label: Text(tool.state == RegionsState.done ? 'Ask again' : 'Ask nearby repeaters'),
        ),
        if (asking)
          Padding(
            padding: const EdgeInsets.only(top: Gap.m),
            child: Semantics(
              liveRegion: true,
              child: Row(children: [
                const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: Gap.m),
                Expanded(child: Text(finding ? 'Looking for repeaters nearby' : 'Asking repeater ${tool.asking} of ${tool.total}', key: const Key('regions-progress'))),
              ]),
            ),
          ),
        if (tool.state == RegionsState.done && tool.cutShort)
          const Padding(
            padding: EdgeInsets.only(top: Gap.m),
            child: NoteCard('The radio stopped answering before every repeater was asked. Ask again.',
                key: Key('regions-cut-short'), kind: NoteKind.problem, title: 'Not finished'),
          )
        else if (tool.state == RegionsState.done && tool.total == 0)
          const Padding(
            padding: EdgeInsets.only(top: Gap.m),
            child: NoteCard('No repeater in direct range answered. Try again, or from higher ground.',
                key: Key('regions-none'), title: 'No repeaters nearby'),
          )
        else if (tool.state == RegionsState.done && tool.answers.every((a) => a.regions == null))
          const Padding(
            padding: EdgeInsets.only(top: Gap.m),
            child: NoteCard('The repeaters nearby did not say which regions they serve. Older repeater firmware cannot. Others answer only a few times every 3 minutes.',
                key: Key('regions-silent'), title: 'No answer'),
          ),
        if (regions.isNotEmpty) ...[
          const ToolHeading('Regions served here'),
          for (final e in regions.entries)
            ListTile(
              key: Key('region-${e.key}'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.tag),
              title: Text('#${e.key}'),
              subtitle: Text(e.value.join(', ')),
              trailing: Semantics(label: '${e.value.length} ${e.value.length == 1 ? 'repeater' : 'repeaters'}', excludeSemantics: true, child: Text('${e.value.length}')),
            ),
        ] else if (tool.state == RegionsState.done && tool.answers.any((a) => a.regions != null))
          const Padding(
            padding: EdgeInsets.only(top: Gap.m),
            child: NoteCard('The repeaters that answered name no regions. Leave your region setting empty here.', title: 'No regions here'),
          ),
        if (tool.answers.isNotEmpty) ...[
          const ToolHeading('Repeaters asked'),
          for (final a in tool.answers)
            ListTile(
              key: Key('regions-repeater-${a.keyHex.substring(0, 8)}'),
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.cell_tower),
              title: Text(a.name),
              subtitle: Text(a.regions == null
                  ? (a.sent ? 'No answer' : 'Not asked: the radio refused')
                  : servedWords(a.regions!)),
            ),
        ],
      ],
    );
  }
}
