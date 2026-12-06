// Siri, the home-screen widget and Live Activity taps reach the app as meshsonar:// links (ios/Runner/DriveIntents.swift);
// the drive's Live Activity gets its numbers from AppState (lib/platform/drive_live_activity.dart).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/app_state.dart';
import 'package:meshsonar/platform/drive_live_activity.dart';

import '../ui/fakes.dart';

class RecordingActivity implements DriveActivitySink {
  final calls = <String>[];
  DriveActivityState? last;
  @override
  Future<void> start(DateTime startedAt, DriveActivityState s) async {
    calls.add('start');
    last = s;
  }

  @override
  Future<void> update(DriveActivityState s) async {
    calls.add('update');
    last = s;
  }

  @override
  Future<void> end() async => calls.add('end');
}

void main() {
  test('drive/start and drive/stop links start and stop a drive; the Live Activity follows it', () async {
    final h = Harness();
    final act = RecordingActivity();
    h.state.driveActivity = act;
    await h.state.init();
    expect(h.state.offerLink(Uri.parse('meshsonar://drive/start')), isTrue);
    await pumpEventQueue();
    expect(h.state.driving, isFalse, reason: 'no radio yet');
    expect(h.state.pendingNotice, contains('Connect your radio'));
    expect(h.state.takeTabRequest(), 'drive');

    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    h.state.offerLink(Uri.parse('meshsonar://drive/start'));
    await pumpEventQueue();
    expect(h.state.driving, isTrue);
    expect(act.calls.first, 'start');
    expect(act.last!.pings, 0);

    h.state.offerLink(Uri.parse('meshsonar://drive/stop'));
    await pumpEventQueue(times: 50);
    expect(h.state.driving, isFalse);
    expect(act.calls.last, 'end');
  });

  test('chats link asks for the Chats tab; unrelated links are left alone', () async {
    final h = Harness();
    await h.state.init();
    expect(h.state.offerLink(Uri.parse('meshsonar://chats')), isTrue);
    expect(h.state.takeTabRequest(), 'chat');
    expect(h.state.takeTabRequest(), isNull);
    expect(h.state.offerLink(Uri.parse('https://example.com/x')), isFalse);
  });
}
