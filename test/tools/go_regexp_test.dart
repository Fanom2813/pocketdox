// Dart only: the patterns of Go's regexp package.
import 'package:pocketdox/src/core/regex.dart';
import 'package:pocketdox/src/tools/go_regexp.dart';
import 'package:test/test.dart';

void main() {
  test('matches as Go does', () {
    // (the results are the ones of regexp.MatchString)
    for (final (String pattern, String text, bool want) in <(String, String, bool)>[
      ('[0-9]', 'Hello123', true),
      (r'^([a-z0-9]+[-_]?)*$', 'a-b_c9', true),
      (r'^([a-z0-9]+[-_]?)*$', 'a--b', false),
      (r'^(a|bc){2,3}$', 'abca', true),
      (r'^(a|bc){2,3}$', 'abcaa', false),
      (r'^(a|)*$', '', true),
      (r'(?i)^(ab)+$', 'aBAb', true),
      (r'(?m)^(b+)$', 'a\nbb\nc', true),
      (r'^(b+)$', 'a\nbb\nc', false),
      (r'(\bfoo\b)+', 'a foo b', true),
      (r'(\bfoo\b)+', 'afoo b', false),
      (r'^(.\s?)+$', '😀 é', true),
      (r'^(\Qa+\E)+$', 'a+a+', true),
      (r'^(\Qa+\E)+$', 'a+++', false),
      (r'\A+ab\z+', 'ab', true),
      (r'\A+b\z+', 'ab', false),
      (r'^(x{0}y*)+$', 'yy', true),
      (r'^\w+@\w+\.\w+$', 'a@b.c', true),
    ]) {
      expect(compileMatcher(pattern)(text), want, reason: '$pattern with $text');
    }
  });

  test('nested repetitions need no exponential time', () {
    final Stopwatch w = Stopwatch()..start();
    for (final String pattern in <String>[
      r'^([a-z0-9]+[-_]?)*$',
      r'^(a|a)*$',
      '^${'(a|a)' * 40}\$',
      r'^(a?){200}a{200}$',
      r'^a*a*a*a*a*$',
    ]) {
      expect(matchesRegex(pattern, '${'a' * 5000}!'), false);
    }
    // (with backtracking each one takes longer than anybody can wait)
    expect(w.elapsed, lessThan(const Duration(seconds: 20)));
  });

  test('wrong patterns', () {
    expect(matchesRegex('(invalid', 'invalid'), false);
    for (final String pattern in <String>['(', 'a**', r'(a)\1', '(?=a)', '(a{100}){11}']) {
      expect(() => compileMatcher(pattern), throwsA(isA<RegExpSyntaxException>()), reason: pattern);
    }
  });
}
