// Ported from: tools/inflector/inflector_test.go
import 'dart:convert';

import 'package:pocketdox/src/tools/inflector/inflector.dart';
import 'package:test/test.dart';

void main() {
  group('UcFirst', () {
    final List<(String, String)> scenarios = <(String, String)>[
    ('', ''),
    (' ', ' '),
    ('Test', 'Test'),
    ('test', 'Test'),
    ('test test2', 'Test test2'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String val, String expected) = scenarios[i];
      test('${i}_${jsonEncode(val)}', () {
        final String result = ucFirst(val);
        expect(result, expected);
      });
    }
  });

  group('Columnify', () {
    final List<(String, String)> scenarios = <(String, String)>[
    ('', ''),
    ('   ', ''),
    ('123', '123'),
    ('Test.', 'Test.'),
    (' test ', 'test'),
    ('test1.test2', 'test1.test2'),
    ('@test!abc', '@testabc'),
    ('#test?abc', '#testabc'),
    ('123test(123)#', '123test123#'),
    ('test1--test2', 'test1--test2'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String val, String expected) = scenarios[i];
      test('${i}_${jsonEncode(val)}', () {
        final String result = columnify(val);
        expect(result, expected);
      });
    }
  });

  group('Sentenize', () {
    final List<(String, String)> scenarios = <(String, String)>[
    ('', ''),
    ('   ', ''),
    ('.', '.'),
    ('?', '?'),
    ('!', '!'),
    ('Test', 'Test.'),
    (' test ', 'Test.'),
    ('hello world', 'Hello world.'),
    ('hello world.', 'Hello world.'),
    ('hello world!', 'Hello world!'),
    ('hello world?', 'Hello world?'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String val, String expected) = scenarios[i];
      test('${i}_${jsonEncode(val)}', () {
        final String result = sentenize(val);
        expect(result, expected);
      });
    }
  });

  group('Sanitize', () {
    final List<(String, String, String, bool)> scenarios = <(String, String, String, bool)>[
    ('', r'', '', false),
    (' ', r'', ' ', false),
    (' ', r' ', '', false),
    ('', r'[A-Z]', '', false),
    ('abcABC', r'[A-Z]', 'abc', false),
    ('abcABC', r'[A-Z', '', true),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String val, String pattern, String expected, bool expectErr) = scenarios[i];
      test('${i}_${jsonEncode(val)}', () {
        String result = '';
        bool hasErr = false;
        try {
          result = sanitize(val, pattern);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectErr);
        expect(result, expected);
      });
    }
  });

  group('Snakecase', () {
    final List<(String, String)> scenarios = <(String, String)>[
    ('', ''),
    ('  ', ''),
    ('!@#\$%^', ''),
    ('...', ''),
    ('_', ''),
    ('John Doe', 'john_doe'),
    ('John_Doe', 'john_doe'),
    ('.a!b@c#d\$e%123. ', 'a_b_c_d_e_123'),
    ('HelloWorld', 'hello_world'),
    ('HelloWorld1HelloWorld2', 'hello_world1_hello_world2'),
    ('TEST', 'test'),
    ('testABR', 'test_abr'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String val, String expected) = scenarios[i];
      test('${i}_${jsonEncode(val)}', () {
        final String result = snakecase(val);
        expect(result, expected);
      });
    }
  });

  group('Camelize', () {
    final List<(String, String)> scenarios = <(String, String)>[
    ('', ''),
    (' ', ''),
    ('Test', 'Test'),
    ('test', 'Test'),
    ('testTest2', 'TestTest2'),
    ('TestTest2', 'TestTest2'),
    ('test test2', 'TestTest2'),
    ('test-test2', 'TestTest2'),
    ('test\'test2', 'TestTest2'),
    ('test1test2', 'Test1test2'),
    ('1test-test2', '1testTest2'),
    ('123', '123'),
    ('123a', '123a'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String val, String expected) = scenarios[i];
      test('${i}_${jsonEncode(val)}', () {
        final String result = camelize(val);
        expect(result, expected);
      });
    }
  });
}
