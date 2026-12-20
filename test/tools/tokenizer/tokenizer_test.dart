// Ported from: tools/tokenizer/tokenizer_test.go
//
// Note: the Go test is an internal one (it reads the private fields r, keepSeparator,
// ignoreParenthesis, separators and trimCutset). The Dart Tokenizer keeps them private
// and only has setter methods, so the checks are done through the behaviour (scan).
// scan() returns null at the end, where Go returns io.EOF.

import 'package:pocketdox/src/tools/tokenizer/tokenizer.dart';
import 'package:test/test.dart';

void main() {
  test('Factories', () {
    const String expectedContent = 'test,a (b,c)';

    // NewFromBytes() is not needed in Dart (the tokenizer reads a string)
    final Map<String, Tokenizer> scenarios = <String, Tokenizer>{
      'New()': Tokenizer(expectedContent),
      'NewFromString()': newFromString(expectedContent),
    };

    scenarios.forEach((String name, Tokenizer tk) {
      // default separators (",") and keepSeparator/ignoreParenthesis false
      expect(defaultSeparators, <String>[',']);
      expect(tk.scanAll(), <String>['test', 'a (b,c)'], reason: name);

      final Tokenizer tk2 = newFromString(expectedContent)..separators(<String>[]);
      expect(tk2.scanAll(), <String>[expectedContent], reason: 'Expected reader with content $expectedContent');
    });
  });

  test('Scan', () {
    final Tokenizer tk = newFromString('abc, 123.456, (abc)');

    final List<String> expectedTokens = <String>['abc', '123.456', '(abc)'];

    for (final String token in expectedTokens) {
      expect(tk.scan(), token);
    }

    // scan the last character
    expect(tk.scan(), isNull);
  });

  group('ScanAll', () {
    final List<
        ({
          String name,
          String content,
          List<String>? separators,
          bool keepSeparator,
          bool keepEmptyTokens,
          bool ignoreParenthesis,
          bool expectError,
          List<String> expectTokens,
        })> scenarios = <({
      String name,
      String content,
      List<String>? separators,
      bool keepSeparator,
      bool keepEmptyTokens,
      bool ignoreParenthesis,
      bool expectError,
      List<String> expectTokens,
    })>[
      (
        name: 'empty string',
        content: '',
        separators: defaultSeparators,
        keepSeparator: false,
        keepEmptyTokens: false,
        ignoreParenthesis: false,
        expectError: false,
        expectTokens: <String>[],
      ),
      (
        name: 'unbalanced parenthesis',
        content: r'(a,b() c',
        separators: defaultSeparators,
        keepSeparator: false,
        keepEmptyTokens: false,
        ignoreParenthesis: false,
        expectError: true,
        expectTokens: <String>[],
      ),
      (
        name: 'unmatching quotes',
        content: '\'asd"',
        separators: defaultSeparators,
        keepSeparator: false,
        keepEmptyTokens: false,
        ignoreParenthesis: false,
        expectError: true,
        expectTokens: <String>[],
      ),
      (
        name: 'no separators',
        content: 'a, b, c, d, e 123, "abc"',
        separators: null,
        keepSeparator: false,
        keepEmptyTokens: false,
        ignoreParenthesis: false,
        expectError: false,
        expectTokens: <String>['a, b, c, d, e 123, "abc"'],
      ),
      (
        name: 'default separators',
        content: 'a, b , c  , d e  , "a,b,  c  " , ,, ,\t  (123, 456)\n\t\t\t',
        separators: defaultSeparators,
        keepSeparator: false,
        keepEmptyTokens: false,
        ignoreParenthesis: false,
        expectError: false,
        expectTokens: <String>['a', 'b', 'c', 'd e', '"a,b,  c  "', '(123, 456)'],
      ),
      (
        name: 'keep separators',
        content: 'a, b, c, d  e, "a,b,  c  ",\t(123, 456)',
        separators: <String>[',', ' '], // the space should be removed from the cutset
        keepSeparator: true,
        keepEmptyTokens: true,
        ignoreParenthesis: false,
        expectError: false,
        expectTokens: <String>['a,', ' ', 'b,', ' ', 'c,', ' ', 'd ', ' ', 'e,', ' ', '"a,b,  c  ",', '(123, 456)'],
      ),
      (
        name: 'custom separators',
        content: 'a | b c  d &(e + f) &  "g & h" & & &',
        separators: <String>['|', '&'],
        keepSeparator: false,
        keepEmptyTokens: false,
        ignoreParenthesis: false,
        expectError: false,
        expectTokens: <String>['a', 'b c  d', '(e + f)', '"g & h"'],
      ),
      (
        name: 'ignoring parenthesis',
        content: 'a, b, (c,d)',
        separators: defaultSeparators,
        keepSeparator: false,
        keepEmptyTokens: false,
        ignoreParenthesis: true,
        expectError: false,
        expectTokens: <String>['a', 'b', '(c', 'd)'],
      ),
      (
        name: 'keep empty tokens',
        content: 'a, b, (c, d), ,, , e, , f',
        separators: defaultSeparators,
        keepSeparator: false,
        keepEmptyTokens: true,
        ignoreParenthesis: false,
        expectError: false,
        expectTokens: <String>['a', 'b', '(c, d)', '', '', '', 'e', '', 'f'],
      ),
    ];

    for (final ({String content, bool expectError, List<String> expectTokens, bool ignoreParenthesis, bool keepEmptyTokens, bool keepSeparator, String name, List<String>? separators}) s in scenarios) {
      test(s.name, () {
        final Tokenizer tk = newFromString(s.content);

        tk.separators(s.separators ?? <String>[]);
        tk.keepSeparator(s.keepSeparator);
        tk.keepEmptyTokens(s.keepEmptyTokens);
        tk.ignoreParenthesis(s.ignoreParenthesis);

        List<String> tokens = <String>[];
        bool hasErr = false;
        try {
          tokens = tk.scanAll();
        } on Object {
          hasErr = true;
        }

        expect(hasErr, s.expectError);

        expect(tokens.length, s.expectTokens.length, reason: 'Expected ${s.expectTokens}, got $tokens');

        for (final String tok in tokens) {
          expect(s.expectTokens.contains(tok), isTrue, reason: 'Unexpected token "$tok"');
        }
      });
    }
  });

  group('TrimCutset', () {
    // the cutset is private in Dart: checked through the trimmed token edges
    final List<(String, List<String>?, String, List<String>)> scenarios = <(String, List<String>?, String, List<String>)>[
      ('default factory separators', null, '\t\n\v\f\r \u0085\u00a0a\u00a0\n,\r b\u0085', <String>['a', 'b']),
      ('custom separators', <String>[' '], '\n\v\f\u0085\u00a0a\u00a0 b\u0085\n', <String>['a', 'b']),
      // a separator is never part of the cutset
      ('custom separators (tab)', <String>['\t'], '\ta\t\n b\t', <String>['a', 'b']),
    ];

    for (final (String name, List<String>? separators, String content, List<String> expected) in scenarios) {
      test(name, () {
        final Tokenizer tk = newFromString(content);

        if (separators != null && separators.isNotEmpty) {
          tk.separators(separators);
        }

        expect(tk.scanAll(), expected);
      });
    }
  });
}
