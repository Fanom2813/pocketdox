// Ported from: tools/filesystem/internal/s3blob/s3/list_objects_test.go
//
// Go checks the JSON of the response; the Dart response has no JSON form, so its fields are checked one by one.
import 'dart:convert';

import 'package:pocketdox/src/tools/filesystem/internal/s3blob/s3/s3.dart';
import 'package:pocketdox/src/tools/http_client.dart';
import 'package:test/test.dart';

import 'tests/client.dart';
import 'tests/headers.dart';

void main() {
  group('S3ListParamsEncode', () {
    final List<(String, ListParams, String)> scenarios = <(String, ListParams, String)>[
      ('blank', ListParams(), 'list-type=2'),
      (
        'filled',
        ListParams(
          continuationToken: 'test_ct',
          delimiter: 'test_delimiter',
          prefix: 'test_prefix',
          encodingType: 'test_et',
          startAfter: 'test_sa',
          maxKeys: 1,
          fetchOwner: true,
        ),
        'continuation-token=test_ct&delimiter=test_delimiter&encoding-type=test_et&fetch-owner=true&list-type=2&max-keys=1&prefix=test_prefix&start-after=test_sa',
      ),
    ];

    for (final (String name, ListParams params, String expected) in scenarios) {
      test(name, () {
        expect(params.encode(), expected);
      });
    }
  });

  test('S3ListObjects', () async {
    final ListParams listParams = ListParams(
      continuationToken: 'test_ct',
      delimiter: 'test_delimiter',
      prefix: 'test_prefix',
      encodingType: 'test_et',
      startAfter: 'test_sa',
      maxKeys: 10,
      fetchOwner: true,
    );

    final StubClient httpClient = newClient(<RequestStub>[
      RequestStub(
        method: 'GET',
        url: 'http://test_bucket.example.com/?${listParams.encode()}',
        match: (Request req) => expectRequestHeaders(req, <String, String>{
          'test_header': 'test',
          'Authorization': r'^.+Credential=123/.+$',
        }),
        response: Response(
          200,
          body: Stream<List<int>>.value(
            utf8.encode('''
					<?xml version="1.0" encoding="UTF-8"?>
					<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
						<Name>example</Name>
						<EncodingType>test_encoding</EncodingType>
						<Prefix>a/</Prefix>
						<Delimiter>/</Delimiter>
						<ContinuationToken>ct</ContinuationToken>
						<NextContinuationToken>nct</NextContinuationToken>
						<StartAfter>example0.txt</StartAfter>
						<KeyCount>1</KeyCount>
						<MaxKeys>3</MaxKeys>
						<IsTruncated>true</IsTruncated>
						<Contents>
							<Key>example1.txt</Key>
							<LastModified>2025-01-01T01:02:03.123Z</LastModified>
							<ChecksumAlgorithm>test_ca</ChecksumAlgorithm>
							<ETag>test_etag1</ETag>
							<Size>123</Size>
							<StorageClass>STANDARD</StorageClass>
							<Owner>
								<DisplayName>owner_dn</DisplayName>
								<ID>owner_id</ID>
							</Owner>
							<RestoreStatus>
								<RestoreExpiryDate>2025-01-02T01:02:03.123Z</RestoreExpiryDate>
								<IsRestoreInProgress>true</IsRestoreInProgress>
							</RestoreStatus>
						</Contents>
						<Contents>
							<Key>example2.txt</Key>
							<LastModified>2025-01-02T01:02:03.123Z</LastModified>
							<ETag>test_etag2</ETag>
							<Size>456</Size>
							<StorageClass>STANDARD</StorageClass>
						</Contents>
						<CommonPrefixes>
							<Prefix>a/b/</Prefix>
						</CommonPrefixes>
						<CommonPrefixes>
							<Prefix>a/c/</Prefix>
						</CommonPrefixes>
					</ListBucketResult>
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

    final ListObjectsResponse resp = await s3Client.listObjects(listParams, (Request r) {
      r.headers['test_header'] = 'test';
    });

    httpClient.assertNoRemaining();

    expect(resp.name, 'example');
    expect(resp.encodingType, 'test_encoding');
    expect(resp.delimiter, '/');
    expect(resp.startAfter, 'example0.txt');
    expect(resp.prefix, 'a/');
    expect(resp.continuationToken, 'ct');
    expect(resp.nextContinuationToken, 'nct');
    expect(resp.keyCount, 1);
    expect(resp.maxKeys, 3);
    expect(resp.isTruncated, isTrue);
    expect(resp.commonPrefixes, <String>['a/b/', 'a/c/']);

    expect(resp.contents.length, 2);

    final ListObjectContent c1 = resp.contents[0];
    expect(c1.owner, (displayName: 'owner_dn', id: 'owner_id'));
    expect(c1.checksumAlgorithm, 'test_ca');
    expect(c1.etag, 'test_etag1');
    expect(c1.key, 'example1.txt');
    expect(c1.storageClass, 'STANDARD');
    expect(c1.lastModified!.toUtc().toIso8601String(), '2025-01-01T01:02:03.123Z');
    expect(c1.size, 123);
    expect(c1.restoreStatus.restoreExpiryDate!.toUtc().toIso8601String(), '2025-01-02T01:02:03.123Z');
    expect(c1.restoreStatus.isRestoreInProgress, isTrue);

    final ListObjectContent c2 = resp.contents[1];
    expect(c2.owner, (displayName: '', id: ''));
    expect(c2.checksumAlgorithm, '');
    expect(c2.etag, 'test_etag2');
    expect(c2.key, 'example2.txt');
    expect(c2.storageClass, 'STANDARD');
    expect(c2.lastModified!.toUtc().toIso8601String(), '2025-01-02T01:02:03.123Z');
    expect(c2.size, 456);
    expect(c2.restoreStatus, (restoreExpiryDate: null, isRestoreInProgress: false));
  });
}
