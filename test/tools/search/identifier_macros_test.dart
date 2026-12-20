// Ported from: tools/search/identifier_macros_test.go
import 'package:pocketdox/src/tools/search/identifier_macros.dart';
import 'package:test/test.dart';

void main() {
  test('IdentifierMacros', () {
    final DateTime Function() originalTimeNow = timeNow;
    addTearDown(() => timeNow = originalTimeNow);

    timeNow = () => DateTime.utc(2023, 2, 3, 4, 5, 6, 0, 0);

    final Map<String, Object?> testMacros = <String, Object?>{
      '@now': '2023-02-03 04:05:06.000Z',
      '@yesterday': '2023-02-02 04:05:06.000Z',
      '@tomorrow': '2023-02-04 04:05:06.000Z',
      '@second': 6,
      '@minute': 5,
      '@hour': 4,
      '@day': 3,
      '@month': 2,
      '@weekday': 5,
      '@year': 2023,
      '@todayStart': '2023-02-03 00:00:00.000Z',
      '@todayEnd': '2023-02-03 23:59:59.999Z',
      '@monthStart': '2023-02-01 00:00:00.000Z',
      '@monthEnd': '2023-02-28 23:59:59.999Z',
      '@yearStart': '2023-01-01 00:00:00.000Z',
      '@yearEnd': '2023-12-31 23:59:59.999Z',
    };

    expect(identifierMacros.length, testMacros.length);

    testMacros.forEach((String key, Object? expected) {
      final Object? Function()? macro = identifierMacros[key];
      expect(macro, isNotNull, reason: 'Missing macro $key');

      expect(macro!(), expected, reason: key);
    });
  });
}
