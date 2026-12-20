// Ported from: tools/filesystem/internal/s3blob/s3/s3.go
// Ported from: tools/filesystem/internal/s3blob/s3/error.go
// Ported from: tools/filesystem/internal/s3blob/s3/head_object.go
// Ported from: tools/filesystem/internal/s3blob/s3/get_object.go
// Ported from: tools/filesystem/internal/s3blob/s3/delete_object.go
// Ported from: tools/filesystem/internal/s3blob/s3/copy_object.go
// Ported from: tools/filesystem/internal/s3blob/s3/list_objects.go
//
// The requests are signed by the SigV4Signer of dox_storage. Its S3Driver is not used,
// because it has no metadata, no ranges and no cache headers.
import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate, HttpException;
import 'dart:typed_data';

import 'package:dox_storage/dox_storage.dart' show AwsCredentials, SigV4Signer;

import '../../../../html_entities.dart';
import '../../../../http_client.dart';

const String metadataPrefix = 'x-amz-meta-';

/// Changes a request before it is signed.
typedef ReqFunc = void Function(Request req);

/// S3 bodies are kept as they were stored, so this client does not unpack them.
final HTTPClient _s3Client = IOClient(autoUncompress: false);

class S3 {
  S3({
    this.client,
    this.bucket = '',
    this.region = '',
    this.endpoint = '',
    this.accessKey = '',
    this.secretKey = '',
    this.usePathStyle = false,
  });

  /// Client specifies a custom HTTP client to send the request with.
  HTTPClient? client;

  final String bucket;
  final String region;

  /// can be with or without the schema
  final String endpoint;
  final String accessKey;
  final String secretKey;
  final bool usePathStyle;

  late final SigV4Signer _signer = SigV4Signer(
    credentials: AwsCredentials(accessKeyId: accessKey, secretAccessKey: secretKey),
    region: region,
  );

  /// URL constructs an S3 request URL based on the current configuration.
  ///
  /// Note that the path will be URL escaped based on the AWS [UriEncode rules]
  /// for broader compatibility with some providers that expect the same
  /// canonicalized format for both the request and the signature.
  String url(String path) {
    String scheme = 'https';
    String host = endpoint.replaceFirst(RegExp(r'/+$'), '');
    if (host.startsWith('https://')) {
      host = host.substring(8);
    } else if (host.startsWith('http://')) {
      host = host.substring(7);
      scheme = 'http';
    }

    // escape only the path, and keep the query and the fragment as they are
    final int end = path.indexOf(RegExp('[?#]'));
    final String raw = end < 0 ? path : path.substring(0, end);
    String decoded = raw;
    try {
      decoded = Uri.decodeComponent(raw);
    } on ArgumentError {
      // not escaped
    }
    path = SigV4Signer.encode(decoded, encodeSlash: false) + (end < 0 ? '' : path.substring(end));
    path = path.replaceFirst(RegExp('^/+'), '');
    return usePathStyle ? '$scheme://$host/$bucket/$path' : '$scheme://$bucket.$host/$path';
  }

  /// SignAndSend signs the provided request per AWS Signature v4 and sends it.
  ///
  /// It automatically normalizes all 40x/50x responses to ResponseError.
  ///
  /// Note: Don't forget to close or read the response body.
  Future<Response> signAndSend(Request req, [ReqFunc? fn]) async {
    fn?.call(req);
    _sign(req);
    final Response resp = await (client ?? _s3Client).send(req);
    if (resp.statusCode < 400) return resp;
    throw ResponseError.parse(resp.statusCode, await resp.text());
  }

  static final RegExp _amzDate = RegExp(r'^\d{8}T\d{6}Z$');

  void _sign(Request req) {
    final Map<String, String> h = req.headers;
    // fix request headers
    h['accept-encoding'] ??= 'identity';
    // for simplicity we don't sign the payload
    // (this requires https, or the provider must accept it over http)
    final String payload = h['x-amz-content-sha256'] ??= 'UNSIGNED-PAYLOAD';
    final String date = h['x-amz-date'] ?? '';
    h.addAll(
      _signer.sign(
        method: req.method,
        uri: req.url,
        now: _amzDate.hasMatch(date) ? DateTime.parse(date) : DateTime.now(),
        headers: <String, String>{
          for (final MapEntry<String, String> e in h.entries)
            if (e.key == 'content-type' || e.key.startsWith('x-amz-')) e.key: e.value,
        },
        payloadHash: payload,
      ),
    );
  }

  /// HeadObject sends a HEAD request for a single object to check its
  /// existence and to retrieve its metadata.
  Future<HeadObjectResponse> headObject(String key, [ReqFunc? fn]) async {
    final Response resp = await signAndSend(Request('HEAD', Uri.parse(url(key))), fn);
    await resp.close();
    return HeadObjectResponse(resp.headers);
  }

  /// GetObject retrieves a single object by its key.
  ///
  /// NB! Make sure to read or drain the body.
  Future<GetObjectResponse> getObject(String key, [ReqFunc? fn]) async {
    final Response resp = await signAndSend(Request('GET', Uri.parse(url(key))), fn);
    return GetObjectResponse(resp.headers, resp.body);
  }

  /// DeleteObject deletes a single object by its key.
  Future<void> deleteObject(String key, [ReqFunc? fn]) async =>
      (await signAndSend(Request('DELETE', Uri.parse(url(key))), fn)).close();

  /// CopyObject copies a single object from srcKey to dstKey destination.
  /// (both keys are expected to be operating within the same bucket).
  Future<CopyObjectResponse> copyObject(String srcKey, String dstKey, [ReqFunc? fn]) async {
    final Request req = Request(
      'PUT',
      Uri.parse(url(dstKey)),
      // per the doc the header value must be URL-encoded
      headers: <String, String>{
        'x-amz-copy-source': pathEscape('$bucket/${srcKey.replaceFirst(RegExp('^/+'), '')}'),
      },
    );
    final String xml = await (await signAndSend(req, fn)).text();
    // S3 can send an error with the status 200 after a long copy
    if (isErrorXml(xml)) throw ResponseError.parse(200, xml);
    return CopyObjectResponse(
      etag: xmlText(xml, 'ETag'),
      lastModified: DateTime.tryParse(xmlText(xml, 'LastModified')),
    );
  }

  /// ListObjects retrieves paginated objects list.
  Future<ListObjectsResponse> listObjects(ListParams params, [ReqFunc? fn]) async {
    final Response resp = await signAndSend(Request('GET', Uri.parse(url('?${params.encode()}'))), fn);
    return ListObjectsResponse.parse(await resp.text());
  }
}

/// The unescaped text of the first [tag] element, or an empty text.
String xmlText(String xml, String tag) {
  final int open = xml.indexOf('<$tag>');
  if (open < 0) return '';
  final int start = open + tag.length + 2;
  final int end = xml.indexOf('</$tag>', start);
  return end < 0 ? '' : unescapeHtml(xml.substring(start, end));
}

Iterable<String> _xmlAll(String xml, String tag) sync* {
  final String open = '<$tag>', close = '</$tag>';
  int at = xml.indexOf(open);
  while (at >= 0) {
    final int end = xml.indexOf(close, at);
    if (end < 0) return;
    yield xml.substring(at + open.length, end);
    at = xml.indexOf(open, end);
  }
}

final RegExp _errorRoot = RegExp(r'^\s*(?:<\?xml[^>]*\?>\s*)?<Error[\s>]');

bool isErrorXml(String xml) => _errorRoot.hasMatch(xml);

/// ResponseError defines a general S3 response error.
///
/// https://docs.aws.amazon.com/AmazonS3/latest/API/ErrorResponses.html
class ResponseError implements Exception {
  ResponseError({
    this.code = '',
    this.message = '',
    this.requestId = '',
    this.resource = '',
    this.raw = '',
    this.status = 0,
  });

  factory ResponseError.parse(int status, String raw) => ResponseError(
    code: xmlText(raw, 'Code'),
    message: xmlText(raw, 'Message'),
    requestId: xmlText(raw, 'RequestId'),
    resource: xmlText(raw, 'Resource'),
    raw: raw,
    status: status,
  );

  final String code;
  final String message;
  final String requestId;
  final String resource;
  final String raw;
  final int status;

  @override
  String toString() =>
      '$status ${code == '' ? 'S3ResponseError' : code}${message == '' ? '' : ': $message'}'
      '${raw == '' ? '' : '\n(RAW: $raw)'}';
}

class HeadObjectResponse {
  HeadObjectResponse(this._headers);

  final Map<String, String> _headers;
  String _header(String name) => _headers[name] ?? '';

  /// Metadata is the extra data that is stored with the S3 object
  /// (aka. the "x-amz-meta-*" header values).
  ///
  /// The map keys are normalized to lower-case.
  late final Map<String, String> metadata = <String, String>{
    for (final MapEntry<String, String> e in _headers.entries)
      if (e.key.toLowerCase().startsWith(metadataPrefix)) e.key.toLowerCase().substring(metadataPrefix.length): e.value,
  };

  /// LastModified date and time when the object was last modified.
  DateTime? get lastModified {
    try {
      return HttpDate.parse(_header('last-modified'));
    } on HttpException {
      return null;
    }
  }

  String get cacheControl => _header('cache-control');
  String get contentDisposition => _header('content-disposition');
  String get contentEncoding => _header('content-encoding');
  String get contentLanguage => _header('content-language');
  String get contentType => _header('content-type');

  /// ContentRange is the portion of the object usually returned in a response for a GET request.
  String get contentRange => _header('content-range');

  /// ETag is an opaque identifier assigned by a web server to a specific version of a resource.
  String get etag => _header('etag');

  /// ContentLength is size of the body in bytes.
  int get contentLength => int.tryParse(_header('content-length')) ?? 0;
}

class GetObjectResponse extends HeadObjectResponse {
  GetObjectResponse(super.headers, this.body);
  final Stream<List<int>> body;
}

class CopyObjectResponse {
  CopyObjectResponse({required this.etag, this.lastModified});
  final String etag;
  final DateTime? lastModified;
}

/// ListParams defines optional parameters for the ListObject request.
class ListParams {
  ListParams({
    this.continuationToken = '',
    this.delimiter = '',
    this.prefix = '',
    this.encodingType = '',
    this.startAfter = '',
    this.maxKeys = 0,
    this.fetchOwner = false,
  });

  /// ContinuationToken indicates that the list is being continued on this bucket with a token.
  final String continuationToken;

  /// Delimiter is a single character that we use to group keys.
  final String delimiter;

  /// Prefix limits the response to keys that begin with the specified prefix.
  final String prefix;

  /// Encoding type is used to encode the object keys in the response.
  final String encodingType;

  /// StartAfter is where you want Amazon S3 to start listing from.
  final String startAfter;

  /// MaxKeys Sets the maximum number of keys returned in the response.
  final int maxKeys;

  /// FetchOwner returns the owner field with each key in the result.
  final bool fetchOwner;

  /// Encode encodes the parameters in a properly formatted query string.
  String encode() => encodeQuery(<String, String>{
    if (continuationToken != '') 'continuation-token': continuationToken,
    if (delimiter != '') 'delimiter': delimiter,
    if (encodingType != '') 'encoding-type': encodingType,
    if (fetchOwner) 'fetch-owner': 'true',
    'list-type': '2',
    if (maxKeys > 0) 'max-keys': '$maxKeys',
    if (prefix != '') 'prefix': prefix,
    if (startAfter != '') 'start-after': startAfter,
  });
}

/// A query in the AWS form (a space is "%20"), because it is signed as it is.
String encodeQuery(Map<String, String> values) => <String>[
  for (final MapEntry<String, String> e in values.entries)
    '${SigV4Signer.encode(e.key)}=${SigV4Signer.encode(e.value)}',
].join('&');

class ListObjectsResponse {
  ListObjectsResponse({
    this.encodingType = '',
    this.name = '',
    this.prefix = '',
    this.delimiter = '',
    this.continuationToken = '',
    this.nextContinuationToken = '',
    this.startAfter = '',
    this.keyCount = 0,
    this.maxKeys = 0,
    this.isTruncated = false,
    this.commonPrefixes = const <String>[],
    this.contents = const <ListObjectContent>[],
  });

  factory ListObjectsResponse.parse(String xml) {
    if (!xml.contains('<ListBucketResult')) throw FormatException('expected element type <ListBucketResult>', xml);
    // the lists also have keys and prefixes, so read the other fields without them
    final String head = xml
        .replaceAll(RegExp('<Contents>.*?</Contents>', dotAll: true), '')
        .replaceAll(RegExp('<CommonPrefixes>.*?</CommonPrefixes>', dotAll: true), '');
    int number(String tag) => int.tryParse(xmlText(head, tag)) ?? 0;
    return ListObjectsResponse(
      encodingType: xmlText(head, 'EncodingType'),
      name: xmlText(head, 'Name'),
      prefix: xmlText(head, 'Prefix'),
      delimiter: xmlText(head, 'Delimiter'),
      continuationToken: xmlText(head, 'ContinuationToken'),
      nextContinuationToken: xmlText(head, 'NextContinuationToken'),
      startAfter: xmlText(head, 'StartAfter'),
      keyCount: number('KeyCount'),
      maxKeys: number('MaxKeys'),
      isTruncated: xmlText(head, 'IsTruncated') == 'true',
      commonPrefixes: <String>[for (final String x in _xmlAll(xml, 'CommonPrefixes')) xmlText(x, 'Prefix')],
      contents: <ListObjectContent>[for (final String x in _xmlAll(xml, 'Contents')) ListObjectContent.parse(x)],
    );
  }

  final String encodingType;
  final String name;
  final String prefix;
  final String delimiter;
  final String startAfter;
  final String continuationToken;

  /// NextContinuationToken is sent when isTruncated is true, which means there are more
  /// keys in the bucket that can be listed.
  final String nextContinuationToken;

  /// KeyCount is the number of keys returned with this request.
  final int keyCount;
  final int maxKeys;

  /// IsTruncated is a flag that indicates whether all of the results that satisfied
  /// the search criteria were returned.
  final bool isTruncated;

  /// CommonPrefixes represents all of the keys rolled up into a common prefix.
  final List<String> commonPrefixes;

  /// Contents are metadata about each object returned.
  final List<ListObjectContent> contents;
}

typedef ListObjectOwner = ({String displayName, String id});
typedef ListObjectRestoreStatus = ({DateTime? restoreExpiryDate, bool isRestoreInProgress});

class ListObjectContent {
  ListObjectContent.parse(String xml)
    : owner = (displayName: xmlText(xml, 'DisplayName'), id: xmlText(xml, 'ID')),
      checksumAlgorithm = xmlText(xml, 'ChecksumAlgorithm'),
      etag = xmlText(xml, 'ETag'),
      key = xmlText(xml, 'Key'),
      storageClass = xmlText(xml, 'StorageClass'),
      lastModified = DateTime.tryParse(xmlText(xml, 'LastModified')),
      restoreStatus = (
        restoreExpiryDate: DateTime.tryParse(xmlText(xml, 'RestoreExpiryDate')),
        isRestoreInProgress: xmlText(xml, 'IsRestoreInProgress') == 'true',
      ),
      size = int.tryParse(xmlText(xml, 'Size')) ?? 0;

  final ListObjectOwner owner;
  final String checksumAlgorithm;
  final String etag;
  final String key;
  final String storageClass;
  final DateTime? lastModified;
  final ListObjectRestoreStatus restoreStatus;
  final int size;
}

/// Go's url.PathEscape.
String pathEscape(String s) => Uri.encodeComponent(s).replaceAllMapped(
  RegExp(r"%(?:24|26|2B|3A|3D|40)|[!'()*]"),
  (Match m) => m[0]!.length == 3 ? Uri.decodeComponent(m[0]!) : '%${m[0]!.codeUnitAt(0).toRadixString(16).toUpperCase()}',
);

/// A request body of [text].
Uint8List utf8Body(String text) => utf8.encode(text);
