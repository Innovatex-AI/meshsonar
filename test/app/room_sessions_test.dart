// Room logins belong to one radio and one link (messaging plan r2, 4.7 rules 3 and 5; fixes F2c and F2d).
import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/room_sessions.dart';
import 'package:meshsonar/radio/claim_radio.dart';

const room = 'a1b2c3d4e5f60000000000000000000000000000000000000000000000000000';
const member = RemoteLogin(isAdmin: false, aclPermissions: 2);
const guest = RemoteLogin(isAdmin: false, aclPermissions: 1);

void main() {
  late RoomSessions rooms;
  late List<(Object, List<String>)> relogins;
  final linkA = Object(), linkA2 = Object(), linkB = Object();

  setUp(() {
    rooms = RoomSessions();
    relogins = [];
    rooms.relogin = (s, keys) async => relogins.add((s, keys));
    rooms.onSession(linkA, 'radioA');
  });

  test('levels: Member can post, Guest is view only, Admin', () {
    rooms.set(room, member);
    expect((rooms.isLoggedIn(room), rooms.canPost(room), rooms.level(room)), (true, true, 'Member'));
    rooms.set(room, guest);
    expect((rooms.canPost(room), rooms.level(room)), (false, 'Guest'));
    rooms.set(room, const RemoteLogin(isAdmin: true));
    expect(rooms.level(room), 'Admin');
    expect(rooms.level(room.toUpperCase()), 'Admin', reason: 'keys are compared in lower case');
  });

  test('a dropped link logs every room out; the same radio back logs them in again', () {
    rooms.set(room, member);
    rooms.onSession(null, null);
    expect(rooms.isLoggedIn(room), isFalse);
    rooms.onSession(linkA2, 'radioA');
    expect(relogins.single.$1, linkA2);
    expect(relogins.single.$2, [room]);
  });

  test('another radio: rooms are logged out and not logged in again on it', () {
    rooms.set(room, member);
    rooms.onSession(linkB, 'radioB');
    expect(rooms.isLoggedIn(room), isFalse);
    expect(relogins, isEmpty);
  });

  test('a post from a room marks it logged in with its last known level, else as a guest', () {
    rooms.postArrived(room);
    expect(rooms.level(room), 'Guest');
    rooms.set(room, member);
    rooms.onSession(null, null);
    rooms.onSession(linkA2, 'radioA');
    rooms.postArrived(room);
    expect(rooms.level(room), 'Member');
  });

  test('two keep-alive misses: logged out (the thread calls loggedOut)', () {
    rooms.set(room, member);
    var notified = 0;
    rooms.addListener(() => notified++);
    rooms.loggedOut(room);
    expect(rooms.isLoggedIn(room), isFalse);
    expect(notified, 1);
    rooms.loggedOut(room);
    expect(notified, 1, reason: 'nothing changed the second time');
  });
}
