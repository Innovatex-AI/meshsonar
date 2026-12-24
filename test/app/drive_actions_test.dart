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
    expect(h.state.pendingNotice, contains('when your radio connects'));
    expect(h.state.takeTabRequest(), 'drive');

    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await pumpEventQueue();
    expect(h.state.driving, isTrue, reason: 'asked for before the radio was there');
    expect(act.calls.first, 'start');
    expect(act.last!.pings, 0);

    h.state.offerLink(Uri.parse('meshsonar://drive/stop'));
    await pumpEventQueue(times: 50);
    expect(h.state.driving, isFalse);
    expect(act.calls.last, 'end');
  });

  test('drive/start with no radio gives up after a while and says so; a radio connected later starts nothing', () async {
    AppState.startOnConnectWait = const Duration(milliseconds: 20);
    addTearDown(() => AppState.startOnConnectWait = const Duration(seconds: 60));
    final h = Harness();
    await h.state.init();
    h.state.offerLink(Uri.parse('meshsonar://drive/start'));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(h.state.pendingNotice, contains('No radio connected'));
    await h.state.connect(h.bt.devices.first, RadioKind.bluetooth);
    await pumpEventQueue();
    expect(h.state.driving, isFalse);
  });

  test('chats link asks for the Chats tab; unrelated links are left alone', () async {
    final h = Harness();
    await h.state.init();
    expect(h.state.offerLink(Uri.parse('meshsonar://chats')), isTrue);
    expect(h.state.takeTabRequest(), 'chat');
    expect(h.state.takeTabRequest(), isNull);
    expect(h.state.offerLink(Uri.parse('https://example.com/x')), isFalse);
  });

  test('Siri links: ping, open a screen, announce, zoom', () async {
    final h = Harness();
    await h.state.init();
    expect(h.state.offerLink(Uri.parse('meshsonar://drive/ping')), isTrue);
    expect(h.state.takeTabRequest(), 'drive');
    expect(h.state.pendingNotice, contains('Start a drive first'));
    expect(h.state.offerLink(Uri.parse('meshsonar://open/conditions')), isTrue);
    expect(h.state.takeTabRequest(), 'open:conditions');
    expect(h.state.offerLink(Uri.parse('meshsonar://open')), isFalse, reason: 'no screen named');
    expect(h.state.offerLink(Uri.parse('meshsonar://radio')), isTrue);
    expect(h.state.takeTabRequest(), 'open:radio');
    expect(h.state.offerLink(Uri.parse('meshsonar://radio/announce?wide=1')), isTrue);
    expect(h.state.takeTabRequest(), 'announce:wide');
    expect(h.state.offerLink(Uri.parse('meshsonar://radio/announce?wide=0')), isTrue);
    expect(h.state.takeTabRequest(), 'announce:near');
    expect(h.state.offerLink(Uri.parse('meshsonar://map/zoomin')), isTrue);
    expect(h.state.takeTabRequest(), 'zoom:1');
    expect(h.state.offerLink(Uri.parse('meshsonar://map/zoomout?by=3')), isTrue);
    expect(h.state.takeTabRequest(), 'zoom:-3');
    expect(h.state.offerLink(Uri.parse('meshsonar://map/zoomout?by=40')), isTrue);
    expect(h.state.takeTabRequest(), 'zoom:-6', reason: 'clamped');
    expect(h.state.offerLink(Uri.parse('meshsonar://map/spin')), isFalse);
  });
}
