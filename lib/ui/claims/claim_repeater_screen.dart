// "Claim a repeater": prove a repeater is yours with its admin password, through your own radio, over the mesh.
// The password is typed, or the one this phone remembers for that repeater; it goes only to the radio; a successful ADMIN login is the proof, and
// nothing on the repeater is changed. The flow itself is lib/core/claim_flow.dart; this screen only shows it.
import 'dart:async';

import 'package:flutter/material.dart';
import '../drive/drive_controls.dart' show openConnect;
import 'package:flutter/services.dart';

import '../../app/app_state.dart';
import '../../core/claim_flow.dart';
import '../../core/model.dart';
import '../../core/node_claim.dart';
import '../app.dart';
import '../widgets.dart' show SetUpPhoneFirst;
import 'claim_widgets.dart';
import 'remembered_password.dart';
import '../design/app_surfaces.dart';
import '../design/adaptive_tiles.dart';
import '../../radio/path_tools.dart' show meshId, unnamedLabel;

String claimOutcomeTitle(ClaimOutcome o) => switch (o) {
      ClaimOutcome.verified => 'The repeater is yours',
      ClaimOutcome.alreadyYours => 'Already yours',
      ClaimOutcome.cancelled => 'Canceled',
      ClaimOutcome.noRadio => 'Connect your radio',
      ClaimOutcome.radioLost => 'The radio disconnected',
      ClaimOutcome.notAdmin => 'Not the admin password',
      ClaimOutcome.loginSilent => 'No answer from the repeater',
      ClaimOutcome.loginRefused => 'Login refused',
      ClaimOutcome.noContact => 'Your radio could not add the repeater',
      ClaimOutcome.nameUnreadable => 'Could not read the repeater\'s name',
      ClaimOutcome.setNameFailed => 'Could not set the repeater\'s name',
      ClaimOutcome.expired => 'The claim ran out',
      ClaimOutcome.serverRefused => 'The server said no',
      ClaimOutcome.serverUnavailable => 'Could not finish',
      ClaimOutcome.signFailed => 'The radio could not sign',
      ClaimOutcome.signatureRejected => 'The signature did not match',
      ClaimOutcome.none => '',
    };

const _claimSteps = ['Log in to the repeater over the mesh', 'Tell the server it is yours'];
const _restoreSteps = ['Log in to the repeater over the mesh', 'Put the name back'];

int _stepIndex(ClaimStep s, {required bool restore}) {
  final total = (restore ? _restoreSteps : _claimSteps).length;
  return switch (s) {
    ClaimStep.idle || ClaimStep.starting || ClaimStep.loggingIn || ClaimStep.signing => 0,
    ClaimStep.completing || ClaimStep.restoring => 1,
    ClaimStep.done => total,
    _ => 1,
  };
}

class ClaimRepeaterScreen extends StatefulWidget {
  /// A repeater already chosen (from the map, its sheet or a list). Null: the person picks or pastes one.
  final String? initialKey;
  final String? initialName;

  /// Finish a name restore left over from an earlier claim instead of claiming.
  final PendingRestore? restore;
  const ClaimRepeaterScreen({super.key, this.initialKey, this.initialName, this.restore});

  @override
  State<ClaimRepeaterScreen> createState() => _ClaimRepeaterScreenState();
}

class _ClaimRepeaterScreenState extends State<ClaimRepeaterScreen> {
  String? _key;
  String _name = '';
  final _password = TextEditingController();
  late final _remembered = RememberedPassword(_password);
  final _search = TextEditingController();
  final _paste = TextEditingController();
  String? _pasteError;
  RepeaterClaimFlow? _flow;
  StreamSubscription<ClaimFlowState>? _sub;
  ClaimFlowState _st = const ClaimFlowState();
  bool _attached = false;

  @override
  void initState() {
    super.initState();
    _key = widget.initialKey?.toLowerCase();
    _name = widget.initialName ?? '';
    if (widget.restore != null) {
      _key = widget.restore!.pubkey;
      _name = widget.restore!.originalName;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_attached) return;
    _attached = true;
    final running = AppScope.of(context).claims.repeaterFlow;
    if (running != null && !running.state.finished) _follow(running);
  }

  @override
  void dispose() {
    _sub?.cancel();
    _password.dispose();
    _search.dispose();
    _paste.dispose();
    super.dispose();
  }

  void _follow(RepeaterClaimFlow f) {
    _sub?.cancel();
    _flow = f;
    _st = f.state;
    _sub = f.states.listen((s) {
      if (mounted) setState(() => _st = s);
    });
  }

  bool get _busy => _flow != null && !_st.finished;

  void _start() {
    final s = AppScope.of(context);
    final key = _key;
    if (key == null || _password.text.isEmpty) return;
    final f = widget.restore != null
        ? s.claims.startRestore(widget.restore!, _password.text)
        : s.claims.startRepeaterClaim(pubkey: key, password: _password.text, nodeName: _name);
    _password.clear(); // the flow holds it now; nothing on screen does
    _remembered.again();
    if (f == null) return;
    setState(() => _follow(f));
  }

  void _again() {
    AppScope.of(context).claims.clearFlows();
    _sub?.cancel();
    setState(() {
      _flow = null;
      _st = const ClaimFlowState();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final ask = _flow == null && s.connected && _key != null && (widget.restore != null || !s.ownsRadio(_key!)) ? _key : null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _remembered.follow(s, ask, () {
          if (mounted) setState(() {});
        });
      }
    });
    final body = _flow == null ? _setup(context, s, t) : (_st.finished ? _result(context, t) : _progress(context, t));
    return PopScope(
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _busy) {
          showAppToast(context, 'A claim is running. Press Cancel first.');
        }
      },
      child: Scaffold(
        appBar: AppBar(title: Text(widget.restore != null ? 'Put a name back' : 'Claim a repeater')),
        body: SafeArea(
          child: PageColumn(child: ListView(
            key: const Key('claim-repeater-screen'),
            padding: const EdgeInsets.all(Gap.l),
            children: body,
          )),
        ),
      ),
    );
  }

  // ------------------------------------------------------------ setup

  List<Widget> _setup(BuildContext context, AppState s, ThemeData t) {
    final connected = s.connected;
    final restoring = widget.restore != null;
    final picked = _key != null;
    final matches = _matches(s);
    final owned = picked && s.ownsRadio(_key!) && !restoring;
    final canStart = s.hasKey && connected && picked && !owned && _password.text.isNotEmpty;
    return [
      Text(restoring
          ? 'An earlier claim could not confirm this repeater\'s name was put back. Log in again and it will be restored.'
          : 'Your radio logs in to the repeater with its admin password. Nothing on the repeater is changed.'),
      const SizedBox(height: Gap.m),
      if (!connected)
        Card(
          key: const Key('claim-needs-radio'),
          color: t.colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(Gap.m),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Connect your radio first. It talks to the repeater for you, so it must be within reach of it.', style: TextStyle(color: t.colorScheme.onErrorContainer)),
              const SizedBox(height: Gap.s),
                // Build 76: the way out is a button here, not directions to another tab.
                FilledButton.tonalIcon(
                  key: const Key('claim-repeater-connect'),
                  style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
                  icon: const Icon(Icons.bluetooth_searching),
                  label: const Text('Connect radio'),
                  onPressed: () => openConnect(context),
                ),
            ]),
          ),
        ),
      const SizedBox(height: Gap.s),
      Text('Repeater', style: t.textTheme.titleMedium),
      const SizedBox(height: Gap.xs),
      if (picked)
        Card(
          child: AppListTile(
            key: const Key('claim-picked'),
            minVerticalPadding: Gap.s,
            leading: const Icon(Icons.cell_tower),
            title: Text(_name.isEmpty ? unnamedLabel(_key!, 'Repeater') : _name),
            subtitle: Text(_key!, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            trailing: restoring
                ? null
                : TextButton(
                    key: const Key('claim-change'),
                    onPressed: () => setState(() {
                      _key = null;
                      _name = '';
                    }),
                    child: const Text('Change'),
                  ),
          ),
        )
      else ...[
        TextField(
          key: const Key('claim-search'),
          controller: _search,
          decoration: const InputDecoration(label: Text('Search by name'), prefixIcon: Icon(Icons.search)),
          onChanged: (_) => setState(() {}),
        ),
        for (final r in matches)
          AppListTile(
            key: ValueKey('claim-pick-${r.key}'),
            minVerticalPadding: Gap.s,
            leading: const Icon(Icons.cell_tower),
            title: Text(r.name.isEmpty ? meshId(r.key) : r.name),
            subtitle: Text(r.key.substring(0, 12)),
            onTap: () => setState(() {
              _key = r.key;
              _name = r.name;
            }),
          ),
        const SizedBox(height: Gap.s),
        TextField(
          key: const Key('claim-paste'),
          controller: _paste,
          autocorrect: false,
          decoration: InputDecoration(label: const Text('Or paste its public key (64 characters)', maxLines: 3), errorText: _pasteError),
          onChanged: (v) {
            final k = normalizePublicKey(v);
            setState(() {
              _pasteError = v.trim().isEmpty || k != null ? null : 'A public key is 64 letters and digits (0-9, a-f).';
              if (k != null) {
                _key = k;
                _name = '';
              }
            });
          },
        ),
      ],
      if (owned)
        const Padding(
          padding: EdgeInsets.only(top: Gap.s),
          child: Row(children: [OwnedByYouChip(), SizedBox(width: Gap.s), Expanded(child: Text('Already yours. Nothing to prove, no password needed.', key: Key('claim-already-yours')))]),
        ),
      const SizedBox(height: Gap.l),
      TextField(
        key: const Key('claim-password'),
        controller: _password,
        obscureText: true,
        autocorrect: false,
        enableSuggestions: false,
        maxLength: 15,
        decoration: InputDecoration(
          label: const Text('Repeater admin password', maxLines: 2),
          helperText: _remembered.helper,
          helperMaxLines: 3,
        ),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: Gap.l),
      if (!s.hasKey) SetUpPhoneFirst(s) else FilledButton.icon(
        key: const Key('claim-start'),
        style: FilledButton.styleFrom(minimumSize: const Size(48, 52)),
        icon: const Icon(Icons.verified_user_outlined),
        label: Text(restoring ? 'Put the name back' : 'Claim this repeater'),
        onPressed: canStart ? _start : null,
      ),
      if (s.hasKey && !canStart)
        Padding(
          padding: const EdgeInsets.only(top: Gap.s),
          child: Text(
            !connected ? 'Needs a connected radio.' : (!picked ? 'Pick or paste a repeater.' : (owned ? 'This repeater is already yours.' : 'Enter the admin password.')),
            key: const Key('claim-why-not'),
            style: t.textTheme.bodySmall,
          ),
        ),
    ];
  }

  List<RepeaterRef> _matches(AppState s) {
    final all = s.knownRepeaters;
    final q = _search.text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    return all.where((r) => r.name.toLowerCase().contains(q) || r.key.startsWith(q)).take(8).toList();
  }

  // ------------------------------------------------------------ progress

  List<Widget> _progress(BuildContext context, ThemeData t) {
    final restoreMode = widget.restore != null;
    final steps = restoreMode ? _restoreSteps : _claimSteps;
    final at = _stepIndex(_st.step, restore: restoreMode);
    final restoringNow = restoreMode && _st.step == ClaimStep.restoring;
    return [
      Semantics(
        liveRegion: true,
        child: Text(_st.message, key: const Key('claim-message'), style: t.textTheme.titleMedium),
      ),
      const SizedBox(height: Gap.m),
      const SizedBox(height: Gap.m),
      for (var i = 0; i < steps.length; i++) _StepRow(title: steps[i], state: i < at ? _StepState.done : (i == at ? _StepState.now : _StepState.waiting)),
      const SizedBox(height: Gap.l),
      const SizedBox(height: Gap.l),
      OutlinedButton.icon(
        key: const Key('claim-cancel'),
        style: OutlinedButton.styleFrom(minimumSize: const Size(48, 52)),
        icon: const Icon(Icons.close),
        label: Text(restoringNow ? 'Putting the name back…' : 'Cancel'),
        onPressed: restoringNow || _flow!.isCancelled ? null : _flow!.cancel,
      ),
    ];
  }

  // ------------------------------------------------------------ result

  List<Widget> _result(BuildContext context, ThemeData t) {
    final ok = _st.verified || _st.outcome == ClaimOutcome.alreadyYours;
    final risky = _st.restore == RestoreState.failed;
    return [
      Row(children: [
        Icon(ok ? Icons.check_circle : Icons.info_outline, size: 32, color: ok ? t.colorScheme.primary : t.colorScheme.error),
        const SizedBox(width: Gap.m),
        Expanded(child: Text(claimOutcomeTitle(_st.outcome), key: const Key('claim-result-title'), style: t.textTheme.titleLarge)),
      ]),
      const SizedBox(height: Gap.m),
      Semantics(liveRegion: true, child: Text(_st.message, key: const Key('claim-message'))),
      if (risky) ...[
        const SizedBox(height: Gap.l),
        Card(
          key: const Key('claim-restore-commands'),
          color: t.colorScheme.errorContainer,
          child: Padding(
            padding: const EdgeInsets.all(Gap.m),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Put the repeater\'s name back yourself', style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.onErrorContainer)),
              const SizedBox(height: Gap.xs),
              Text('Its name may still end with ${_st.code ?? 'the code'}. In the MeshCore app, log in to the repeater and send these two commands, one at a time:',
                  style: TextStyle(color: t.colorScheme.onErrorContainer)),
              const SizedBox(height: Gap.s),
              for (final c in _st.restoreCommands) _CommandBox(command: c),
              const SizedBox(height: Gap.xs),
              Text('We also keep a reminder in My radios until you finish this.', style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onErrorContainer)),
            ]),
          ),
        ),
      ],
      const SizedBox(height: Gap.l),
      FilledButton(
        key: const Key('claim-done'),
        style: FilledButton.styleFrom(minimumSize: const Size(48, 52)),
        onPressed: () {
          AppScope.read(context).claims.clearFlows();
          Navigator.of(context).pop();
        },
        child: const Text('Done'),
      ),
      if (!ok && widget.restore == null) ...[
        const SizedBox(height: Gap.s),
        OutlinedButton(
          key: const Key('claim-try-again'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(48, 52)),
          onPressed: _again,
          child: const Text('Try again'),
        ),
      ],
      const SizedBox(height: Gap.l),
    ];
  }
}

enum _StepState { done, now, waiting }

class _StepRow extends StatelessWidget {
  final String title;
  final _StepState state;
  const _StepRow({required this.title, required this.state});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final label = switch (state) {
      _StepState.done => 'done',
      _StepState.now => 'in progress',
      _StepState.waiting => 'waiting',
    };
    return Semantics(
      label: '$title, $label',
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 28,
            child: switch (state) {
              _StepState.done => Icon(Icons.check_circle, size: 22, color: t.colorScheme.primary),
              _StepState.now => const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.5)),
              _StepState.waiting => Icon(Icons.radio_button_unchecked, size: 22, color: t.colorScheme.outline),
            },
          ),
          const SizedBox(width: Gap.s),
          Expanded(
            child: Text(title,
                style: t.textTheme.bodyLarge?.copyWith(
                    fontWeight: state == _StepState.now ? FontWeight.w700 : FontWeight.w400,
                    color: state == _StepState.waiting ? t.colorScheme.onSurfaceVariant : null)),
          ),
        ]),
      ),
    );
  }
}

class _CommandBox extends StatelessWidget {
  final String command;
  const _CommandBox({required this.command});
  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: Gap.s),
      padding: const EdgeInsets.only(left: Gap.m),
      decoration: BoxDecoration(color: t.colorScheme.surface, borderRadius: BorderRadius.circular(Corners.chip)),
      child: Row(children: [
        Expanded(child: SelectableText(command, style: const TextStyle(fontFamily: 'monospace', fontSize: 15))),
        IconButton(
          tooltip: 'Copy "$command"',
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: const Icon(Icons.copy, size: 20),
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: command));
            if (!context.mounted) return;
            showAppToast(context, 'Copied', kind: AppToastKind.success);
          },
        ),
      ]),
    );
  }
}
