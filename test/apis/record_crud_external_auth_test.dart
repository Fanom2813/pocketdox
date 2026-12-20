// Ported from: apis/record_crud_external_auth_test.go

import 'package:test/test.dart';

import 'package:pocketdox/src/core/external_auth_model.dart';

import '../support/api_scenario.dart';

void main() {
  group('RecordCrudExternalAuthList', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'GET',
        url: '/api/collections/$collectionNameExternalAuths/records',
        expectedStatus: 200,
        expectedContent: <String>[
          '"page":1',
          '"perPage":30',
          '"totalItems":0',
          '"totalPages":0',
          '"items":[]',
        ],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1},
      ),
      ApiScenario(
        name: 'regular auth with externalAuths',
        method: 'GET',
        url: '/api/collections/$collectionNameExternalAuths/records',
        headers: <String, String>{
          // clients, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0',
        },
        expectedStatus: 200,
        expectedContent: <String>[
          '"page":1',
          '"perPage":30',
          '"totalItems":1',
          '"totalPages":1',
          '"id":"f1z5b3843pzc964"',
        ],
        expectedEvents: <String, int>{
          '*': 0,
          'OnRecordsListRequest': 1,
          'OnRecordEnrich': 1,
        },
      ),
      ApiScenario(
        name: 'regular auth without externalAuths',
        method: 'GET',
        url: '/api/collections/$collectionNameExternalAuths/records',
        headers: <String, String>{
          // users, test2@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6Im9hcDY0MGNvdDR5cnUycyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.GfJo6EHIobgas_AXt-M-tj5IoQendPnrkMSe9ExuSEY',
        },
        expectedStatus: 200,
        expectedContent: <String>[
          '"page":1',
          '"perPage":30',
          '"totalItems":0',
          '"totalPages":0',
          '"items":[]',
        ],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1},
      ),
    ];

    for (final ApiScenario scenario in scenarios) {
      scenario.test();
    }
  });

  group('RecordCrudExternalAuthView', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'GET',
        url:
            '/api/collections/$collectionNameExternalAuths/records/dlmflokuq1xl342',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-owner',
        method: 'GET',
        url:
            '/api/collections/$collectionNameExternalAuths/records/dlmflokuq1xl342',
        headers: <String, String>{
          // clients, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0',
        },
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'owner',
        method: 'GET',
        url:
            '/api/collections/$collectionNameExternalAuths/records/dlmflokuq1xl342',
        headers: <String, String>{
          // users, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
        },
        expectedStatus: 200,
        expectedContent: <String>['"id":"dlmflokuq1xl342"'],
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

  group('RecordCrudExternalAuthDelete', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'DELETE',
        url:
            '/api/collections/$collectionNameExternalAuths/records/dlmflokuq1xl342',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'non-owner',
        method: 'DELETE',
        url:
            '/api/collections/$collectionNameExternalAuths/records/dlmflokuq1xl342',
        headers: <String, String>{
          // clients, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0',
        },
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'owner',
        method: 'DELETE',
        url:
            '/api/collections/$collectionNameExternalAuths/records/dlmflokuq1xl342',
        headers: <String, String>{
          // users, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo',
        },
        expectedStatus: 204,
        expectedEvents: <String, int>{
          '*': 0,
          'OnRecordDeleteRequest': 1,
          'OnModelDelete': 1,
          'OnModelDeleteExecute': 1,
          'OnModelAfterDeleteSuccess': 1,
          'OnRecordDelete': 1,
          'OnRecordDeleteExecute': 1,
          'OnRecordAfterDeleteSuccess': 1,
        },
      ),
    ];

    for (final ApiScenario scenario in scenarios) {
      scenario.test();
    }
  });

  group('RecordCrudExternalAuthCreate', () {
    final String body =
        '{\n\t\t\t"recordRef":     "4q1xlclmfloku33",\n\t\t\t"collectionRef": "_pb_users_auth_",\n\t\t\t"provider":      "github",\n\t\t\t"providerId":    "abc"\n\t\t}';

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'POST',
        url: '/api/collections/$collectionNameExternalAuths/records',
        body: body,
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'owner regular auth',
        method: 'POST',
        url: '/api/collections/$collectionNameExternalAuths/records',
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
        url: '/api/collections/$collectionNameExternalAuths/records',
        headers: <String, String>{
          // superusers, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY',
        },
        body: body,
        expectedStatus: 200,
        expectedContent: <String>[
          '"recordRef":"4q1xlclmfloku33"',
          '"providerId":"abc"',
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

  group('RecordCrudExternalAuthUpdate', () {
    final String body = '{\n\t\t\t"providerId": "abc"\n\t\t}';

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'guest',
        method: 'PATCH',
        url:
            '/api/collections/$collectionNameExternalAuths/records/dlmflokuq1xl342',
        body: body,
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'owner regular auth',
        method: 'PATCH',
        url:
            '/api/collections/$collectionNameExternalAuths/records/dlmflokuq1xl342',
        headers: <String, String>{
          // clients, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0',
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
            '/api/collections/$collectionNameExternalAuths/records/dlmflokuq1xl342',
        headers: <String, String>{
          // superusers, test@example.com
          'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY',
        },
        body: body,
        expectedStatus: 200,
        expectedContent: <String>[
          '"id":"dlmflokuq1xl342"',
          '"providerId":"abc"',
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
