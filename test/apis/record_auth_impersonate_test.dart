// Ported from: apis/record_auth_impersonate_test.go

import 'package:test/test.dart';

import '../support/api_scenario.dart';

void main() {
  group('RecordAuthImpersonate', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'unauthorized',
        method: 'POST',
        url: '/api/collections/users/impersonate/4q1xlclmfloku33',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as different user',
        method: 'POST',
        url: '/api/collections/users/impersonate/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6Im9hcDY0MGNvdDR5cnUycyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.GfJo6EHIobgas_AXt-M-tj5IoQendPnrkMSe9ExuSEY'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as the same user',
        method: 'POST',
        url: '/api/collections/users/impersonate/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser',
        method: 'POST',
        url: '/api/collections/users/impersonate/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"token":"', '"id":"4q1xlclmfloku33"', '"record":{'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser with custom invalid duration',
        method: 'POST',
        url: '/api/collections/users/impersonate/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        body: '{"duration":-1}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"duration":{'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authorized as superuser with custom valid duration',
        method: 'POST',
        url: '/api/collections/users/impersonate/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        body: '{"duration":100}',
        expectedStatus: 200,
        expectedContent: <String>['"token":"', '"id":"4q1xlclmfloku33"', '"record":{'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordAuthRequest': 1, 'OnRecordEnrich': 1},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
