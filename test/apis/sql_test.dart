// Ported from: apis/sql_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:test/test.dart';

import 'package:pocketdox/src/core/db_table.dart';
import 'package:pocketdox/src/tools/cast.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('SQLRun', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":"select 1"}',
        expectedStatus: 401,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'regular user',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":"select 1"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6Im9hcDY0MGNvdDR5cnUycyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.GfJo6EHIobgas_AXt-M-tj5IoQendPnrkMSe9ExuSEY'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superuser',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":"select 1"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"execTime":', '"affectedRows":0', '"columns":[{"name":"1","type":"","nullable":true}]', '"rows":[["1"]]'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'empty query',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":""}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"query":{'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'invalid query',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":"invalid"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}', 'Raw error:', 'SQL logic error'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'query with length above the limit',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":"${'a' * 5001}"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"query":{'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'query with length equal to the limit',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":"select \'' + ('a' * 4985) + '\' as id"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"execTime":', '"affectedRows":0', '"columns":[{"name":"id","type":"","nullable":true}]', '"rows":[["aaa'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'single write query',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":"create table test_sql_table(id int primary key)"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (!app.hasTable('test_sql_table')) {
					fail('Missing expected new ${'test_sql_table'} table');
				}
			},
        expectedStatus: 200,
        expectedContent: <String>['"execTime":', '"affectedRows":0', '"columns":[]', '"rows":[]'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'multiple write queries',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":"create table test_sql_table(id int primary key);insert into test_sql_table(id)VALUES(1)"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final int total = toInt(app.db().newQuery('select count(*) from test_sql_table').row()[0]);


				if (total != 1) {
					fail('Expected exactly 1 row, found: $total');
				}
			},
        expectedStatus: 200,
        expectedContent: <String>['"execTime":', '"affectedRows":1', '"columns":[]', '"rows":[]'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'multiple write queries (transaction rollback)',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":"create table test_sql_table(id int primary key);insert into test_sql_table(id)VALUES(1);invalid"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.hasTable('test_sql_table')) {
					fail('Expected table ${'test_sql_table'} to not be created');
				}
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}', 'Raw error:', 'SQL logic error'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'multiple read queries',
        method: 'POST',
        url: '/api/sql',
        body: '{"query":"select 1;select 2"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"execTime":', '"affectedRows":0', '"columns":[{"name":"2","type":"","nullable":true}]', '"rows":[["2"]]'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
