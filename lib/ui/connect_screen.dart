// Pick a radio: scan Bluetooth for MeshCore companions (and, in debug builds only, the Simulator).
// Sections: current radio, saved radios (tap to connect without a scan, swipe to forget, hold for nickname / auto-connect
// star: saved_radios_screen.dart), nearby radios (signal bars, a spinner on the one being connected), the Simulator, a tip.
// Build 77 (round 5 R2, R3): Bluetooth off says where to turn it on (Control Centre; the app's own settings page cannot)
// and the scan starts again by itself when the person comes back to the app; one Scan again; a failed connect also
// names the wrong-PIN / old-pairing fix.
import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';

import '../alerts/alerts_runtime.dart';
import '../alerts/saved_radios_store.dart';
import '../app/app_state.dart';
import '../app/build_flags.dart';
import '../radio/radio_api.dart';
import '../radio/simulator.dart' show SimulatedRadioScanner;
import '../radio/tcp_transport.dart';
import '../platform/open_url.dart' show openAppSettingsPage;
import 'alerts/background_limit_notice.dart' show BackgroundLimitCard;
import 'app.dart';
import 'design/app_surfaces.dart';
import 'saved_radios_screen.dart';
import 'widgets.dart';
import 'design/adaptive_tiles.dart';
import 'chat/network_radio.dart' show AppNetworkRadio;
import 'claims/claim_radio_screen.dart';
import 'radio/radio_page.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});
  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

/// Under a failed connect: the usual cause first, then the fix for a wrong PIN or an old pairing.
const String connectFailedTip = 'Close the MeshCore app (only one app can use the radio at a time), then tap the radio again.';
const String connectPairingTip =
    'Wrong PIN or paired before? iPhone Settings > Bluetooth > (i) > Forget This Device, then try again.';
const String connectPairingTipAndroid =
    'Wrong PIN or paired before? Android Settings > Connected devices > the radio > Forget, then try again.';

/// Before the first connect: the PIN the phone will ask for (MeshCore companion firmware: a radio with a screen shows a new
/// PIN there; one without a screen uses 123456 unless its owner set another).
const String connectPinTip =
    'The first time, your phone asks for the radio’s PIN. A radio with a screen shows it there. One without a screen uses 123456, unless you set your own.';

/// Under the connected radio: how to switch.
const String switchRadioTip = 'To use another radio, tap it under Saved radios or Nearby radios.';

class _ConnectScreenState extends State<ConnectScreen> with WidgetsBindingObserver {
  List<RadioDevice> _found = const [];
  bool _scanning = false;
  bool _scannedOnce = false;
  String? _scanError;
  bool _permissionProblem = false;

  /// The scan failed because Bluetooth is off (not a permission problem).
  bool _bluetoothOff = false;
  String? _connectingId;

  /// Some platforms never close the scan stream (no adapter, plugin quirks). Stop showing "Scanning" after this.
  Timer? _scanGuard;
  static const _scanLimit = Duration(seconds: 15);

  void _endScan() {
    _scanGuard?.cancel();
    _scanGuard = null;
    if (!mounted || !_scanning) return;
    unawaited(_sub?.cancel());
    _sub = null;
    setState(() {
      _scanning = false;
      _scannedOnce = true;
    });
  }

  StreamSubscription<List<RadioDevice>>? _sub;

  /// The saved radios list, watched so a forget or a new nickname redraws both sections.
  SavedRadiosStore? _saved;
  void _savedChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _saved = AlertsHost.runtime.value?.savedRadios?..addListener(_savedChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !AppScope.read(context).connected) _scan();
    });
  }

  void _scan() {
    final s = AppScope.read(context);
    _sub?.cancel();
    setState(() {
      _scanning = true;
      _scanError = null;
      _found = const [];
    });
    _scanGuard?.cancel();
    _scanGuard = Timer(_scanLimit, _endScan);
    try {
      _sub = s.services.bluetoothScanner.scan().listen(
        (list) {
          if (!mounted) return;
          final sorted = List.of(list)..sort((a, b) => (b.rssi ?? -999).compareTo(a.rssi ?? -999));
          setState(() => _found = sorted);
        },
        onError: (Object e) {
          _scanGuard?.cancel();
          if (!mounted) return;
          setState(() {
            _scanning = false;
            _scannedOnce = true;
            _scanError = _scanMessage(e);
          });
        },
        onDone: () {
          _scanGuard?.cancel();
          if (!mounted) return;
          setState(() {
            _scanning = false;
            _scannedOnce = true;
          });
        },
      );
    } catch (e) {
      _scanGuard?.cancel();
      setState(() {
        _scanning = false;
        _scannedOnce = true;
        _scanError = _scanMessage(e);
      });
    }
  }

  String _scanMessage(Object e) {
    final l = e.toString().toLowerCase();
    _permissionProblem = l.contains('permission');
    _bluetoothOff = false;
    if (l.contains('permission')) {
      return 'MeshSonar is not allowed to use Bluetooth. Allow it in Settings to find your radio.';
    }
    if (l.contains('off') || l.contains('unavailable') || l.contains('not supported') || l.contains('adapter')) {
      _bluetoothOff = true;
      return defaultTargetPlatform == TargetPlatform.android
          ? 'Bluetooth is off. Turn it on in Quick Settings, then come back: the scan starts again by itself.'
          : 'Bluetooth is off. Turn it on in Control Centre, then come back: the scan starts again by itself.';
    }
    return 'Bluetooth scan didn\'t work. Turn Bluetooth on and try again.';
  }

  /// Back from Control Centre or the phone's Settings: a scan that failed runs again by itself.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed || !mounted) return;
    if (_scanError == null || _scanning || _connectingId != null) return;
    final s = AppScope.read(context);
    if (s.connecting || s.connected) return;
    _scan();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _saved?.removeListener(_savedChanged);
    _scanGuard?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _connect(RadioDevice d, RadioKind kind) async {
    final s = AppScope.read(context);
    unawaited(_sub?.cancel());
    _sub = null;
    _scanGuard?.cancel();
    setState(() {
      _scanning = false;
      _connectingId = d.id;
    });
    final ok = kind == RadioKind.simulator
        ? await s.connectSimulator(meshSonar: d.id == SimulatedRadioScanner.meshSonarDevice.id)
        : await s.connect(d, kind);
    if (!mounted) return;
    setState(() => _connectingId = null);
    if (ok) Navigator.of(context).pop();
  }

  /// Asks for the radio's address on the local network, then connects over TCP. The radio is saved like any other, so
  /// it shows under Saved radios next time.
  Future<void> _askWifi() async {
    final a = await showAppSheet<TcpRadioAddress>(context, detents: const [0.6], builder: (_, scroll) => WifiAddressSheet(scroll: scroll));
    if (a == null || !mounted) return;
    await _connect(RadioDevice(id: a.id, name: a.label), RadioKind.bluetooth);
  }

  String _rssiLabel(int? rssi) {
    if (rssi == null) return 'Signal unknown';
    return rssi >= -60 ? 'Strong signal, very close' : (rssi >= -80 ? 'Good signal' : 'Weak signal, move closer');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final busy = s.connecting || _connectingId != null;
    final saved = _saved;
    final savedIds = {for (final r in saved?.radios ?? const []) r.id};
    // A saved radio the scan finds is shown once, in Saved radios ("In range"), not again below.
    final others = _found.where((d) => !savedIds.contains(d.id)).toList();
    return Scaffold(
      appBar: AppBar(title: Text(s.connected ? 'Radios' : 'Connect a radio')),
      body: SafeArea(
        // Pull down to scan again (build 76), as every iPhone list refreshes.
        child: RefreshIndicator(
          key: const Key('connect-pull-scan'),
          onRefresh: () async {
            if (!busy && !_scanning) _scan();
          },
          child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(Gap.l, 0, Gap.l, Gap.xl),
          children: [
            if (s.connected) _ConnectedCard(state: s),
            const BackgroundLimitCard(),
            if (s.connectError != null) ...[
              ErrorBanner(s.connectError!),
              // The usual cause, right under the failure (it was a grey footnote at the very bottom of the page).
              Padding(
                key: const Key('connect-error-tip'),
                padding: const EdgeInsets.fromLTRB(Gap.xs, Gap.xs, Gap.xs, 0),
                child: Text(connectFailedTip, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ),
              Padding(
                key: const Key('connect-error-pairing'),
                padding: const EdgeInsets.fromLTRB(Gap.xs, Gap.xs, Gap.xs, 0),
                child: Text(defaultTargetPlatform == TargetPlatform.android ? connectPairingTipAndroid : connectPairingTip,
                    style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ),
            ],
            if (saved != null && !saved.isEmpty)
              Column(
                key: const Key('saved-radios-section'),
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SectionLabel('Saved radios'),
                  SavedRadiosList(
                    store: saved,
                    onConnect: (r) => _connect(r.device, RadioKind.bluetooth),
                    connectingId: s.connecting ? _connectingId : null,
                    connectedId: s.connected ? s.device?.id : null,
                    enabled: !busy && !s.driving,
                    inRange: {for (final d in _found) d.id},
                  ),
                ],
              ),
            SectionLabel(
              'Nearby radios',
              trailing: _scanning
                  ? Padding(
                      padding: const EdgeInsets.all(Gap.s),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              backgroundColor: t.colorScheme.primary.withValues(alpha: 0.18),
                            ),
                          ),
                          const SizedBox(width: Gap.s),
                          Text('Scanning', style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.primary)),
                        ],
                      ),
                    )
                  : TextButton.icon(
                      key: const Key('scan'),
                      onPressed: busy ? null : _scan,
                      icon: const Icon(Icons.refresh_rounded),
                      label: Text(_scannedOnce ? 'Scan again' : 'Scan'),
                    ),
            ),
            if (!s.connected && _scanError == null && s.connectError == null)
              Padding(
                key: const Key('connect-pin-tip'),
                padding: const EdgeInsets.fromLTRB(Gap.xs, 0, Gap.xs, Gap.s),
                child: Text(connectPinTip, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ),
            if (_scanError != null) ...[
              ErrorBanner(_scanError!),
              // Build 77 (round 5 R2): "Open Settings" only where the app's own settings page can fix it (a permission, or
              // a scan that failed for another reason). Bluetooth off is fixed in Control Centre, which the words say, and
              // the scan restarts on coming back. Scan again is the one button in the Nearby radios header.
              if (_permissionProblem)
                Padding(
                  padding: const EdgeInsets.only(top: Gap.xs, left: Gap.xs),
                  child: Text(
                    defaultTargetPlatform == TargetPlatform.android ? 'Settings → Apps → MeshSonar → Permissions → Nearby devices.' : 'Settings → MeshSonar → Bluetooth.',
                    style: t.textTheme.bodySmall,
                  ),
                ),
              if (!_bluetoothOff)
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.tonalIcon(
                    key: const Key('open-app-settings'),
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                    onPressed: () => unawaited(openAppSettingsPage()),
                    icon: const Icon(Icons.settings_outlined),
                    label: const Text('Open Settings'),
                  ),
                ),
            ],
            if (_found.isEmpty && !_scanning && _scannedOnce && _scanError == null)
              _InfoCard(
                icon: Icons.bluetooth_searching_rounded,
                title: 'No MeshCore radios found',
                body: 'Turn the radio on, keep it close, and close the MeshCore app: only one app can use the radio at a time.',
              ),
            if (_found.isEmpty && _scanning)
              const _InfoCard(
                icon: Icons.radar,
                title: 'Looking for radios…',
                body: 'Keep the radio close to the phone.',
              ),
            if (_found.isNotEmpty && others.isEmpty)
              const _InfoCard(
                key: Key('only-saved-in-range'),
                icon: Icons.bluetooth_connected_rounded,
                title: 'Only your saved radios are in range',
                body: 'They are marked "In range" under Saved radios. Tap one to connect.',
              ),
            for (final d in others)
              _DeviceCard(
                key: ValueKey('device-${d.id}'),
                device: d,
                subtitle: _rssiLabel(d.rssi),
                connecting: _connectingId == d.id && s.connecting,
                current: s.connected && s.device?.id == d.id,
                enabled: !busy,
                onTap: () => _connect(d, RadioKind.bluetooth),
              ),
            const SectionLabel('Wi-Fi radio'),
            Card(
              child: AppListTile(
                key: const Key('connect-wifi'),
                minTileHeight: 72,
                contentPadding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.xs),
                leading: _badgeOrNull(context, Icons.wifi_rounded, t.colorScheme.onSurfaceVariant),
                title: const Text('Connect over Wi-Fi'),
                subtitle: const Text('For radios running the MeshCore Wi-Fi companion firmware.'),
                trailing: _connectingId != null && TcpRadioAddress.isTcpId(_connectingId!) && s.connecting
                    ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
                    : const Icon(Icons.chevron_right_rounded),
                enabled: !busy && !s.driving,
                onTap: _askWifi,
              ),
            ),
            if (simulatorAvailable) ...[
                const SectionLabel('No radio yet?'),
                Card(
                  child: AppListTile(
                    key: const Key('simulator'),
                    minTileHeight: 72,
                    contentPadding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.xs),
                    leading: _badgeOrNull(context, Icons.science_rounded, t.colorScheme.onSurfaceVariant),
                    title: const Text('Simulator (no radio)'),
                    subtitle: const Text('Try the app with a pretend drive. Nothing is uploaded.'),
                    trailing: _connectingId == 'simulator' && s.connecting
                        ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
                        : const Icon(Icons.chevron_right_rounded),
                    enabled: !busy,
                    onTap: () =>
                        _connect(const RadioDevice(id: 'simulator', name: 'MeshSonar Simulator'), RadioKind.simulator),
                  ),
                ),
                // Build 78: the same pretend radio running MeshSonar Firmware (its Wi-Fi side is a fake radio inside the app),
                // for trying and screenshotting More > Radio > MeshSonar radio. The card above stays the default Simulator.
                Card(
                  child: AppListTile(
                    key: const Key('simulator-meshsonar'),
                    minTileHeight: 72,
                    contentPadding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.xs),
                    leading: _badgeOrNull(context, Icons.wifi_tethering_rounded, t.colorScheme.onSurfaceVariant),
                    title: const Text('Simulator with a MeshSonar radio'),
                    subtitle: const Text('The pretend radio runs MeshSonar Firmware, with a pretend Wi-Fi side.'),
                    trailing: _connectingId == SimulatedRadioScanner.meshSonarDevice.id && s.connecting
                        ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5))
                        : const Icon(Icons.chevron_right_rounded),
                    enabled: !busy,
                    onTap: () => _connect(SimulatedRadioScanner.meshSonarDevice, RadioKind.simulator),
                  ),
                ),
            ],
          ],
        ),
        ),
      ),
    );
  }
}

/// The connected radio at the top of the radio page: its name, firmware and battery, and the things people reach for
/// (Radio settings, Announce, Disconnect). Dec 6 2026: the radio page is one tap from every tab (RadioBarButton), so this
/// card is where the radio's everyday actions live.
class _ConnectedCard extends StatefulWidget {
  final AppState state;
  const _ConnectedCard({required this.state});
  @override
  State<_ConnectedCard> createState() => _ConnectedCardState();
}

class _ConnectedCardState extends State<_ConnectedCard> {
  String? _battery;
  bool _announcing = false;

  @override
  void initState() {
    super.initState();
    _readBattery();
    // Whether this radio is already on the account (the claim button reads it).
    widget.state.claims.addListener(_claimsChanged);
    unawaited(widget.state.claims.refresh());
  }

  void _claimsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.state.claims.removeListener(_claimsChanged);
    super.dispose();
  }

  Future<void> _readBattery() async {
    if (widget.state.driving) return; // the drive owns the radio's airtime and command queue
    try {
      final b = await AppNetworkRadio(widget.state).battery();
      final mv = b?.batteryMv;
      if (!mounted || mv == null || mv <= 0) return;
      setState(() => _battery = 'Battery ${(mv / 1000).toStringAsFixed(2)} V');
    } catch (_) {}
  }

  Future<void> _announce() async {
    final wide = await showAppActionSheet<bool>(
      context,
      sheetKey: const Key('radio-announce-sheet'),
      title: 'Announce',
      message: 'Sends your radio’s name and position to other radios so they list you.',
      actions: const [
        AppAction('Announce nearby', false, key: Key('radio-announce-nearby')),
        AppAction('Announce to the mesh', true, key: Key('radio-announce-wide')),
      ],
    );
    if (wide == null || !mounted) return;
    setState(() => _announcing = true);
    final r = await AppNetworkRadio(widget.state).announce(wide: wide);
    if (!mounted) return;
    setState(() => _announcing = false);
    showAppToast(context, r.message, kind: r.ok ? AppToastKind.success : AppToastKind.error);
  }

  /// "Claim this radio" (it then shows on your account and the site), "On your account" once claimed, or nothing where a
  /// claim can't be made yet (phone still setting up, server without claims, the Simulator).
  String? _claimLabel(AppState s) {
    final me = s.selfInfo;
    if (me == null || s.radioKind == RadioKind.simulator || !s.hasKey || !s.keyApproved || s.uploadSiteConfig?.nodeClaims != true) return null;
    return s.claims.owns(me.publicKey) ? 'On your account' : 'Claim this radio';
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.state;
    final t = Theme.of(context);
    final fw = s.selfInfo?.firmware;
    return Card(
      key: const Key('connected-card'),
      color: t.colorScheme.primaryContainer.withValues(alpha: 0.55),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(Corners.card),
        side: BorderSide(color: t.colorScheme.primary.withValues(alpha: 0.6)),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Gap.l, Gap.m, Gap.m, Gap.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle_rounded, color: t.colorScheme.primary, size: 32),
                const SizedBox(width: Gap.m),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Connected: ${s.connectionLabel}', style: t.textTheme.titleMedium),
                      if (fw != null) Text('Firmware $fw', style: t.textTheme.bodySmall),
                      if (_battery != null) Text(_battery!, key: const Key('connected-battery'), style: t.textTheme.bodySmall),
                      Text(s.driving ? 'Stop the drive to change radios.' : switchRadioTip,
                          key: const Key('connected-switch-tip'), style: t.textTheme.bodySmall),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: Gap.s),
            Wrap(
              spacing: Gap.s,
              runSpacing: Gap.xs,
              children: [
                FilledButton.tonal(
                  key: const Key('radio-settings'),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const RadioPage())),
                  child: const Text('Radio settings'),
                ),
                OutlinedButton(
                  key: const Key('radio-announce'),
                  onPressed: _announcing ? null : _announce,
                  child: Text(_announcing ? 'Announcing…' : 'Announce'),
                ),
                if (_claimLabel(s) case final label?)
                  OutlinedButton(
                    key: const Key('connected-claim'),
                    onPressed: s.claims.owns(s.selfInfo!.publicKey)
                        ? null
                        : () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ClaimRadioScreen())),
                    child: Text(label),
                  ),
                TextButton(
                  key: const Key('disconnect'),
                  onPressed: s.driving ? null : () => s.disconnect(),
                  child: const Text('Disconnect'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DeviceCard extends StatelessWidget {
  final RadioDevice device;
  final String subtitle;
  final bool connecting;
  final bool current;
  final bool enabled;
  final VoidCallback onTap;
  const _DeviceCard({
    super.key,
    required this.device,
    required this.subtitle,
    required this.connecting,
    required this.current,
    required this.enabled,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      child: AppListTile(
        minTileHeight: 72,
        contentPadding: const EdgeInsets.symmetric(horizontal: Gap.l, vertical: Gap.xs),
        leading: _badgeOrNull(context, Icons.bluetooth_rounded, t.colorScheme.primary),
        title: Text(device.name.isEmpty ? 'Unnamed radio' : device.name),
        subtitle: Text(connecting ? 'Connecting…' : (current ? 'Connected' : subtitle)),
        trailing: connecting
            ? const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.5))
            : SignalBars(rssi: device.rssi),
        enabled: enabled,
        onTap: onTap,
      ),
    );
  }
}

/// The leading badge of a row, or null at large text sizes, where its 60 pt (badge and gap) is better spent on the words:
/// with it, an AX5 row on an iPhone SE was six letters wide and taller than the screen.
Widget? _badgeOrNull(BuildContext context, IconData icon, Color color) =>
    MediaQuery.textScalerOf(context).scale(10) > 16 ? null : _IconBadge(icon: icon, color: color);

class _IconBadge extends StatelessWidget {
  final IconData icon;
  final Color color;
  const _IconBadge({required this.icon, required this.color});
  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 44,
    decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(Corners.small)),
    child: Icon(icon, color: color, size: 26),
  );
}

class _InfoCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  const _InfoCard({super.key, required this.icon, required this.title, required this.body});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(vertical: Gap.xs),
      padding: const EdgeInsets.all(Gap.l),
      decoration: BoxDecoration(
        color: t.colorScheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(Corners.card),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: t.colorScheme.onSurfaceVariant, size: 28),
          const SizedBox(width: Gap.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: t.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(body, style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The address of a Wi-Fi companion radio: an IP address or host name, with an optional port (5000 if left out).
class WifiAddressSheet extends StatefulWidget {
  final ScrollController scroll;
  const WifiAddressSheet({super.key, required this.scroll});
  @override
  State<WifiAddressSheet> createState() => _WifiAddressSheetState();
}

class _WifiAddressSheetState extends State<WifiAddressSheet> {
  final _c = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _submit() {
    final a = TcpRadioAddress.parse(_c.text);
    if (a == null) {
      setState(() => _error = 'Enter an address like 192.168.1.40 or 192.168.1.40:5000.');
      return;
    }
    Navigator.of(context).pop(a);
  }

  @override
  Widget build(BuildContext context) {
    return AppSheetScaffold(
      controller: widget.scroll,
      title: 'Connect over Wi-Fi',
      primaryAction: FilledButton(key: const Key('wifi-connect'), onPressed: _submit, child: const Text('Connect')),
        children: [
          TextField(
            key: const Key('wifi-address'),
            controller: _c,
            autofocus: true,
            keyboardType: TextInputType.url,
            autocorrect: false,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _submit(),
            decoration: InputDecoration(labelText: 'Radio address', hintText: '192.168.1.40', errorText: _error),
          ),
          const SizedBox(height: Gap.s),
          Text('The radio shows its address on its screen or in its serial log. The phone must be on the same Wi-Fi.',
              style: Theme.of(context).textTheme.bodySmall),
        ],
    );
  }
}
