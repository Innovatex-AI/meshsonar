import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/app/messages.dart';
import 'package:meshsonar/core/api.dart';

void main() {
  test('a failed request reads as a sentence, never as the network library wrote it', () {
    expect(serverReason(const CmatException('network error: Failed host lookup: x.org')), 'No connection to the server.');
    expect(serverReason(const CmatException('boom', status: 503)), 'The server had a problem. Try again later.');
    expect(serverReason(const CmatException('slow', status: 429)), 'The server is busy. Try again in a minute.');
    expect(serverReason(const CmatException('server sent an unreadable answer', status: 200)), 'The server sent something unreadable.');
    expect(serverReason(const CmatException('server answered 409 Conflict', status: 409)), 'The server answered with an error (409).');
    expect(serverReason(const CmatException('name is taken', status: 409)), 'Name is taken.');
    expect(friendlyError(const CmatException('server sent an unreadable answer', status: 200)), 'The server sent something unreadable.');
  });
}
