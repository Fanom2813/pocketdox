// Ported from: tools/picker/excerpt_modifier_test.go
//
// The Go test is internal (it reads the private fields max and withEllipsis of the
// modifier): the Dart ExcerptModifier is expected to expose them as public fields.
import 'package:pocketdox/src/tools/picker/excerpt_modifier.dart';
import 'package:test/test.dart';

/// spf13/cast ToInt for a string: 0 when it is not numeric.
int _toInt(String s) => int.tryParse(s) ?? 0;

/// spf13/cast ToBool for a string: false when it is not a bool.
bool _toBool(String s) => const <String>{'1', 't', 'T', 'true', 'TRUE', 'True'}.contains(s);

void main() {
  group('ExcerptModifier.parse', () {
    final List<(String, List<String>, bool)> scenarios = <(String, List<String>, bool)>[
      ('no arguments', <String>[], true),
      ('too many arguments', <String>['12', 'false', 'something'], true),
      ('non-numeric max argument', <String>['something'], true), // should fallback to 0 which is not allowed
      ('negative max argument', <String>['-1'], true),
      ('zero max argument', <String>['0'], true),
      ('numeric max argument', <String>['12'], false),
      ('non-bool withEllipsis argument', <String>['12', 'something'], false), // should fallback to false which is allowed
      ('truthy withEllipsis argument', <String>['12', 't'], false),
    ];

    for (final (String name, List<String> args, bool expectError) in scenarios) {
      test(name, () {
        ExcerptModifier? m;
        bool hasErr = false;
        try {
          m = ExcerptModifier.parse(args);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);

        if (hasErr) {
          expect(m, isNull, reason: 'Expected nil modifier');
          return;
        }

        final int argMax = args.isNotEmpty ? _toInt(args[0]) : 0;
        final bool argWithEllipsis = args.length > 1 ? _toBool(args[1]) : false;

        expect(m!.max, argMax);
        expect(m.withEllipsis, argWithEllipsis);
      });
    }
  });

  group('ExcerptModifierModify', () {
    const String html = ' <script>var a = 123;</script>   <p>Hello</p><div id="test_id">t   est<b>12\n\t3</b><span>456</span></div><span>word <b>7</b> 89<span>!<b>?</b><b> a </b><b>b </b>c</span>#<h1>title</h1>';

    const String plainText = 'Hello t est12 3456 word 7 89!? a b c# title';

    final List<(String, List<String>, String, String)> scenarios = <(String, List<String>, String, String)>[
      // without ellipsis
      ('only max < len(plainText)', <String>['2'], html, plainText.substring(0, 2)),
      ('only max = len(plainText)', <String>['${plainText.length}'], html, plainText),
      ('only max > len(plainText)', <String>['${plainText.length + 5}'], html, plainText),

      // with ellipsis
      ('with ellipsis and max < len(plainText)', <String>['2', 't'], html, '${plainText.substring(0, 2)}...'),
      ('with ellipsis and max = len(plainText)', <String>['${plainText.length}', 't'], html, plainText),
      ('with ellipsis and max > len(plainText)', <String>['${plainText.length + 5}', 't'], html, plainText),

      // multibyte chars
      ('mutibyte chars <= max', <String>['4', 't'], 'аб\nв ', 'аб в'),
      ('mutibyte chars > max', <String>['3', 't'], 'аб\nв ', 'аб...'),
    ];

    for (final (String name, List<String> args, String value, String expected) in scenarios) {
      test(name, () {
        final ExcerptModifier m = ExcerptModifier.parse(args);

        final Object? raw = m.modify(value);

        expect(raw.toString(), expected);
      });
    }
  });
}
