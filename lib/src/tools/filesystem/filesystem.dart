// Ported from: tools/filesystem/filesystem.go
//
// Without SetContext, because Dart futures have no context.
//
// Nothing here blocks the isolate: files are streamed, and thumbs are made by the Dox
// compute workers. dox_storage gives only the S3 signature: its local and S3 drivers can
// not keep the attributes that PocketBase stores with a file (see internal/).
import 'dart:async';
import 'dart:io' show stderr;
import 'dart:isolate' show TransferableTypedData;
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show Dox, DoxRequest, RequestFile;
import 'package:path/path.dart' as p;

import '../cast.dart';
import '../errors.dart';
import '../hook/hook.dart';
import '../router/response.dart';
import 'blob/bucket.dart';
import 'blob/reader.dart';
import 'blob/writer.dart';
import 'file.dart';
import 'internal/fileblob/fileblob.dart';
import 'internal/s3blob/s3/s3.dart';
import 'internal/s3blob/s3blob.dart';
import 'mimetype.dart';
import 'serve_content.dart';
import 'thumb.dart';

export 'blob/bucket.dart' show Attributes, ListObject, NotFoundException, WriterOptions;
export 'blob/reader.dart';
export 'blob/writer.dart' show Writer;
export 'file.dart';
export 'mimetype.dart' show MIME, detect;

const String metadataOriginalName = 'original-filename';

class DeleteEvent extends Event {
  DeleteEvent(this.filesystem, this.fileKey);

  System filesystem;
  String fileKey;
}

class NewWriterEvent extends Event {
  NewWriterEvent(this.filesystem, this.fileKey, this.options);

  System filesystem;
  String fileKey;
  WriterOptions? options;

  /// filled only after e.next()
  Writer? writer;
}

/// NewS3 initializes a new S3 filesystem instance.
///
/// NB! Make sure to call `close()` after you are done working with it.
System newS3(
  String bucketName,
  String region,
  String endpoint,
  String accessKey,
  String secretKey,
  bool s3ForcePathStyle,
) => System(
  Bucket(
    S3Blob(
      S3(
        bucket: bucketName,
        region: region,
        endpoint: endpoint,
        accessKey: accessKey,
        secretKey: secretKey,
        usePathStyle: s3ForcePathStyle,
      ),
    ),
  ),
);

/// NewLocal initializes a new local filesystem instance. The directory is created by the
/// first write.
///
/// NB! Make sure to call `close()` after you are done working with it.
System newLocal(String dirPath) => System(Bucket(FileBlob(dirPath)));

class System {
  System(this._bucket);

  final Bucket _bucket;

  Hook<NewWriterEvent>? _onNewWriter;
  Hook<DeleteEvent>? _onDelete;

  /// Close releases any resources used for the related filesystem.
  Future<void> close() {
    _onNewWriter?.unbindAll();
    _onNewWriter = null;
    _onDelete?.unbindAll();
    _onDelete = null;
    return _bucket.close();
  }

  /// OnNewWriter is a low level hook that is triggered on every new writer initialization
  /// (aka. when attempting to create a new file with [newWriter] or [upload]).
  ///
  /// Note that currently it doesn't trigger on [copy] but this may change in future releases.
  Hook<NewWriterEvent> onNewWriter() => _onNewWriter ??= Hook<NewWriterEvent>();

  /// OnDelete is a low level hook that is triggered on every [delete] call.
  ///
  /// Note that the hook doesn't fire when a file is being overwritten
  /// by a new one, because in that case [delete] is not invoked.
  Hook<DeleteEvent> onDelete() => _onDelete ??= Hook<DeleteEvent>();

  /// Exists checks if file with fileKey path exists or not.
  Future<bool> exists(String fileKey) => _bucket.exists(fileKey);

  /// Attributes returns the attributes for the file with fileKey path.
  ///
  /// If the file doesn't exist it throws [NotFoundException].
  Future<Attributes> attributes(String fileKey) => _bucket.attributes(fileKey);

  /// GetReader returns a file content reader for the given fileKey.
  ///
  /// NB! Make sure to call close() on the file after you are done working with it.
  ///
  /// If the file doesn't exist throws [NotFoundException].
  Future<Reader> getReader(String fileKey) => _bucket.newReader(fileKey);

  /// Deprecated: Please use getReader(fileKey) instead.
  Future<Reader> getFile(String fileKey) {
    stderr.writeln('Deprecated: Please replace GetFile with GetReader.');
    return getReader(fileKey);
  }

  /// GetReuploadableFile constructs a new reuploadable File value
  /// from the associated fileKey blob.Reader.
  ///
  /// If preserveName is false then the returned File.Name will have
  /// a new randomly generated suffix, otherwise it will reuse the original one.
  ///
  /// This method could be useful in case you want to clone an existing
  /// Record file and assign it to a new Record (e.g. in a Record duplicate action).
  ///
  /// If you simply want to copy an existing file to a new location you
  /// could check the copy(srcKey, dstKey) method.
  Future<File> getReuploadableFile(String fileKey, bool preserveName) async {
    final Attributes attrs = await attributes(fileKey);
    final String name = p.posix.basename(fileKey);
    final String meta = attrs.metadata[metadataOriginalName] ?? '';
    final String original = meta == '' ? name : meta;
    final FileReader reader = OpenFuncAsReader((int start, int? end) async* {
      final Reader r = await _bucket.newReader(fileKey, lazy: start > 0 || end != null);
      try {
        yield* r.open(start, end);
      } finally {
        await r.close();
      }
    });
    return File(
      reader: reader,
      size: attrs.size,
      originalName: original,
      name: preserveName ? name : await normalizeName(reader, original),
    );
  }

  /// Copy copies the file stored at srcKey to dstKey.
  ///
  /// If srcKey file doesn't exist, it throws [NotFoundException].
  ///
  /// If dstKey file already exists, it is overwritten.
  Future<void> copy(String srcKey, String dstKey) => _bucket.copy(dstKey, srcKey);

  /// List returns a flat list with info for all files under the specified prefix.
  Future<List<ListObject>> list(String prefix) => _bucket.list(ListOptions(prefix: prefix)).toList();

  /// Upload writes content into the fileKey location.
  Future<void> upload(List<int> content, String fileKey) async {
    final Writer w = await newWriter(fileKey, WriterOptions(contentType: '${detect(content)}'));
    await w.readFrom(Stream<List<int>>.value(content));
    await w.close();
  }

  /// UploadFile uploads the provided File to the fileKey location.
  Future<void> uploadFile(File file, String fileKey) async {
    final MIME mt = await detectReader(file.reader);
    final Writer w = await newWriter(
      fileKey,
      WriterOptions(
        contentType: '$mt',
        metadata: <String, String>{
          // keep only the first 255 chars as a very rudimentary measure
          // to prevent the metadata to grow too big in size
          metadataOriginalName: cutBytes(file.originalName, 255),
        },
      ),
    );
    await w.readFrom(file.reader.open());
    await w.close();
  }

  /// UploadMultipart uploads the provided multipart file to the fileKey location.
  Future<void> uploadMultipart(RequestFile file, String fileKey) =>
      uploadFile(File(reader: MultipartReader(file), originalName: file.filename), fileKey);

  /// NewWriter returns a new blob.Writer instance allowing direct file
  /// create from a stream.
  ///
  /// If a file with the specified fileKey already exists, it will be replaced.
  ///
  /// NB! Make sure to call `close()` on the resulting writer after you are done working with it.
  ///
  /// Note: If you have a bytes slice, [File], or an uploaded file,
  /// you can check also the upload* related methods as they are more user-friendly.
  ///
  /// Example:
  ///
  ///	final Writer w = await fsys.newWriter('example/file/key');
  ///	await w.readFrom(stream);
  ///	await w.close();
  Future<Writer> newWriter(String fileKey, [WriterOptions? opts]) async {
    final Hook<NewWriterEvent>? hook = _onNewWriter;
    if (hook == null) return _bucket.newWriter(fileKey, opts);

    final NewWriterEvent event = NewWriterEvent(this, fileKey, opts);
    await hook.trigger(event, (NewWriterEvent e) async {
      e.writer = await e.filesystem._bucket.newWriter(e.fileKey, e.options);
    });
    return event.writer ?? (throw const MessageException('the new writer was not created'));
  }

  /// Delete deletes stored file at fileKey location.
  ///
  /// If the file doesn't exist throws [NotFoundException].
  Future<void> delete(String fileKey) async {
    final Hook<DeleteEvent>? hook = _onDelete;
    if (hook == null) return _bucket.delete(fileKey);
    await hook.trigger(
      DeleteEvent(this, fileKey),
      (DeleteEvent e) => e.filesystem._bucket.delete(e.fileKey),
    );
  }

  /// How many files DeletePrefix deletes at the same time.
  static const int _deleteConcurrency = 10;

  /// DeletePrefix deletes everything starting with the specified prefix.
  ///
  /// The prefix could be subpath (ex. "/a/b/") or filename prefix (ex. "/a/b/file_").
  Future<List<Object>> deletePrefix(String prefix) async {
    final List<Object> failed = <Object>[];
    if (prefix == '') {
      failed.add(const MessageException("prefix mustn't be empty"));
      return failed;
    }

    // treat the prefix as directory only if it ends with trailing slash
    final bool isPrefixDir = prefix.endsWith('/');
    final Set<String> dirs = <String>{if (isPrefixDir) prefix.replaceFirst(RegExp(r'/+$'), '')};

    // delete all files with the prefix
    // ---
    Future<void> remove(String key) async {
      try {
        await delete(key);
        final int slash = key.lastIndexOf('/');
        if (isPrefixDir && slash >= 0) dirs.add(key.substring(0, slash));
      } catch (e) {
        failed.add(e);
      }
    }

    try {
      final List<Future<void>> running = <Future<void>>[];
      await for (final ListObject obj in _bucket.list(ListOptions(prefix: prefix, keysOnly: true))) {
        running.add(remove(obj.key));
        if (running.length == _deleteConcurrency) {
          await Future.wait(running);
          running.clear();
        }
      }
      await Future.wait(running);
    } catch (e) {
      failed.add(e);
    }

    // try to delete the empty remaining dir objects
    // (this operation usually is optional and there is no need to strictly check the result)
    // ---
    // sort the child dirs first, aka. ["a/b/c", "a/b", "a"]
    final List<String> sorted = dirs.where((String d) => d != '').toList()
      ..sort((String a, String b) => '/'.allMatches(b).length - '/'.allMatches(a).length);
    for (final String d in sorted) {
      try {
        await delete(d);
      } catch (_) {
        // not empty
      }
    }
    return failed;
  }

  /// Checks if the provided dir prefix doesn't have any files.
  ///
  /// A trailing slash will be appended to a non-empty dir string argument
  /// to ensure that the checked prefix is a "directory".
  ///
  /// Returns "false" in case it has at least one file, otherwise - "true".
  Future<bool> isEmptyDir(String dirPrefix) async {
    if (dirPrefix != '' && !dirPrefix.endsWith('/')) dirPrefix += '/';
    try {
      return await _bucket.list(ListOptions(prefix: dirPrefix, pageSize: 1, keysOnly: true)).isEmpty;
    } on Exception {
      return false;
    }
  }

  static const Set<String> _inlineServeContentTypes = <String>{
    // image
    'image/png', 'image/jpg', 'image/jpeg', 'image/jxl', 'image/gif', 'image/webp', 'image/x-icon', 'image/bmp', //
    // video
    'video/webm', 'video/mp4', 'video/3gpp', 'video/quicktime', 'video/x-ms-wmv',
    // audio
    'audio/basic', 'audio/aiff', 'audio/mpeg', 'audio/midi', 'audio/mp3', 'audio/wave',
    'audio/wav', 'audio/x-wav', 'audio/x-mpeg', 'audio/x-m4a', 'audio/aac',
    // document
    'application/pdf', 'application/x-pdf',
  };

  /// manualExtensionContentTypes is a map of file extensions to content types.
  static const Map<String, String> _manualExtensionContentTypes = <String, String>{
    // https://github.com/whatwg/mimesniff/issues/7
    '.svg': 'image/svg+xml',
    // https://github.com/gabriel-vasile/mimetype/pull/113
    '.css': 'text/css',
    // https://ganigeorgiev.com/pocketbase/discussions/6597
    '.js': 'text/javascript',
    '.mjs': 'text/javascript',
    // https://ganigeorgiev.com/pocketbase/discussions/7467
    '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    '.pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  };

  /// forceAttachmentParam is the name of the request query parameter to
  /// force "Content-Disposition: attachment" header.
  static const String _forceAttachmentParam = 'download';

  /// Serve serves the file at fileKey location to an HTTP response.
  ///
  /// If the `download` query parameter is used the file will be always served for
  /// download no matter of its type (aka. with "Content-Disposition: attachment").
  ///
  /// Internally this method uses [serveContent] so Range requests,
  /// If-Match, If-Unmodified-Since, etc. headers are handled transparently.
  ///
  /// The bytes are read after this call, so [res] must be sent even when the filesystem
  /// is closed already.
  Future<void> serve(ResponseWriter res, DoxRequest req, String fileKey, String name) async {
    // an S3 file is asked for once, and only when its bytes are sent
    final Reader br = await _bucket.newReader(fileKey, lazy: isPartialRequest(req));

    final String realContentType = br.contentType();
    final bool inline = _inlineServeContentTypes.contains(realContentType) && !_forceAttachment(req.uri);
    // make an exception for specific content types and force a custom
    // content type to send in the response so that it can be loaded properly
    final int dot = fileKey.lastIndexOf('.');
    final String extContentType =
        (dot < 0 ? null : _manualExtensionContentTypes[fileKey.substring(dot)]) ?? realContentType;

    final ResponseHeader h = res.header();
    if (h.get('Content-Disposition') == '') {
      h.set('Content-Disposition', '${inline ? 'inline' : 'attachment'}; filename=${_filename(name)}');
    }
    h
      ..setIfEmpty('Content-Type', extContentType)
      ..setIfEmpty(
        'Content-Security-Policy',
        "default-src 'none'; media-src 'self'; style-src 'unsafe-inline'; sandbox",
      )
      // set a default cache-control header
      // (valid for 30 days but the cache is allowed to reuse the file for any requests
      // that are made in the last day while revalidating the res in the background)
      ..setIfEmpty('Cache-Control', 'max-age=2592000, stale-while-revalidate=86400');
    await serveContent(res, req, name, br.modTime(), br.size(), br.open);
  }

  /// Go sends the raw UTF-8 bytes of a name. Dart headers are ASCII, so other names get
  /// the standard `filename*` form too. (The names of record files are always ASCII.)
  static String _filename(String name) {
    final String quoted = goQuote(name);
    if (!quoted.contains(_notASCII)) return quoted;
    return "${quoted.replaceAll(_notASCII, '_')}; filename*=UTF-8''${Uri.encodeComponent(name)}";
  }

  static final RegExp _notASCII = RegExp('[^\x20-\x7E]');

  static bool _forceAttachment(Uri uri) {
    if (!uri.query.contains(_forceAttachmentParam)) return false;
    try {
      return parseBool(uri.queryParameters[_forceAttachmentParam] ?? '') ?? false;
    } on FormatException {
      return false;
    } on ArgumentError {
      return false;
    }
  }

  /// CreateThumb creates a new thumb image for the file at originalKey location.
  /// The new thumb file is stored at thumbKey location.
  ///
  /// thumbSize is in the format:
  /// - 0xH  (eg. 0x100)    - resize to H height preserving the aspect ratio
  /// - Wx0  (eg. 300x0)    - resize to W width preserving the aspect ratio
  /// - WxH  (eg. 300x100)  - resize and crop to WxH viewbox (from center)
  /// - WxHt (eg. 300x100t) - resize and crop to WxH viewbox (from top)
  /// - WxHb (eg. 300x100b) - resize and crop to WxH viewbox (from bottom)
  /// - WxHf (eg. 300x100f) - fit inside a WxH viewbox (without cropping)
  Future<void> createThumb(String originalKey, String thumbKey, String thumbSize) async {
    final RegExpMatch? size = thumbSizeRegex.firstMatch(thumbSize);
    if (size == null) throw const MessageException('thumb size must be in WxH, WxHt, WxHb or WxHf format');
    final int width = atoi(size[1]!) ?? 0, height = atoi(size[2]!) ?? 0;
    final String resizeType = size[3] ?? '';
    if (width == 0 && height == 0) {
      throw const MessageException('thumb width and height cannot be zero at the same time');
    }

    // fetch the original
    final Reader r = await getReader(originalKey);
    final String contentType = r.contentType();
    final String? path = _bucket.localPath(originalKey);
    final TransferableTypedData? bytes = path != null
        ? null
        : TransferableTypedData.fromList(<TypedData>[await r.readAll()]);
    await r.close();

    final Uint8List thumb = await _makeThumb(path, bytes, contentType, width, height, resizeType);
    final Writer w = await newWriter(thumbKey, WriterOptions(contentType: thumbContentType(contentType)));
    await w.readFrom(Stream<List<int>>.value(thumb));
    await w.close();
  }
}

/// Outside of [System], so that the closure takes nothing else to the worker.
Future<Uint8List> _makeThumb(
  String? path,
  TransferableTypedData? bytes,
  String contentType,
  int width,
  int height,
  String resizeType,
) async {
  final TransferableTypedData out = await Dox().compute(() {
    try {
      return TransferableTypedData.fromList(<TypedData>[
        makeThumb(
          path: path,
          bytes: bytes,
          contentType: contentType,
          width: width,
          height: height,
          resizeType: resizeType,
        ),
      ]);
    } on MessageException {
      rethrow;
    } catch (e) {
      // an extra precaution against broken images
      throw MessageException('failed to create the thumb: $e');
    }
  });
  return out.materialize().asUint8List();
}

final RegExp thumbSizeRegex = RegExp(r'^(\d+)x(\d+)(t|b|f)?$');
