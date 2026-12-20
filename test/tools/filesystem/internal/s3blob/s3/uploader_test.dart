// Partial port of: tools/filesystem/internal/s3blob/s3/uploader_test.go (missing: the "blank", "no S3" and
// "no Payload" scenarios of TestUploaderRequiredFields)
//
// Uploader takes its S3 client, key and payload as required constructor arguments in Dart, so only the
// "no Key" case of the required fields can be built. Go reads the request body in the Match func,
// here it is the (already buffered) Request.body.
import 'dart:convert';

import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3/s3.dart';
import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3/uploader.dart';
import 'package:pocketdox/src/tools/http_client.dart';
import 'package:test/test.dart';

import 'tests/client.dart';
import 'tests/headers.dart';

const String _authorization = r'^.+Credential=123/.+$';

String _body(Request req) => utf8.decode(req.body ?? const <int>[]);

S3 _s3(StubClient client) => S3(
  client: client,
  region: 'test_region',
  bucket: 'test_bucket',
  endpoint: 'http://example.com',
  accessKey: '123',
  secretKey: 'abc',
);

void _testHeader(Request r) => r.headers['test_header'] = 'test';

Stream<List<int>> _payload(String s) => Stream<List<int>>.value(utf8.encode(s));

Response _initResponse() => Response(
  200,
  body: _payload('''
					<?xml version="1.0" encoding="UTF-8"?>
					<InitiateMultipartUploadResult>
					   <Bucket>test_bucket</Bucket>
					   <Key>test_key</Key>
					   <UploadId>test_id</UploadId>
					</InitiateMultipartUploadResult>
				'''),
);

RequestStub _initStub() => RequestStub(
  method: 'POST',
  url: 'http://test_bucket.example.com/test_key?uploads',
  match: (Request req) => expectRequestHeaders(req, <String, String>{
    'x-amz-meta-a': '123',
    'x-amz-meta-b': '456',
    'test_header': 'test',
    'Authorization': _authorization,
  }),
  response: _initResponse(),
);

RequestStub _partStub(int number, String body, String etag) => RequestStub(
  method: 'PUT',
  url: 'http://test_bucket.example.com/test_key?partNumber=$number&uploadId=test_id',
  match: (Request req) =>
      _body(req) == body &&
      expectRequestHeaders(req, <String, String>{
        'Content-Length': '${body.length}',
        'test_header': 'test',
        'Authorization': _authorization,
      }),
  response: Response(200, headers: <String, String>{'etag': etag}),
);

RequestStub _abortStub() => RequestStub(
  method: 'DELETE',
  url: 'http://test_bucket.example.com/test_key?uploadId=test_id',
  match: (Request req) =>
      expectRequestHeaders(req, <String, String>{'test_header': 'test', 'Authorization': _authorization}),
);

bool _headersOnly(Request req) =>
    expectRequestHeaders(req, <String, String>{'test_header': 'test', 'Authorization': _authorization});

void main() {
  test('UploaderRequiredFields', () async {
    // match every upload
    final StubClient s3Client = newClient(<RequestStub>[RequestStub(method: 'PUT', url: r'^.+$')]);

    final List<(String, String, bool)> scenarios = <(String, String, bool)>[
      ('no Key', '', true),
      ('with S3, Key and Payload', 'abc', false),
    ];

    for (final (String name, String key, bool expectedError) in scenarios) {
      Object? err;
      try {
        await Uploader(s3: _s3(s3Client), key: key, payload: _payload('test')).upload();
      } on Object catch (e) {
        err = e;
      }

      expect(err != null, expectedError, reason: '$name ($err)');
    }
  });

  test('UploaderSingleUpload', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      RequestStub(
        method: 'PUT',
        url: 'http://test_bucket.example.com/test_key',
        match: (Request req) =>
            _body(req) == 'abcdefg' &&
            expectRequestHeaders(req, <String, String>{
              'Content-Length': '7',
              'x-amz-meta-a': '123',
              'x-amz-meta-b': '456',
              'test_header': 'test',
              'Authorization': _authorization,
            }),
      ),
    ]);

    final Uploader uploader = Uploader(
      s3: _s3(httpClient),
      key: 'test_key',
      payload: _payload('abcdefg'),
      metadata: <String, String>{'a': '123', 'b': '456'},
      minPartSize: 8,
    );

    await uploader.upload(_testHeader);

    httpClient.assertNoRemaining();
  });

  group('UploaderMultipartUploadSuccess', () {
    for (final int mc in <int>[-1, 0, 1, 10]) {
      test('MaxConcurrency_$mc', () async {
        final StubClient httpClient = newClient(<RequestStub>[
          _initStub(),
          _partStub(1, 'abc', 'etag1'),
          _partStub(2, 'def', 'etag2'),
          _partStub(3, 'g', 'etag3'),
          RequestStub(
            method: 'POST',
            url: 'http://test_bucket.example.com/test_key?uploadId=test_id',
            match: (Request req) {
              const String expected =
                  '<CompleteMultipartUpload><Part><ETag>etag1</ETag><PartNumber>1</PartNumber></Part><Part><ETag>etag2</ETag><PartNumber>2</PartNumber></Part><Part><ETag>etag3</ETag><PartNumber>3</PartNumber></Part></CompleteMultipartUpload>';

              return _body(req).contains(expected) && _headersOnly(req);
            },
          ),
        ]);

        final Uploader uploader = Uploader(
          s3: _s3(httpClient),
          key: 'test_key',
          payload: _payload('abcdefg'),
          metadata: <String, String>{'a': '123', 'b': '456'},
          minPartSize: 3,
          maxConcurrency: mc,
        );

        await uploader.upload(_testHeader);

        httpClient.assertNoRemaining();
      });
    }
  });

  test('UploaderMultipartUploadPartFailure', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      _initStub(),
      _partStub(1, 'abc', 'etag1'),
      RequestStub(
        method: 'PUT',
        url: 'http://test_bucket.example.com/test_key?partNumber=2&uploadId=test_id',
        match: _headersOnly,
        response: Response(400),
      ),
      _abortStub(),
    ]);

    final Uploader uploader = Uploader(
      s3: _s3(httpClient),
      key: 'test_key',
      payload: _payload('abcdefg'),
      metadata: <String, String>{'a': '123', 'b': '456'},
      minPartSize: 3,
    );

    await expectLater(uploader.upload(_testHeader), throwsA(anything));

    httpClient.assertNoRemaining();
  });

  test('UploaderMultipartUploadCompleteFailure', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      _initStub(),
      _partStub(1, 'abc', 'etag1'),
      _partStub(2, 'def', 'etag2'),
      RequestStub(
        method: 'POST',
        url: 'http://test_bucket.example.com/test_key?uploadId=test_id',
        match: _headersOnly,
        response: Response(400),
      ),
      _abortStub(),
    ]);

    final Uploader uploader = Uploader(
      s3: _s3(httpClient),
      key: 'test_key',
      payload: _payload('abcdef'),
      metadata: <String, String>{'a': '123', 'b': '456'},
      minPartSize: 3,
    );

    await expectLater(uploader.upload(_testHeader), throwsA(anything));

    httpClient.assertNoRemaining();
  });

  test('UploaderMultipartUploadCompleteFailureWith200', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      _initStub(),
      _partStub(1, 'abc', 'etag1'),
      _partStub(2, 'def', 'etag2'),
      RequestStub(
        method: 'POST',
        url: 'http://test_bucket.example.com/test_key?uploadId=test_id',
        match: _headersOnly,
        response: Response(
          200,
          body: _payload('''
					<?xml version="1.0" encoding="UTF-8"?>
					<Error>
					  <Code>test_code</Code>
					  <Message>test_message</Message>
					  <RequestId>test_request_id</RequestId>
					  <Resource>test_resource</Resource>
					</Error>
				'''),
        ),
      ),
      _abortStub(),
    ]);

    final Uploader uploader = Uploader(
      s3: _s3(httpClient),
      key: 'test_key',
      payload: _payload('abcdef'),
      metadata: <String, String>{'a': '123', 'b': '456'},
      minPartSize: 3,
    );

    await expectLater(uploader.upload(_testHeader), throwsA(anything));

    httpClient.assertNoRemaining();
  });
}
