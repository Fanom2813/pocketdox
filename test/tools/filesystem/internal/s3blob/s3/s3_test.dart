// Ported from: tools/filesystem/internal/s3blob/s3/s3_test.go
//
// Go signs a http.Request that is built by the test; the Dart SignAndSend takes the Request of
// lib/src/tools/http_client.dart. Its header names are lower case, and the Host header of Go (http.Request.Host)
// is not part of the Dart request headers, it is derived from the url by the signer.
import 'dart:convert';

import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3/s3.dart';
import 'package:pocketdox/src/tools/http_client.dart';
import 'package:test/test.dart';

import 'tests/client.dart';
import 'tests/headers.dart';

void main() {
  group('S3URL', () {
    const String path = '/test_key/a/b c@d?a=@1&b=!2#@a b c';

    // note: query params and fragments are kept as it is
    // since they are later escaped if necessary by the Go HTTP client
    const String expectedPath = '/test_key/a/b%20c%40d?a=@1&b=!2#@a b c';

    final List<(String, S3, String)> scenarios = <(String, S3, String)>[
      (
        'no schema',
        S3(region: 'test_region', bucket: 'test_bucket', endpoint: 'example.com/', accessKey: '123', secretKey: 'abc'),
        'https://test_bucket.example.com$expectedPath',
      ),
      (
        'with https schema',
        S3(
          region: 'test_region',
          bucket: 'test_bucket',
          endpoint: 'https://example.com/',
          accessKey: '123',
          secretKey: 'abc',
        ),
        'https://test_bucket.example.com$expectedPath',
      ),
      (
        'with http schema',
        S3(
          region: 'test_region',
          bucket: 'test_bucket',
          endpoint: 'http://example.com/',
          accessKey: '123',
          secretKey: 'abc',
        ),
        'http://test_bucket.example.com$expectedPath',
      ),
      (
        'path style addressing (non-explicit schema)',
        S3(
          region: 'test_region',
          bucket: 'test_bucket',
          endpoint: 'example.com/',
          accessKey: '123',
          secretKey: 'abc',
          usePathStyle: true,
        ),
        'https://example.com/test_bucket$expectedPath',
      ),
      (
        'path style addressing (explicit schema)',
        S3(
          region: 'test_region',
          bucket: 'test_bucket',
          endpoint: 'http://example.com/',
          accessKey: '123',
          secretKey: 'abc',
          usePathStyle: true,
        ),
        'http://example.com/test_bucket$expectedPath',
      ),
    ];

    for (final (String name, S3 s3Client, String expected) in scenarios) {
      test(name, () {
        expect(s3Client.url(path), expected);
      });
    }
  });

  group('S3SignAndSend', () {
    Response testResponse() => Response(200, body: Stream<List<int>>.value(utf8.encode('test_response')));

    void amzDate(Request req) => req.headers['x-amz-date'] = '20250102T150405Z';

    final List<(String, String, void Function(Request)?, S3)> scenarios = <(String, String, void Function(Request)?, S3)>[
      (
        'minimal',
        '/test',
        amzDate,
        S3(
          region: 'test_region',
          bucket: 'test_bucket',
          endpoint: 'https://example.com/',
          accessKey: '123',
          secretKey: 'abc',
          client: newClient(<RequestStub>[
            RequestStub(
              method: 'GET',
              url: 'https://test_bucket.example.com/test',
              response: testResponse(),
              match: (Request req) => expectRequestHeaders(req, <String, String>{
                'Authorization':
                    'AWS4-HMAC-SHA256 Credential=123/20250102/test_region/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=ea093662bc1deef08dfb4ac35453dfaad5ea89edf102e9dd3b7156c9a27e4c1f',
                'Accept-Encoding': 'identity',
                'X-Amz-Content-Sha256': 'UNSIGNED-PAYLOAD',
                'X-Amz-Date': '20250102T150405Z',
              }),
            ),
          ]),
        ),
      ),
      (
        'minimal with different access and secret keys',
        '/test',
        amzDate,
        S3(
          region: 'test_region',
          bucket: 'test_bucket',
          endpoint: 'https://example.com/',
          accessKey: '456',
          secretKey: 'def',
          client: newClient(<RequestStub>[
            RequestStub(
              method: 'GET',
              url: 'https://test_bucket.example.com/test',
              response: testResponse(),
              match: (Request req) => expectRequestHeaders(req, <String, String>{
                'Authorization':
                    'AWS4-HMAC-SHA256 Credential=456/20250102/test_region/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=17510fa1f724403dd0a563b61c9b31d1d718f877fcbd75455620d17a8afce5fb',
                'Accept-Encoding': 'identity',
                'X-Amz-Content-Sha256': 'UNSIGNED-PAYLOAD',
                'X-Amz-Date': '20250102T150405Z',
              }),
            ),
          ]),
        ),
      ),
      (
        'minimal with special characters',
        '/ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789 -_.~!@&*():=\$()?a=1&@b=@2#@a b c',
        amzDate,
        S3(
          region: 'test_region',
          bucket: 'test_bucket',
          endpoint: 'https://example.com/',
          accessKey: '456',
          secretKey: 'def',
          client: newClient(<RequestStub>[
            RequestStub(
              method: 'GET',
              url:
                  'https://test_bucket.example.com/ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789%20-_.~%21%40%26%2A%28%29%3A%3D%24%28%29?a=1&@b=@2#@a%20b%20c',
              response: testResponse(),
              match: (Request req) => expectRequestHeaders(req, <String, String>{
                'Authorization':
                    'AWS4-HMAC-SHA256 Credential=456/20250102/test_region/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=9458a033554f52913801b3de16f54409b36ed25c6da3aed14e64439500e2c5e1',
                'Accept-Encoding': 'identity',
                'X-Amz-Content-Sha256': 'UNSIGNED-PAYLOAD',
                'X-Amz-Date': '20250102T150405Z',
              }),
            ),
          ]),
        ),
      ),
      (
        'with extra headers',
        '/test',
        (Request req) {
          req.headers['x-amz-date'] = '20250102T150405Z';
          req.headers['x-amz-content-sha256'] = 'test_sha256';
          req.headers['x-amz-example'] = '123';
          req.headers['x-amz-meta-a'] = '456';
          req.headers['content-type'] = 'image/png';
          req.headers['accept-encoding'] = 'custom';
          req.headers['x-test'] = '789'; // shouldn't be included in the signing headers
        },
        S3(
          region: 'test_region',
          bucket: 'test_bucket',
          endpoint: 'https://example.com/',
          accessKey: '123',
          secretKey: 'abc',
          client: newClient(<RequestStub>[
            RequestStub(
              method: 'GET',
              url: 'https://test_bucket.example.com/test',
              response: testResponse(),
              match: (Request req) => expectRequestHeaders(req, <String, String>{
                'authorization':
                    'AWS4-HMAC-SHA256 Credential=123/20250102/test_region/s3/aws4_request, SignedHeaders=content-type;host;x-amz-content-sha256;x-amz-date;x-amz-example;x-amz-meta-a, Signature=86dccbcd012c33073dc99e9d0a9e0b717a4d8c11c37848cfa9a4a02716bc0db3',
                'accept-encoding': 'custom',
                'x-amz-date': '20250102T150405Z',
                'x-amz-content-sha256': 'test_sha256',
                'x-amz-example': '123',
                'x-amz-meta-a': '456',
                'x-test': '789',
              }),
            ),
          ]),
        ),
      ),
    ];

    for (final (String name, String path, void Function(Request)? reqFunc, S3 s3Client) in scenarios) {
      test(name, () async {
        final Request req = Request('GET', Uri.parse(s3Client.url(path)), body: utf8.encode('test_request'));

        reqFunc?.call(req);

        final Response resp = await s3Client.signAndSend(req);

        (s3Client.client! as StubClient).assertNoRemaining();

        expect(await resp.text(), 'test_response');
      });
    }
  });
}
