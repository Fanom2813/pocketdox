// Ported from: tools/router/error_test.go
import 'dart:io';

import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/router/error.dart';
import 'package:pocketdox/src/tools/types/json_raw.dart';
import 'package:pocketdox/src/tools/validation/validation.dart';
import 'package:test/test.dart';

// mockSafeErrorItem implements SafeErrorItem and SafeErrorResolver.
class _MockSafeErrorItem implements SafeErrorItem, SafeErrorResolver {
  @override
  String get code => 'mock_code';

  @override
  String get message => 'mock_error';

  @override
  Object? resolve(Map<String, Object?> errData) {
    errData['mock_resolve'] = 123;
    return errData;
  }
}

typedef _Case = (String message, Object? data, String expected);

void _testFactory(String name, ApiError Function(String, Object?) factory, List<_Case> scenarios) {
  group(name, () {
    for (int i = 0; i < scenarios.length; i++) {
      final (String message, Object? data, String expected) = scenarios[i];
      test('$i', () {
        final ApiError e = factory(message, data);

        expect(encodeJson(e), expected);
      });
    }
  });
}

void main() {
  test('NewApiErrorWithRawData', () {
    final ApiError e = ApiError(300, 'message_test', 'rawData_test');

    expect(encodeJson(e), '{"data":{},"message":"Message_test.","status":300}');

    expect(e.toString(), 'Message_test.');

    expect(e.rawData, 'rawData_test');
  });

  test('NewApiErrorWithValidationData', () {
    final ApiError e = ApiError(300, 'message_test', <String, Object?>{
      'err1': const MessageException('test error'), // should be normalized
      'err2': errRequired,
      'err3': ValidationErrors(<String, Object?>{
        'err3.1': const MessageException('test error'), // should be normalized
        'err3.2': errRequired,
        'err3.3': ValidationErrors(<String, Object?>{
          'err3.3.1': errRequired,
        }),
      }),
      'err4': _MockSafeErrorItem(),
      'err5': <String, Object?>{
        'err5.1': errRequired,
      },
    });

    const String expected =
        '{"data":{"err1":{"code":"validation_invalid_value","message":"Invalid value."},"err2":{"code":"validation_required","message":"Cannot be blank."},"err3":{"err3.1":{"code":"validation_invalid_value","message":"Invalid value."},"err3.2":{"code":"validation_required","message":"Cannot be blank."},"err3.3":{"err3.3.1":{"code":"validation_required","message":"Cannot be blank."}}},"err4":{"code":"mock_code","message":"Mock_error.","mock_resolve":123},"err5":{"err5.1":{"code":"validation_required","message":"Cannot be blank."}}},"message":"Message_test.","status":300}';

    expect(encodeJson(e), expected);

    expect(e.toString(), 'Message_test.');

    expect(e.rawData, isNotNull, reason: 'Expected non-nil rawData');
  });

  _testFactory('NewNotFoundError', (String m, Object? d) => newNotFoundError(m, d), <_Case>[
    ('', null, '{"data":{},"message":"The requested resource wasn\'t found.","status":404}'),
    ('demo', 'rawData_test', '{"data":{},"message":"Demo.","status":404}'),
    (
      'demo',
      ValidationErrors(<String, Object?>{'err1': const ValidationError('test_code', 'test_message')}),
      '{"data":{"err1":{"code":"test_code","message":"Test_message."}},"message":"Demo.","status":404}',
    ),
  ]);

  _testFactory('NewBadRequestError', (String m, Object? d) => newBadRequestError(m, d), <_Case>[
    ('', null, '{"data":{},"message":"Something went wrong while processing your request.","status":400}'),
    ('demo', 'rawData_test', '{"data":{},"message":"Demo.","status":400}'),
    (
      'demo',
      ValidationErrors(<String, Object?>{'err1': const ValidationError('test_code', 'test_message')}),
      '{"data":{"err1":{"code":"test_code","message":"Test_message."}},"message":"Demo.","status":400}',
    ),
  ]);

  _testFactory('NewForbiddenError', (String m, Object? d) => newForbiddenError(m, d), <_Case>[
    ('', null, '{"data":{},"message":"You are not allowed to perform this request.","status":403}'),
    ('demo', 'rawData_test', '{"data":{},"message":"Demo.","status":403}'),
    (
      'demo',
      ValidationErrors(<String, Object?>{'err1': const ValidationError('test_code', 'test_message')}),
      '{"data":{"err1":{"code":"test_code","message":"Test_message."}},"message":"Demo.","status":403}',
    ),
  ]);

  _testFactory('NewUnauthorizedError', (String m, Object? d) => newUnauthorizedError(m, d), <_Case>[
    ('', null, '{"data":{},"message":"Missing or invalid authentication.","status":401}'),
    ('demo', 'rawData_test', '{"data":{},"message":"Demo.","status":401}'),
    (
      'demo',
      ValidationErrors(<String, Object?>{'err1': const ValidationError('test_code', 'test_message')}),
      '{"data":{"err1":{"code":"test_code","message":"Test_message."}},"message":"Demo.","status":401}',
    ),
  ]);

  _testFactory('NewInternalServerError', (String m, Object? d) => newInternalServerError(m, d), <_Case>[
    ('', null, '{"data":{},"message":"Something went wrong while processing your request.","status":500}'),
    ('demo', 'rawData_test', '{"data":{},"message":"Demo.","status":500}'),
    (
      'demo',
      ValidationErrors(<String, Object?>{'err1': const ValidationError('test_code', 'test_message')}),
      '{"data":{"err1":{"code":"test_code","message":"Test_message."}},"message":"Demo.","status":500}',
    ),
  ]);

  _testFactory('NewTooManyRequestsError', (String m, Object? d) => newTooManyRequestsError(m, d), <_Case>[
    ('', null, '{"data":{},"message":"Too Many Requests.","status":429}'),
    ('demo', 'rawData_test', '{"data":{},"message":"Demo.","status":429}'),
    (
      'demo',
      ValidationErrors(<String, Object?>{
        'err1': const ValidationError('test_code', 'test_message').setParams(<String, Object?>{'test': 123}),
      }),
      '{"data":{"err1":{"code":"test_code","message":"Test_message.","params":{"test":123}}},"message":"Demo.","status":429}',
    ),
  ]);

  group('ApiErrorIs', () {
    // Go errors.Is compares the error values (ApiError pointers): identity here, also
    // through a wrapped error (MessageException.cause, Go's %w).
    bool errorsIs(Object? err, Object? target) {
      if (target == null) {
        return false;
      }
      Object? e = err;
      while (e != null) {
        if (identical(e, target)) {
          return true;
        }
        e = e is MessageException ? e.cause : null;
      }
      return false;
    }

    final ApiError err0 = newInternalServerError();
    final ApiError err1 = newInternalServerError();
    const MessageException err2 = MessageException('test');
    final MessageException err3 = MessageException('wrapped: $err0', err0);

    final List<(String, Object, Object?, bool)> scenarios = <(String, Object, Object?, bool)>[
      ('nil error', err0, null, false),
      ('non ApiError', err0, err1, false),
      ('different ApiError', err0, err2, false),
      ('same ApiError', err0, err0, true),
      ('wrapped ApiError', err3, err0, true),
    ];

    for (final (String name, Object err, Object? target, bool expected) in scenarios) {
      test(name, () {
        expect(errorsIs(err, target), expected);
      });
    }
  });

  group('ToApiError', () {
    final List<(String, Object, String)> scenarios = <(String, Object, String)>[
      (
        'regular error',
        const MessageException('test'),
        '{"data":{},"message":"Something went wrong while processing your request.","status":400}',
      ),
      // fs.ErrNotExist
      (
        'fs.ErrNotExist',
        const PathNotFoundException('missing', OSError('', 2)),
        '{"data":{},"message":"The requested resource wasn\'t found.","status":404}',
      ),
      // sql.ErrNoRows
      (
        'sql.ErrNoRows',
        NoRowsException(),
        '{"data":{},"message":"The requested resource wasn\'t found.","status":404}',
      ),
      ('ApiError', newForbiddenError('test'), '{"data":{},"message":"Test.","status":403}'),
      (
        'wrapped ApiError',
        MessageException('wrapped: test', newForbiddenError('test')),
        '{"data":{},"message":"Test.","status":403}',
      ),
    ];

    for (final (String name, Object err, String expected) in scenarios) {
      test(name, () {
        expect(encodeJson(toApiError(err)), expected);
      });
    }
  });
}
