// Ported from: apis/cron_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:test/test.dart';

import 'package:pocketdox/src/tools/cast.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('CronsList', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'GET',
        url: '/api/crons',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'GET',
        url: '/api/crons',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (empty list)',
        method: 'GET',
        url: '/api/crons',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.cron().removeAll();
			},
        expectedStatus: 200,
        expectedContent: <String>['[]'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser',
        method: 'GET',
        url: '/api/crons',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['{"id":"__pbLogsCleanup__","expression":"0 */6 * * *"}', '{"id":"__pbDBOptimize__","expression":"0 */12 * * *"}', '{"id":"__pbMFACleanup__","expression":"0 * * * *"}', '{"id":"__pbOTPCleanup__","expression":"0 * * * *"}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('CronsRun', () {
    Future<void> beforeTestFunc(TestApp app, ServeEvent e) async {
      app.cron().add('test', '* * * * *', () async {
        app.store().set('testJobCalls', toInt(app.store().get('testJobCalls')) + 1);
      });
      app.cron().stop();
    }

    Future<void> Function(TestApp, TestResponse) expectedCalls(int expected) {
      return (TestApp app, TestResponse res) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));

        final int total = toInt(app.store().get('testJobCalls'));
        if (total != expected) {
          fail('Expected total testJobCalls $expected, got $total');
        }
      };
    }

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/crons/test',
        beforeTestFunc: beforeTestFunc,
        afterTestFunc: expectedCalls(0),
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as regular user',
        method: 'POST',
        url: '/api/crons/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        beforeTestFunc: beforeTestFunc,
        afterTestFunc: expectedCalls(0),
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (missing job)',
        method: 'POST',
        url: '/api/crons/missing',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: beforeTestFunc,
        afterTestFunc: expectedCalls(0),
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser (existing job)',
        method: 'POST',
        url: '/api/crons/test',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: beforeTestFunc,
        afterTestFunc: expectedCalls(1),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
