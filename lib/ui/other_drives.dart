// The account's drives that are not stored on this device (recorded on another one, or deleted here): one line on the Drives
// page and the list behind it. From `driver-summary`, the same answer "Your progress" uses (lib/core/driver_summary.dart).
import 'package:flutter/material.dart';

import '../core/driver_summary.dart';
import 'app.dart';
import 'design/adaptive_tiles.dart';
import 'design/app_surfaces.dart';
import 'region/region_common.dart' show groupInt;
import 'report/server_progress.dart' show ServerDriveRow;
import 'widgets.dart';

/// The drives of [summary] that are not among [localIds], newest first.
List<ServerDrive> drivesElsewhere(DriverSummary? summary, Set<String> localIds) =>
    [for (final d in summary?.drives ?? const <ServerDrive>[]) if (!localIds.contains(d.id)) d];

/// "18 more drives on your account"; the server lists 200 drives at most, so a full list says "or more".
String drivesElsewhereTitle(DriverSummary summary, int count) =>
    '${groupInt(count)}${summary.drives.length >= 200 ? ' or' : ''} more drive${count == 1 && summary.drives.length < 200 ? '' : 's'} on your account';

class DrivesElsewhereCard extends StatelessWidget {
  final DriverSummary summary;
  final int count;
  final VoidCallback onTap;
  const DrivesElsewhereCard({super.key, required this.summary, required this.count, required this.onTap});

  @override
  Widget build(BuildContext context) => Card(
        key: const Key('drives-elsewhere'),
        margin: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        clipBehavior: Clip.antiAlias,
        child: AppListTile(
          leading: const Icon(Icons.devices_outlined),
          title: Text(drivesElsewhereTitle(summary, count), key: const Key('drives-elsewhere-title')),
          subtitle: Text('Not stored on this ${deviceWordOf(context)}'),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
        ),
      );
}

class DrivesElsewhereScreen extends StatefulWidget {
  const DrivesElsewhereScreen({super.key});
  @override
  State<DrivesElsewhereScreen> createState() => _DrivesElsewhereScreenState();
}

class _DrivesElsewhereScreenState extends State<DrivesElsewhereScreen> {
  DriverSummary? _summary;
  Object? _error;
  bool _asked = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    _load();
  }

  Future<void> _load({bool force = false}) async {
    try {
      final r = await AppScope.read(context).driverSummary(force: force);
      if (mounted) {
        setState(() {
          _summary = r.summary;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final units = AppScope.unitsOf(context);
    final list = drivesElsewhere(_summary, {for (final x in s.sessions) x.session.id});
    return Scaffold(
      appBar: AppBar(title: const Text('More drives')),
      body: PageColumn(
        child: SafeArea(
          child: _summary == null && _error == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(
                  onRefresh: () => _load(force: true),
                  child: ListView.builder(
                    key: const Key('drives-elsewhere-list'),
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(Gap.l, Gap.s, Gap.l, Gap.xl),
                    itemCount: list.length + 1,
                    itemBuilder: (context, i) {
                      if (i == 0) {
                        if (_error != null) return const ErrorBanner('Your other drives did not load. Pull down to try again.');
                        return Padding(
                          padding: const EdgeInsets.only(bottom: Gap.s),
                          child: Text(
                            list.isEmpty
                                ? 'Every drive on your account is stored on this ${deviceWordOf(context)}.'
                                : 'On your account, not stored on this ${deviceWordOf(context)}.',
                            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                          ),
                        );
                      }
                      return ServerDriveRow(drive: list[i - 1], here: false, units: units, onChanged: () => _load(force: true));
                    },
                  ),
                ),
        ),
      ),
    );
  }
}
