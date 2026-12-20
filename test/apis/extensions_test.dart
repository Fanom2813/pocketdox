// Ported from: apis/extensions_test.go

import 'dart:io';

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:path/path.dart' as p;
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/app/services/static_files.service.dart';
import 'package:pocketdox/src/ui/ui.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

/// createTestExtensions mirrors the Go fstest.MapFS based helper: the UIExtension of this
/// port takes a directory, so the files are written in [root].
List<UIExtension> createTestExtensions(Directory root) {
  void write(String ext, Map<String, String> files) {
    final Directory dir = Directory(p.join(root.path, ext))..createSync(recursive: true);
    files.forEach((String name, String data) => File(p.join(dir.path, name)).writeAsStringSync(data));
  }

  write('ext1', <String, String>{'main.js': 'ext1_main', 'test.txt': 'ext1_txt'});
  write('ext2', <String, String>{'test.txt': 'ext2_txt'});
  write('ext3 with spaces', <String, String>{'main.js': 'ext3_main', 'test.txt': 'ext3_txt'});

  return <UIExtension>[
    UIExtension('ext1', p.join(root.path, 'ext1')),
    UIExtension('ext2', p.join(root.path, 'ext2')),
    UIExtension('ext3 with spaces', p.join(root.path, 'ext3 with spaces')),
  ];
}

void main() {
  final Directory extensionsRoot = Directory.systemTemp.createTempSync('pocketdox_ext_');
  tearDownAll(() => extensionsRoot.deleteSync(recursive: true));

  Future<TestApp> testAppFactory() async {
    final TestApp app = await newTestApp();

    app.onServe().bindFunc((ServeEvent e) async {
      e.uiExtensions = createTestExtensions(extensionsRoot);
      return e.next();
    });

    return app;
  }

  group('UIExtensions_Mainjs', () {
    StaticFiles? oldDashboard;
    tearDown(() => dashboard = oldDashboard);

    Future<void> successAfterTestFunc(TestApp app, TestResponse res) async {
      const String expected = 'text/javascript';
      final String ct = res.headers['content-type'] ?? '';
      if (ct != expected) {
        fail('Expected response Content-Type $expected, got $ct');
      }
    }

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'disabled UI',
        method: 'GET',
        url: '/_/extensions.js',
        testAppFactory: () async {
          final TestApp app = await newTestApp();

          // simulate no_ui tag (needs to be cleared before the router is initialized)
          oldDashboard = dashboard;
          dashboard = null;

          return app;
        },
        afterTestFunc: (TestApp app, TestResponse res) async {
          dashboard = oldDashboard;
        },
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'no extensions',
        method: 'GET',
        url: '/_/extensions.js',
        afterTestFunc: successAfterTestFunc,
        expectedStatus: 200,
        expectedContent: <String>[],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with extensions',
        method: 'GET',
        url: '/_/extensions.js',
        testAppFactory: testAppFactory,
        afterTestFunc: successAfterTestFunc,
        expectedStatus: 200,
        expectedContent: <String>['await (async function(){ext1_main})();await (async function(){ext3_main})();'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('UIExtensions_Files', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'no extensions',
        method: 'GET',
        url: '/_/extensions/ext1/test.txt',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with missing extension file',
        method: 'GET',
        url: '/_/extensions/ext1/missing',
        testAppFactory: testAppFactory,
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with existing extension file (ext1)',
        method: 'GET',
        url: '/_/extensions/ext1/test.txt',
        testAppFactory: testAppFactory,
        expectedStatus: 200,
        expectedContent: <String>['ext1_txt'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'with existing extension file (extension name escape)',
        method: 'GET',
        url: '/_/extensions/ext3%20with%20spaces/test.txt',
        testAppFactory: testAppFactory,
        expectedStatus: 200,
        expectedContent: <String>['ext3_txt'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
