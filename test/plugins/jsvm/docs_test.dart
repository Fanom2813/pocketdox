// Dart only: the examples of the documentation have to work.
import 'dart:convert';
import 'dart:io';

import 'package:dox_core/testing.dart';
import 'package:test/test.dart';

import '../../support/api_scenario.dart';
import '../../support/test_app.dart';
import 'support.dart';

typedef Send = Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

void main() {
  late JsApp js;
  ApiScenario(
    name: 'the JavaScript examples of the docs',
    testAppFactory: () async {
      int n = 0;
      js = await testJsApp(
        files: <String, String>{
          for (final String file in <String>['README.md', 'docs/hooks.md', 'docs/websockets.md'])
            for (final RegExpMatch m in RegExp(r'^```js\n(.*?)^```', multiLine: true, dotAll: true)
                .allMatches(File(file).readAsStringSync()))
              'pb_hooks/example${++n}.pb.js': m[1]!,
        },
      );
      expect(n, greaterThan(5));
      return js.app;
    },
    disableTestAppCleanup: true,
    sequenceFunc: (TestApp app, Send send) async {
      expect((await send('GET', '/hello/you')).body, contains('Hello you'));
      expect((await send('GET', '/greet/you')).body, 'Hi you');
      expect(await js.run(r'$app.store().get("greetings")'), 1);
      expect((jsonDecode((await send('GET', '/count')).body) as Map<String, Object?>)['n'], greaterThan(0));
      expect((await send('GET', '/ws/lobby')).status, 426);
      expect((await send('GET', '/ws/me?token=nope')).status, 401);
    },
  ).test();
}
