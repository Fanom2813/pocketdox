// Ported from: tools/filesystem/internal/s3blob/s3/delete_object_test.go
import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3/s3.dart';
import 'package:pocketdox/src/tools/http_client.dart';
import 'package:test/test.dart';

import 'tests/client.dart';
import 'tests/headers.dart';

void main() {
  test('S3DeleteObject', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      RequestStub(
        method: 'DELETE',
        url: 'http://test_bucket.example.com/test_key',
        match: (Request req) => expectRequestHeaders(req, <String, String>{
          'test_header': 'test',
          'Authorization': r'^.+Credential=123/.+$',
        }),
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

    await s3Client.deleteObject('test_key', (Request r) {
      r.headers['test_header'] = 'test';
    });

    httpClient.assertNoRemaining();
  });
}
