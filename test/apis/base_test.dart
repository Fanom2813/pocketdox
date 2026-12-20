// Partial port of: apis/base_test.go (missing: TestWrapStdHandler, TestWrapStdMiddleware, TestMustSubFS)
//
// - WrapStdHandler, WrapStdMiddleware and MustSubFS wrap Go net/http and io/fs types (see apis/base.dart).
// - TestStatic builds a RequestEvent with the path value set by hand. Dart events need a live request, so each
//   scenario is a request to a probe route that overwrites the "path" value (like req.SetPathValue) and runs the
//   Static handler; the status code and the body are read from the response of the client. The URL path of the
//   request is "/probe/" + path, so the redirect rules see the same trailing slash as the Go scenario. The
//   directory traversal paths are sent as "/probe/x", because HTTP clients clean the dot segments of a URL.
import 'dart:io';

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:path/path.dart' as p;
import 'package:pocketdox/app/services/static_files.service.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

typedef _Send =
    Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

// note: make sure to delete the dir after you are done working with the created test dir.
Future<Directory> _createTestDir() async {
  final Directory dir = await Directory.systemTemp.createTemp('test_dir');

  Future<void> write(String name, String content) async {
    final File f = File(p.join(dir.path, name));
    await f.parent.create(recursive: true);
    await f.writeAsString(content);
  }

  await write('index.html', 'root index.html');
  await write('testroot', 'root test');
  await write('sub/index.html', 'sub index.html');
  await write('sub/test', 'sub test');
  await write('sub/sub2/index.html', 'sub2 index.html');
  await write('sub/sub2/test', 'sub2 test');

  return dir;
}

class _Static {
  _Static(this.path, this.indexFallback, this.expectedStatus, this.expectBody, this.expectError);

  final String path;
  final bool indexFallback;
  final int expectedStatus;
  final String expectBody;
  final bool expectError;
}

void main() {
  final List<_Static> scenarios = <_Static>[
    _Static('', false, 200, 'sub index.html', false),
    _Static('missing/a/b/c', false, 404, '', true),
    _Static('missing/a/b/c', true, 200, 'sub index.html', false),
    _Static('testroot', false, 404, '', true), // parent directory file
    _Static('test', false, 200, 'sub test', false),
    _Static('sub2', false, 301, '', false),
    _Static('sub2/', false, 200, 'sub2 index.html', false),
    _Static('sub2/test', false, 200, 'sub2 test', false),
    _Static('sub2/test/', false, 301, '', false),
  ];

  // extra directory traversal checks
  const List<String> dtp = <String>[
    '/../',
    r'\../',
    '../',
    '../../',
    r'..\',
    r'..\..\',
    r'../..\',
    r'..\..//',
    '%2e%2e%2f',
    '%2e%2e%2f%2e%2e%2f',
    '%2e%2e/',
    '%2e%2e/%2e%2e/',
    '..%2f',
    '..%2f..%2f',
    '%2e%2e%5c',
    '%2e%2e%5c%2e%2e%5c',
    r'%2e%2e\',
    r'%2e%2e\%2e%2e\',
    '..%5c',
    '..%5c..%5c',
    '%252e%252e%255c',
    '%252e%252e%255c%252e%252e%255c',
    '..%255c',
    '..%255c..%255c',
  ];
  final int traversalFrom = scenarios.length;
  for (final String path in dtp) {
    scenarios.addAll(<_Static>[
      _Static('${path}testroot', false, 404, '', true),
      _Static('${path}testroot', true, 200, 'sub index.html', false),
    ]);
  }

  late Directory dir;

  ApiScenario(
    name: 'Static',
    beforeTestFunc: (TestApp app, ServeEvent e) async {
      dir = await _createTestDir();

      e.router.get('/probe/{rest...}', (RequestEvent e) {
        final _Static s = scenarios[int.parse(e.request.query['i'] as String)];

        // req.SetPathValue(apis.StaticWildcardParam, s.path)
        e.state.pathValues = <String, dynamic>{staticWildcardParam: s.path};

        return static(p.join(dir.path, 'sub'), indexFallback: s.indexFallback)(e);
      });
    },
    sequenceFunc: (TestApp app, _Send send) async {
      try {
        for (int i = 0; i < scenarios.length; i++) {
          final _Static s = scenarios[i];

          final String urlPath = i < traversalFrom ? s.path : 'x';
          final TestResponse res = await send('GET', '/probe/$urlPath?i=$i');

          final String name = '${i}_${s.path}_${s.indexFallback}';

          expect(res.status, s.expectedStatus, reason: name);

          if (!s.expectError) {
            expect(res.body, s.expectBody, reason: name);
          }
        }
      } finally {
        await dir.delete(recursive: true);
      }
    },
  ).test();
}
