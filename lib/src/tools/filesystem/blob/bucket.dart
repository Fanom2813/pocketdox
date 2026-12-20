// Ported from: tools/filesystem/blob/bucket.go
//
// Without NewRangeReader, because Reader.open takes the range.
//
// Copyright 2018 The Go Cloud Development Kit Authors. Licensed under the Apache License, Version 2.0.
// (Go's blob package is a simplified fork of gocloud.dev/blob.)
import 'dart:async';
import 'dart:convert';
import 'dart:io' show ContentType;
import 'dart:typed_data';

import '../../errors.dart';
import 'driver.dart';
import 'reader.dart';
import 'writer.dart';

/// The blob does not exist (Go's ErrNotFound).
class NotFoundException extends MessageException {
  const NotFoundException([super.message = 'resource not found', super.cause]);
}

/// Go's ErrClosed.
class ClosedException extends MessageException {
  const ClosedException() : super('bucket or blob is closed');
}

/// ListOptions sets options for listing blobs.
class ListOptions {
  const ListOptions({
    this.prefix = '',
    this.delimiter = '',
    this.pageSize = 0,
    this.pageToken = '',
    this.keysOnly = false,
  });

  /// Prefix indicates that only blobs with a key starting with this prefix
  /// should be returned.
  final String prefix;

  /// Delimiter sets the delimiter used to define a hierarchical namespace,
  /// like a filesystem with "directories". It is highly recommended that you
  /// use "" or "/" as the Delimiter. Other values should work through this API,
  /// but service UIs generally assume "/".
  ///
  /// An empty delimiter means that the bucket is treated as a single flat
  /// namespace.
  ///
  /// A non-empty delimiter means that any result with the delimiter in its key
  /// after Prefix is stripped will be returned with ListObject.IsDir = true,
  /// ListObject.Key truncated after the delimiter, and zero values for other
  /// ListObject fields. These results represent "directories". Multiple results
  /// in a "directory" are returned as a single result.
  final String delimiter;

  /// PageSize sets the maximum number of objects to be returned. 0 means the
  /// default of the driver.
  final int pageSize;

  /// PageToken may be filled in with the NextPageToken from a previous call.
  final String pageToken;

  /// The caller reads the keys only, so the driver may leave out the rest.
  final bool keysOnly;
}

/// ListPage represents a page of results returned from ListPage.
class ListPage {
  ListPage(this.objects, [this.nextPageToken = '']);

  /// Objects is the slice of objects found. If ListOptions.PageSize > 0,
  /// it should have at most ListOptions.PageSize entries.
  ///
  /// Objects should be returned in lexicographical order of UTF-8 encoded keys.
  final List<ListObject> objects;

  /// NextPageToken should be left empty unless there are more objects
  /// to return.
  final String nextPageToken;

  Map<String, Object?> toJson() => <String, Object?>{
    'objects': objects,
    'nextPageToken': nextPageToken == '' ? null : base64.encode(utf8.encode(nextPageToken)),
  };
}

final DateTime _zeroTime = DateTime.utc(1);

String _time(DateTime t) => t.toUtc().toIso8601String().replaceFirst(RegExp(r'\.?0+Z$'), 'Z');

/// ListObject represents a single blob returned from List.
class ListObject {
  ListObject(this.key, {DateTime? modTime, this.size = 0, this.md5, this.isDir = false})
    : modTime = modTime ?? _zeroTime;

  /// Key is the key for this blob.
  final String key;

  /// ModTime is the time the blob was last modified.
  final DateTime modTime;

  /// Size is the size of the blob's content in bytes.
  final int size;

  /// MD5 is an MD5 hash of the blob contents or null if not available.
  final Uint8List? md5;

  /// IsDir indicates that this result represents a "directory" in the
  /// hierarchical namespace, ending in ListOptions.Delimiter.
  final bool isDir;

  Map<String, Object?> toJson() => <String, Object?>{
    'key': key,
    'modTime': _time(modTime),
    'size': size,
    'md5': md5 == null ? null : base64.encode(md5!),
    'isDir': isDir,
  };
}

/// Attributes contains attributes about a blob.
class Attributes {
  Attributes({
    this.cacheControl = '',
    this.contentDisposition = '',
    this.contentEncoding = '',
    this.contentLanguage = '',
    this.contentType = '',
    Map<String, String>? metadata,
    DateTime? createTime,
    DateTime? modTime,
    this.size = 0,
    this.md5,
    this.etag = '',
  }) : metadata = <String, String>{
         for (final MapEntry<String, String> e in (metadata ?? const <String, String>{}).entries)
           e.key.toLowerCase(): e.value,
       },
       createTime = createTime ?? _zeroTime,
       modTime = modTime ?? _zeroTime;

  /// CacheControl specifies caching attributes that services may use
  /// when serving the blob.
  final String cacheControl;

  /// ContentDisposition specifies whether the blob content is expected to be
  /// displayed inline or as an attachment.
  final String contentDisposition;

  /// ContentEncoding specifies the encoding used for the blob's content, if any.
  final String contentEncoding;

  /// ContentLanguage specifies the language used in the blob's content, if any.
  final String contentLanguage;

  /// ContentType is the MIME type of the blob. It will not be empty.
  final String contentType;

  /// Metadata holds key/value pairs associated with the blob.
  /// Keys are guaranteed to be in lowercase, even if the backend service
  /// has case-sensitive keys (although note that Metadata written via
  /// this package will always be lowercased).
  final Map<String, String> metadata;

  /// CreateTime is the time the blob was created, if available.
  final DateTime createTime;

  /// ModTime is the time the blob was last modified.
  final DateTime modTime;

  /// Size is the size of the blob's content in bytes.
  final int size;

  /// MD5 is an MD5 hash of the blob contents or null if not available.
  final Uint8List? md5;

  /// ETag for the blob; see https://en.wikipedia.org/wiki/HTTP_ETag.
  final String etag;

  Map<String, Object?> toJson() => <String, Object?>{
    'cacheControl': cacheControl,
    'contentDisposition': contentDisposition,
    'contentEncoding': contentEncoding,
    'contentLanguage': contentLanguage,
    'contentType': contentType,
    'metadata': metadata.isEmpty ? null : metadata,
    'createTime': _time(createTime),
    'modTime': _time(modTime),
    'size': size,
    'md5': md5 == null ? null : base64.encode(md5!),
    'etag': etag,
  };
}

/// WriterOptions sets options for NewWriter.
class WriterOptions {
  WriterOptions({
    this.bufferSize = 0,
    this.maxConcurrency = 0,
    this.cacheControl = '',
    this.contentDisposition = '',
    this.contentEncoding = '',
    this.contentLanguage = '',
    this.contentType = '',
    this.disableContentTypeDetection = false,
    this.contentMD5,
    Map<String, String>? metadata,
  }) : metadata = metadata ?? <String, String>{};

  /// BufferSize changes the default size in bytes of the chunks that
  /// Writer will upload in a single request; larger blobs will be split into
  /// multiple requests. If 0, the driver will choose a reasonable default.
  int bufferSize;

  /// MaxConcurrency changes the default concurrency for parts of an upload.
  int maxConcurrency;

  String cacheControl;
  String contentDisposition;
  String contentEncoding;
  String contentLanguage;

  /// ContentType specifies the MIME type of the blob being written. If not set,
  /// it will be inferred from the content using the algorithm described at
  /// http://mimesniff.spec.whatwg.org/.
  /// Set DisableContentTypeDetection to true to disable the above and force
  /// the ContentType to stay empty.
  String contentType;
  bool disableContentTypeDetection;

  /// ContentMD5 is used as a message integrity check.
  /// If it is not empty, the MD5 hash of the bytes written must match it, or
  /// Close will fail without completing the write.
  List<int>? contentMD5;

  /// Metadata holds key/value strings to be associated with the blob.
  /// Keys may not be empty, and are lowercased before being written.
  /// Duplicate case-insensitive keys (e.g., "foo" and "FOO") will result in
  /// an error.
  Map<String, String> metadata;
}

/// Bucket provides an easy and portable way to interact with blobs
/// within a "bucket", including read, write, and list operations.
class Bucket {
  Bucket(this._drv);

  final Driver _drv;
  bool _closed = false;

  void _checkOpen() {
    if (_closed) throw const ClosedException();
  }

  Future<T> _run<T>(String key, Future<T> Function() fn) async {
    _checkOpen();
    try {
      return await fn();
    } catch (e, st) {
      Error.throwWithStackTrace(wrapError(e, key), st);
    }
  }

  /// List returns the blobs of the bucket, in lexicographical order of UTF-8
  /// encoded keys. A prefix or a delimiter comes from [opts].
  Stream<ListObject> list([ListOptions opts = const ListOptions()]) async* {
    _checkOpen();
    yield* _drv.list(opts).handleError((Object e) => throw wrapError(e, ''));
  }

  /// FirstPageToken is the pageToken to pass to ListPage to retrieve the first page of results.
  static const String firstPageToken = 'first page';

  /// ListPage returns a page of ListObject results for blobs in a bucket, in lexicographical
  /// order of UTF-8 encoded keys.
  ///
  /// To fetch the first page, pass FirstPageToken as the pageToken. For subsequent pages, pass
  /// the pageToken returned from a previous call to ListPage.
  /// It is not possible to "skip ahead" pages.
  ///
  /// Each call will return pageSize results, unless there are not enough blobs to fill the
  /// page. If there are no more results available, the returned pageToken is empty.
  Future<(List<ListObject>, String)> listPage(
    String pageToken,
    int pageSize, [
    ListOptions opts = const ListOptions(),
  ]) async {
    if (pageSize <= 0) throw MessageException('pageSize must be > 0 ($pageSize)');
    if (pageToken == '') return (<ListObject>[], '');
    if (pageToken == firstPageToken) pageToken = '';
    final List<ListObject> found = <ListObject>[];
    while (found.length < pageSize) {
      final ListPage p = await _run(
        '',
        () => _drv.listPaged(
          ListOptions(
            prefix: opts.prefix,
            delimiter: opts.delimiter,
            pageToken: pageToken,
            pageSize: pageSize - found.length,
            keysOnly: opts.keysOnly,
          ),
        ),
      );
      found.addAll(p.objects);
      pageToken = p.nextPageToken;
      if (pageToken == '') break;
    }
    return (found, pageToken);
  }

  /// Attributes returns attributes for the blob stored at key.
  ///
  /// If the blob does not exist, it throws [NotFoundException].
  Future<Attributes> attributes(String key) => _run(key, () => _drv.attributes(key));

  /// Exists returns true if a blob exists at key, false if it does not exist.
  Future<bool> exists(String key) async {
    try {
      await attributes(key);
      return true;
    } on NotFoundException {
      return false;
    }
  }

  /// NewReader opens the content of the blob.
  ///
  /// It throws [NotFoundException] if the blob does not exist. The caller must call
  /// Close on the returned Reader when done reading.
  ///
  /// With [lazy] the bytes are requested by the first Reader.open.
  Future<Reader> newReader(String key, {bool lazy = false}) => _run(key, () async {
    final (ReaderAttributes attrs, RangeOpener open) = await _drv.newReader(key, lazy: lazy);
    return Reader(key, attrs, open);
  });

  /// NewWriter returns a Writer that writes to the blob stored at key.
  ///
  /// If a blob with this key already exists, it will be replaced.
  /// The blob being written is not guaranteed to be readable until Close
  /// has been called; until then, any previous blob will still be readable.
  ///
  /// The caller must call Close on the returned Writer, even if the write is aborted
  /// (Writer.cancel).
  Future<Writer> newWriter(String key, [WriterOptions? opts]) async {
    final WriterOptions o = opts ?? WriterOptions();
    final Map<String, String> md = <String, String>{};
    o.metadata.forEach((String k, String v) {
      if (k == '') throw const MessageException('WriterOptions.Metadata keys may not be empty strings');
      final String lower = k.toLowerCase();
      if (md.containsKey(lower)) {
        throw MessageException('WriterOptions.Metadata has a duplicate case-insensitive metadata key: "$lower"');
      }
      md[lower] = v;
    });
    _checkOpen();
    final WriterOptions dopts = WriterOptions(
      bufferSize: o.bufferSize,
      maxConcurrency: o.maxConcurrency,
      cacheControl: o.cacheControl,
      contentDisposition: o.contentDisposition,
      contentEncoding: o.contentEncoding,
      contentLanguage: o.contentLanguage,
      contentMD5: o.contentMD5,
      disableContentTypeDetection: o.disableContentTypeDetection,
      metadata: md,
    );
    final String? contentType = o.contentType != ''
        ? ContentType.parse(o.contentType).toString()
        : (o.disableContentTypeDetection ? '' : null);
    return Writer(_drv, key, contentType, dopts);
  }

  /// Copy the blob stored at srcKey to dstKey.
  ///
  /// If the source blob does not exist, it throws [NotFoundException].
  /// If the destination blob already exists, it is overwritten.
  Future<void> copy(String dstKey, String srcKey) => _run('$srcKey -> $dstKey', () => _drv.copy(dstKey, srcKey));

  /// Delete deletes the blob stored at key.
  ///
  /// If the blob does not exist, it throws [NotFoundException].
  Future<void> delete(String key) => _run(key, () => _drv.delete(key));

  /// The path of the blob on this computer, or null when it is somewhere else.
  String? localPath(String key) => _drv.localPath(key);

  /// Close releases any resources used for the bucket.
  Future<void> close() async {
    _checkOpen();
    _closed = true;
    await _drv.close();
  }
}

/// Adds the key to the error, and keeps the type of the not found errors.
Object wrapError(Object e, String key) {
  if (e is ClosedException) return e;
  final String text = key == '' ? '$e' : '[key: $key] $e';
  if (e is NotFoundException) return key == '' ? e : NotFoundException(text, e.cause ?? e);
  // a bug, not a storage error
  if (e is Error) return e;
  return key == '' ? e : MessageException(text, e);
}
