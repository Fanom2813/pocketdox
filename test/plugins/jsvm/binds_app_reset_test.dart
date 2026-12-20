// Ported from: plugins/jsvm/binds_app_reset_test.go
import 'package:dox_core/testing.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:test/test.dart';

import '../../support/api_scenario.dart';
import '../../support/test_app.dart';
import 'support.dart';

void main() {
  test('HooksAppReset', () async {
    final JsApp js = await testJsApp(
      files: <String, String>{
        'pb_hooks/main.pb.js': r'''
          onRecordCreate((e) => {
            e.next()

            $app = 123; // overwrite
          })
        ''',
      },
    );

    // insert a dummy record to trigger the JS hook
    await js.app.save(Record(js.app.findCollectionByNameOrId('demo2'))..set('title', 'test'));

    expect(await js.run(r'$app'), same(js.app));
  });

  late JsApp js;
  ApiScenario(
    name: 'RouterHandlerAppReset',
    method: 'GET',
    url: '/test',
    testAppFactory: () async {
      js = await testJsApp(
        files: <String, String>{
          'pb_hooks/main.pb.js': r'''
            routerAdd("GET", "/test", (e) => {
              $app = 123; // overwrite

              return e.string(200, "test")
            })
          ''',
        },
      );
      return js.app;
    },
    disableTestAppCleanup: true,
    expectedStatus: 200,
    expectedContent: <String>['test'],
    afterTestFunc: (TestApp app, TestResponse _) async => expect(await js.run(r'$app'), same(js.app)),
  ).test();
}
