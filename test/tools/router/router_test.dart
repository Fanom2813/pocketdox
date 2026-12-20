// Ported from: tools/router/router_test.go
//
// Go builds a mux with Router.BuildMux and calls it with httptest. Here the routes are registered in the
// router of the test app (the ServeEvent router of ApiScenario) and called through the HTTP stack of Dox.
//   - the event cleanup func of Go (the ":cleanup" calls) has no Dart counterpart, so it is left out of the
//     expected calls.
//   - the app router has its own root middlewares, which do not touch the calls recorded here.
import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:test/test.dart';

import '../../support/api_scenario.dart';
import '../../support/test_app.dart';

typedef _Send =
    Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

void main() {
  String calls = '';

  ApiScenario(
    name: 'Router',
    beforeTestFunc: (TestApp app, ServeEvent e) {
      final Router<RequestEvent> r = e.router;

      r.bindFunc((RequestEvent e) async {
        calls += 'root_m:';

        try {
          await e.next();
        } catch (_) {
          calls += '/error';
          rethrow;
        }
      });

      r.any('/any', (RequestEvent e) {
        calls += '/any';
      });

      r.get('/a', (RequestEvent e) {
        calls += '/a';
      });

      final RouterGroup<RequestEvent> g1 = r.group('/a/b').bindFunc((RequestEvent e) {
        calls += 'a_b_group_m:';
        return e.next();
      });
      g1
          .get('/1', (RequestEvent e) {
            calls += '/1_get';
          })
          .bindFunc((RequestEvent e) {
            calls += '1_get_m:';
            return e.next();
          });
      g1.post('/1', (RequestEvent e) {
        calls += '/1_post';
      });
      g1.get('/{param}', (RequestEvent e) {
        calls += '/${e.pathValue('param')}';
        throw StateError('test'); // should be normalized to an ApiError
      });
    },
    sequenceFunc: (TestApp app, _Send send) async {
      final List<(String, String, String)> scenarios = <(String, String, String)>[
        ('GET', '/any', 'root_m:/any'),
        ('OPTIONS', '/any', 'root_m:/any'),
        ('PATCH', '/any', 'root_m:/any'),
        ('PUT', '/any', 'root_m:/any'),
        ('POST', '/any', 'root_m:/any'),
        ('DELETE', '/any', 'root_m:/any'),
        // ---
        ('POST', '/a', 'root_m:/error'), // missing
        ('GET', '/a', 'root_m:/a'),
        ('HEAD', '/a', 'root_m:/a'), // auto registered with the GET
        ('GET', '/a/b/1', 'root_m:a_b_group_m:1_get_m:/1_get'),
        ('HEAD', '/a/b/1', 'root_m:a_b_group_m:1_get_m:/1_get'),
        ('POST', '/a/b/1', 'root_m:a_b_group_m:/1_post'),
        ('GET', '/a/b/456', 'root_m:a_b_group_m:/456/error'),
      ];

      for (final (String method, String path, String expected) in scenarios) {
        calls = ''; // reset

        await send(method, path);

        expect(calls, expected, reason: '${method}_$path');
      }
    },
  ).test();

  ApiScenario(
    name: 'RouterUnbind',
    beforeTestFunc: (TestApp app, ServeEvent e) {
      final Router<RequestEvent> r = e.router;

      Handler<RequestEvent> handler(String id) => Handler<RequestEvent>(
        id: id,
        func: (RequestEvent e) {
          calls += '$id:';
          return e.next();
        },
      );

      // (the ids of the app root middlewares are different from these ones)
      r.bind(<Handler<RequestEvent>>[handler('root_1')]);
      r.bind(<Handler<RequestEvent>>[handler('root_2')]);
      r.bind(<Handler<RequestEvent>>[handler('root_3')]);
      r
          .get('/action', (RequestEvent e) {
            calls += 'root_action';
          })
          .unbind(<String>['root_1']);

      final RouterGroup<RequestEvent> ga = r.group('/group_a');
      ga.unbind(<String>['root_1']);
      ga.bind(<Handler<RequestEvent>>[handler('group_a_1')]);
      ga.bind(<Handler<RequestEvent>>[handler('group_a_2')]);
      ga.bind(<Handler<RequestEvent>>[handler('group_a_3')]);
      ga
          .get('/action', (RequestEvent e) {
            calls += 'group_a_action';
          })
          .unbind(<String>['root_2', 'group_b_1', 'group_a_1']);

      final RouterGroup<RequestEvent> gb = r.group('/group_b');
      gb.unbind(<String>['root_2']);
      gb.bind(<Handler<RequestEvent>>[handler('group_b_1')]);
      gb.bind(<Handler<RequestEvent>>[handler('group_b_2')]);
      gb.bind(<Handler<RequestEvent>>[handler('group_b_3')]);
      gb
          .get('/action', (RequestEvent e) {
            calls += 'group_b_action';
          })
          .unbind(<String>['group_b_3', 'group_a_3', 'root_3']);
    },
    sequenceFunc: (TestApp app, _Send send) async {
      final List<(String, String, String)> scenarios = <(String, String, String)>[
        ('GET', '/action', 'root_2:root_3:root_action'),
        ('GET', '/group_a/action', 'root_3:group_a_2:group_a_3:group_a_action'),
        ('GET', '/group_b/action', 'root_1:group_b_1:group_b_2:group_b_action'),
      ];

      for (final (String method, String path, String expected) in scenarios) {
        calls = ''; // reset

        await send(method, path);

        expect(calls, expected, reason: '${method}_$path');
      }
    },
  ).test();
}
