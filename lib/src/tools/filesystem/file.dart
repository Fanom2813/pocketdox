// Ported from: tools/filesystem/file.go
//
// Go opens a ReadSeekCloser. Here a FileReader gives a new stream per open() call.
import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show RequestFile;
import 'package:path/path.dart' as p;

import '../errors.dart';
import '../http_client.dart';
import '../inflector/inflector.dart';
import '../security/random.dart';
import 'mimetype.dart';

/// FileReader defines an interface for a file resource reader.
abstract interface class FileReader {
  /// The bytes from [start] (inclusive) to [end] (exclusive, or to the end).
  Stream<List<int>> open([int start = 0, int? end]);

  /// The first bytes when they are in memory already, otherwise null.
  List<int>? get head;
}

/// File defines a single file resource.
///
/// The file could be from a local path, multipart/form-data header, etc.
class File {
  File({FileReader? reader, this.name = '', this.originalName = '', this.size = 0})
    : reader = reader ?? BytesReader(Uint8List(0));

  FileReader reader;
  String name;
  String originalName;
  int size;

  /// AsMap returns a value suitable to be used in an API rule expression.
  Map<String, Object?> asMap() => <String, Object?>{'name': name, 'originalName': originalName, 'size': size};

  Map<String, Object?> toJson() => asMap();
}

/// NewFileFromPath creates a new File instance from the provided local file path.
Future<File> newFileFromPath(String path) async {
  final io.File f = io.File(path);
  final PathReader reader = PathReader(path);
  final String original = p.basename(path);
  return File(
    reader: reader,
    size: await f.length(),
    originalName: original,
    name: await normalizeName(reader, original),
  );
}

/// NewFileFromBytes creates a new File instance from the provided byte slice.
File newFileFromBytes(List<int> b, String name) {
  if (b.isEmpty) throw const MessageException('cannot create an empty file');
  final BytesReader reader = BytesReader(b);
  return File(reader: reader, size: b.length, originalName: name, name: _normalizeName(name, reader.head));
}

/// NewFileFromMultipart creates a new File from the provided multipart file.
File newFileFromMultipart(RequestFile file) => File(
  reader: MultipartReader(file),
  size: file.length,
  originalName: file.filename,
  name: _normalizeName(file.filename, file.head),
);

/// NewFileFromURL creates a new File from the provided url by
/// downloading the resource and load it as BytesReader.
///
/// Example:
///
///	final File file = await newFileFromURL('https://example.com/image.png', timeout: const Duration(seconds: 30));
Future<File> newFileFromURL(String url, {Duration? timeout}) async {
  Future<File> download() async {
    final Response res = await defaultClient.send(Request('GET', Uri.parse(url)));
    if (res.statusCode < 200 || res.statusCode > 399) {
      await res.close();
      throw MessageException('failed to download url $url (${res.statusCode})');
    }
    return newFileFromBytes(await res.bytes(), p.posix.basename(url));
  }

  return timeout == null ? download() : download().timeout(timeout);
}

// -------------------------------------------------------------------

/// MultipartReader defines a FileReader from an uploaded file.
class MultipartReader implements FileReader {
  MultipartReader(this.header);

  final RequestFile header;

  @override
  List<int> get head => header.head;

  @override
  Stream<List<int>> open([int start = 0, int? end]) {
    final io.File? file = header.file;
    if (file != null) return file.openRead(start, end);
    return header.stream().map(
      (List<int> b) => start == 0 && end == null ? b : b.sublist(start, end),
    );
  }
}

/// PathReader defines a FileReader from a local file path.
class PathReader implements FileReader {
  PathReader(this.path);

  final String path;

  @override
  List<int>? get head => null;

  @override
  Stream<List<int>> open([int start = 0, int? end]) => io.File(path).openRead(start, end);
}

/// BytesReader defines a FileReader from bytes content.
class BytesReader implements FileReader {
  BytesReader(this.bytes);

  final List<int> bytes;

  @override
  List<int> get head => bytes;

  @override
  Stream<List<int>> open([int start = 0, int? end]) =>
      Stream<List<int>>.value(start == 0 && end == null ? bytes : bytes.sublist(start, end));
}

/// OpenFuncAsReader defines a FileReader from a bare open function.
class OpenFuncAsReader implements FileReader {
  OpenFuncAsReader(this._open);

  final Stream<List<int>> Function(int start, int? end) _open;

  @override
  List<int>? get head => null;

  @override
  Stream<List<int>> open([int start = 0, int? end]) => _open(start, end);
}

// -------------------------------------------------------------------

/// Detects the type of a file from its first bytes.
FutureOr<MIME> detectReader(FileReader reader) {
  final List<int>? head = reader.head;
  return head != null ? detect(head) : _readHead(reader).then(detect);
}

Future<Uint8List> _readHead(FileReader reader) async {
  final BytesBuilder out = BytesBuilder(copy: false);
  await reader.open(0, readLimit).forEach(out.add);
  return out.takeBytes();
}

final RegExp _extInvalidChars = RegExp(r'[^\w.*\-+=#]+');

const String _randomAlphabet = 'abcdefghijklmnopqrstuvwxyz0123456789';

/// The name that a file is stored with: a cleaned [name] with a random part. It is a
/// Future only when the content must be read to find a missing extension.
FutureOr<String> normalizeName(FileReader reader, String name) {
  final List<int>? head = reader.head;
  if (head != null || _cleanExt(_cutName(name)) != '.') return _normalizeName(name, head);
  return _readHead(reader).then<String>(
    (Uint8List head) => _normalizeName(name, head),
    onError: (Object _) => _normalizeName(name, null),
  );
}

/// cut the name even if it is not multibyte safe to avoid operating on too large strings
String _cutName(String name) {
  if (name.length <= 100) return name;
  final Uint8List b = utf8.encode(name);
  return b.length <= 300 ? name : utf8.decode(Uint8List.sublistView(b, b.length - 300), allowMalformed: true);
}

String _cleanExt(String name) => '.${_trimDots(extractExtension(name).replaceAll(_extInvalidChars, ''))}';

String _normalizeName(String name, List<int>? head) {
  name = _cutName(name);

  // extension
  String ext = _cleanExt(name);
  // try to detect the extension from the file content
  if (ext == '.') ext = head == null ? '' : detect(head).extension();
  // keep only the last 20 characters (it is multibyte safe after the regex replace)
  if (ext.length > 20) ext = '.${_trimDots(ext.substring(ext.length - 20))}';

  // name
  //
  // note: leading dot is trimmed to prevent various subtle issues with files
  // sync programs as they sometimes have special handling for "invisible" files
  String clean = snakecase(_trimDots(name.substring(0, name.length - extractExtension(name).length)));
  if (clean.length < 3) {
    // the name is too short so we concatenate an additional random part
    clean += randomStringWithAlphabet(10, _randomAlphabet);
  } else {
    clean = _cutASCII(clean, 100);
  }
  // ensure that there is always a random part
  return '${clean}_${randomStringWithAlphabet(10, _randomAlphabet)}$ext';
}

String _cutASCII(String s, int max) => s.length > max ? s.substring(0, max) : s;

String _trimDots(String s) => s.replaceAll(RegExp(r'^\.+|\.+$'), '');

/// extractExtension extracts the extension (with leading dot) from name.
///
/// This differ from filepath.Ext() by supporting double extensions (eg. ".tar.gz").
///
/// Returns an empty string if no match is found.
///
/// Example:
///	extractExtension("test.txt")      // .txt
///	extractExtension("test.tar.gz")   // .tar.gz
///	extractExtension("test.a.tar.gz") // .tar.gz
String extractExtension(String name) {
  final int primaryDot = name.lastIndexOf('.');
  if (primaryDot < 0) return '';
  // look for secondary extension
  final int secondaryDot = primaryDot == 0 ? -1 : name.lastIndexOf('.', primaryDot - 1);
  return name.substring(secondaryDot >= 0 ? secondaryDot : primaryDot);
}
