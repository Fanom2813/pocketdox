// Ported from: apis/middlewares_test.go

import 'package:pocketdox/app/http/middleware/auth.middleware.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/tools/router/router.dart';
import 'dart:async';

import 'package:pocketdox/src/core/settings_model.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('PanicRecover', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'panic from route',
        method: 'GET',
        url: '/my/test',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					throw StateError('123'.toString());
				});
			},
        expectedStatus: 500,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'panic from middleware',
        method: 'GET',
        url: '/my/test',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test');
				}).bindFunc((RequestEvent e) async {
					throw StateError(123.toString());
				});
			},
        expectedStatus: 500,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RejectUnknownToken', () {
    Future<void> beforeTestFunc(TestApp app, ServeEvent e) async {
        e.router.get('/my/test', (RequestEvent e) async {
          return e.string(200, 'test123');
        });
      }

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'no auth token',
        method: 'GET',
        url: '/my/test',
        beforeTestFunc: beforeTestFunc,
        expectedStatus: 200,
        expectedContent: <String>['test123'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid auth token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: beforeTestFunc,
        expectedStatus: 200,
        expectedContent: <String>['test123'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid/expired auth token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoxNjQwOTkxNjYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.2D3tmqPn3vc5LoqqCz8V-iCDVXo9soYiH0d32G7FQT4'},
        beforeTestFunc: beforeTestFunc,
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'unknown token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'Bearer abc'},
        beforeTestFunc: beforeTestFunc,
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RequireGuestOnly', () {
    Future<void> beforeTestFunc(TestApp app, ServeEvent e) async {
        e.router.get('/my/test', (RequestEvent e) async {
          return e.string(200, 'test123');
        }).bind(<Handler<RequestEvent>>[requireGuestOnly()]);
      }

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'valid regular user token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: beforeTestFunc,
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid superuser auth token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: beforeTestFunc,
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'expired/invalid token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoxNjQwOTkxNjYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.2D3tmqPn3vc5LoqqCz8V-iCDVXo9soYiH0d32G7FQT4'},
        beforeTestFunc: beforeTestFunc,
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'guest',
        method: 'GET',
        url: '/my/test',
        beforeTestFunc: beforeTestFunc,
        expectedStatus: 200,
        expectedContent: <String>['test123'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RequireAuth', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'GET',
        url: '/my/test',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireAuth()]);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'expired token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoxNjQwOTkxNjYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.2D3tmqPn3vc5LoqqCz8V-iCDVXo9soYiH0d32G7FQT4'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireAuth()]);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsImV4cCI6MjUyNDYwNDQ2MSwidHlwZSI6ImZpbGUiLCJjb2xsZWN0aW9uSWQiOiJwYmNfMzE0MjYzNTgyMyJ9.Lupz541xRvrktwkrl55p5pPCF77T69ZRsohsIcb2dxc'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireAuth()]);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid record auth token with no collection restrictions',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireAuth()]);
			},
        expectedStatus: 200,
        expectedContent: <String>['test123'],
      ),
      ApiScenario(
        name: 'valid record static auth token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6ZmFsc2V9.4IsO6YMsR19crhwl_YWzvRH8pfq2Ri4Gv2dzGyneLak'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireAuth()]);
			},
        expectedStatus: 200,
        expectedContent: <String>['test123'],
      ),
      ApiScenario(
        name: 'valid record auth token with collection not in the restricted list',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireAuth(<String>['users', 'demo1'])]);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid record auth token with collection in the restricted list',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireAuth(<String>['users', collectionNameSuperusers])]);
			},
        expectedStatus: 200,
        expectedContent: <String>['test123'],
      ),
      ApiScenario(
        name: 'valid record auth token with Bearer case-insensitive prefix',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'BeArEr eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireAuth()]);
			},
        expectedStatus: 200,
        expectedContent: <String>['test123'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RequireSuperuserAuth', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'GET',
        url: '/my/test',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserAuth()]);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'expired/invalid token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjE2NDA5OTE2NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.0pDcBPGDpL2Khh76ivlRi7ugiLBSYvasct3qpHV3rfs'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserAuth()]);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid regular user auth token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserAuth()]);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid superuser auth token',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserAuth()]);
			},
        expectedStatus: 200,
        expectedContent: <String>['test123'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RequireSuperuserOrOwnerAuth', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'GET',
        url: '/my/test/4q1xlclmfloku33',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{id}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserOrOwnerAuth('')]);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'expired/invalid token',
        method: 'GET',
        url: '/my/test/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjE2NDA5OTE2NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.0pDcBPGDpL2Khh76ivlRi7ugiLBSYvasct3qpHV3rfs'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{id}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserOrOwnerAuth('')]);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid record auth token (different user)',
        method: 'GET',
        url: '/my/test/oap640cot4yru2s',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{id}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserOrOwnerAuth('')]);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid record auth token (owner)',
        method: 'GET',
        url: '/my/test/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{id}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserOrOwnerAuth('')]);
			},
        expectedStatus: 200,
        expectedContent: <String>['test123'],
      ),
      ApiScenario(
        name: 'valid record auth token (owner + non-matching custom owner param)',
        method: 'GET',
        url: '/my/test/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{id}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserOrOwnerAuth('test')]);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid record auth token (owner + matching custom owner param)',
        method: 'GET',
        url: '/my/test/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{test}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserOrOwnerAuth('test')]);
			},
        expectedStatus: 200,
        expectedContent: <String>['test123'],
      ),
      ApiScenario(
        name: 'valid superuser auth token',
        method: 'GET',
        url: '/my/test/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{id}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserOrOwnerAuth('')]);
			},
        expectedStatus: 200,
        expectedContent: <String>['test123'],
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RequireSameCollectionContextAuth', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'GET',
        url: '/my/test/_pb_users_auth_',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{collection}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSameCollectionContextAuth('')]);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'expired/invalid token',
        method: 'GET',
        url: '/my/test/_pb_users_auth_',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoxNjQwOTkxNjYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.2D3tmqPn3vc5LoqqCz8V-iCDVXo9soYiH0d32G7FQT4'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{collection}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSameCollectionContextAuth('')]);
			},
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid record auth token (different collection)',
        method: 'GET',
        url: '/my/test/clients',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{collection}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSameCollectionContextAuth('')]);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid record auth token (same collection)',
        method: 'GET',
        url: '/my/test/_pb_users_auth_',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{collection}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSameCollectionContextAuth('')]);
			},
        expectedStatus: 200,
        expectedContent: <String>['test123'],
      ),
      ApiScenario(
        name: 'valid record auth token (non-matching/missing collection param)',
        method: 'GET',
        url: '/my/test/_pb_users_auth_',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{id}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserOrOwnerAuth('')]);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'valid record auth token (matching custom collection param)',
        method: 'GET',
        url: '/my/test/_pb_users_auth_',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{test}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSuperuserOrOwnerAuth('test')]);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superuser no exception check',
        method: 'GET',
        url: '/my/test/_pb_users_auth_',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				e.router.get('/my/test/{collection}', (RequestEvent e) async {
					return e.string(200, 'test123');
				}).bind(<Handler<RequestEvent>>[requireSameCollectionContextAuth('')]);
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('SuperuserIPsWhitelist', () {
    FutureOr<void> Function(TestApp, ServeEvent) setupWhitelist(List<String> superuserIPs) {
      return (TestApp app, ServeEvent e) async {
        // allow loading a mock IP from the test scenario
        app.settings().trustedProxy = TrustedProxyConfig()..headers = <String>['x-test-ip'];

        app.settings().superuserIPs = superuserIPs;

        await app.save(app.settings());

        e.router.get('/my/test', (RequestEvent e) async {
          return e.string(200, 'test123');
        });
      };
    }

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest with non-matching IP',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'x-test-ip': '127.0.0.1'},
        beforeTestFunc: setupWhitelist(<String>['0.0.0.0']),
        expectedStatus: 200,
        expectedContent: <String>['test123'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'regular user with non-matching IP',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'x-test-ip': '127.0.0.1', 'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: setupWhitelist(<String>['0.0.0.0']),
        expectedStatus: 200,
        expectedContent: <String>['test123'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superuser with non-matching IP',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'x-test-ip': '127.0.0.1', 'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: setupWhitelist(<String>['0.0.0.0']),
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superuser with matching IP',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'x-test-ip': '127.0.0.1', 'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: setupWhitelist(<String>['0.0.0.0', '127.0.0.1']),
        expectedStatus: 200,
        expectedContent: <String>['test123'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superuser with no whitelisted IPs',
        method: 'GET',
        url: '/my/test',
        headers: <String, String>{'x-test-ip': '127.0.0.1', 'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: setupWhitelist(<String>[]),
        expectedStatus: 200,
        expectedContent: <String>['test123'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  // Dart only: the middlewares that only work before the route (BeforeHandler) run in Dox, the rest in the chain
  // of PocketBase. The order of the priorities is the same for both.
  group('BeforeHandler', () {
    Handler<RequestEvent> step(String id, int priority) => BeforeHandler<RequestEvent>(
      id: id,
      priority: priority,
      before: (RequestEvent e) {
        e.set('t', '${e.get('t') ?? ''}$id,');
        return true;
      },
    );

    Future<void> setup(TestApp app, ServeEvent e, {List<String> unbind = const <String>[]}) async {
      final Route<RequestEvent> r = e.router.get('/my/test', (RequestEvent e) => e.string(200, '${e.get('t')}action'));
      r
          .bind(<Handler<RequestEvent>>[
            step('a', -5),
            Handler<RequestEvent>(
              id: 'w',
              func: (RequestEvent e) async {
                e.set('t', '${e.get('t')}w,');
                await e.next();
              },
            ),
            step('b', 5),
            BeforeHandler<RequestEvent>(
              id: 'stop',
              priority: 10,
              before: (RequestEvent e) {
                if (e.request.query['stop'] == null) return true;
                e.string(202, 'stopped');
                return false;
              },
            ),
          ])
          .unbind(unbind);
    }

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'before and around',
        method: 'GET',
        url: '/my/test',
        beforeTestFunc: setup,
        expectedStatus: 200,
        expectedContent: <String>['a,w,b,action'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'a middleware that is unbound',
        method: 'GET',
        url: '/my/test',
        beforeTestFunc: (TestApp app, ServeEvent e) => setup(app, e, unbind: <String>['a', 'w']),
        expectedStatus: 200,
        expectedContent: <String>['b,action'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'a middleware that answers',
        method: 'GET',
        url: '/my/test?stop=1',
        beforeTestFunc: setup,
        expectedStatus: 202,
        expectedContent: <String>['stopped'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
