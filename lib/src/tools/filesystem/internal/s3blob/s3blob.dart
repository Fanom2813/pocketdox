// Ported from: tools/filesystem/internal/s3blob/s3blob.go
//
// Copyright 2018 The Go Cloud Development Kit Authors. Licensed under the Apache License, Version 2.0.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../../../errors.dart';
import '../../../http_client.dart' show Request;
import '../../blob/bucket.dart';
import '../../blob/driver.dart';
import '../../blob/hex.dart';
import 's3/s3.dart';
import 's3/uploader.dart';

const int _defaultPageSize = 1000;

class S3Blob implements Driver {
  S3Blob(this._s3) {
    if (_s3.bucket == '') throw const MessageException('s3blob.New: missing bucket name');
    if (_s3.endpoint == '') throw const MessageException('s3blob.New: missing endpoint');
    if (_s3.region == '') throw const MessageException('s3blob.New: missing region');
  }

  final S3 _s3;

  @override
  Future<void> close() async {}

  @override
  String? localPath(String key) => null;

  /// NormalizeError turns the "not found" answers of S3 into a [NotFoundException].
  static Future<T> _normalize<T>(Future<T> request) async {
    try {
      return await request;
    } on ResponseError catch (e) {
      if (e.status == 404 || const <String>{'NoSuchBucket', 'NoSuchKey', 'NotFound'}.contains(e.code)) {
        throw NotFoundException('$e\nresource not found', e);
      }
      rethrow;
    }
  }

  @override
  Future<ListPage> listPaged(ListOptions opts) async {
    final ListObjectsResponse resp = await _normalize(
      _s3.listObjects(
        ListParams(
          maxKeys: opts.pageSize == 0 ? _defaultPageSize : opts.pageSize,
          continuationToken: opts.pageToken,
          prefix: _escapeKey(opts.prefix),
          delimiter: _escapeKey(opts.delimiter),
        ),
      ),
    );
    final List<ListObject> objects = <ListObject>[
      for (final ListObjectContent obj in resp.contents)
        ListObject(hexUnescape(obj.key), modTime: obj.lastModified, size: obj.size, md5: _eTagToMD5(obj.etag)),
      for (final String prefix in resp.commonPrefixes) ListObject(hexUnescape(prefix), isDir: true),
    ];
    if (resp.contents.isNotEmpty && resp.commonPrefixes.isNotEmpty) {
      // S3 gives us blobs and "directories" in separate lists; sort them.
      objects.sort((ListObject a, ListObject b) => a.key.compareTo(b.key));
    }
    return ListPage(objects, resp.nextContinuationToken);
  }

  @override
  Stream<ListObject> list(ListOptions opts) async* {
    String token = '';
    do {
      final ListPage page = await listPaged(
        ListOptions(prefix: opts.prefix, delimiter: opts.delimiter, pageSize: opts.pageSize, pageToken: token),
      );
      yield* Stream<ListObject>.fromIterable(page.objects);
      token = page.nextPageToken;
    } while (token != '');
  }

  @override
  Future<Attributes> attributes(String key) async => _attributes(await _normalize(_s3.headObject(_escapeKey(key))));

  static Attributes _attributes(HeadObjectResponse resp) => Attributes(
    cacheControl: resp.cacheControl,
    contentDisposition: resp.contentDisposition,
    contentEncoding: resp.contentEncoding,
    contentLanguage: resp.contentLanguage,
    contentType: resp.contentType,
    metadata: <String, String>{
      // See the package comments for more details on escaping of metadata
      // keys & values.
      for (final MapEntry<String, String> e in resp.metadata.entries)
        hexUnescape(_urlUnescape(e.key)): _urlUnescape(e.value),
    },
    // CreateTime not supported; left as the zero time.
    modTime: resp.lastModified,
    size: resp.contentLength,
    md5: _eTagToMD5(resp.etag),
    etag: resp.etag,
  );

  @override
  Future<(ReaderAttributes, RangeOpener)> newReader(String key, {bool lazy = false}) async {
    final String k = _escapeKey(key);
    Stream<List<int>>? whole;
    final HeadObjectResponse resp;
    if (lazy) {
      resp = await _normalize(_s3.headObject(k));
    } else {
      final GetObjectResponse get = await _normalize(_s3.getObject(k));
      whole = get.body;
      resp = get;
    }
    return (
      (
        contentType: resp.contentType,
        modTime: resp.lastModified ?? DateTime.utc(1),
        size: _getSize(resp.contentLength, resp.contentRange),
      ),
      (int start, int? end) {
        final Stream<List<int>>? body = whole;
        if (body != null) {
          // the answer of the first request can be read once
          whole = null;
          if (start == 0 && end == null) return body;
          return Stream<void>.fromFuture(_drop(body)).asyncExpand((_) => _read(k, start, end));
        }
        return _read(k, start, end);
      },
    );
  }

  /// Closes the connection of a body that nobody needs. Reading it would be slower.
  static Future<void> _drop(Stream<List<int>> body) => body.listen(null).cancel();

  Stream<List<int>> _read(String key, int start, int? end) async* {
    if (start == end) return;
    final GetObjectResponse resp = await _normalize(
      _s3.getObject(key, (Request req) {
        if (start > 0 || end != null) req.headers['range'] = 'bytes=$start-${end == null ? '' : end - 1}';
      }),
    );
    yield* resp.body;
  }

  @override
  Future<DriverWriter> newTypedWriter(String key, String contentType, WriterOptions opts) async => _Writer(
    _s3,
    _escapeKey(key),
    opts,
    <String, String>{
      // Set content-related headers
      'content-type': contentType,
      if (opts.cacheControl != '') 'cache-control': opts.cacheControl,
      if (opts.contentDisposition != '') 'content-disposition': opts.contentDisposition,
      if (opts.contentEncoding != '') 'content-encoding': opts.contentEncoding,
      if (opts.contentLanguage != '') 'content-language': opts.contentLanguage,
      if (opts.contentMD5?.isNotEmpty ?? false) 'content-md5': base64.encode(opts.contentMD5!),
    },
    <String, String>{
      // See the package comments for more details on escaping of metadata
      // keys & values.
      for (final MapEntry<String, String> e in opts.metadata.entries)
        hexEscape(pathEscape(e.key), (List<int> r, int i) => '@:='.codeUnits.contains(r[i])): pathEscape(e.value),
    },
  );

  @override
  Future<void> copy(String dstKey, String srcKey) =>
      _normalize(_s3.copyObject(_escapeKey(srcKey), _escapeKey(dstKey)));

  @override
  Future<void> delete(String key) => _normalize(_s3.deleteObject(_escapeKey(key)));
}

/// Sends the written bytes to an [Uploader], which reads them part by part.
class _Writer implements DriverWriter {
  _Writer(S3 s3, String key, WriterOptions opts, Map<String, String> headers, Map<String, String> metadata) {
    _done = Uploader(
      s3: s3,
      key: key,
      payload: _pipe.stream,
      metadata: metadata,
      minPartSize: opts.bufferSize,
      maxConcurrency: opts.maxConcurrency,
    ).upload((Request req) => req.headers.addAll(headers)).catchError((Object e) => _error = e);
    _done.whenComplete(_release).ignore();
  }

  late final StreamController<List<int>> _pipe = StreamController<List<int>>(
    onResume: _release,
    onListen: _release,
    onCancel: _release,
  );
  late final Future<void> _done;
  Object? _error;
  Completer<void>? _waiting;

  void _release() {
    _waiting?.complete();
    _waiting = null;
  }

  @override
  Future<void> write(List<int> data) async {
    if (_error != null) throw _error!;
    _pipe.add(data);
    // wait until the uploader asks for more
    if (_pipe.isPaused) await (_waiting = Completer<void>()).future;
    if (_error != null) throw _error!;
  }

  @override
  Future<void> close() async {
    unawaited(_pipe.close());
    await _done;
    if (_error != null) throw _error!;
  }

  @override
  Future<void> abort() async {
    // the error makes the uploader stop, and abort a started multipart upload
    _pipe.addError(const MessageException('the write was canceled'));
    unawaited(_pipe.close());
    await _done;
  }
}

/// etagToMD5 processes an ETag header and returns an MD5 hash if possible.
/// S3's ETag header is sometimes a quoted hexstring of the MD5. Other times,
/// notably when the object was uploaded in multiple parts, it is not.
/// We do the best we can.
/// Some links about ETag:
/// https://docs.aws.amazon.com/AmazonS3/latest/API/RESTCommonResponseHeaders.html
/// https://github.com/aws/aws-sdk-net/issues/815
/// https://teppen.io/2018/06/23/aws_s3_etags/
Uint8List? _eTagToMD5(String etag) {
  if (!_hexETag.hasMatch(etag)) return null;
  return Uint8List.fromList(<int>[
    for (int i = 1; i < etag.length - 1; i += 2) int.parse(etag.substring(i, i + 2), radix: 16),
  ]);
}

final RegExp _hexETag = RegExp(r'^"(?:[0-9a-fA-F]{2})*"$');

int _getSize(int contentLength, String contentRange) {
  // Default size to ContentLength, but that's incorrect for partial-length reads,
  // where ContentLength refers to the size of the returned Body, not the entire
  // size of the blob. ContentRange has the full size.
  final List<String> parts = contentRange.split('/');
  return (parts.length == 2 ? int.tryParse(parts[1]) : null) ?? contentLength;
}

/// escapeKey does all required escaping for UTF-8 strings to work with S3.
String _escapeKey(String key) => !_mayEscape.hasMatch(key)
    ? key
    : hexEscape(key, (List<int> r, int i) {
        final int c = r[i];
        // S3 doesn't handle these characters (determined via experimentation).
        return c < 32 ||
            // For "../", escape the trailing slash.
            i > 1 && c == 0x2F && r[i - 1] == 0x2E && r[i - 2] == 0x2E;
      });

final RegExp _mayEscape = RegExp(r'[\x00-\x1f]|\.\./');

/// urlUnescape reverses URLEscape using url.PathUnescape. If the unescape
/// returns an error, it returns s.
String _urlUnescape(String s) {
  if (!s.contains('%')) return s;
  try {
    return Uri.decodeComponent(s);
  } on ArgumentError {
    return s;
  }
}
