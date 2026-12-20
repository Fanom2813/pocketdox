// Ported from: tools/filesystem/internal/s3blob/s3/uploader.go
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../../../../errors.dart';
import '../../../../http_client.dart';
import 's3.dart';

const MessageException errUsedUploader = MessageException('the Uploader has been already used');

const int defaultMaxConcurrency = 5;
const int defaultMinPartSize = 6 << 20;

/// Uploader handles the upload of a single S3 object.
///
/// If the Payload size is less than the configured MinPartSize it sends
/// a single (PutObject) request, otherwise performs chunked/multipart upload.
class Uploader {
  Uploader({
    required this.s3,
    required this.key,
    required Stream<List<int>> payload,
    this.metadata = const <String, String>{},
    this.maxConcurrency = 0,
    this.minPartSize = 0,
  }) : _payload = StreamIterator<List<int>>(payload);

  /// S3 is the S3 client instance performing the upload object request (required).
  final S3 s3;

  /// Key is the destination key of the uploaded object (required).
  final String key;

  final StreamIterator<List<int>> _payload;

  /// Metadata specifies the optional metadata to write with the object upload.
  final Map<String, String> metadata;

  /// MaxConcurrency specifies the max number of workers to use when
  /// performing chunked/multipart upload.
  ///
  /// If zero or negative, defaults to 5.
  int maxConcurrency;

  /// MinPartSize specifies the min Payload size required to perform
  /// chunked/multipart upload.
  ///
  /// If zero or negative, defaults to ~6MB.
  int minPartSize;

  String _uploadId = '';
  final List<(int, String)> _uploadedParts = <(int, String)>[];
  int _lastPartNumber = 0;
  bool _used = false;

  /// Upload processes the current Uploader instance.
  ///
  /// Users can specify an optional [fn] that will be executed before the requests (useful for setting
  /// the content type and other headers).
  ///
  /// Note that after Upload the Uploader should not be used anymore.
  Future<void> upload([ReqFunc? fn]) async {
    if (_used) throw errUsedUploader;
    _used = true;
    if (key == '') throw const MessageException('Uploader.Key is required');
    if (maxConcurrency <= 0) maxConcurrency = defaultMaxConcurrency;
    if (minPartSize <= 0) minPartSize = defaultMinPartSize;

    try {
      final Uint8List first = (await _nextPart())?.$2 ?? Uint8List(0);
      if (first.length < minPartSize) return await _singleUpload(first, fn);

      try {
        await _multipartInit(fn);
      } catch (e) {
        throw MessageException('multipart init error: $e', e);
      }
      try {
        await _multipartUpload(first, fn);
      } catch (e) {
        await _abortAndThrow(MessageException('multipart upload error: $e', e), fn);
      }
      try {
        await _multipartComplete(fn);
      } catch (e) {
        await _abortAndThrow(MessageException('multipart complete error: $e', e), fn);
      }
    } finally {
      await _payload.cancel();
    }
  }

  Future<void> _singleUpload(Uint8List part, ReqFunc? fn) async {
    final Request req = Request('PUT', Uri.parse(s3.url(key)), headers: _metadataHeaders(), body: part);
    req.headers['content-length'] = '${part.length}';
    await (await s3.signAndSend(req, fn)).close();
  }

  Map<String, String> _metadataHeaders() => <String, String>{
    for (final MapEntry<String, String> e in metadata.entries) '$metadataPrefix${e.key.toLowerCase()}': e.value,
  };

  // -----------------------------------------------------------------

  Future<void> _multipartInit(ReqFunc? fn) async {
    final Request req = Request('POST', Uri.parse(s3.url('$key?uploads')), headers: _metadataHeaders());
    final String xml = await (await s3.signAndSend(req, fn)).text();
    _uploadId = xmlText(xml, 'UploadId');
    if (_uploadId == '') throw MessageException('missing UploadId in the response: $xml');
  }

  Uri _partUrl(Map<String, String> query) =>
      Uri.parse(s3.url('$key?${encodeQuery(<String, String>{...query, 'uploadId': _uploadId})}'));

  Future<Never> _abortAndThrow(MessageException error, ReqFunc? fn) async {
    Object? abortError;
    try {
      await (await s3.signAndSend(Request('DELETE', _partUrl(const <String, String>{})), fn)).close();
    } catch (e) {
      abortError = e;
    }
    throw abortError == null ? error : JoinedException(<Object>[abortError, error]);
  }

  Future<void> _multipartComplete(ReqFunc? fn) async {
    _uploadedParts.sort(((int, String) a, (int, String) b) => a.$1 - b.$1);
    final StringBuffer xml = StringBuffer('<?xml version="1.0" encoding="UTF-8"?>\n<CompleteMultipartUpload>');
    for (final (int number, String etag) in _uploadedParts) {
      final String text = etag
          .replaceAll('&', '&amp;')
          .replaceAll('"', '&#34;')
          .replaceAll('<', '&lt;')
          .replaceAll('>', '&gt;');
      xml.write('<Part><ETag>$text</ETag><PartNumber>$number</PartNumber></Part>');
    }
    xml.write('</CompleteMultipartUpload>');
    final Request req = Request('POST', _partUrl(const <String, String>{}), body: utf8Body('$xml'));
    final Response resp = await s3.signAndSend(req, fn);
    final String body = await resp.text();
    // note: CompleteMultipartUpload could return an error response with 200 status code
    // https://docs.aws.amazon.com/AmazonS3/latest/API/API_CompleteMultipartUpload.html
    if (isErrorXml(body)) throw ResponseError.parse(resp.statusCode, body);
  }

  Future<void> _reading = Future<void>.value();

  /// The next part with its number, or null at the end. The workers read one at a time.
  Future<(int, Uint8List)?> _nextPart() {
    final Future<(int, Uint8List)?> next = _reading.then((_) => _readPart());
    _reading = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  /// What is left of the last chunk.
  List<int> _rest = const <int>[];

  Future<(int, Uint8List)?> _readPart() async {
    final BytesBuilder part = BytesBuilder(copy: false);
    while (part.length < minPartSize) {
      if (_rest.isEmpty) {
        if (!await _payload.moveNext()) break;
        _rest = _payload.current;
      }
      final List<int> chunk = _rest;
      final int take = min(chunk.length, minPartSize - part.length);
      if (take == chunk.length) {
        part.add(chunk);
        _rest = const <int>[];
      } else {
        part.add(chunk.sublist(0, take));
        _rest = chunk is Uint8List ? Uint8List.sublistView(chunk, take) : chunk.sublist(take);
      }
    }
    return part.isEmpty ? null : (++_lastPartNumber, part.takeBytes());
  }

  Future<void> _multipartUpload(Uint8List first, ReqFunc? fn) async {
    bool failed = false;
    Future<void> worker((int, Uint8List)? part) async {
      try {
        part ??= await _nextPart();
        while (part != null && !failed) {
          _uploadedParts.add((part.$1, await _uploadPart(part.$1, part.$2, fn)));
          part = await _nextPart();
        }
      } catch (_) {
        failed = true;
        rethrow;
      }
    }

    await Future.wait(<Future<void>>[
      worker((_lastPartNumber, first)),
      for (int i = 1; i < max(maxConcurrency, 2); i++) worker(null),
    ]);
  }

  /// Returns the ETag of the part.
  Future<String> _uploadPart(int number, Uint8List data, ReqFunc? fn) async {
    final Request req = Request('PUT', _partUrl(<String, String>{'partNumber': '$number'}), body: data);
    req.headers['content-length'] = '${data.length}';
    final Response resp = await s3.signAndSend(req, fn);
    await resp.close();
    return resp.header('etag');
  }
}
