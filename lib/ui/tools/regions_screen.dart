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
      _tool = DiscoverRegionsTool(t.radio, onAnswer: (a) => _host?.reportRegionAnswer(a.keyHex, a.regions));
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
      about: 'Discover regions asks the repeaters your radio hears directly which regions they serve.',
      builder: (context, host, tools) {
        final tool = _toolFor(tools, host);
        return ToolListener(sources: [tool.changed], builder: (context) => _body(context, tool));
      },
    );
  }

  Widget _body(BuildContext context, DiscoverRegionsTool tool) {
    final t = Theme.of(context);
    final asking = tool.state == RegionsState.asking;
    final regions = tool.byRegion;
    return ListView(
      key: const Key('regions-list'),
      padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.l, Gap.xl),
      children: [
        Text(
          'Repeaters can be set to pass on only the messages of some regions. Ask the repeaters your radio hears directly which ones they serve, '
          'then use that region for your channels or as your radio’s default region.',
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
        const SizedBox(height: Gap.s),
        Text('Up to ${DiscoverRegionsTool.maxAsked} repeaters, one at a time. Each answer is one short packet.',
            style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        if (asking)
          Padding(
            padding: const EdgeInsets.only(top: Gap.m),
            child: Text('Asking ${tool.asking} of ${tool.total}...', key: const Key('regions-progress')),
          ),
        if (tool.state == RegionsState.done && tool.total == 0)
          const Padding(
            padding: EdgeInsets.only(top: Gap.m),
            child: NoteCard('Your radio has no repeater it hears directly yet. Use Discover nearby nodes first, then ask again.',
                key: Key('regions-none'), title: 'No nearby repeaters'),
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
              trailing: Text('${e.value.length}'),
            ),
        ] else if (tool.state == RegionsState.done && tool.answers.any((a) => a.regions != null))
          const Padding(
            padding: EdgeInsets.only(top: Gap.m),
            child: NoteCard('The repeaters that answered pass on every region.', title: 'No region limits here'),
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
                  ? 'No answer'
                  : (a.regions!.where((r) => r != '*').isEmpty ? 'Every region' : a.regions!.where((r) => r != '*').map((r) => '#$r').join(', '))),
            ),
        ],
      ],
    );
  }
}
