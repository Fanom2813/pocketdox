// Ported from: tools/security/random_by_regex_test.go
import 'package:pocketdox/src/tools/security/random_by_regex.dart';
import 'package:test/test.dart';

void main() {
  group('RandomStringByRegex', () {
    final List<String> generated = <String>[];

    final List<(String, bool, bool)> scenarios = <(String, bool, bool)>[
      ('', false, true),
      ('test', false, false),
      (r'\d+', true, true),
      (r'\d+', false, false),
      (r'\d*', false, false),
      (r'\d{1,20}', false, false),
      (r'\d{5}', false, false),
      (r'\d{0,}-abc', false, false),
      (r'[a-zA-Z_]*', false, false),
      (r'[^a-zA-Z]{5,30}', false, false),
      (r'\w+_abc', false, false),
      (r'[2-9]{10}-\w+', false, false),
      (r'(a|b|c)', false, false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String pattern, bool posix, bool expectError) = scenarios[i];
      test('${i}_"$pattern"', () {
        int attempt = 1;
        while (true) {
          String str = '';
          bool hasErr = false;
          try {
            str = randomStringByRegex(pattern, posix ? <int>[SyntaxFlags.posix] : <int>[]);
          } on Object {
            hasErr = true;
          }

          expect(hasErr, expectError);

          if (hasErr) {
            return;
          }

          expect(RegExp(pattern).hasMatch(str), isTrue, reason: 'Expected "$str" to match pattern $pattern');

          if (generated.contains(str)) {
            if (attempt > 3) {
              fail('The generated string "$str" already exists in\n$generated');
            }

            // rerun
            attempt++;
            continue;
          }

          generated.add(str);
          return;
        }
      });
    }
  });
}
