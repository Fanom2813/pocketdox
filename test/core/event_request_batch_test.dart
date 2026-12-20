// Ported from: core/event_request_batch_test.go
import 'package:pocketdox/src/core/event_request_batch.dart';
import 'package:test/test.dart';

import '../support/request.dart';
import '../support/validation_errors.dart';

typedef _InternalRequestValidate = ({
  String name,
  InternalRequest request,
  List<String> expectedErrors,
});

void main() {
  group('InternalRequestValidate', () {
    final List<_InternalRequestValidate> scenarios = <_InternalRequestValidate>[
      (
        name: 'empty struct',
        request: InternalRequest(),
        expectedErrors: <String>['method', 'url'],
      ),
      (
        name: 'GET method',
        request: InternalRequest(url: 'test', method: 'GET'),
        expectedErrors: <String>[],
      ),
      (
        name: 'POST method',
        request: InternalRequest(url: 'test', method: 'POST'),
        expectedErrors: <String>[],
      ),
      (
        name: 'PUT method',
        request: InternalRequest(url: 'test', method: 'PUT'),
        expectedErrors: <String>[],
      ),
      (
        name: 'PATCH method',
        request: InternalRequest(url: 'test', method: 'PATCH'),
        expectedErrors: <String>[],
      ),
      (
        name: 'DELETE method',
        request: InternalRequest(url: 'test', method: 'DELETE'),
        expectedErrors: <String>[],
      ),
      (
        name: 'unknown method',
        request: InternalRequest(url: 'test', method: 'unknown'),
        expectedErrors: <String>['method'],
      ),
      (
        name: 'url <= 2000',
        request: InternalRequest(url: 'a' * 2000, method: 'GET'),
        expectedErrors: <String>[],
      ),
      (
        name: 'url > 2000',
        request: InternalRequest(url: 'a' * 2001, method: 'GET'),
        expectedErrors: <String>['url'],
      ),
    ];

    for (final _InternalRequestValidate s in scenarios) {
      test(s.name, () async {
        testValidationErrors(
          await errOf(() => s.request.validate()),
          s.expectedErrors,
        );
      });
    }
  });
}
