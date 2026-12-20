// Ported from: core/validators/validators_test.go
import 'package:pocketdox/src/core/validators/validators.dart';
import 'package:pocketdox/src/tools/errors.dart';
import 'package:pocketdox/src/tools/validation/validation.dart';
import 'package:test/test.dart';

void main() {
  group('JoinValidationErrors', () {
    final List<(Object?, Object?, String)> scenarios = <(Object?, Object?, String)>[
      (null, null, '<nil>'),
      (const MessageException('abc'), null, 'abc'),
      (null, const MessageException('abc'), 'abc'),
      (const MessageException('abc'), const MessageException('456'), 'abc\n456'),
      (ValidationErrors(<String, Object?>{'test1': const MessageException('test1_err')}), null, 'test1: test1_err.'),
      (null, ValidationErrors(<String, Object?>{'test2': const MessageException('test2_err')}), 'test2: test2_err.'),
      (ValidationErrors(), const MessageException('456'), '\n456'),
      (const MessageException('456'), ValidationErrors(), '456\n'),
      (
        ValidationErrors(<String, Object?>{'test1': const MessageException('test1_err')}),
        const MessageException('456'),
        'test1: test1_err.',
      ),
      (
        const MessageException('456'),
        ValidationErrors(<String, Object?>{'test2': const MessageException('test2_err')}),
        'test2: test2_err.',
      ),
      (
        ValidationErrors(<String, Object?>{'test1': const MessageException('test1_err')}),
        ValidationErrors(<String, Object?>{'test2': const MessageException('test2_err')}),
        'test1: test1_err; test2: test2_err.',
      ),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Object? errA, Object? errB, String expected) = scenarios[i];
      test('${i}_${errA.runtimeType}_${errB.runtimeType}', () {
        final String result = '${joinValidationErrors(errA, errB) ?? '<nil>'}';
        expect(result, expected);
      });
    }
  });
}
