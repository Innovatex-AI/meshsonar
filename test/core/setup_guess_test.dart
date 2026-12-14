import 'package:flutter_test/flutter_test.dart';
import 'package:meshsonar/core/setup_guess.dart';

void main() {
  test('finds the callsign in the names people give their radios', () {
    expect(callsignInName('Andy - KE4BFI'), 'KE4BFI');
    expect(callsignInName('KE4BFI-v4'), 'KE4BFI');
    expect(callsignInName('ve3abc mobile'), 'VE3ABC');
    expect(callsignInName('W1AW'), 'W1AW');
    expect(callsignInName('2E0ABC truck'), '2E0ABC');
    expect(callsignInName('Battlehippo82'), isNull);
    expect(callsignInName('MeshCore-1A2B3C'), isNull);
    expect(callsignInName(''), isNull);
    expect(callsignInName(null), isNull);
  });

  test('placeholder radio names are not offered as a public name', () {
    expect(isPlaceholderRadioName('MeshCore-1A2B3C'), isTrue);
    expect(isPlaceholderRadioName('  '), isTrue);
    expect(isPlaceholderRadioName(null), isTrue);
    expect(isPlaceholderRadioName('Andy - KE4BFI'), isFalse);
    expect(displayFromRadioName('MeshCore-ab12'), isNull);
    expect(displayFromRadioName(' Truck radio '), 'Truck radio');
    expect(displayFromRadioName('x' * 50), 'x' * 40);
  });

  test('generic "Driver N" names count as no name', () {
    expect(isGenericDriverName('Driver 105'), isTrue);
    expect(isGenericDriverName(null), isTrue);
    expect(isGenericDriverName(''), isTrue);
    expect(isGenericDriverName('KE4BFI'), isFalse);
    expect(isGenericDriverName('Driver 105 truck'), isFalse);
  });
}
