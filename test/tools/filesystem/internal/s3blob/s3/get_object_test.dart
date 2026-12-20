// Partial port of: tools/filesystem/internal/s3blob/s3/get_object_test.go
//
// Go checks the JSON of the response; the Dart response has no JSON form, so its fields are checked one by one.
import 'dart:convert';

import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3/s3.dart';
import 'package:pocketdox/src/tools/http_client.dart';
import 'package:test/test.dart';

import 'tests/client.dart';
import 'tests/headers.dart';

void main() {
  test('S3GetObject', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      RequestStub(
        method: 'GET',
        url: 'http://test_bucket.example.com/test_key',
        match: (Request req) => expectRequestHeaders(req, <String, String>{
          'test_header': 'test',
          'Authorization': r'^.+Credential=123/.+$',
        }),
        response: Response(
          200,
          headers: <String, String>{
            'last-modified': 'Mon, 01 Feb 2025 03:04:05 GMT',
            'cache-control': 'test_cache',
            'content-disposition': 'test_disposition',
            'content-encoding': 'test_encoding',
            'content-language': 'test_language',
            'content-type': 'test_type',
            'content-range': 'test_range',
            'etag': 'test_etag',
            'content-length': '100',
            'x-amz-meta-abc': 'test_meta_a',
            'x-amz-meta-def': 'test_meta_b',
          },
          body: Stream<List<int>>.value(utf8.encode('test')),
        ),
      ),
    ]);

    final S3 s3Client = S3(
      client: httpClient,
      region: 'test_region',
      bucket: 'test_bucket',
      endpoint: 'http://example.com',
      accessKey: '123',
      secretKey: 'abc',
    );

    final GetObjectResponse resp = await s3Client.getObject('test_key', (Request r) {
      r.headers['test_header'] = 'test';
    });

    httpClient.assertNoRemaining();

    // check body
    final String body = utf8.decode(await resp.body.expand((List<int> b) => b).toList());
    expect(body, 'test');

    // check attributes
    expect(resp.metadata, <String, String>{'abc': 'test_meta_a', 'def': 'test_meta_b'});
    expect(resp.lastModified!.toUtc().toIso8601String(), '2025-02-01T03:04:05.000Z');
    expect(resp.cacheControl, 'test_cache');
    expect(resp.contentDisposition, 'test_disposition');
    expect(resp.contentEncoding, 'test_encoding');
    expect(resp.contentLanguage, 'test_language');
    expect(resp.contentType, 'test_type');
    expect(resp.contentRange, 'test_range');
    expect(resp.etag, 'test_etag');
    expect(resp.contentLength, 100);
  });
}
