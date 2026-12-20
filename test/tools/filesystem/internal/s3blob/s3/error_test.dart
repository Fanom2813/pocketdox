// Partial port of: tools/filesystem/internal/s3blob/s3/error_test.go (missing: the XML/JSON (de)serialization of ResponseError)
//
// Go unmarshals the ResponseError from XML with encoding/xml and serializes it as JSON; in Dart
// ResponseError.parse reads the fields from the raw XML, so the first test checks the parsed fields.
import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3/s3.dart';
import 'package:test/test.dart';

void main() {
  test('ResponseErrorSerialization', () {
    const String raw = '''
		<?xml version="1.0" encoding="UTF-8"?>
		<Error>
		  <Code>test_code</Code>
		  <Message>test_message</Message>
		  <RequestId>test_request_id</RequestId>
		  <Resource>test_resource</Resource>
		</Error>
	''';

    final ResponseError respErr = ResponseError.parse(123, raw);

    expect(respErr.code, 'test_code');
    expect(respErr.message, 'test_message');
    expect(respErr.requestId, 'test_request_id');
    expect(respErr.resource, 'test_resource');
    expect(respErr.status, 123);
  });

  group('ResponseErrorErrorInterface', () {
    final List<(String, ResponseError, String)> scenarios = <(String, ResponseError, String)>[
      ('empty', ResponseError(), '0 S3ResponseError'),
      (
        'with code and message (nil raw)',
        ResponseError(status: 123, code: 'test_code', message: 'test_message'),
        '123 test_code: test_message',
      ),
      (
        'with code and message (non-nil raw)',
        ResponseError(status: 123, code: 'test_code', message: 'test_message', raw: 'test_raw'),
        '123 test_code: test_message\n(RAW: test_raw)',
      ),
    ];

    for (final (String name, ResponseError err, String expected) in scenarios) {
      test(name, () {
        expect(err.toString(), expected);
      });
    }
  });
}
