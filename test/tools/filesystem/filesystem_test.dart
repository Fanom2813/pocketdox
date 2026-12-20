// Partial port of: tools/filesystem/filesystem_test.go (missing: CreateThumbWithMaxPixelsLimit scenarios with a limit)
//
// - Serve needs a live request, so its scenarios run in a route of the test app and read the response of the client.
// - Dart cannot change the process environment, so only the "default limit" scenario of
//   TestFilesystemCreateThumbWithMaxPixelsLimit (PB_THUMBS_MAX_SOURCE_PIXELS is read from Platform.environment) runs.
// - Go checks errors.Is(err, filesystem.ErrNotFound), here NotFoundException.
import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show RequestFile;
import 'package:dox_core/testing.dart' show TestResponse;
import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/tools/filesystem/blob/bucket.dart' show ClosedException;
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:test/test.dart';

import '../../support/api_scenario.dart';
import '../../support/filesystem_test_dir.dart';
import '../../support/test_app.dart';

typedef _Send =
    Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

typedef _Body = FutureOr<void> Function(io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls);

/// Creates the test dir and a local filesystem with the counting hooks, and removes them at the end.
void _fsTest(String name, _Body body) {
  test(name, () async {
    final io.Directory dir = await createTestDir();
    final filesystem.System fsys = filesystem.newLocal(dir.path);
    try {
      await body(dir, fsys, bindHooks(fsys));
    } finally {
      try {
        await fsys.close();
      } on ClosedException {
        // closed by the test itself
      }
      await dir.delete(recursive: true);
    }
  });
}

Future<String> _readString(filesystem.Reader r) async => utf8.decode(await r.readAll());

void main() {
  _fsTest('FilesystemExists', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    final Map<String, bool> scenarios = <String, bool>{
      'sub1.txt': false,
      'test/sub1.txt': true,
      'test/sub2.txt': true,
      'image.png': true,
    };

    for (final MapEntry<String, bool> s in scenarios.entries) {
      expect(await fsys.exists(s.key), s.value, reason: s.key);
    }

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 0});
  });

  _fsTest('FilesystemAttributes', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    final List<(String, bool, String)> scenarios = <(String, bool, String)>[
      ('sub1.txt', true, ''),
      ('test/sub1.txt', false, 'application/octet-stream'),
      ('test/sub2.txt', false, 'application/octet-stream'),
      ('image.png', false, 'image/png'),
    ];

    for (final (String file, bool expectError, String expectContentType) in scenarios) {
      Object? err;
      filesystem.Attributes? attr;
      try {
        attr = await fsys.attributes(file);
      } on Object catch (e) {
        err = e;
      }

      expect(err != null, expectError, reason: file);

      if (err != null) {
        expect(err, isA<filesystem.NotFoundException>(), reason: 'Expected ErrNotFound err, got $err');
      } else {
        expect(attr!.contentType, expectContentType, reason: file);
      }
    }

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 0});
  });

  _fsTest('FilesystemNewWriter', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    const String testKey = 'test_writer';

    final filesystem.WriterOptions opts = filesystem.WriterOptions(metadata: <String, String>{'test': 'abc'});

    final filesystem.Writer w = await fsys.newWriter(testKey, opts);

    const String expectedContent = 'test_content';

    await w.readFrom(Stream<List<int>>.value(utf8.encode(expectedContent)));
    await w.close();

    // verify that the file attributes and content were properly saved
    // ---------------------------------------------------------------
    final filesystem.Attributes attrs = await fsys.attributes(testKey);
    expect(attrs.metadata['test'], 'abc', reason: '${attrs.metadata}');

    final filesystem.Reader r = await fsys.getReader(testKey);
    expect(await _readString(r), expectedContent);
    await r.close();

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 1});
  });

  _fsTest('FilesystemDelete', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    await expectLater(fsys.delete('missing.txt'), throwsA(isA<filesystem.NotFoundException>()));

    await fsys.delete('image.png');

    checkHooks(hookCalls, <String, int>{'OnDelete': 2, 'OnNewWriter': 0});
  });

  _fsTest('FilesystemDeletePrefixWithoutTrailingSlash', (
    io.Directory dir,
    filesystem.System fsys,
    Map<String, int> hookCalls,
  ) async {
    expect(await fsys.deletePrefix(''), isNotEmpty);

    expect(await fsys.deletePrefix('missing'), isEmpty, reason: "Not existing prefix shouldn't error");

    expect(await fsys.deletePrefix('test'), isEmpty);

    // ensure that the test/* files are deleted
    expect(await fsys.exists('test/sub1.txt'), isFalse);
    expect(await fsys.exists('test/sub2.txt'), isFalse);

    // the test directory should remain since the prefix didn't have trailing slash
    expect(io.Directory(p.join(dir.path, 'test')).existsSync(), isTrue, reason: 'Expected the prefix dir to remain');

    checkHooks(hookCalls, <String, int>{'OnDelete': 2, 'OnNewWriter': 0});
  });

  _fsTest('FilesystemDeletePrefixWithTrailingSlash', (
    io.Directory dir,
    filesystem.System fsys,
    Map<String, int> hookCalls,
  ) async {
    expect(await fsys.deletePrefix('missing/'), isEmpty, reason: "Not existing prefix shouldn't error");

    expect(await fsys.deletePrefix('test/'), isEmpty);

    // ensure that the test/* files are deleted
    expect(await fsys.exists('test/sub1.txt'), isFalse);
    expect(await fsys.exists('test/sub2.txt'), isFalse);

    // the test directory should be also deleted since the prefix has trailing slash
    expect(io.Directory(p.join(dir.path, 'test')).existsSync(), isFalse, reason: 'Expected the prefix dir to be deleted');

    checkHooks(hookCalls, <String, int>{'OnDelete': 4, 'OnNewWriter': 0});
  });

  _fsTest('FilesystemIsEmptyDir', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    final List<(String, bool)> scenarios = <(String, bool)>[
      ('', false), // special case that shouldn't be suffixed with delimiter to search for any files within the bucket
      ('/', true),
      ('missing', true),
      ('missing/', true),
      ('test', false),
      ('test/', false),
      ('empty', true),
      ('empty/', true),
    ];

    for (final (String d, bool expected) in scenarios) {
      expect(await fsys.isEmptyDir(d), expected, reason: 'dir "$d"');
    }

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 0});
  });

  _fsTest('FilesystemUploadMultipart', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    // (the multipart file of a request is a RequestFile in Dart)
    final RequestFile fh = RequestFile(
      filename: 'test',
      filetype: 'application/octet-stream',
      length: 4,
      bytes: Uint8List.fromList(utf8.encode('demo')),
    );

    const String fileKey = 'newdir/newkey.txt';

    await fsys.uploadMultipart(fh, fileKey);

    expect(await fsys.exists(fileKey), isTrue, reason: 'Expected "$fileKey" to exist');

    final filesystem.Attributes attrs = await fsys.attributes(fileKey);
    expect(attrs.metadata['original-filename'], 'test');

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 1});
  });

  _fsTest('FilesystemUploadFile', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    const String fileKey = 'newdir/newkey.txt';

    final filesystem.File file = await filesystem.newFileFromPath(p.join(dir.path, 'image.svg'));

    file.originalName = 'test.txt';

    await fsys.uploadFile(file, fileKey);

    expect(await fsys.exists(fileKey), isTrue, reason: 'Expected "$fileKey" to exist');

    final filesystem.Attributes attrs = await fsys.attributes(fileKey);
    expect(attrs.metadata['original-filename'], file.originalName);

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 1});
  });

  _fsTest('FilesystemUpload', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    const String fileKey = 'newdir/newkey.txt';

    await fsys.upload(utf8.encode('demo'), fileKey);

    expect(await fsys.exists(fileKey), isTrue, reason: 'Expected $fileKey to exist');

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 1});
  });

  group('FilesystemServe', () {
    const String csp = "default-src 'none'; media-src 'self'; style-src 'unsafe-inline'; sandbox";
    const String cacheControl = 'max-age=2592000, stale-while-revalidate=86400';

    Map<String, String> expected(String disposition, String type, String length) => <String, String>{
      'Content-Disposition': disposition,
      'Content-Type': type,
      'Content-Length': length,
      'Content-Security-Policy': csp,
      'Cache-Control': cacheControl,
    };

    const String xlsx = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    const String docx = 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    const String pptx = 'application/vnd.openxmlformats-officedocument.presentationml.presentation';

    // path, name, query, headers, expectError, expectHeaders
    final List<(String, String, Map<String, String>, Map<String, String>, bool, Map<String, String>)> scenarios =
        <(String, String, Map<String, String>, Map<String, String>, bool, Map<String, String>)>[
          // missing
          ('missing.txt', 'test_name.txt', <String, String>{}, <String, String>{}, true, <String, String>{}),
          // existing regular file
          (
            'test/sub1.txt',
            'test_name.txt',
            <String, String>{},
            <String, String>{},
            false,
            expected('attachment; filename="test_name.txt"', 'application/octet-stream', '4'),
          ),
          // png inline
          (
            'image.png',
            'test_name.png',
            <String, String>{},
            <String, String>{},
            false,
            expected('inline; filename="test_name.png"', 'image/png', '78'),
          ),
          // png with forced attachment
          (
            'image.png',
            'test_name_download.png',
            <String, String>{'download': '1'},
            <String, String>{},
            false,
            expected('attachment; filename="test_name_download.png"', 'image/png', '78'),
          ),
          // svg exception
          (
            'image.svg',
            'test_name.abc',
            <String, String>{},
            <String, String>{},
            false,
            expected('attachment; filename="test_name.abc"', 'image/svg+xml', '0'),
          ),
          // css exception
          (
            'style.css',
            'test_name',
            <String, String>{},
            <String, String>{},
            false,
            expected('attachment; filename="test_name"', 'text/css', '0'),
          ),
          // js exception
          (
            'main.js',
            'test_name.abc',
            <String, String>{},
            <String, String>{},
            false,
            expected('attachment; filename="test_name.abc"', 'text/javascript', '0'),
          ),
          // mjs exception
          (
            'main.mjs',
            'test_name.abc',
            <String, String>{},
            <String, String>{},
            false,
            expected('attachment; filename="test_name.abc"', 'text/javascript', '0'),
          ),
          // xlsx exception
          (
            'dummy.xlsx',
            'test_name.abc',
            <String, String>{},
            <String, String>{},
            false,
            expected('attachment; filename="test_name.abc"', xlsx, '0'),
          ),
          // docx exception
          (
            'dummy.docx',
            'test_name.abc',
            <String, String>{},
            <String, String>{},
            false,
            expected('attachment; filename="test_name.abc"', docx, '0'),
          ),
          // pptx exception
          (
            'dummy.pptx',
            'test_name.abc',
            <String, String>{},
            <String, String>{},
            false,
            expected('attachment; filename="test_name.abc"', pptx, '0'),
          ),
          // custom header
          (
            'test/sub2.txt',
            'test_name.txt',
            <String, String>{},
            <String, String>{
              'Content-Disposition': '1',
              'Content-Type': '2',
              'Content-Length': '1',
              'Content-Security-Policy': '4',
              'Cache-Control': '5',
              'X-Custom': '6',
            },
            false,
            <String, String>{
              'Content-Disposition': '1',
              'Content-Type': '2',
              'Content-Length': '4', // overwriten by http.ServeContent
              'Content-Security-Policy': '4',
              'Cache-Control': '5',
              'X-Custom': '6',
            },
          ),
        ];

    // one app (and request server) for all scenarios, each scenario is a request with its own query
    late io.Directory dir;
    late filesystem.System fsys;
    late Map<String, int> hookCalls;
    Object? serveError;

    ApiScenario(
      name: 'all scenarios',
      beforeTestFunc: (TestApp app, ServeEvent e) async {
        dir = await createTestDir();
        fsys = filesystem.newLocal(dir.path);
        hookCalls = bindHooks(fsys);

        e.router.get('/serve', (RequestEvent e) async {
          final int i = int.parse(e.request.query['i'] as String);
          final (String path, String name, _, Map<String, String> headers, _, _) = scenarios[i];
          headers.forEach((String k, String v) => e.response.header().set(k, v));
          serveError = null;
          try {
            await fsys.serve(e.response, e.request, path, name);
          } on Object catch (err) {
            serveError = err;
            e.noContent(204);
          }
        });
      },
      sequenceFunc: (TestApp app, _Send send) async {
        try {
          for (int i = 0; i < scenarios.length; i++) {
            final (String path, String _, Map<String, String> query, Map<String, String> _, bool expectError, Map<String, String> expectHeaders) =
                scenarios[i];
            final String qs = Uri(queryParameters: <String, String>{'i': '$i', ...query}).query;
            final TestResponse res = await send('GET', '/serve?$qs');

            expect(serveError != null, expectError, reason: '$path ($serveError)');
            if (expectError) continue;

            expectHeaders.forEach((String hName, String hValue) {
              expect(res.headers[hName.toLowerCase()], hValue, reason: '$path header $hName');
            });
          }

          checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 0});
        } finally {
          await fsys.close();
          await dir.delete(recursive: true);
        }
      },
    ).test();
  });

  _fsTest('FilesystemGetReader', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    final List<(String, bool, String)> scenarios = <(String, bool, String)>[
      ('test/missing.txt', true, ''),
      ('test/sub1.txt', false, 'sub1'),
    ];

    for (final (String file, bool expectError, String expectedContent) in scenarios) {
      if (expectError) {
        await expectLater(fsys.getReader(file), throwsA(isA<filesystem.NotFoundException>()), reason: file);
        continue;
      }
      final filesystem.Reader f = await fsys.getReader(file);
      expect(await _readString(f), expectedContent, reason: file);
      await f.close();
    }

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 0});
  });

  _fsTest('FilesystemGetReuploadableFile', (
    io.Directory dir,
    filesystem.System fsys,
    Map<String, int> hookCalls,
  ) async {
    // missing.txt
    await expectLater(fsys.getReuploadableFile('missing.txt', false), throwsA(anything));

    Future<void> testReader(filesystem.File f, String expectedContent) async {
      final BytesBuilder out = BytesBuilder();
      await f.reader.open().forEach(out.add);
      expect(utf8.decode(out.takeBytes()), expectedContent);
    }

    // existing (preserve name)
    {
      final filesystem.File file = await fsys.getReuploadableFile('test/sub1.txt', true);

      expect(file.originalName, 'sub1.txt');
      expect(file.size, 4);
      expect(file.name, 'sub1.txt', reason: 'Expected name to be preserved');

      await testReader(file, 'sub1');
    }

    // existing (new random suffix name)
    {
      final filesystem.File file = await fsys.getReuploadableFile('test/sub1.txt', false);

      expect(file.originalName, 'sub1.txt');
      expect(file.size, 4);
      expect(file.name == 'sub1.txt' || file.name.length <= 'sub1.txt.png'.length, isFalse,
          reason: 'Expected name to have new random suffix, got ${file.name}');

      await testReader(file, 'sub1');
    }

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 0});
  });

  _fsTest('FilesystemCopy', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    const String src = 'image.png';
    const String dst = 'image.png_copy';

    // copy missing file
    await expectLater(fsys.copy(dst, src), throwsA(anything), reason: 'Expected to fail copying $dst to $src');

    // copy existing file
    await fsys.copy(src, dst);

    final filesystem.Reader f = await fsys.getReader(dst);
    expect(f.size(), 78);
    await f.close();

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 0});
  });

  _fsTest('FilesystemList', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    final List<(String, List<String>)> scenarios = <(String, List<String>)>[
      (
        '',
        <String>[
          'image.png',
          'image.jpg',
          'image.svg',
          'image.webp',
          'image_!@ special',
          'image_noext',
          'style.css',
          'main.js',
          'main.mjs',
          'dummy.xlsx',
          'dummy.docx',
          'dummy.pptx',
          'test/sub1.txt',
          'test/sub2.txt',
        ],
      ),
      ('test', <String>['test/sub1.txt', 'test/sub2.txt']),
      ('missing', <String>[]),
    ];

    for (final (String prefix, List<String> expected) in scenarios) {
      final List<filesystem.ListObject> objs = await fsys.list(prefix);

      expect(objs.map((filesystem.ListObject o) => o.key), unorderedEquals(expected), reason: 'prefix_$prefix');
    }

    checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 0});
  });

  group('FilesystemServeRange', () {
    late io.Directory dir;
    late filesystem.System fsys;
    late Map<String, int> hookCalls;

    void run(String range, FutureOr<void> Function(TestResponse res) check) => ApiScenario(
      name: 'range $range',
      beforeTestFunc: (TestApp app, ServeEvent e) async {
        dir = await createTestDir();
        fsys = filesystem.newLocal(dir.path);
        hookCalls = bindHooks(fsys);
        e.router.get('/serve', (RequestEvent e) => fsys.serve(e.response, e.request, 'image.png', 'image.png'));
      },
      sequenceFunc: (TestApp app, _Send send) async {
        try {
          await check(await send('GET', '/serve', headers: <String, String>{'range': range}));
          checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 0});
        } finally {
          await fsys.close();
          await dir.delete(recursive: true);
        }
      },
    ).test();

    // (ApiScenario.test registers the test, so the checks are given as closures)
    run('bytes=0-20', (TestResponse res) {
      expect(res.status, 206);

      expect(res.headers['content-range'], 'bytes 0-20/78');

      expect(res.headers['content-length'], '21');
    });

    run('bytes=0-20, 25-30', (TestResponse res) {
      expect(res.status, 206);

      expect(res.headers['content-type'], startsWith('multipart/byteranges; boundary='));
    });
  });

  group('FilesystemCreateThumb', () {
    final List<(String, String, String, String)> scenarios = <(String, String, String, String)>[
      // missing
      ('missing.txt', 'thumb_test_missing', '100x100', ''),
      // non-image existing file
      ('test/sub1.txt', 'thumb_test_sub1', '100x100', ''),
      // existing image file with existing thumb path = should fail
      ('image.png', 'test', '100x100', ''),
      // existing image file with invalid thumb size
      ('image.png', 'thumb0', 'invalid', ''),
      // existing image file with 0xH thumb size
      ('image.png', 'thumb_0xH', '0x100', 'image/png'),
      // existing image file with Wx0 thumb size
      ('image.png', 'thumb_Wx0', '100x0', 'image/png'),
      // existing image file with WxH thumb size
      ('image.png', 'thumb_WxH', '100x100', 'image/png'),
      // existing image file with WxHt thumb size
      ('image.png', 'thumb_WxHt', '100x100t', 'image/png'),
      // existing image file with WxHb thumb size
      ('image.png', 'thumb_WxHb', '100x100b', 'image/png'),
      // existing image file with WxHf thumb size
      ('image.png', 'thumb_WxHf', '100x100f', 'image/png'),
      // jpg
      ('image.jpg', 'thumb.jpg', '100x100', 'image/jpeg'),
      // webp (should produce png)
      ('image.webp', 'thumb.webp', '100x100', 'image/png'),
      // without extension (should extract the mimetype from its stored ContentType)
      ('image_noext', 'image_noext.jpeg', '100x100', 'image/jpeg'),
    ];

    for (final (String file, String thumb, String size, String expectedMimeType) in scenarios) {
      _fsTest('${file}_${thumb}_$size', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
        final bool expectErr = expectedMimeType == '';

        Object? err;
        try {
          await fsys.createThumb(file, thumb, size);
        } on Object catch (e) {
          err = e;
        }

        expect(err != null, expectErr, reason: 'Expected hasErr to be $expectErr, got $err');

        if (err != null) return;

        final filesystem.Reader f = await fsys.getReader(thumb);
        final String attrsMimeType = f.contentType();

        final String fileMimeType = '${filesystem.detect(await f.readAll())}';
        await f.close();

        expect(fileMimeType, expectedMimeType, reason: 'thumb file $thumb');
        expect(attrsMimeType, expectedMimeType, reason: 'thumb attrs $thumb');

        checkHooks(hookCalls, <String, int>{'OnDelete': 0, 'OnNewWriter': 1});
      });
    }
  });

  _fsTest('FilesystemCreateThumbWithMaxPixelsLimit (default limit)', (
    io.Directory dir,
    filesystem.System fsys,
    Map<String, int> hookCalls,
  ) async {
    await fsys.createThumb('image.png', 'thumb_WxH', '100x100');
  });

  _fsTest('FilesystemClose', (io.Directory dir, filesystem.System fsys, Map<String, int> hookCalls) async {
    expect(fsys.onDelete().length(), 1, reason: 'Expected 1 OnDelete listener');
    expect(fsys.onNewWriter().length(), 1, reason: 'Expected 1 OnNewWriter listener');

    await fsys.close();

    expect(fsys.onDelete().length(), 0, reason: 'Expected 0 OnDelete listeners after close');
    expect(fsys.onNewWriter().length(), 0, reason: 'Expected 0 OnNewWriter listeners after close');
  });
}
