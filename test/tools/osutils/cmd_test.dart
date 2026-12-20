// Ported from: tools/osutils/cmd_test.go
//
// Go swaps os.Stdin with a pipe. Dart's stdin cannot be replaced, so the Dart
// yesNoPrompt is expected to take the input lines as a named `stdin` Stream<List<int>>
// (defaults to the process stdin).
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/src/tools/osutils/cmd.dart';
import 'package:test/test.dart';

void main() {
  group('YesNoPrompt', () {
    final List<(String, bool, bool)> scenarios = <(String, bool, bool)>[
      ('', false, false),
      ('', true, true),

      // yes
      ('y', false, true),
      ('Y', false, true),
      ('Yes', false, true),
      ('yes', false, true),

      // no
      ('n', true, false),
      ('N', true, false),
      ('No', true, false),
      ('no', true, false),

      // invalid -> no/yes
      ('invalid|no', true, false),
      ('invalid|yes', false, true),
    ];

    for (final (String stdin, bool fallback, bool expected) in scenarios) {
      test('${stdin}_$fallback', () async {
        final String content = stdin.split('|').map((String p) => '$p\n').join();

        final Stream<List<int>> input = Stream<List<int>>.value(utf8.encode(content));

        final bool result = await yesNoPrompt('test', fallback, stdin: input);

        expect(result, expected);
      });
    }
  });
}
