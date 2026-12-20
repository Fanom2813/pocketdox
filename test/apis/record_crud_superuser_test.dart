// Ported from: apis/record_crud_superuser_test.go

import 'package:test/test.dart';

import 'package:pocketdox/src/core/db.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_query.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/src/tools/dbx/expression.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('RecordCrudSuperuserList', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'GET',
        url: '/api/collections/$collectionNameSuperusers/records',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-superusers auth',
        method: 'GET',
        url: '/api/collections/$collectionNameSuperusers/records',
        headers: <String, String>{
          // users, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
        },
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superusers auth',
        method: 'GET',
        url: '/api/collections/$collectionNameSuperusers/records',
        headers: <String, String>{
          // _superusers, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY',
        },
        expectedStatus: 200,
        expectedContent: <String>[
          '"page":1',
          '"perPage":30',
          '"totalPages":1',
          '"totalItems":4',
          '"items":[{',
        ],
        expectedEvents: <String, int>{
          '*': 0,
          'OnRecordsListRequest': 1,
          'OnRecordEnrich': 4,
        },
      ),
    ];

    for (final ApiScenario scenario in scenarios) {
      scenario.test();
    }
  });

  group('RecordCrudSuperuserView', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'GET',
        url:
            '/api/collections/$collectionNameSuperusers/records/sywbhecnh46rhm0',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-superusers auth',
        method: 'GET',
        url:
            '/api/collections/$collectionNameSuperusers/records/sywbhecnh46rhm0',
        headers: <String, String>{
          // users, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
        },
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superusers auth',
        method: 'GET',
        url:
            '/api/collections/$collectionNameSuperusers/records/sywbhecnh46rhm0',
        headers: <String, String>{
          // _superusers, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY',
        },
        expectedStatus: 200,
        expectedContent: <String>['"id":"sywbhecnh46rhm0"'],
        expectedEvents: <String, int>{
          '*': 0,
          'OnRecordViewRequest': 1,
          'OnRecordEnrich': 1,
        },
      ),
    ];

    for (final ApiScenario scenario in scenarios) {
      scenario.test();
    }
  });

  group('RecordCrudSuperuserDelete', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'DELETE',
        url:
            '/api/collections/$collectionNameSuperusers/records/sbmbsdb40jyxf7h',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-superusers auth',
        method: 'DELETE',
        url:
            '/api/collections/$collectionNameSuperusers/records/sbmbsdb40jyxf7h',
        headers: <String, String>{
          // users, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
        },
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superusers auth',
        method: 'DELETE',
        url:
            '/api/collections/$collectionNameSuperusers/records/sbmbsdb40jyxf7h',
        headers: <String, String>{
          // _superusers, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY',
        },
        expectedStatus: 204,
        expectedEvents: <String, int>{
          '*': 0,
          'OnRecordDeleteRequest': 1,
          'OnModelDelete': 4,
          'OnModelDeleteExecute': 4,
          'OnModelAfterDeleteSuccess': 4,
          'OnRecordDelete': 4,
          'OnRecordDeleteExecute': 4,
          'OnRecordAfterDeleteSuccess': 4,
        },
      ),
      ApiScenario(
        name: 'delete the last superuser',
        method: 'DELETE',
        url:
            '/api/collections/$collectionNameSuperusers/records/sywbhecnh46rhm0',
        headers: <String, String>{
          // _superusers, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY',
        },
        beforeTestFunc: (TestApp app, ServeEvent e) async {
          // delete all other superusers
          final List<Record> superusers = app.findAllRecords(
            collectionNameSuperusers,
            <Expression?>[
              not(hashExp(<String, Object?>{'id': 'sywbhecnh46rhm0'})),
            ],
          );
          for (final Record superuser in superusers) {
            await app.delete(superuser);
          }
        },
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{
          '*': 0,
          'OnRecordDeleteRequest': 1,
          'OnModelDelete': 1,
          'OnModelAfterDeleteError': 1,
          'OnRecordDelete': 1,
          'OnRecordAfterDeleteError': 1,
        },
      ),
    ];

    for (final ApiScenario scenario in scenarios) {
      scenario.test();
    }
  });

  group('RecordCrudSuperuserCreate', () {
    final String body =
        '{\n\t\t\t"email":           "test_new@example.com",\n\t\t\t"password":        "1234567890",\n\t\t\t"passwordConfirm": "1234567890",\n\t\t\t"verified":        false\n\t\t}';

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'POST',
        url: '/api/collections/$collectionNameSuperusers/records',
        body: body,
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-superusers auth',
        method: 'POST',
        url: '/api/collections/$collectionNameSuperusers/records',
        headers: <String, String>{
          // users, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
        },
        body: body,
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superusers auth',
        method: 'POST',
        url: '/api/collections/$collectionNameSuperusers/records',
        headers: <String, String>{
          // _superusers, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY',
        },
        body: body,
        expectedStatus: 200,
        expectedContent: <String>[
          '"collectionName":"_superusers"',
          '"email":"test_new@example.com"',
          '"verified":true',
        ],
        expectedEvents: <String, int>{
          '*': 0,
          'OnRecordCreateRequest': 1,
          'OnRecordEnrich': 1,
          'OnModelCreate': 1,
          'OnModelCreateExecute': 1,
          'OnModelAfterCreateSuccess': 1,
          'OnModelValidate': 1,
          'OnRecordCreate': 1,
          'OnRecordCreateExecute': 1,
          'OnRecordAfterCreateSuccess': 1,
          'OnRecordValidate': 1,
        },
      ),
    ];

    for (final ApiScenario scenario in scenarios) {
      scenario.test();
    }
  });

  group('RecordCrudSuperuserUpdate', () {
    final String body =
        '{\n\t\t\t"email":    "test_new@example.com",\n\t\t\t"verified": true\n\t\t}';

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'PATCH',
        url:
            '/api/collections/$collectionNameSuperusers/records/sywbhecnh46rhm0',
        body: body,
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-superusers auth',
        method: 'PATCH',
        url:
            '/api/collections/$collectionNameSuperusers/records/sywbhecnh46rhm0',
        headers: <String, String>{
          // users, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
        },
        body: body,
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superusers auth',
        method: 'PATCH',
        url:
            '/api/collections/$collectionNameSuperusers/records/sywbhecnh46rhm0',
        headers: <String, String>{
          // _superusers, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY',
        },
        body: body,
        expectedStatus: 200,
        expectedContent: <String>[
          '"collectionName":"_superusers"',
          '"id":"sywbhecnh46rhm0"',
          '"email":"test_new@example.com"',
          '"verified":true',
        ],
        expectedEvents: <String, int>{
          '*': 0,
          'OnRecordUpdateRequest': 1,
          'OnRecordEnrich': 1,
          'OnModelUpdate': 1,
          'OnModelUpdateExecute': 1,
          'OnModelAfterUpdateSuccess': 1,
          'OnModelValidate': 1,
          'OnRecordUpdate': 1,
          'OnRecordUpdateExecute': 1,
          'OnRecordAfterUpdateSuccess': 1,
          'OnRecordValidate': 1,
        },
      ),
    ];

    for (final ApiScenario scenario in scenarios) {
      scenario.test();
    }
  });
}
