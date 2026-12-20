// Ported from: apis/health_test.go
import '../support/api_scenario.dart';

const String _superuserToken =
    'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY';
const String _userToken =
    'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo';

void main() {
  for (final (String name, String token, String data) in <(String, String, String)>[
    ('GET health status (guest)', '', '"data":{}'),
    ('GET health status (regular user)', _userToken, '"data":{}'),
    ('GET health status (superuser)', _superuserToken, '"canBackup":true'),
  ]) {
    ApiScenario(
      name: name,
      method: 'GET',
      url: '/api/health',
      headers: token == '' ? const <String, String>{} : <String, String>{'Authorization': token},
      expectedStatus: 200,
      expectedContent: <String>['"code":200', data],
      notExpectedContent: token == _superuserToken
          ? const <String>[]
          : const <String>['canBackup', 'realIP', 'possibleProxyHeader'],
      expectedEvents: <String, int>{'*': 0},
    ).test();
  }
  ApiScenario(
    name: 'HEAD health status',
    method: 'HEAD',
    url: '/api/health',
    expectedStatus: 200,
    expectedEvents: <String, int>{'*': 0},
  ).test();
}
