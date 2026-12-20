// Ported from: tools/filesystem/internal/s3blob/s3/copy_object_test.go
import 'dart:convert';

import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3/s3.dart';
import 'package:pocketdox/src/tools/http_client.dart';
import 'package:test/test.dart';

import 'tests/client.dart';
import 'tests/headers.dart';

void main() {
  // (from the tests of Go's net/url)
  test('pathEscape', () {
    expect(
      pathEscape(" ?&=#+%!<>#\"{}|\\^[]`☺\t:/@\$'()*,;"),
      r'%20%3F&=%23+%25%21%3C%3E%23%22%7B%7D%7C%5C%5E%5B%5D%60%E2%98%BA%09:%2F@$%27%28%29%2A%2C%3B',
    );
  });

  test('S3CopyObject', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      RequestStub(
        method: 'PUT',
        url: 'http://test_bucket.example.com/%40dst_test',
        match: (Request req) => expectRequestHeaders(req, <String, String>{
          'test_header': 'test',
          'x-amz-copy-source': 'test_bucket%2F@src_test',
          'Authorization': r'^.+Credential=123/.+$',
        }),
        response: Response(
          200,
          body: Stream<List<int>>.value(
            utf8.encode('''
					<CopyObjectResult>
						<LastModified>2025-01-01T01:02:03.456Z</LastModified>
						<ETag>test_etag</ETag>
					</CopyObjectResult>
				'''),
          ),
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

    final CopyObjectResponse copyResp = await s3Client.copyObject('@src_test', '@dst_test', (Request r) {
      r.headers['test_header'] = 'test';
    });

    httpClient.assertNoRemaining();

    expect(copyResp.etag, 'test_etag');

    expect(copyResp.lastModified!.toUtc().toIso8601String(), '2025-01-01T01:02:03.456Z');
  });
}
