// Ported from: apis/record_crud_test.go
import 'dart:io';
import 'dart:typed_data';
import 'package:dox_core/testing.dart' show TestResponse;
import 'package:path/path.dart' as p;
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field_file.dart';
import 'package:pocketdox/src/core/field_json.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/settings_model.dart';
import 'package:pocketdox/src/tools/router/unmarshal_request_data.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/request.dart';
import '../support/test_app.dart';

void main() {
  group('RecordCrudList', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'missing collection',
        method: 'GET',
        url: '/api/collections/missing/records',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'unauthenticated trying to access nil rule collection (aka. need superuser auth)',
        method: 'GET',
        url: '/api/collections/demo1/records',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authenticated record trying to access nil rule collection (aka. need superuser auth)',
        method: 'GET',
        url: '/api/collections/demo1/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'public collection but with superuser only filter param (aka. @collection, @request, etc.)',
        method: 'GET',
        url: '/api/collections/demo2/records?filter=%40collection.demo2.title=\'test1\'',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'public collection but with superuser only sort param (aka. @collection, @request, etc.)',
        method: 'GET',
        url: '/api/collections/demo2/records?sort=@request.auth.title',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'public collection but with ENCODED superuser only filter/sort (aka. @collection)',
        method: 'GET',
        url: '/api/collections/demo2/records?filter=%40collection.demo2.title%3D%27test1%27',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'public collection',
        method: 'GET',
        url: '/api/collections/demo2/records',
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":3', '"items":[{', '"id":"0yxhwia2amd8gec"', '"id":"achvryl401bhse3"', '"id":"llvuca81nly1qls"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 3},
      ),
      ApiScenario(
        name: 'public collection (using the collection id)',
        method: 'GET',
        url: '/api/collections/sz5l5z67tg7gku0/records',
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":3', '"items":[{', '"id":"0yxhwia2amd8gec"', '"id":"achvryl401bhse3"', '"id":"llvuca81nly1qls"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 3},
      ),
      ApiScenario(
        name: 'authorized as superuser trying to access nil rule collection (aka. need superuser auth)',
        method: 'GET',
        url: '/api/collections/demo1/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":3', '"items":[{', '"id":"al1h9ijdeojtsjy"', '"id":"84nmscqy84lsi1t"', '"id":"imy661ixudk5izi"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 3},
      ),
      ApiScenario(
        name: 'valid query params',
        method: 'GET',
        url: '/api/collections/demo1/records?filter=text~\'test\'&sort=-bool',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalItems":2', '"items":[{', '"id":"al1h9ijdeojtsjy"', '"id":"84nmscqy84lsi1t"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 2},
      ),
      ApiScenario(
        name: 'invalid filter',
        method: 'GET',
        url: '/api/collections/demo1/records?filter=invalid~\'test\'',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'expand relations',
        method: 'GET',
        url: '/api/collections/demo1/records?expand=rel_one,rel_many.rel,missing&perPage=2&sort=created',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":2', '"totalPages":2', '"totalItems":3', '"items":[{', '"collectionName":"demo1"', '"id":"84nmscqy84lsi1t"', '"id":"al1h9ijdeojtsjy"', '"expand":{', '"rel_one":""', '"rel_one":{"', '"rel_many":[{', '"rel":{', '"rel":""', '"json":[1,2,3]', '"select_many":["optionB","optionC"]', '"select_many":["optionB"]', '"id":"0yxhwia2amd8gec"', '"id":"llvuca81nly1qls"', '"email":"test@example.com"', '"email":"test2@example.com"', '"email":"test3@example.com"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 8},
      ),
      ApiScenario(
        name: 'authenticated record model that DOESN\'T match the collection list rule',
        method: 'GET',
        url: '/api/collections/demo3/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalItems":0', '"items":[]'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1},
      ),
      ApiScenario(
        name: 'authenticated record that matches the collection list rule',
        method: 'GET',
        url: '/api/collections/demo3/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":4', '"items":[{', '"id":"1tmknxy2868d869"', '"id":"lcl9d87w22ml6jy"', '"id":"7nwo8tuiatetxdm"', '"id":"mk5fmymtx4wsprk"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 4},
      ),
      ApiScenario(
        name: 'authenticated regular record that matches the collection list rule with hidden field',
        method: 'GET',
        url: '/api/collections/demo3/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection col = app.findCollectionByNameOrId('demo3');



				col.fields.getByName('title')!.hidden = true;

				col.listRule = ('title ~ \'test\'');

				await app.save(col);
			},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":4', '"items":[{', '"id":"1tmknxy2868d869"', '"id":"lcl9d87w22ml6jy"', '"id":"7nwo8tuiatetxdm"', '"id":"mk5fmymtx4wsprk"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 4},
      ),
      ApiScenario(
        name: 'authenticated regular record filtering with a hidden field',
        method: 'GET',
        url: '/api/collections/demo3/records?filter=title~\'test\'',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection col = app.findCollectionByNameOrId('demo3');



				col.fields.getByName('title')!.hidden = true;

				await app.save(col);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'superuser filtering with a hidden field',
        method: 'GET',
        url: '/api/collections/demo3/records?filter=title~\'test\'',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection col = app.findCollectionByNameOrId('demo3');



				col.fields.getByName('title')!.hidden = true;

				await app.save(col);
			},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":4', '"items":[{', '"id":"1tmknxy2868d869"', '"id":"lcl9d87w22ml6jy"', '"id":"7nwo8tuiatetxdm"', '"id":"mk5fmymtx4wsprk"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 4},
      ),
      ApiScenario(
        name: ':rule modifer',
        method: 'GET',
        url: '/api/collections/demo5/records',
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":1', '"items":[{', '"id":"qjeql998mtp1azp"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'multi-match - at least one of (guest - non-satisfied relation filter API rule)',
        method: 'GET',
        url: '/api/collections/demo4/records?filter=${Uri.encodeQueryComponent('rel_many_no_cascade_required.files:length?=2')}',
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":0', '"totalItems":0', '"items":[]'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 0},
      ),
      ApiScenario(
        name: 'multi-match - at least one of (clients)',
        method: 'GET',
        url: '/api/collections/demo4/records?filter=${Uri.encodeQueryComponent('rel_many_no_cascade_required.files:length?=2')}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":1', '"items":[{', '"id":"qzaqccwrmva4o1n"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'multi-match - all (clients)',
        method: 'GET',
        url: '/api/collections/demo4/records?filter=${Uri.encodeQueryComponent('rel_many_no_cascade_required.files:length=2')}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":0', '"totalItems":0', '"items":[]'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1},
      ),
      ApiScenario(
        name: 'OnRecordsListRequest tx body write check',
        method: 'GET',
        url: '/api/collections/demo4/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordsListRequest().bindFunc((RecordsListRequestEvent e) async {
					final App original = e.app;
					return await e.app.runInTransaction((App txApp) async {
						e.app = txApp;
						try {
						await e.next();

						throw e.badRequestError('TX_ERROR', null);
					} finally { e.app = original; }
});
				});
			},
        expectedStatus: 400,
        expectedEvents: <String, int>{'OnRecordsListRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'check email visibility as guest',
        method: 'GET',
        url: '/api/collections/nologin/records',
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":3', '"items":[{', '"id":"phhq3wr65cap535"', '"id":"dc49k6jgejn40h3"', '"id":"oos036e9xvqeexy"', '"email":"test2@example.com"', '"emailVisibility":true', '"emailVisibility":false'],
        notExpectedContent: <String>['"tokenKey"', '"password"', '"email":"test@example.com"', '"email":"test3@example.com"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 3},
      ),
      ApiScenario(
        name: 'check email visibility as any authenticated record',
        method: 'GET',
        url: '/api/collections/nologin/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":3', '"items":[{', '"id":"phhq3wr65cap535"', '"id":"dc49k6jgejn40h3"', '"id":"oos036e9xvqeexy"', '"email":"test2@example.com"', '"emailVisibility":true', '"emailVisibility":false'],
        notExpectedContent: <String>['"tokenKey":"', '"password":""', '"email":"test@example.com"', '"email":"test3@example.com"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 3},
      ),
      ApiScenario(
        name: 'check email visibility as manage auth record',
        method: 'GET',
        url: '/api/collections/nologin/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":3', '"items":[{', '"id":"phhq3wr65cap535"', '"id":"dc49k6jgejn40h3"', '"id":"oos036e9xvqeexy"', '"email":"test@example.com"', '"email":"test2@example.com"', '"email":"test3@example.com"', '"emailVisibility":true', '"emailVisibility":false'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 3},
      ),
      ApiScenario(
        name: 'check email visibility as superuser',
        method: 'GET',
        url: '/api/collections/nologin/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":3', '"items":[{', '"id":"phhq3wr65cap535"', '"id":"dc49k6jgejn40h3"', '"id":"oos036e9xvqeexy"', '"email":"test@example.com"', '"email":"test2@example.com"', '"email":"test3@example.com"', '"emailVisibility":true', '"emailVisibility":false'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 3},
      ),
      ApiScenario(
        name: 'check self email visibility resolver',
        method: 'GET',
        url: '/api/collections/nologin/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImRjNDlrNmpnZWpuNDBoMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoia3B2NzA5c2sybHFicWs4IiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.fdUPFLDx5b6RM_XFqnqsyiyNieyKA2HIIkRmUh9kIoY'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":3', '"items":[{', '"id":"phhq3wr65cap535"', '"id":"dc49k6jgejn40h3"', '"id":"oos036e9xvqeexy"', '"email":"test2@example.com"', '"email":"test@example.com"', '"emailVisibility":true', '"emailVisibility":false'],
        notExpectedContent: <String>['"tokenKey"', '"password"', '"email":"test3@example.com"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 3},
      ),
      ApiScenario(
        name: 'public view records',
        method: 'GET',
        url: '/api/collections/view2/records?filter=state=false',
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":2', '"items":[{', '"id":"al1h9ijdeojtsjy"', '"id":"imy661ixudk5izi"'],
        notExpectedContent: <String>['"created"', '"updated"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 2},
      ),
      ApiScenario(
        name: 'guest that doesn\'t match the view collection list rule',
        method: 'GET',
        url: '/api/collections/view1/records',
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":0', '"totalItems":0', '"items":[]'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1},
      ),
      ApiScenario(
        name: 'authenticated record that matches the view collection list rule',
        method: 'GET',
        url: '/api/collections/view1/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":1', '"items":[{', '"id":"84nmscqy84lsi1t"', '"bool":true'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'view collection with numeric ids',
        method: 'GET',
        url: '/api/collections/numeric_id_view/records',
        expectedStatus: 200,
        expectedContent: <String>['"page":1', '"perPage":30', '"totalPages":1', '"totalItems":2', '"items":[{', '"id":"1"', '"id":"2"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordsListRequest': 1, 'OnRecordEnrich': 2},
      ),
      ApiScenario(
        name: 'RateLimit rule - view2:list',
        method: 'GET',
        url: '/api/collections/view2/records',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:list'), RateLimitRule(maxRequests: 0, label: 'view2:list')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:list',
        method: 'GET',
        url: '/api/collections/view2/records',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:list')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RecordCrudView', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'missing collection',
        method: 'GET',
        url: '/api/collections/missing/records/0yxhwia2amd8gec',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'missing record',
        method: 'GET',
        url: '/api/collections/demo2/records/missing',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'unauthenticated trying to access nil rule collection (aka. need superuser auth)',
        method: 'GET',
        url: '/api/collections/demo1/records/imy661ixudk5izi',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authenticated record trying to access nil rule collection (aka. need superuser auth)',
        method: 'GET',
        url: '/api/collections/demo1/records/imy661ixudk5izi',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authenticated record that doesn\'t match the collection view rule',
        method: 'GET',
        url: '/api/collections/users/records/bgs820n361vj1qd',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'public collection view',
        method: 'GET',
        url: '/api/collections/demo2/records/0yxhwia2amd8gec',
        expectedStatus: 200,
        expectedContent: <String>['"id":"0yxhwia2amd8gec"', '"collectionName":"demo2"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'public collection view (using the collection id)',
        method: 'GET',
        url: '/api/collections/sz5l5z67tg7gku0/records/0yxhwia2amd8gec',
        expectedStatus: 200,
        expectedContent: <String>['"id":"0yxhwia2amd8gec"', '"collectionName":"demo2"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser trying to access nil rule collection view (aka. need superuser auth)',
        method: 'GET',
        url: '/api/collections/demo1/records/imy661ixudk5izi',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"imy661ixudk5izi"', '"collectionName":"demo1"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'authenticated record that does match the collection view rule',
        method: 'GET',
        url: '/api/collections/users/records/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"4q1xlclmfloku33"', '"collectionName":"users"', '"emailVisibility":false', '"email":"test@example.com"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'expand relations',
        method: 'GET',
        url: '/api/collections/demo1/records/al1h9ijdeojtsjy?expand=rel_one,rel_many.rel,missing&perPage=2&sort=created',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"al1h9ijdeojtsjy"', '"collectionName":"demo1"', '"rel_many":[{', '"rel_one":{', '"collectionName":"users"', '"id":"bgs820n361vj1qd"', '"expand":{"rel":{', '"id":"0yxhwia2amd8gec"', '"collectionName":"demo2"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 7},
      ),
      ApiScenario(
        name: 'OnRecordViewRequest tx body write check',
        method: 'GET',
        url: '/api/collections/demo1/records/al1h9ijdeojtsjy',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordViewRequest().bindFunc((RecordRequestEvent e) async {
					final App original = e.app;
					return await e.app.runInTransaction((App txApp) async {
						e.app = txApp;
						try {
						await e.next();

						throw e.badRequestError('TX_ERROR', null);
					} finally { e.app = original; }
});
				});
			},
        expectedStatus: 400,
        expectedEvents: <String, int>{'OnRecordViewRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'check email visibility as guest',
        method: 'GET',
        url: '/api/collections/nologin/records/oos036e9xvqeexy',
        expectedStatus: 200,
        expectedContent: <String>['"id":"oos036e9xvqeexy"', '"emailVisibility":false', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"', '"email":"test3@example.com"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'check email visibility as any authenticated record',
        method: 'GET',
        url: '/api/collections/nologin/records/oos036e9xvqeexy',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"oos036e9xvqeexy"', '"emailVisibility":false', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"', '"email":"test3@example.com"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'check email visibility as manage auth record',
        method: 'GET',
        url: '/api/collections/nologin/records/oos036e9xvqeexy',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"oos036e9xvqeexy"', '"emailVisibility":false', '"email":"test3@example.com"', '"verified":true'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'check email visibility as superuser',
        method: 'GET',
        url: '/api/collections/nologin/records/oos036e9xvqeexy',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"oos036e9xvqeexy"', '"emailVisibility":false', '"email":"test3@example.com"', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'check self email visibility resolver',
        method: 'GET',
        url: '/api/collections/nologin/records/dc49k6jgejn40h3',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImRjNDlrNmpnZWpuNDBoMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoia3B2NzA5c2sybHFicWs4IiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.fdUPFLDx5b6RM_XFqnqsyiyNieyKA2HIIkRmUh9kIoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"dc49k6jgejn40h3"', '"email":"test@example.com"', '"emailVisibility":false', '"verified":false'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'public view record',
        method: 'GET',
        url: '/api/collections/view2/records/84nmscqy84lsi1t',
        expectedStatus: 200,
        expectedContent: <String>['"id":"84nmscqy84lsi1t"', '"state":true', '"file_many":["', '"rel_many":["'],
        notExpectedContent: <String>['"created"', '"updated"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'guest that doesn\'t match the view collection view rule',
        method: 'GET',
        url: '/api/collections/view1/records/84nmscqy84lsi1t',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authenticated record that matches the view collection view rule',
        method: 'GET',
        url: '/api/collections/view1/records/84nmscqy84lsi1t',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"84nmscqy84lsi1t"', '"bool":true', '"text":"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'view record with numeric id',
        method: 'GET',
        url: '/api/collections/numeric_id_view/records/1',
        expectedStatus: 200,
        expectedContent: <String>['"id":"1"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordViewRequest': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'RateLimit rule - numeric_id_view:view',
        method: 'GET',
        url: '/api/collections/numeric_id_view/records/1',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:view'), RateLimitRule(maxRequests: 0, label: 'numeric_id_view:view')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:view',
        method: 'GET',
        url: '/api/collections/numeric_id_view/records/1',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:view')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RecordCrudDelete', () {
    Future<void> ensureDeletedFiles(TestApp app, String collectionId, String recordId) async {
        final String storageDir = p.join(app.dataDir(), 'storage', collectionId, recordId);
    
        final List<FileSystemEntity> entries = readDir(storageDir);
        if (entries.isNotEmpty) {
          fail('Expected empty/deleted dir, found: ${entries.length}\n$entries');
        }
      }

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'missing collection',
        method: 'DELETE',
        url: '/api/collections/missing/records/0yxhwia2amd8gec',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'missing record',
        method: 'DELETE',
        url: '/api/collections/demo2/records/missing',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'unauthenticated trying to delete nil rule collection (aka. need superuser auth)',
        method: 'DELETE',
        url: '/api/collections/demo1/records/imy661ixudk5izi',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authenticated record trying to delete nil rule collection (aka. need superuser auth)',
        method: 'DELETE',
        url: '/api/collections/demo1/records/imy661ixudk5izi',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'authenticated record that doesn\'t match the collection delete rule',
        method: 'DELETE',
        url: '/api/collections/users/records/bgs820n361vj1qd',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'trying to delete a view collection record',
        method: 'DELETE',
        url: '/api/collections/view1/records/imy661ixudk5izi',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'public collection record delete',
        method: 'DELETE',
        url: '/api/collections/nologin/records/dc49k6jgejn40h3',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordDeleteRequest': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteSuccess': 1},
      ),
      ApiScenario(
        name: 'public collection record delete (using the collection id as identifier)',
        method: 'DELETE',
        url: '/api/collections/kpv709sk2lqbqk8/records/dc49k6jgejn40h3',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordDeleteRequest': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteSuccess': 1},
      ),
      ApiScenario(
        name: 'authorized as superuser trying to delete nil rule collection view (aka. need superuser auth)',
        method: 'DELETE',
        url: '/api/collections/clients/records/o1y0dd0spd786md',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordDeleteRequest': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteSuccess': 1},
      ),
      ApiScenario(
        name: 'OnRecordDeleteRequest tx body write check',
        method: 'DELETE',
        url: '/api/collections/clients/records/o1y0dd0spd786md',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordDeleteRequest().bindFunc((RecordRequestEvent e) async {
					final App original = e.app;
					return await e.app.runInTransaction((App txApp) async {
						e.app = txApp;
						try {
						await e.next();

						throw e.badRequestError('TX_ERROR', null);
					} finally { e.app = original; }
});
				});
			},
        expectedStatus: 400,
        expectedEvents: <String, int>{'OnRecordDeleteRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'authenticated record that match the collection delete rule',
        method: 'DELETE',
        url: '/api/collections/users/records/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        delay: const Duration(milliseconds: 100),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordDeleteRequest': 1, 'OnModelDelete': 3, 'OnModelDeleteExecute': 3, 'OnModelAfterDeleteSuccess': 3, 'OnRecordDelete': 3, 'OnRecordDeleteExecute': 3, 'OnRecordAfterDeleteSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnRecordUpdateExecute': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				await ensureDeletedFiles(app, '_pb_users_auth_', '4q1xlclmfloku33');


				final Collection collection = app.findCollectionByNameOrId('users');
				final Record record = newRecord(collection);
				record.set('id', '4q1xlclmfloku33');
				final List<ExternalAuth> externalAuths = app.findAllExternalAuthsByRecord(record);

				if (externalAuths.isNotEmpty) {
					fail('Expected the linked external auths to be deleted, got ${externalAuths.length}');
				}
			},
      ),
      ApiScenario(
        name: '@request :isset (rule failure check)',
        method: 'DELETE',
        url: '/api/collections/demo5/records/la4y2w4o98acwuj',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: '@request :isset (rule pass check)',
        method: 'DELETE',
        url: '/api/collections/demo5/records/la4y2w4o98acwuj?test=1',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordDeleteRequest': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteSuccess': 1},
      ),
      ApiScenario(
        name: 'trying to delete a record while being part of a non-cascade required relation',
        method: 'DELETE',
        url: '/api/collections/demo3/records/7nwo8tuiatetxdm',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordDeleteRequest': 1, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteError': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteError': 2, 'OnModelUpdate': 2, 'OnModelUpdateExecute': 2, 'OnModelAfterUpdateError': 2, 'OnRecordUpdate': 2, 'OnRecordUpdateExecute': 2, 'OnRecordAfterUpdateError': 2},
      ),
      ApiScenario(
        name: 'delete a record with non-cascade references',
        method: 'DELETE',
        url: '/api/collections/demo3/records/1tmknxy2868d869',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordDeleteRequest': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteSuccess': 1, 'OnModelUpdate': 2, 'OnModelUpdateExecute': 2, 'OnModelAfterUpdateSuccess': 2, 'OnRecordUpdate': 2, 'OnRecordUpdateExecute': 2, 'OnRecordAfterUpdateSuccess': 2},
      ),
      ApiScenario(
        name: 'delete a record with cascade references',
        method: 'DELETE',
        url: '/api/collections/users/records/oap640cot4yru2s',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        delay: const Duration(milliseconds: 100),
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRecordDeleteRequest': 1, 'OnModelDelete': 2, 'OnModelDeleteExecute': 2, 'OnModelAfterDeleteSuccess': 2, 'OnRecordDelete': 2, 'OnRecordDeleteExecute': 2, 'OnRecordAfterDeleteSuccess': 2, 'OnModelUpdate': 2, 'OnModelUpdateExecute': 2, 'OnModelAfterUpdateSuccess': 2, 'OnRecordUpdate': 2, 'OnRecordUpdateExecute': 2, 'OnRecordAfterUpdateSuccess': 2},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final String recId = '84nmscqy84lsi1t';
				Record? rec;
				try {
				  rec = app.findRecordById('demo1', recId);
				} on Object {
				  // Go ignores the not found error (`rec, _ := ...`)
				}
				if (rec != null) {
					fail('Expected record $recId to be cascade deleted');
				}
				await ensureDeletedFiles(app, 'wsmn24bux7wo113', recId);
				await ensureDeletedFiles(app, '_pb_users_auth_', 'oap640cot4yru2s');
			},
      ),
      ApiScenario(
        name: 'RateLimit rule - demo5:delete',
        method: 'DELETE',
        url: '/api/collections/demo5/records/la4y2w4o98acwuj?test=1',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:delete'), RateLimitRule(maxRequests: 0, label: 'demo5:delete')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:delete',
        method: 'DELETE',
        url: '/api/collections/demo5/records/la4y2w4o98acwuj?test=1',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:delete')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RecordCrudCreate', () {
    final (Uint8List formData, MultipartWriter mp) = mockMultipartData(<String, String>{
        'title': 'title_test',
      }, <String>[ 'files']);
    
    
      final (Uint8List formData2, MultipartWriter mp2) = mockMultipartData(<String, String>{
        jsonPayloadKey: '{"title": "title_test2", "testPayload": 123}',
      }, <String>[ 'files']);
    
    
      final (Uint8List formData3, MultipartWriter mp3) = mockMultipartData(<String, String>{
        jsonPayloadKey: '{"title": "title_test3", "testPayload": 123}',
      }, <String>[ 'files']);

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'missing collection',
        method: 'POST',
        url: '/api/collections/missing/records',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'guest trying to access nil-rule collection',
        method: 'POST',
        url: '/api/collections/demo1/records',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'auth record trying to access nil-rule collection',
        method: 'POST',
        url: '/api/collections/demo1/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'trying to create a new view collection record',
        method: 'POST',
        url: '/api/collections/view1/records',
        body: '{"text":"new"}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'submit invalid body',
        method: 'POST',
        url: '/api/collections/demo2/records',
        body: '{"',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'submit nil body',
        method: 'POST',
        url: '/api/collections/demo2/records',
        body: null,
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"title":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelValidate': 1, 'OnModelAfterCreateError': 1, 'OnRecordCreate': 1, 'OnRecordValidate': 1, 'OnRecordAfterCreateError': 1},
      ),
      ApiScenario(
        name: 'submit empty json body',
        method: 'POST',
        url: '/api/collections/nologin/records',
        body: '{}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"password":{"code":"validation_required"', '"passwordConfirm":{"code":"validation_required"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1},
      ),
      ApiScenario(
        name: 'guest submit in public collection',
        method: 'POST',
        url: '/api/collections/demo2/records',
        body: '{"title":"new"}',
        expectedStatus: 200,
        expectedContent: <String>['"id":', '"title":"new"', '"active":false'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'guest trying to submit in restricted collection',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: '{"title":"test123"}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'auth record submit in restricted collection (rule failure check)',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: '{"title":"test123"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'auth record submit in restricted collection (rule pass check) + expand relations',
        method: 'POST',
        url: '/api/collections/demo4/records?expand=missing,rel_one_no_cascade,rel_many_no_cascade_required',
        body: '{\n\t\t\t\t"title":"test123",\n\t\t\t\t"rel_one_no_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_one_no_cascade_required":"7nwo8tuiatetxdm",\n\t\t\t\t"rel_one_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_many_no_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_many_no_cascade_required":["7nwo8tuiatetxdm","lcl9d87w22ml6jy"],\n\t\t\t\t"rel_many_cascade":"lcl9d87w22ml6jy"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"id":', '"title":"test123"', '"expand":{}', '"rel_one_no_cascade":"mk5fmymtx4wsprk"', '"rel_one_no_cascade_required":"7nwo8tuiatetxdm"', '"rel_one_cascade":"mk5fmymtx4wsprk"', '"rel_many_no_cascade":["mk5fmymtx4wsprk"]', '"rel_many_no_cascade_required":["7nwo8tuiatetxdm","lcl9d87w22ml6jy"]', '"rel_many_cascade":["lcl9d87w22ml6jy"]'],
        notExpectedContent: <String>['"missing"', '"id":"mk5fmymtx4wsprk"', '"id":"7nwo8tuiatetxdm"', '"id":"lcl9d87w22ml6jy"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'superuser submit in restricted collection (rule skip check) + expand relations',
        method: 'POST',
        url: '/api/collections/demo4/records?expand=missing,rel_one_no_cascade,rel_many_no_cascade_required',
        body: '{\n\t\t\t\t"title":"test123",\n\t\t\t\t"rel_one_no_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_one_no_cascade_required":"7nwo8tuiatetxdm",\n\t\t\t\t"rel_one_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_many_no_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_many_no_cascade_required":["7nwo8tuiatetxdm","lcl9d87w22ml6jy"],\n\t\t\t\t"rel_many_cascade":"lcl9d87w22ml6jy"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":', '"title":"test123"', '"rel_one_no_cascade":"mk5fmymtx4wsprk"', '"rel_one_no_cascade_required":"7nwo8tuiatetxdm"', '"rel_one_cascade":"mk5fmymtx4wsprk"', '"rel_many_no_cascade":["mk5fmymtx4wsprk"]', '"rel_many_no_cascade_required":["7nwo8tuiatetxdm","lcl9d87w22ml6jy"]', '"rel_many_cascade":["lcl9d87w22ml6jy"]', '"expand":{', '"id":"mk5fmymtx4wsprk"', '"id":"7nwo8tuiatetxdm"', '"id":"lcl9d87w22ml6jy"'],
        notExpectedContent: <String>['"missing"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 4},
      ),
      ApiScenario(
        name: 'superuser submit via multipart form data',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: formData,
        headers: <String, String>{'Content-Type': mp.formDataContentType(), 'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"', '"title":"title_test"', '"files":["'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'submit via multipart form data with @jsonPayload key and unsatisfied @request.body rule',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: formData2,
        headers: <String, String>{'Content-Type': mp2.formDataContentType()},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection collection = app.findCollectionByNameOrId('demo3');

				collection.createRule = ('@request.body.testPayload != 123');
				await app.save(collection);
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'submit via multipart form data with @jsonPayload key and satisfied @request.body rule',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: formData3,
        headers: <String, String>{'Content-Type': mp3.formDataContentType()},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection collection = app.findCollectionByNameOrId('demo3');

				collection.createRule = ('@request.body.testPayload = 123');
				await app.save(collection);
			},
        expectedStatus: 200,
        expectedContent: <String>['"id":"', '"title":"title_test3"', '"files":["'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'unique field error check',
        method: 'POST',
        url: '/api/collections/demo2/records',
        body: '{\n\t\t\t\t"title":"test2"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"title":{', '"code":"validation_not_unique"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateError': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateError': 1, 'OnRecordValidate': 1},
      ),
      ApiScenario(
        name: 'OnRecordCreateRequest tx body write check',
        method: 'POST',
        url: '/api/collections/demo2/records',
        body: '{"title":"new"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordCreateRequest().bindFunc((RecordRequestEvent e) async {
					final App original = e.app;
					return await e.app.runInTransaction((App txApp) async {
						e.app = txApp;
						try {
						await e.next();

						throw e.badRequestError('TX_ERROR', null);
					} finally { e.app = original; }
});
				});
			},
        expectedStatus: 400,
        expectedEvents: <String, int>{'OnRecordCreateRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'invalid custom insertion id (less than 15 chars)',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: '{\n\t\t\t\t"id": "12345678901234",\n\t\t\t\t"title": "test"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"id":{"code":"validation_min_text_constraint"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelValidate': 1, 'OnModelAfterCreateError': 1, 'OnRecordCreate': 1, 'OnRecordValidate': 1, 'OnRecordAfterCreateError': 1},
      ),
      ApiScenario(
        name: 'invalid custom insertion id (more than 15 chars)',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: '{\n\t\t\t\t"id": "1234567890123456",\n\t\t\t\t"title": "test"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"id":{"code":"validation_max_text_constraint"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelValidate': 1, 'OnModelAfterCreateError': 1, 'OnRecordCreate': 1, 'OnRecordValidate': 1, 'OnRecordAfterCreateError': 1},
      ),
      ApiScenario(
        name: 'valid custom insertion id (exactly 15 chars)',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: '{\n\t\t\t\t"id": "123456789012345",\n\t\t\t\t"title": "test"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"123456789012345"', '"title":"test"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'valid custom insertion id existing in another non-auth collection',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: '{\n\t\t\t\t"id": "0yxhwia2amd8gec",\n\t\t\t\t"title": "test"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"0yxhwia2amd8gec"', '"title":"test"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'valid custom insertion auth id duplicating in another auth collection',
        method: 'POST',
        url: '/api/collections/users/records',
        body: '{\n\t\t\t\t"id":"o1y0dd0spd786md",\n\t\t\t\t"title":"test",\n\t\t\t\t"password":"1234567890",\n\t\t\t\t"passwordConfirm":"1234567890"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"id":{"code":"validation_invalid_auth_id"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateError': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateError': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1},
      ),
      ApiScenario(
        name: '@request.body.field with compute modifers (rule failure check)',
        method: 'POST',
        url: '/api/collections/demo5/records',
        body: '{\n\t\t\t\t"total+":4,\n\t\t\t\t"total-":2\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: '@request.body.field with compute modifers (rule pass check)',
        method: 'POST',
        url: '/api/collections/demo5/records',
        body: '{\n\t\t\t\t"total+":4,\n\t\t\t\t"total-":1\n\t\t\t}',
        expectedStatus: 200,
        expectedContent: <String>['"id":"', '"collectionName":"demo5"', '"total":3'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'auth record with invalid form data',
        method: 'POST',
        url: '/api/collections/users/records',
        body: '{\n\t\t\t\t"password":"1234567",\n\t\t\t\t"passwordConfirm":"1234560",\n\t\t\t\t"email":"invalid",\n\t\t\t\t"username":"Users75657"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"passwordConfirm":{"code":"validation_values_mismatch"'],
        notExpectedContent: <String>['"rel":', '"email":'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1},
      ),
      ApiScenario(
        name: 'auth record with valid form data but invalid record fields',
        method: 'POST',
        url: '/api/collections/users/records',
        body: '{\n\t\t\t\t"password":"1234567",\n\t\t\t\t"passwordConfirm":"1234567",\n\t\t\t\t"rel":"invalid"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"rel":{"code":', '"password":{"code":'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelValidate': 1, 'OnModelAfterCreateError': 1, 'OnRecordCreate': 1, 'OnRecordValidate': 1, 'OnRecordAfterCreateError': 1},
      ),
      ApiScenario(
        name: 'auth record with valid data and explicitly verified state by guest',
        method: 'POST',
        url: '/api/collections/users/records',
        body: '{\n\t\t\t\t"password":"12345678",\n\t\t\t\t"passwordConfirm":"12345678",\n\t\t\t\t"verified":true\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"verified":{"code":'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1},
      ),
      ApiScenario(
        name: 'auth record with valid data and explicitly verified state by random user',
        method: 'POST',
        url: '/api/collections/users/records',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        body: '{\n\t\t\t\t"password":"12345678",\n\t\t\t\t"passwordConfirm":"12345678",\n\t\t\t\t"emailVisibility":true,\n\t\t\t\t"verified":true\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"verified":{"code":'],
        notExpectedContent: <String>['"emailVisibility":{"code":'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1},
      ),
      ApiScenario(
        name: 'auth record with valid data by superuser',
        method: 'POST',
        url: '/api/collections/users/records',
        body: '{\n\t\t\t\t"id":"o1o1y0pd78686mq",\n\t\t\t\t"username":"test.valid",\n\t\t\t\t"email":"new@example.com",\n\t\t\t\t"password":"12345678",\n\t\t\t\t"passwordConfirm":"12345678",\n\t\t\t\t"rel":"achvryl401bhse3",\n\t\t\t\t"emailVisibility":true,\n\t\t\t\t"verified":true\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"o1o1y0pd78686mq"', '"username":"test.valid"', '"email":"new@example.com"', '"rel":"achvryl401bhse3"', '"emailVisibility":true', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"', '"passwordConfirm"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'auth record with valid data by auth record with manage access',
        method: 'POST',
        url: '/api/collections/nologin/records',
        body: '{\n\t\t\t\t"email":"new@example.com",\n\t\t\t\t"password":"12345678",\n\t\t\t\t"passwordConfirm":"12345678",\n\t\t\t\t"name":"test_name",\n\t\t\t\t"emailVisibility":true,\n\t\t\t\t"verified":true\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"', '"username":"', '"email":"new@example.com"', '"name":"test_name"', '"emailVisibility":true', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"', '"passwordConfirm"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'create with hidden field as regular user',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: '{\n\t\t\t\t"id": "abcde1234567890",\n\t\t\t\t"title": "test_create"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection col = app.findCollectionByNameOrId('demo3');



				col.fields.getByName('title')!.hidden = true;

				await app.save(col);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record record = app.findRecordById('demo3', 'abcde1234567890');



				{
final Object v = record.getString('title');
if (v != '') {
					fail('Expected empty title, got $v');
				}}
			},
        expectedStatus: 200,
        expectedContent: <String>['"id":"abcde1234567890"'],
        notExpectedContent: <String>['"title"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'create with hidden field as superuser',
        method: 'POST',
        url: '/api/collections/demo3/records',
        body: '{\n\t\t\t\t"id": "abcde1234567890",\n\t\t\t\t"title": "test_create"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection col = app.findCollectionByNameOrId('demo3');



				col.fields.getByName('title')!.hidden = true;

				await app.save(col);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record record = app.findRecordById('demo3', 'abcde1234567890');



				{
final Object v = record.getString('title');
if (v != 'test_create') {
					fail('Expected title ${'test_create'}, got $v');
				}}
			},
        expectedStatus: 200,
        expectedContent: <String>['"id":"abcde1234567890"', '"title":"test_create"'],
        notExpectedContent: <String>[],
        expectedEvents: <String, int>{'*': 0, 'OnRecordCreateRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'RateLimit rule - demo2:create',
        method: 'POST',
        url: '/api/collections/demo2/records',
        body: '{"title":"new"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:create'), RateLimitRule(maxRequests: 0, label: 'demo2:create')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:create',
        method: 'POST',
        url: '/api/collections/demo2/records',
        body: '{"title":"new"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:create')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'body > collection BodyLimit',
        method: 'POST',
        url: '/api/collections/demo1/records',
        body: Uint8List(defaultMaxBodySize+5+20+2+1),
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection collection = app.findCollectionByNameOrId('demo1');




				final FileField fileOneField = collection.fields.getByName('file_one') as FileField;
				fileOneField.maxSize = 5;

				final FileField fileManyField = collection.fields.getByName('file_many') as FileField;
				fileManyField.maxSize = 10;
				fileManyField.maxSelect = 2;

				final JSONField jsonField = collection.fields.getByName('json') as JSONField;
				jsonField.maxSize = 2;

				await app.save(collection);

			},
        expectedStatus: 413,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'body <= collection BodyLimit',
        method: 'POST',
        url: '/api/collections/demo1/records',
        body: Uint8List(defaultMaxBodySize+5+20+2),
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection collection = app.findCollectionByNameOrId('demo1');




				final FileField fileOneField = collection.fields.getByName('file_one') as FileField;
				fileOneField.maxSize = 5;

				final FileField fileManyField = collection.fields.getByName('file_many') as FileField;
				fileManyField.maxSize = 10;
				fileManyField.maxSelect = 2;

				final JSONField jsonField = collection.fields.getByName('json') as JSONField;
				jsonField.maxSize = 2;

				await app.save(collection);

			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RecordCrudUpdate', () {
    final (Uint8List formData, MultipartWriter mp) = mockMultipartData(<String, String>{
        'title': 'title_test',
      }, <String>[ 'files']);
    
    
      final (Uint8List formData2, MultipartWriter mp2) = mockMultipartData(<String, String>{
        jsonPayloadKey: '{"title": "title_test2", "testPayload": 123}',
      }, <String>[ 'files']);
    
    
      final (Uint8List formData3, MultipartWriter mp3) = mockMultipartData(<String, String>{
        jsonPayloadKey: '{"title": "title_test3", "testPayload": 123, "files":"300_JdfBOieXAW.png"}',
      }, <String>[ 'files']);

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'missing collection',
        method: 'PATCH',
        url: '/api/collections/missing/records/0yxhwia2amd8gec',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'guest trying to access nil-rule collection record',
        method: 'PATCH',
        url: '/api/collections/demo1/records/imy661ixudk5izi',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'auth record trying to access nil-rule collection',
        method: 'PATCH',
        url: '/api/collections/demo1/records/imy661ixudk5izi',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'trying to update a view collection record',
        method: 'PATCH',
        url: '/api/collections/view1/records/imy661ixudk5izi',
        body: '{"text":"new"}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'submit invalid body',
        method: 'PATCH',
        url: '/api/collections/demo2/records/0yxhwia2amd8gec',
        body: '{"',
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'submit nil body (aka. no fields change)',
        method: 'PATCH',
        url: '/api/collections/demo2/records/0yxhwia2amd8gec',
        body: null,
        expectedStatus: 200,
        expectedContent: <String>['"collectionName":"demo2"', '"id":"0yxhwia2amd8gec"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'submit empty body (aka. no fields change)',
        method: 'PATCH',
        url: '/api/collections/demo2/records/0yxhwia2amd8gec',
        body: '{}',
        expectedStatus: 200,
        expectedContent: <String>['"collectionName":"demo2"', '"id":"0yxhwia2amd8gec"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'trigger field validation',
        method: 'PATCH',
        url: '/api/collections/demo2/records/0yxhwia2amd8gec',
        body: '{"title":"a"}',
        expectedStatus: 400,
        expectedContent: <String>['data":{', '"title":{"code":"validation_min_text_constraint"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelValidate': 1, 'OnModelAfterUpdateError': 1, 'OnRecordUpdate': 1, 'OnRecordValidate': 1, 'OnRecordAfterUpdateError': 1},
      ),
      ApiScenario(
        name: 'guest submit in public collection',
        method: 'PATCH',
        url: '/api/collections/demo2/records/0yxhwia2amd8gec',
        body: '{"title":"new"}',
        expectedStatus: 200,
        expectedContent: <String>['"id":"0yxhwia2amd8gec"', '"title":"new"', '"active":true'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'guest trying to submit in restricted collection',
        method: 'PATCH',
        url: '/api/collections/demo3/records/mk5fmymtx4wsprk',
        body: '{"title":"new"}',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'auth record submit in restricted collection (rule failure check)',
        method: 'PATCH',
        url: '/api/collections/demo3/records/mk5fmymtx4wsprk',
        body: '{"title":"new"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'auth record submit in restricted collection (rule pass check) + expand relations',
        method: 'PATCH',
        url: '/api/collections/demo4/records/i9naidtvr6qsgb4?expand=missing,rel_one_no_cascade,rel_many_no_cascade_required',
        body: '{\n\t\t\t\t"title":"test123",\n\t\t\t\t"rel_one_no_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_one_no_cascade_required":"7nwo8tuiatetxdm",\n\t\t\t\t"rel_one_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_many_no_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_many_no_cascade_required":["7nwo8tuiatetxdm","lcl9d87w22ml6jy"],\n\t\t\t\t"rel_many_cascade":"lcl9d87w22ml6jy"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"i9naidtvr6qsgb4"', '"title":"test123"', '"expand":{}', '"rel_one_no_cascade":"mk5fmymtx4wsprk"', '"rel_one_no_cascade_required":"7nwo8tuiatetxdm"', '"rel_one_cascade":"mk5fmymtx4wsprk"', '"rel_many_no_cascade":["mk5fmymtx4wsprk"]', '"rel_many_no_cascade_required":["7nwo8tuiatetxdm","lcl9d87w22ml6jy"]', '"rel_many_cascade":["lcl9d87w22ml6jy"]'],
        notExpectedContent: <String>['"missing"', '"id":"mk5fmymtx4wsprk"', '"id":"7nwo8tuiatetxdm"', '"id":"lcl9d87w22ml6jy"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'superuser submit in restricted collection (rule skip check) + expand relations',
        method: 'PATCH',
        url: '/api/collections/demo4/records/i9naidtvr6qsgb4?expand=missing,rel_one_no_cascade,rel_many_no_cascade_required',
        body: '{\n\t\t\t\t"title":"test123",\n\t\t\t\t"rel_one_no_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_one_no_cascade_required":"7nwo8tuiatetxdm",\n\t\t\t\t"rel_one_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_many_no_cascade":"mk5fmymtx4wsprk",\n\t\t\t\t"rel_many_no_cascade_required":["7nwo8tuiatetxdm","lcl9d87w22ml6jy"],\n\t\t\t\t"rel_many_cascade":"lcl9d87w22ml6jy"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"i9naidtvr6qsgb4"', '"title":"test123"', '"rel_one_no_cascade":"mk5fmymtx4wsprk"', '"rel_one_no_cascade_required":"7nwo8tuiatetxdm"', '"rel_one_cascade":"mk5fmymtx4wsprk"', '"rel_many_no_cascade":["mk5fmymtx4wsprk"]', '"rel_many_no_cascade_required":["7nwo8tuiatetxdm","lcl9d87w22ml6jy"]', '"rel_many_cascade":["lcl9d87w22ml6jy"]', '"expand":{', '"id":"mk5fmymtx4wsprk"', '"id":"7nwo8tuiatetxdm"', '"id":"lcl9d87w22ml6jy"'],
        notExpectedContent: <String>['"missing"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 4},
      ),
      ApiScenario(
        name: 'superuser submit via multipart form data',
        method: 'PATCH',
        url: '/api/collections/demo3/records/mk5fmymtx4wsprk',
        body: formData,
        headers: <String, String>{'Content-Type': mp.formDataContentType(), 'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"id":"mk5fmymtx4wsprk"', '"title":"title_test"', '"files":["'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'submit via multipart form data with @jsonPayload key and unsatisfied @request.body rule',
        method: 'PATCH',
        url: '/api/collections/demo3/records/mk5fmymtx4wsprk',
        body: formData2,
        headers: <String, String>{'Content-Type': mp2.formDataContentType()},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection collection = app.findCollectionByNameOrId('demo3');

				collection.updateRule = ('@request.body.testPayload != 123');
				await app.save(collection);
			},
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'submit via multipart form data with @jsonPayload key and satisfied @request.body rule',
        method: 'PATCH',
        url: '/api/collections/demo3/records/mk5fmymtx4wsprk',
        body: formData3,
        headers: <String, String>{'Content-Type': mp3.formDataContentType()},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection collection = app.findCollectionByNameOrId('demo3');

				collection.updateRule = ('@request.body.testPayload = 123');
				await app.save(collection);
			},
        expectedStatus: 200,
        expectedContent: <String>['"id":"mk5fmymtx4wsprk"', '"title":"title_test3"', '"files":["', '"300_JdfBOieXAW.png"', '"tmpfile_'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'OnRecordUpdateRequest tx body write check',
        method: 'PATCH',
        url: '/api/collections/demo2/records/0yxhwia2amd8gec',
        body: '{"title":"new"}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRecordUpdateRequest().bindFunc((RecordRequestEvent e) async {
					final App original = e.app;
					return await e.app.runInTransaction((App txApp) async {
						e.app = txApp;
						try {
						await e.next();

						throw e.badRequestError('TX_ERROR', null);
					} finally { e.app = original; }
});
				});
			},
        expectedStatus: 400,
        expectedEvents: <String, int>{'OnRecordUpdateRequest': 1},
        expectedContent: <String>['TX_ERROR'],
      ),
      ApiScenario(
        name: 'try to change the id of an existing record',
        method: 'PATCH',
        url: '/api/collections/demo3/records/mk5fmymtx4wsprk',
        body: '{\n\t\t\t\t"id": "mk5fmymtx4wspra"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"id":{"code":"validation_pk_change"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelValidate': 1, 'OnModelAfterUpdateError': 1, 'OnRecordUpdate': 1, 'OnRecordValidate': 1, 'OnRecordAfterUpdateError': 1},
      ),
      ApiScenario(
        name: 'unique field error check',
        method: 'PATCH',
        url: '/api/collections/demo2/records/llvuca81nly1qls',
        body: '{\n\t\t\t\t"title":"test2"\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"title":{', '"code":"validation_not_unique"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateError': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateError': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1},
      ),
      ApiScenario(
        name: '@request.body.field with compute modifers (rule failure check)',
        method: 'PATCH',
        url: '/api/collections/demo5/records/la4y2w4o98acwuj',
        body: '{\n\t\t\t\t"total+":3,\n\t\t\t\t"total-":1\n\t\t\t}',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: '@request.body.field with compute modifers (rule pass check)',
        method: 'PATCH',
        url: '/api/collections/demo5/records/la4y2w4o98acwuj',
        body: '{\n\t\t\t\t"total+":2,\n\t\t\t\t"total-":1\n\t\t\t}',
        expectedStatus: 200,
        expectedContent: <String>['"id":"la4y2w4o98acwuj"', '"collectionName":"demo5"', '"total":3'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'auth record with invalid form data',
        method: 'PATCH',
        url: '/api/collections/users/records/bgs820n361vj1qd',
        body: '{\n\t\t\t\t"password":"",\n\t\t\t\t"passwordConfirm":"1234560",\n\t\t\t\t"email":"invalid",\n\t\t\t\t"verified":false\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"passwordConfirm":{', '"password":{'],
        notExpectedContent: <String>['"email":', 'verified'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1},
      ),
      ApiScenario(
        name: 'auth record with valid form data but invalid record fields',
        method: 'PATCH',
        url: '/api/collections/users/records/bgs820n361vj1qd',
        body: '{\n\t\t\t\t"password":"1234567",\n\t\t\t\t"passwordConfirm":"1234567",\n\t\t\t\t"rel":"invalid"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"rel":{"code":', '"password":{"code":'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelValidate': 1, 'OnModelAfterUpdateError': 1, 'OnRecordUpdate': 1, 'OnRecordValidate': 1, 'OnRecordAfterUpdateError': 1},
      ),
      ApiScenario(
        name: 'try to change account managing fields by guest',
        method: 'PATCH',
        url: '/api/collections/nologin/records/phhq3wr65cap535',
        body: '{\n\t\t\t\t"password":"12345678",\n\t\t\t\t"passwordConfirm":"12345678",\n\t\t\t\t"emailVisibility":true,\n\t\t\t\t"verified":true\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"verified":{"code":', '"oldPassword":{"code":'],
        notExpectedContent: <String>['"emailVisibility":{"code":'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1},
      ),
      ApiScenario(
        name: 'try to change account managing fields by auth record (owner)',
        method: 'PATCH',
        url: '/api/collections/users/records/4q1xlclmfloku33',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        body: '{\n\t\t\t\t"password":"12345678",\n\t\t\t\t"passwordConfirm":"12345678",\n\t\t\t\t"emailVisibility":true,\n\t\t\t\t"verified":true\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"verified":{"code":', '"oldPassword":{"code":'],
        notExpectedContent: <String>['"emailVisibility":{"code":'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1},
      ),
      ApiScenario(
        name: 'try to unset/downgrade email and verified fields (owner)',
        method: 'PATCH',
        url: '/api/collections/users/records/oap640cot4yru2s',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6Im9hcDY0MGNvdDR5cnUycyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.GfJo6EHIobgas_AXt-M-tj5IoQendPnrkMSe9ExuSEY'},
        body: '{\n\t\t\t\t"email":"",\n\t\t\t\t"verified":false\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"email":{"code":', '"verified":{"code":'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1},
      ),
      ApiScenario(
        name: 'try to change account managing fields by auth record with managing rights',
        method: 'PATCH',
        url: '/api/collections/nologin/records/phhq3wr65cap535',
        body: '{\n\t\t\t\t"email":"new@example.com",\n\t\t\t\t"password":"12345678",\n\t\t\t\t"passwordConfirm":"12345678",\n\t\t\t\t"name":"test_name",\n\t\t\t\t"emailVisibility":true,\n\t\t\t\t"verified":true\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 200,
        expectedContent: <String>['"email":"new@example.com"', '"name":"test_name"', '"emailVisibility":true', '"verified":true'],
        notExpectedContent: <String>['"tokenKey"', '"password"', '"passwordConfirm"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record record = app.findRecordById('nologin', 'phhq3wr65cap535');
				if (!await record.validatePassword('12345678')) {
					fail('Password update failed.');
				}
			},
      ),
      ApiScenario(
        name: 'update auth record with valid data by superuser',
        method: 'PATCH',
        url: '/api/collections/users/records/oap640cot4yru2s',
        body: '{\n\t\t\t\t"username":"test.valid",\n\t\t\t\t"email":"new@example.com",\n\t\t\t\t"password":"12345678",\n\t\t\t\t"passwordConfirm":"12345678",\n\t\t\t\t"rel":"achvryl401bhse3",\n\t\t\t\t"emailVisibility":true,\n\t\t\t\t"verified":false\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 200,
        expectedContent: <String>['"username":"test.valid"', '"email":"new@example.com"', '"rel":"achvryl401bhse3"', '"emailVisibility":true', '"verified":false'],
        notExpectedContent: <String>['"tokenKey"', '"password"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record record = app.findRecordById('users', 'oap640cot4yru2s');
				if (!await record.validatePassword('12345678')) {
					fail('Password update failed.');
				}
			},
      ),
      ApiScenario(
        name: 'update auth record with valid data by guest (empty update filter + auth origins check)',
        method: 'PATCH',
        url: '/api/collections/nologin/records/dc49k6jgejn40h3',
        body: '{\n\t\t\t\t"username":"test_new",\n\t\t\t\t"emailVisibility":true,\n\t\t\t\t"name":"test"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection nologin = app.findCollectionByNameOrId('nologin');



				for (int i = 0; i < 3; i++) {
					final AuthOrigin d = newAuthOrigin(app);
					d.setCollectionRef(nologin.id);
					d.setRecordRef('dc49k6jgejn40h3');
					d.setFingerprint('abc_$i');
					await app.save(d);
				}
			},
        expectedStatus: 200,
        expectedContent: <String>['"username":"test_new"', '"email":"test@example.com"', '"emailVisibility":true', '"verified":false', '"name":"test"'],
        notExpectedContent: <String>['"tokenKey"', '"password"', '"passwordConfirm"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record record = app.findRecordById('nologin', 'dc49k6jgejn40h3');


				final List<AuthOrigin> devices = app.findAllAuthOriginsByRecord(record);

				if (devices.length != 3) {
					fail('Expected 3 auth origins, got ${devices.length}');
				}
			},
      ),
      ApiScenario(
        name: 'success password change with oldPassword (+authOrigins reset check)',
        method: 'PATCH',
        url: '/api/collections/nologin/records/dc49k6jgejn40h3',
        body: '{\n\t\t\t\t"password":"123456789",\n\t\t\t\t"passwordConfirm":"123456789",\n\t\t\t\t"oldPassword":"1234567890"\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection nologin = app.findCollectionByNameOrId('nologin');



				for (int i = 0; i < 3; i++) {
					final AuthOrigin d = newAuthOrigin(app);
					d.setCollectionRef(nologin.id);
					d.setRecordRef('dc49k6jgejn40h3');
					d.setFingerprint('abc_$i');
					await app.save(d);
				}
			},
        expectedStatus: 200,
        expectedContent: <String>['"id":"dc49k6jgejn40h3"'],
        notExpectedContent: <String>['"tokenKey"', '"password"', '"passwordConfirm"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1, 'OnModelDelete': 3, 'OnModelDeleteExecute': 3, 'OnModelAfterDeleteSuccess': 3, 'OnRecordDelete': 3, 'OnRecordDeleteExecute': 3, 'OnRecordAfterDeleteSuccess': 3},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record record = app.findRecordById('nologin', 'dc49k6jgejn40h3');
				if (!await record.validatePassword('123456789')) {
					fail('Password update failed.');
				}


				final List<AuthOrigin> devices = app.findAllAuthOriginsByRecord(record);

				if (devices.isNotEmpty) {
					fail('Expected auth origins to be removed, got ${devices.length}');
				}
			},
      ),
      ApiScenario(
        name: 'update with hidden field as regular user',
        method: 'PATCH',
        url: '/api/collections/demo3/records/1tmknxy2868d869',
        body: '{\n\t\t\t\t"title": "test_update"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection col = app.findCollectionByNameOrId('demo3');



				col.fields.getByName('title')!.hidden = true;

				await app.save(col);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record record = app.findRecordById('demo3', '1tmknxy2868d869');



				{
final Object v = record.getString('title');
if (v != 'test1') {
					fail('Expected no title change, got $v');
				}}
			},
        expectedStatus: 200,
        expectedContent: <String>['"id":"1tmknxy2868d869"'],
        notExpectedContent: <String>['"title"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'update with hidden field as superuser',
        method: 'PATCH',
        url: '/api/collections/demo3/records/1tmknxy2868d869',
        body: '{\n\t\t\t\t"title": "test_update"\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection col = app.findCollectionByNameOrId('demo3');



				col.fields.getByName('title')!.hidden = true;

				await app.save(col);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record record = app.findRecordById('demo3', '1tmknxy2868d869');



				{
final Object v = record.getString('title');
if (v != 'test_update') {
					fail('Expected title ${'test_update'}, got $v');
				}}
			},
        expectedStatus: 200,
        expectedContent: <String>['"id":"1tmknxy2868d869"', '"title":"test_update"'],
        expectedEvents: <String, int>{'*': 0, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnModelValidate': 1, 'OnRecordValidate': 1, 'OnRecordEnrich': 1},
      ),
      ApiScenario(
        name: 'RateLimit rule - demo2:update',
        method: 'PATCH',
        url: '/api/collections/demo2/records/0yxhwia2amd8gec',
        body: '{"title":"new"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 100, label: '*:update'), RateLimitRule(maxRequests: 0, label: 'demo2:update')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'RateLimit rule - *:update',
        method: 'PATCH',
        url: '/api/collections/demo2/records/0yxhwia2amd8gec',
        body: '{"title":"new"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().rateLimits.enabled = true;
				app.settings().rateLimits.rules = <RateLimitRule>[RateLimitRule(maxRequests: 100, label: 'abc'), RateLimitRule(maxRequests: 0, label: '*:update')];
			},
        expectedStatus: 429,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'body > collection BodyLimit',
        method: 'PATCH',
        url: '/api/collections/demo1/records/imy661ixudk5izi',
        body: Uint8List(defaultMaxBodySize+5+20+2+1),
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection collection = app.findCollectionByNameOrId('demo1');




				final FileField fileOneField = collection.fields.getByName('file_one') as FileField;
				fileOneField.maxSize = 5;

				final FileField fileManyField = collection.fields.getByName('file_many') as FileField;
				fileManyField.maxSize = 10;
				fileManyField.maxSelect = 2;

				final JSONField jsonField = collection.fields.getByName('json') as JSONField;
				jsonField.maxSize = 2;

				await app.save(collection);

			},
        expectedStatus: 413,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'body <= collection BodyLimit',
        method: 'PATCH',
        url: '/api/collections/demo1/records/imy661ixudk5izi',
        body: Uint8List(defaultMaxBodySize+5+20+2),
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final Collection collection = app.findCollectionByNameOrId('demo1');




				final FileField fileOneField = collection.fields.getByName('file_one') as FileField;
				fileOneField.maxSize = 5;

				final FileField fileManyField = collection.fields.getByName('file_many') as FileField;
				fileManyField.maxSize = 10;
				fileManyField.maxSelect = 2;

				final JSONField jsonField = collection.fields.getByName('json') as JSONField;
				jsonField.maxSize = 2;

				await app.save(collection);

			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
