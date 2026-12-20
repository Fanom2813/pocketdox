// Partial port of: tools/filesystem/internal/s3blob/s3blob_test.go (missing: the "wrapped response error" and
// "already normalized error" scenarios of TestDriverNormilizeError)
//
// - The Dart S3Blob has no public NormalizeError. The normalization wraps every driver call, so it is checked
//   through the attributes call with a stubbed failing response.
// - Go's NewRangeReader(key, offset, length) is newReader(key, lazy: true) with open(start, end) in Dart
//   (end is exclusive, null reads to the end). Zero length reads never make a request.
// - Go compares the JSON of the Attributes and ListPage types, the same toJson of Dart is compared here.
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/filesystem/blob/bucket.dart';
import 'package:pocketdox/src/tools/filesystem/blob/driver.dart';
import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3/s3.dart';
import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3blob.dart';
import 'package:pocketdox/src/tools/http_client.dart';
import 'package:test/test.dart';

import 's3/tests/client.dart';
import 's3/tests/headers.dart';

S3 _s3(StubClient client) =>
    S3(bucket: 'test_bucket', region: 'test_region', endpoint: 'https://example.com', client: client);

Stream<List<int>> _body(String s) => Stream<List<int>>.value(utf8.encode(s));

Future<String> _read(Stream<List<int>> s) async => utf8.decode(await s.expand((List<int> b) => b).toList());

Object? _canonical(Object? v) => jsonDecode(jsonEncode(v));

void main() {
  group('New', () {
    final List<(String, S3, bool)> scenarios = <(String, S3, bool)>[
      ('blank', S3(), true),
      ('no bucket', S3(region: 'b', endpoint: 'c'), true),
      ('no endpoint', S3(bucket: 'a', region: 'b'), true),
      ('no region', S3(bucket: 'a', endpoint: 'c'), true),
      ('with bucket, endpoint and region', S3(bucket: 'a', region: 'b', endpoint: 'c'), false),
    ];

    for (final (String name, S3 s3Client, bool expectError) in scenarios) {
      test(name, () {
        Object? err;
        S3Blob? drv;
        try {
          drv = S3Blob(s3Client);
        } on Object catch (e) {
          err = e;
        }

        expect(err != null, expectError, reason: '$err');

        if (err == null) expect(drv, isNotNull);
      });
    }
  });

  test('DriverClose', () async {
    final S3Blob drv = S3Blob(S3(bucket: 'a', region: 'b', endpoint: 'c'));

    await drv.close();
  });

  group('DriverNormilizeError', () {
    // status, code, expectErrNotFound
    final List<(String, int, String, bool)> scenarios = <(String, int, String, bool)>[
      // (status 500 and not 123: a status below 400 is not an error response)
      ('response error with only status (non-404)', 500, '', false),
      ('response error with only status (404)', 404, '', true),
      ('response error with custom code', 400, 'test', false),
      ('response error with NoSuchBucket code', 400, 'NoSuchBucket', true),
      ('response error with NoSuchKey code', 400, 'NoSuchKey', true),
      ('response error with NotFound code', 400, 'NotFound', true),
    ];

    test('plain error', () async {
      // no stub: the client fails with a plain error
      final S3Blob drv = S3Blob(_s3(newClient(<RequestStub>[])));

      await expectLater(drv.attributes('a'), throwsA(isNot(isA<NotFoundException>())));
    });

    for (final (String name, int status, String code, bool expectErrNotFound) in scenarios) {
      test(name, () async {
        final StubClient httpClient = newClient(<RequestStub>[
          RequestStub(
            method: 'HEAD',
            url: r'^.+$',
            response: Response(status, body: _body(code == '' ? '' : '<Error><Code>$code</Code></Error>')),
          ),
        ]);
        final S3Blob drv = S3Blob(_s3(httpClient));

        Object? err;
        try {
          await drv.attributes('a');
        } on Object catch (e) {
          err = e;
        }

        expect(err, isNotNull);
        expect(err is NotFoundException, expectErrNotFound, reason: '$err');
      });
    }
  });

  test('DriverDeleteEscaping', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      RequestStub(method: 'DELETE', url: 'https://test_bucket.example.com/..__0x2f__abc/test/'),
    ]);

    final S3Blob drv = S3Blob(_s3(httpClient));

    await drv.delete('../abc/test/');

    httpClient.assertNoRemaining();
  });

  test('DriverCopyEscaping', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      RequestStub(
        method: 'PUT',
        url: 'https://test_bucket.example.com/..__0x2f__a/',
        match: (Request req) =>
            expectRequestHeaders(req, <String, String>{'x-amz-copy-source': 'test_bucket%2F..__0x2f__b%2F'}),
        response: Response(200, body: _body('<CopyObjectResult></CopyObjectResult>')),
      ),
    ]);

    final S3Blob drv = S3Blob(_s3(httpClient));

    await drv.copy('../a/', '../b/');

    httpClient.assertNoRemaining();
  });

  test('DriverAttributes', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      RequestStub(
        method: 'HEAD',
        url: 'https://test_bucket.example.com/..__0x2f__a/',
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
            'etag': '"ce5be8b6f53645c596306c4572ece521"',
            'content-length': '100',
            'x-amz-meta-abc%40': '%40test_meta_a',
            'x-amz-meta-def': 'test_meta_b',
          },
        ),
      ),
    ]);

    final S3Blob drv = S3Blob(_s3(httpClient));

    final Attributes attrs = await drv.attributes('../a/');

    const String expected =
        '{"cacheControl":"test_cache","contentDisposition":"test_disposition","contentEncoding":"test_encoding","contentLanguage":"test_language","contentType":"test_type","metadata":{"abc@":"@test_meta_a","def":"test_meta_b"},"createTime":"0001-01-01T00:00:00Z","modTime":"2025-02-01T03:04:05Z","size":100,"md5":"zlvotvU2RcWWMGxFcuzlIQ==","etag":"\\"ce5be8b6f53645c596306c4572ece521\\""}';
    expect(_canonical(attrs.toJson()), jsonDecode(expected));

    httpClient.assertNoRemaining();
  });

  test('DriverListPaged', () async {
    Response listResponse() => Response(
      200,
      body: _body('''
				<?xml version="1.0" encoding="UTF-8"?>
				<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
					<Name>example</Name>
					<ContinuationToken>ct</ContinuationToken>
					<NextContinuationToken>test_next</NextContinuationToken>
					<StartAfter>example0.txt</StartAfter>
					<KeyCount>1</KeyCount>
					<MaxKeys>3</MaxKeys>
					<Contents>
						<Key>..__0x2f__prefixB/test/example.txt</Key>
						<LastModified>2025-01-01T01:02:03.123Z</LastModified>
						<ETag>"ce5be8b6f53645c596306c4572ece521"</ETag>
						<Size>123</Size>
					</Contents>
					<Contents>
						<Key>prefixA/..__0x2f__escape.txt</Key>
						<LastModified>2025-01-02T01:02:03.123Z</LastModified>
						<Size>456</Size>
					</Contents>
					<CommonPrefixes>
						<Prefix>prefixA</Prefix>
					</CommonPrefixes>
					<CommonPrefixes>
						<Prefix>..__0x2f__prefixB</Prefix>
					</CommonPrefixes>
				</ListBucketResult>
			'''),
    );

    const String expectedPage =
        '{"objects":[{"key":"../prefixB","modTime":"0001-01-01T00:00:00Z","size":0,"md5":null,"isDir":true},{"key":"../prefixB/test/example.txt","modTime":"2025-01-01T01:02:03.123Z","size":123,"md5":"zlvotvU2RcWWMGxFcuzlIQ==","isDir":false},{"key":"prefixA","modTime":"0001-01-01T00:00:00Z","size":0,"md5":null,"isDir":true},{"key":"prefixA/../escape.txt","modTime":"2025-01-02T01:02:03.123Z","size":456,"md5":null,"isDir":false}],"nextPageToken":"dGVzdF9uZXh0"}';

    final StubClient httpClient = newClient(<RequestStub>[
      RequestStub(
        method: 'GET',
        url: 'https://test_bucket.example.com/?list-type=2&max-keys=1000',
        response: listResponse(),
      ),
      RequestStub(
        method: 'GET',
        url:
            'https://test_bucket.example.com/?continuation-token=test_token&delimiter=test_delimiter&list-type=2&max-keys=123&prefix=test_prefix',
        response: listResponse(),
      ),
    ]);

    final S3Blob drv = S3Blob(_s3(httpClient));

    final List<(String, ListOptions, String)> scenarios = <(String, ListOptions, String)>[
      ('empty options', const ListOptions(), expectedPage),
      (
        'filled options',
        const ListOptions(prefix: 'test_prefix', delimiter: 'test_delimiter', pageSize: 123, pageToken: 'test_token'),
        expectedPage,
      ),
    ];

    for (final (String name, ListOptions opts, String expected) in scenarios) {
      final ListPage page = await drv.listPaged(opts);

      expect(_canonical(page.toJson()), jsonDecode(expected), reason: name);
    }

    httpClient.assertNoRemaining();
  });

  group('DriverNewRangeReader', () {
    // offset, length (-1 = to the end), response headers, the expected Range header, expected attributes
    final List<(int, int, Map<String, String>, String, ({String contentType, String modTime, int size}))> scenarios =
        <(int, int, Map<String, String>, String, ({String contentType, String modTime, int size}))>[
          (
            10,
            -1,
            <String, String>{
              'last-modified': 'Mon, 01 Feb 2025 03:04:05 GMT',
              'content-type': 'test_ct',
              'content-range': 'bytes 1-1/456', // should take precedence over content-length
              'content-length': '123',
            },
            'bytes=10-',
            (contentType: 'test_ct', modTime: '2025-02-01T03:04:05.000Z', size: 456),
          ),
          (
            10,
            1,
            <String, String>{
              'last-modified': 'Mon, 01 Feb 2025 03:04:05 GMT',
              'content-type': 'test_ct',
              // no range and length headers
            },
            'bytes=10-10',
            (contentType: 'test_ct', modTime: '2025-02-01T03:04:05.000Z', size: 0),
          ),
          (
            10,
            20,
            <String, String>{
              'last-modified': 'Mon, 01 Feb 2025 03:04:05 GMT',
              'content-type': 'test_ct',
              // with range header but invalid format -> content-length takes precedence
              'content-range': 'bytes invalid-456',
              'content-length': '123',
            },
            'bytes=10-29',
            (contentType: 'test_ct', modTime: '2025-02-01T03:04:05.000Z', size: 123),
          ),
        ];

    for (final (int offset, int length, Map<String, String> headers, String range, ({String contentType, String modTime, int size}) attrs) in scenarios) {
      test('offset_${offset}_length_$length', () async {
        final StubClient httpClient = newClient(<RequestStub>[
          RequestStub(
            method: 'HEAD',
            url: 'https://test_bucket.example.com/..__0x2f__abc/test.txt',
            response: Response(200, headers: headers),
          ),
          RequestStub(
            method: 'GET',
            url: 'https://test_bucket.example.com/..__0x2f__abc/test.txt',
            match: (Request req) => expectRequestHeaders(req, <String, String>{'Range': range}),
            response: Response(200, headers: headers, body: _body('test')),
          ),
        ]);

        final S3Blob drv = S3Blob(S3(bucket: 'test_bucket', region: 'tesst_region', endpoint: 'https://example.com', client: httpClient));

        final (ReaderAttributes a, RangeOpener open) = await drv.newReader('../abc/test.txt', lazy: true);

        expect(a.contentType, attrs.contentType);
        expect(a.modTime.toUtc().toIso8601String(), attrs.modTime);
        expect(a.size, attrs.size);

        expect(await _read(open(offset, length < 0 ? null : offset + length)), 'test');

        httpClient.assertNoRemaining();
      });
    }

    test('zero length reads make no request', () async {
      final StubClient httpClient = newClient(<RequestStub>[
        RequestStub(
          method: 'HEAD',
          url: 'https://test_bucket.example.com/..__0x2f__abc/test.txt',
          response: Response(
            200,
            headers: <String, String>{
              'last-modified': 'Mon, 01 Feb 2025 03:04:05 GMT',
              'content-type': 'test_ct',
              'content-length': '123',
            },
          ),
        ),
      ]);

      final S3Blob drv = S3Blob(_s3(httpClient));

      final (ReaderAttributes a, RangeOpener open) = await drv.newReader('../abc/test.txt', lazy: true);

      expect(a.size, 123);
      expect(await _read(open(0, 0)), '');
      expect(await _read(open(10, 10)), '');

      httpClient.assertNoRemaining();
    });
  });

  test('DriverNewTypedWriter', () async {
    final StubClient httpClient = newClient(<RequestStub>[
      RequestStub(
        method: 'PUT',
        url: 'https://test_bucket.example.com/..__0x2f__abc/test/',
        match: (Request req) =>
            utf8.decode(req.body ?? const <int>[]) == 'test' &&
            expectRequestHeaders(req, <String, String>{
              'cache-control': 'test_cache_control',
              'content-disposition': 'test_content_disposition',
              'content-encoding': 'test_content_encoding',
              'content-language': 'test_content_language',
              'content-type': 'test_ct',
              'content-md5': 'dGVzdA==',
            }),
      ),
    ]);

    final S3Blob drv = S3Blob(_s3(httpClient));

    final WriterOptions options = WriterOptions(
      cacheControl: 'test_cache_control',
      contentDisposition: 'test_content_disposition',
      contentEncoding: 'test_content_encoding',
      contentLanguage: 'test_content_language',
      contentType: 'test_content_type', // should be ignored
      contentMD5: utf8.encode('test'),
      metadata: <String, String>{'@test_meta_a': '@test'},
    );

    final DriverWriter w = await drv.newTypedWriter('../abc/test/', 'test_ct', options);

    await w.write(Uint8List(0));

    await w.write(utf8.encode('test'));

    await w.close();

    httpClient.assertNoRemaining();
  });
}
