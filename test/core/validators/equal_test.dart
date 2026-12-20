// Ported from: core/validators/equal_test.go
//
// Note: the Go test function is named `Equal` (not `TestEqual`), so `go test` never
// runs it. It is ported and run here anyway. Go pointers to strings are plain strings
// in Dart (a nil *string is null).
import 'package:pocketdox/src/core/validators/equal.dart';
import 'package:test/test.dart';

void main() {
  group('Equal', () {
    const String strA = 'abc';
    const String strB = 'abc';
    const String strC = '123';
    const String? strNilPtr = null;
    const String? strNilPtr2 = null;

    final List<(Object?, Object?, bool)> scenarios = <(Object?, Object?, bool)>[
      (null, null, false),
      ('', '', false),
      ('', '456', true),
      ('123', '', true),
      ('123', '456', true),
      ('123', '123', false),
      (true, false, true),
      (false, true, true),
      (false, false, false),
      (true, true, false),
      (0, 0, false),
      (0, 1, true),
      (1, 2, true),
      (1, 1, false),
      (strA, strA, false), // &strA, &strA
      (strA, strB, false), // &strA, &strB
      (strA, strC, true), // &strA, &strC
      ('abc', strA, false),
      (strA, 'abc', false),
      ('abc', strC, true),
      ('test', 123, true),
      (null, 123, true),
      (null, strA, true),
      (null, strA, true), // nil, &strA
      (null, strNilPtr, false),
      (strNilPtr, strNilPtr2, false),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? valA, Object? valB, bool expectError) = scenarios[i];
      test('${i}_${valA}_$valB', () async {
        bool hasErr = false;
        try {
          await equal(valA)(valB);
        } on Object {
          hasErr = true;
        }

        expect(hasErr, expectError);
      });
    }
  });
}
