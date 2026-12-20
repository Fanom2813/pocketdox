// Ported from: tests/request.go
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// MultipartWriter is the tiny counterpart of Go's `*multipart.Writer`
/// (only what the tests need).
class MultipartWriter {
  MultipartWriter(this.boundary);

  final String boundary;

  /// formDataContentType returns the Content-Type for an HTTP
  /// multipart/form-data with this Writer's Boundary.
  String formDataContentType() => 'multipart/form-data; boundary=$boundary';
}

/// mockMultipartData creates a mocked multipart/form-data payload.
///
/// Example
///
/// ```dart
/// final (data, mp) = mockMultipartData(<String, String>{'title': 'new'}, <String>['file1', 'file2']);
/// ```
(Uint8List, MultipartWriter) mockMultipartData(Map<String, String> data, [List<String> fileFields = const <String>[]]) {
  const String boundary = 'pocketdoxtestboundary0123456789abcdef';
  final BytesBuilder body = BytesBuilder();
  final MultipartWriter mp = MultipartWriter(boundary);

  // write data fields
  data.forEach((String k, String v) {
    body.add(utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="$k"\r\n\r\n$v\r\n'));
  });

  // write file fields (the stub uploaded file content is "test")
  for (final String fileField in fileFields) {
    body.add(utf8.encode(
      '--$boundary\r\nContent-Disposition: form-data; name="$fileField"; filename="tmpfile-${fileField.hashCode.abs()}.txt"\r\n'
      'Content-Type: application/octet-stream\r\n\r\ntest\r\n',
    ));
  }

  body.add(utf8.encode('--$boundary--\r\n'));
  return (body.toBytes(), mp);
}

/// errOf runs [fn] and returns the error it throws (or null), the counterpart of a Go
/// `err` return value in the ported tests.
Future<Object?> errOf(FutureOr<void> Function() fn) async {
  try {
    await fn();
    return null;
  } on Object catch (e) {
    return e;
  }
}

/// readDir is the counterpart of Go's `os.ReadDir` (a missing directory gives an empty list,
/// the tests ignore the error).
List<FileSystemEntity> readDir(String path) {
  final Directory dir = Directory(path);
  return dir.existsSync() ? dir.listSync() : <FileSystemEntity>[];
}

/// mockZipUpload builds a multipart/form-data body with a single "file" part ("test")
/// holding an empty zip archive (what Go's `zip.NewWriter(buf).Close()` produces: just the
/// 22 bytes end-of-central-directory record).
(Uint8List, MultipartWriter) mockZipUpload() {
  const String boundary = 'pocketdoxzipboundary0123456789abcdef';
  final Uint8List emptyZip = Uint8List.fromList(<int>[0x50, 0x4b, 0x05, 0x06, ...List<int>.filled(18, 0)]);
  final BytesBuilder body = BytesBuilder()
    ..add(utf8.encode('--$boundary\r\nContent-Disposition: form-data; name="file"; filename="test"\r\n'
        'Content-Type: application/octet-stream\r\n\r\n'))
    ..add(emptyZip)
    ..add(utf8.encode('\r\n--$boundary--\r\n'));
  return (body.toBytes(), MultipartWriter(boundary));
}
