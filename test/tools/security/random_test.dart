// Ported from: tools/security/random_test.go
import 'package:pocketdox/src/tools/security/random.dart';
import 'package:test/test.dart';

void main() {
  group('RandomString', () {
    _testRandomString(randomString);
  });

  group('RandomStringWithAlphabet', () {
    _testRandomStringWithAlphabet(randomStringWithAlphabet);
  });

  group('PseudorandomString', () {
    _testRandomString(pseudorandomString);
  });

  group('PseudorandomStringWithAlphabet', () {
    _testRandomStringWithAlphabet(pseudorandomStringWithAlphabet);
  });
}

void _testRandomStringWithAlphabet(String Function(int n, String alphabet) randomFunc) {
  final List<(String, String)> scenarios = <(String, String)>[
    ('0123456789_', r'[0-9_]+'),
    ('abcdef123', r'[abcdef123]+'),
    ('!@#\$%^&*()', r'[\!\@\#\$\%\^\&\*\(\)]+'),
  ];

  for (int i = 0; i < scenarios.length; i++) {
    final (String alphabet, String expectPattern) = scenarios[i];
    test('${i}_"$alphabet"', () {
      final List<String> generated = <String>[];
      final Set<String> seen = <String>{};
      const int length = 10;
      final RegExp reg = RegExp(expectPattern);

      for (int j = 0; j < 500; j++) {
        int attempt = 1;
        while (true) {
          final String result = randomFunc(length, alphabet);

          expect(result.length, length, reason: '($j) Expected the length of the string to be $length, got ${result.length}');
          expect(reg.hasMatch(result), isTrue, reason: '($j) The generated string should have only $expectPattern characters, got "$result"');

          if (seen.contains(result)) {
            if (attempt > 3) {
              fail('($j) Repeating random string - found "$result" in "$generated"');
            }

            // rerun
            attempt++;
            continue;
          }

          seen.add(result);
          generated.add(result);
          break;
        }
      }
    });
  }
}

void _testRandomString(String Function(int n) randomFunc) {
  test('generates', () {
    final List<String> generated = <String>[];
    final Set<String> seen = <String>{};
    final RegExp reg = RegExp(r'[a-zA-Z0-9]+');
    const int length = 10;

    for (int i = 0; i < 500; i++) {
      int attempt = 1;
      while (true) {
        final String result = randomFunc(length);

        expect(result.length, length, reason: '($i) Expected the length of the string to be $length, got ${result.length}');
        expect(reg.hasMatch(result), isTrue, reason: '($i) The generated string should have only [a-zA-Z0-9]+ characters, got "$result"');

        if (seen.contains(result)) {
          if (attempt > 3) {
            fail('($i) Repeating random string - found "$result" in \n$generated');
          }

          // rerun
          attempt++;
          continue;
        }

        seen.add(result);
        generated.add(result);
        break;
      }
    }
  });
}
