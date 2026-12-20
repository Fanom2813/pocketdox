// Partial port of: tools/filesystem/file_test.go (missing: the cancelled context scenario of NewFileFromURL)
//
// - Go builds the multipart file with the request parser (tests.MockMultipartData); a RequestFile of dox_core
//   is created directly here (the filename keeps the "tmpfile-xxx.txt" shape of the Go mock).
// - Dart futures have no context, so the "cancelled context" scenario of TestNewFileFromURLTimeout does not exist.
// - Go checks the reader type with a type assertion, here with isA.
import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show RequestFile;
import 'package:path/path.dart' as p;
import 'package:pocketdox/src/tools/filesystem/file.dart';
import 'package:test/test.dart';

import '../../support/filesystem_test_dir.dart';

void main() {
  test('FileAsMap', () {
    final File file = newFileFromBytes(utf8.encode('test'), 'test123.txt');

    final Map<String, Object?> result = file.asMap();

    expect(result.length, 3);
    expect(result['size'], 4);
    expect(result['name'], isA<String>().having((String s) => s.startsWith('test123'), 'prefix test123', isTrue));
    expect(result['originalName'], 'test123.txt');
  });

  test('NewFileFromPath', () async {
    final io.Directory testDir = await createTestDir();
    addTearDown(() => testDir.delete(recursive: true));

    // missing file
    await expectLater(newFileFromPath('missing'), throwsA(anything));

    // existing file
    const String originalName = 'image_!@ special';
    final RegExp normalizedNamePattern = RegExp('${RegExp.escape('image_special_')}\\w{10}${RegExp.escape('.png')}');
    final File f = await newFileFromPath(p.join(testDir.path, originalName));
    expect(f.originalName, originalName);
    expect(normalizedNamePattern.hasMatch(f.name), isTrue, reason: f.name);
    expect(f.size, 78);
    expect(f.reader, isA<PathReader>());
  });

  test('NewFileFromBytes', () {
    // zero bytes
    expect(() => newFileFromBytes(<int>[], 'photo.jpg'), throwsA(anything));

    const String originalName = 'image_!@ special';
    final RegExp normalizedNamePattern = RegExp('${RegExp.escape('image_special_')}\\w{10}${RegExp.escape('.txt')}');
    final File f = newFileFromBytes(utf8.encode('text\n'), originalName);
    expect(f.size, 5);
    expect(f.originalName, originalName);
    expect(normalizedNamePattern.hasMatch(f.name), isTrue, reason: f.name);
  });

  test('NewFileFromMultipart', () {
    final RequestFile mh = RequestFile(
      filename: 'tmpfile-123abc.txt',
      filetype: 'application/octet-stream',
      length: 4,
      bytes: Uint8List.fromList(utf8.encode('test')),
    );

    final File f = newFileFromMultipart(mh);

    final RegExp originalNamePattern = RegExp('${RegExp.escape('tmpfile-')}\\w+${RegExp.escape('.txt')}');
    expect(originalNamePattern.hasMatch(f.originalName), isTrue, reason: f.originalName);

    final RegExp normalizedNamePattern = RegExp('${RegExp.escape('tmpfile_')}\\w+\\_\\w{10}${RegExp.escape('.txt')}');
    expect(normalizedNamePattern.hasMatch(f.name), isTrue, reason: f.name);

    expect(f.size, 4);

    expect(f.reader, isA<MultipartReader>());
  });

  test('NewFileFromURLTimeout', () async {
    final io.HttpServer srv = await io.HttpServer.bind(io.InternetAddress.loopbackIPv4, 0);
    addTearDown(() => srv.close(force: true));
    srv.listen((io.HttpRequest r) async {
      if (r.uri.path == '/error') r.response.statusCode = 500;
      r.response.write('test');
      await r.response.close();
    });
    final String url = 'http://127.0.0.1:${srv.port}';

    // error response
    await expectLater(newFileFromURL('$url/error'), throwsA(anything), reason: '[error_status]');

    // valid response
    const String originalName = 'image_!@ special';
    final RegExp normalizedNamePattern = RegExp('${RegExp.escape('image_special_')}\\w{10}${RegExp.escape('.txt')}');

    final File f = await newFileFromURL('$url/$originalName');

    // check the created file fields
    expect(f.originalName, originalName);
    expect(normalizedNamePattern.hasMatch(f.name), isTrue, reason: f.name);
    expect(f.size, 4);
    expect(f.reader, isA<BytesReader>());
  });

  group('FileNameNormalizations', () {
    final List<(String, String)> scenarios = <(String, String)>[
      ('', r'^\w{10}_\w{10}\.txt$'),
      ('.png', r'^\w{10}_\w{10}\.png$'),
      ('.tar.gz', r'^\w{10}_\w{10}\.tar\.gz$'),
      ('a.tar.gz', r'^a\w{10}_\w{10}\.tar\.gz$'),
      ('....abc', r'^\w{10}_\w{10}\.abc$'),
      ('a.b.c.?.?.?.2', r'^a_b_c_\w{10}\.2$'),
      ('a.b.c.d.tar.gz', r'^a_b_c_d_\w{10}\.tar\.gz$'),
      ('abcd', r'^abcd_\w{10}\.txt$'),
      ('.abcd.123.', r'^abcd_\w{10}\.123$'),
      ('a  b! c d  . 456', r'^a_b_c_d_\w{10}\.456$'), // normalize spaces
      ('${'a' * 101}.${'b' * 21}', r'^a{100}_\w{10}\.b{20}$'), // name and extension length cut
      ('abc${'d' * 290}.${'b' * 9}', r'^d{100}_\w{10}\.b{9}$'), // initial total length cut
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (String name, String pattern) = scenarios[i];
      test('${i}_$name', () {
        final File f = newFileFromBytes(utf8.encode('abc'), name);
        expect(RegExp(pattern).hasMatch(f.name), isTrue, reason: 'Expected Name to match $pattern, got ${f.name}');
      });
    }
  });
}
