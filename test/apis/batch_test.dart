// Ported from: apis/batch_test.go

import 'dart:typed_data';

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/tools/router/unmarshal_request_data.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/request.dart';
import '../support/test_app.dart';

void main() {
  group('BatchRequest', () {
    final (Uint8List formData, MultipartWriter mp) = mockMultipartData(
        <String, String>{
          jsonPayloadKey: '{\n\t\t\t\t"requests":[\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo3/records", "body": {"title": "batch1"}},\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo3/records", "body": {"title": "batch2"}},\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo3/records", "body": {"title": "batch3"}},\n\t\t\t\t\t{"method":"PATCH", "url":"/api/collections/demo3/records/lcl9d87w22ml6jy", "body": {"files-": "test_FLurQTgrY8.txt"}}\n\t\t\t\t]\n\t\t\t}',
        }, <String>[
        'requests.0.files',
        'requests.0.files',
        'requests.0.files',
        'requests[2].files']);

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'disabled batch requets',
        method: 'POST',
        url: '/api/batch',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().batch.enabled = false;
			},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'max request limits reached',
        method: 'POST',
        url: '/api/batch',
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"GET", "url":"/test1"},\n\t\t\t\t\t{"method":"GET", "url":"/test2"},\n\t\t\t\t\t{"method":"GET", "url":"/test3"}\n\t\t\t\t]\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().batch.enabled = true;
				app.settings().batch.maxRequests = 2;
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"requests":{"code":"validation_length_too_long"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'trigger requests validations',
        method: 'POST',
        url: '/api/batch',
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{},\n\t\t\t\t\t{"method":"GET", "url":"/valid"},\n\t\t\t\t\t{"method":"invalid", "url":"/valid"},\n\t\t\t\t\t{"method":"POST", "url":"${'a' * (2001)}"}\n\t\t\t\t]\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().batch.enabled = true;
				app.settings().batch.maxRequests = 100;
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"requests":{', '"0":{"method":{"code":"validation_required"', '"2":{"method":{"code":"validation_in_invalid"', '"3":{"url":{"code":"validation_length_too_long"'],
        notExpectedContent: <String>['"1":'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'unknown batch request action',
        method: 'POST',
        url: '/api/batch',
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"GET", "url":"/api/health"}\n\t\t\t\t]\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"requests":{', '0":{"code":"batch_request_failed"', '"response":{'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1},
      ),
      ApiScenario(
        name: 'base 2 successful and 1 failed (public collection)',
        method: 'POST',
        url: '/api/batch',
        body: '{\n\t\t\t\t"requests": [\n                    {"method":"POST", "url":"/api/collections/demo2/records", "body": {"title": "batch1"}},\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo2/records", "body": {"title": "batch2"}},\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo2/records", "body": {"title": ""}}\n\t\t\t\t]\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"response":{', '"2":{"code":"batch_request_failed"', '"response":{"data":{"title":{"code":"validation_required"'],
        notExpectedContent: <String>['"0":', '"1":'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1, 'OnRecordCreateRequest': 3, 'OnModelCreate': 3, 'OnModelCreateExecute': 2, 'OnModelAfterCreateError': 3, 'OnModelValidate': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 2, 'OnRecordAfterCreateError': 3, 'OnRecordValidate': 3, 'OnRecordEnrich': 2},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<Record> records = app.findRecordsByFilter('demo2', 'title~"batch"', '', 0, 0);


				if (records.isNotEmpty) {
					fail('Expected no batch records to be persisted, got ${records.length}');
				}
			},
      ),
      ApiScenario(
        name: 'base 4 successful (public collection)',
        method: 'POST',
        url: '/api/batch',
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo2/records", "body": {"title": "batch1"}},\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo2/records", "body": {"title": "batch2"}},\n\t\t\t\t\t{"method":"PUT", "url":"/api/collections/demo2/records", "body": {"title": "batch3"}},\n\t\t\t\t\t{"method":"PUT", "url":"/api/collections/demo2/records?fields=*,id:excerpt(4,true)", "body": {"id":"achvryl401bhse3","title": "batch4"}}\n\t\t\t\t]\n\t\t\t}',
        expectedStatus: 200,
        expectedContent: <String>['"title":"batch1"', '"title":"batch2"', '"title":"batch3"', '"title":"batch4"', '"id":"achv..."', '"active":false', '"active":true', '"status":200', '"body":{'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1, 'OnModelValidate': 4, 'OnRecordValidate': 4, 'OnRecordEnrich': 4, 'OnRecordCreateRequest': 3, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnRecordUpdateRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<Record> records = app.findRecordsByFilter('demo2', 'title~"batch"', '', 0, 0);


				if (records.length != 4) {
					fail('Expected 3 batch records to be persisted, got ${records.length}');
				}
			},
      ),
      ApiScenario(
        name: 'mixed create/update/delete (non-superuser rule failure)',
        method: 'POST',
        url: '/api/batch',
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo2/records", "body": {"title": "batch_create"}},\n\t\t\t\t\t{"method":"DELETE", "url":"/api/collections/demo2/records/achvryl401bhse3"},\n\t\t\t\t\t{"method":"PATCH", "url":"/api/collections/demo3/records/1tmknxy2868d869", "body": {"title": "batch_update"}}\n\t\t\t\t]\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"requests":{', '"2":{"code":"batch_request_failed"', '"response":{'],
        notExpectedContent: <String>['"0":', '"1":'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateError': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteError': 1, 'OnModelValidate': 1, 'OnRecordCreateRequest': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateError': 1, 'OnRecordDeleteRequest': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteError': 1, 'OnRecordEnrich': 1, 'OnRecordValidate': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				Object? err = await errOf(() => app.findFirstRecordByFilter('demo2', 'title="batch_create"'));
				if (err == null) {
					fail('Expected record to not be created');
				}

				err = await errOf(() => app.findFirstRecordByFilter('demo3', 'title="batch_update"'));
				if (err == null) {
					fail('Expected record to not be updated');
				}

				err = await errOf(() => app.findRecordById('demo2', 'achvryl401bhse3'));
				if (err != null) {
					fail('Expected record to not be deleted');
				}
			},
      ),
      ApiScenario(
        name: 'mixed create/update/delete (superuser rule failure)',
        method: 'POST',
        url: '/api/batch',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"DELETE", "url":"/api/collections/demo2/records/achvryl401bhse3", "headers": {"Authorization": "ignored"}},\n\t\t\t\t\t{"method":"PATCH", "url":"/api/collections/demo3/records/1tmknxy2868d869", "body": {"title": "batch_update"}, "headers": {"Authorization": "ignored"}},\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/_superusers/records", "body": {"email":"test_batch@example.com","password":"1234567890"}}\n\t\t\t\t]\n\t\t\t}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"requests":{', '"2":{"code":"batch_request_failed"', '403'],
        notExpectedContent: <String>['"0":', '"1":'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateError': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteError': 1, 'OnModelValidate': 1, 'OnRecordUpdateRequest': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateError': 1, 'OnRecordDeleteRequest': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteError': 1, 'OnRecordEnrich': 1, 'OnRecordValidate': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				Object? err = await errOf(() => app.findRecordById('demo2', 'achvryl401bhse3'));
				if (err != null) {
					fail('Expected record to not be deleted');
				}

				err = await errOf(() => app.findFirstRecordByFilter('demo3', 'title="batch_update"'));
				if (err == null) {
					fail('Expected record to not be updated');
				}

				err = await errOf(() => app.findAuthRecordByEmail(collectionNameSuperusers, 'test_batch@example.com'));
				if (err == null) {
					fail('Expected superuser to not be created');
				}
			},
      ),
      ApiScenario(
        name: 'mixed create/update/delete (rules success)',
        method: 'POST',
        url: '/api/batch',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0'},
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo2/records", "body": {"title": "batch_create"}, "headers": {"Authorization": "ignored"}},\n\t\t\t\t\t{"method":"DELETE", "url":"/api/collections/demo2/records/achvryl401bhse3", "headers": {"Authorization": "ignored"}},\n\t\t\t\t\t{"method":"PATCH", "url":"/api/collections/demo3/records/1tmknxy2868d869", "body": {"title": "batch_update"}, "headers": {"Authorization": "ignored"}}\n\t\t\t\t]\n\t\t\t}',
        expectedStatus: 200,
        expectedContent: <String>['"title":"batch_create"', '"title":"batch_update"', '"status":200', '"status":204', '"body":{', '"body":null'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 2, 'OnRecordCreateRequest': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordDeleteRequest': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteSuccess': 1, 'OnRecordUpdateRequest': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnRecordValidate': 2, 'OnRecordEnrich': 2},
        afterTestFunc: (TestApp app, TestResponse res) async {
				Object? err = await errOf(() => app.findFirstRecordByFilter('demo2', 'title="batch_create"'));
				if (err != null) {
					fail('$err');
				}

				err = await errOf(() => app.findFirstRecordByFilter('demo3', 'title="batch_update"'));
				if (err != null) {
					fail('$err');
				}

				err = await errOf(() => app.findRecordById('demo2', 'achvryl401bhse3'));
				if (err == null) {
					fail('Expected record to be deleted');
				}
			},
      ),
      ApiScenario(
        name: 'mixed create/update/delete (superuser auth)',
        method: 'POST',
        url: '/api/batch',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo2/records", "body": {"title": "batch_create"}},\n\t\t\t\t\t{"method":"DELETE", "url":"/api/collections/demo2/records/achvryl401bhse3"},\n\t\t\t\t\t{"method":"PATCH", "url":"/api/collections/demo3/records/1tmknxy2868d869", "body": {"title": "batch_update"}}\n\t\t\t\t]\n\t\t\t}',
        expectedStatus: 200,
        expectedContent: <String>['"title":"batch_create"', '"title":"batch_update"', '"status":200', '"status":204', '"body":{', '"body":null'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelDelete': 1, 'OnModelDeleteExecute': 1, 'OnModelAfterDeleteSuccess': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 2, 'OnRecordCreateRequest': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordDeleteRequest': 1, 'OnRecordDelete': 1, 'OnRecordDeleteExecute': 1, 'OnRecordAfterDeleteSuccess': 1, 'OnRecordUpdateRequest': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnRecordValidate': 2, 'OnRecordEnrich': 2},
        afterTestFunc: (TestApp app, TestResponse res) async {
				Object? err = await errOf(() => app.findFirstRecordByFilter('demo2', 'title="batch_create"'));
				if (err != null) {
					fail('$err');
				}

				err = await errOf(() => app.findFirstRecordByFilter('demo3', 'title="batch_update"'));
				if (err != null) {
					fail('$err');
				}

				err = await errOf(() => app.findRecordById('demo2', 'achvryl401bhse3'));
				if (err == null) {
					fail('Expected record to be deleted');
				}
			},
      ),
      ApiScenario(
        name: 'cascade delete/update',
        method: 'POST',
        url: '/api/batch',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"DELETE", "url":"/api/collections/demo3/records/1tmknxy2868d869"},\n\t\t\t\t\t{"method":"DELETE", "url":"/api/collections/demo3/records/mk5fmymtx4wsprk"}\n\t\t\t\t]\n\t\t\t}',
        expectedStatus: 200,
        expectedContent: <String>['"status":204', '"body":null'],
        notExpectedContent: <String>['"status":200', '"body":{'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1, 'OnModelDelete': 3, 'OnModelDeleteExecute': 3, 'OnModelAfterDeleteSuccess': 3, 'OnModelUpdate': 5, 'OnModelUpdateExecute': 5, 'OnModelAfterUpdateSuccess': 5, 'OnRecordDeleteRequest': 2, 'OnRecordDelete': 3, 'OnRecordDeleteExecute': 3, 'OnRecordAfterDeleteSuccess': 3, 'OnRecordUpdate': 5, 'OnRecordUpdateExecute': 5, 'OnRecordAfterUpdateSuccess': 5},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<String> ids = <String>[
					'1tmknxy2868d869',
					'mk5fmymtx4wsprk',
					'qzaqccwrmva4o1n',
				];

				for (final String id in ids) {
					Object? err = await errOf(() => app.findRecordById('demo2', id));
					if (err == null) {
						fail('Expected record $id to be deleted');
					}
				}
			},
      ),
      ApiScenario(
        name: 'transaction timeout',
        method: 'POST',
        url: '/api/batch',
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo2/records", "body": {"title": "batch1"}},\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo2/records", "body": {"title": "batch2"}}\n\t\t\t\t]\n\t\t\t}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().batch.timeout = 1;
				app.onRecordCreateRequest(<String>['demo2']).bindFunc((RecordRequestEvent e) async {
					await Future<void>.delayed(const Duration(milliseconds: 600));
					return e.next();
				});
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1, 'OnRecordCreateRequest': 2, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateError': 1, 'OnModelValidate': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateError': 1, 'OnRecordEnrich': 1, 'OnRecordValidate': 1},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final List<Record> records = app.findRecordsByFilter('demo2', 'title~"batch"', '', 0, 0);


				if (records.isNotEmpty) {
					fail('Expected 0 batch records to be persisted, got ${records.length}');
				}
			},
      ),
      ApiScenario(
        name: 'multipart/form-data + file upload',
        method: 'POST',
        url: '/api/batch',
        body: formData,
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6ImdrMzkwcWVnczR5NDd3biIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoidjg1MXE0cjc5MHJoa25sIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.0ONnm_BsvPRZyDNT31GN1CKUB6uQRxvVvQ-Wc9AZfG0', 'Content-Type': mp.formDataContentType()},
        expectedStatus: 200,
        expectedContent: <String>['"title":"batch1"', '"title":"batch2"', '"title":"batch3"', '"id":"lcl9d87w22ml6jy"', '"files":["300_UhLKX91HVb.png"]', '"tmpfile_', '"status":200', '"body":{'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1, 'OnModelCreate': 3, 'OnModelCreateExecute': 3, 'OnModelAfterCreateSuccess': 3, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 4, 'OnRecordCreateRequest': 3, 'OnRecordUpdateRequest': 1, 'OnRecordCreate': 3, 'OnRecordCreateExecute': 3, 'OnRecordAfterCreateSuccess': 3, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnRecordValidate': 4, 'OnRecordEnrich': 4},
        afterTestFunc: (TestApp app, TestResponse res) async {
				final Record batch1 = app.findFirstRecordByFilter('demo3', 'title="batch1"');

				final List<String> batch1Files = batch1.getStringSlice('files');
				if (batch1Files.length != 3) {
					fail('Expected 3 batch1 file(s), got ${batch1Files.length}');
				}

				final Record batch2 = app.findFirstRecordByFilter('demo3', 'title="batch2"');

				final List<String> batch2Files = batch2.getStringSlice('files');
				if (batch2Files.isNotEmpty) {
					fail('Expected 0 batch2 file(s), got ${batch2Files.length}');
				}

				final Record batch3 = app.findFirstRecordByFilter('demo3', 'title="batch3"');

				final List<String> batch3Files = batch3.getStringSlice('files');
				if (batch3Files.length != 1) {
					fail('Expected 1 batch3 file(s), got ${batch3Files.length}');
				}

				final Record batch4 = app.findRecordById('demo3', 'lcl9d87w22ml6jy');

				final List<String> batch4Files = batch4.getStringSlice('files');
				if (batch4Files.length != 1) {
					fail('Expected 1 batch4 file(s), got ${batch4Files.length}');
				}
			},
      ),
      ApiScenario(
        name: 'create/update with expand query params',
        method: 'POST',
        url: '/api/batch',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo5/records?expand=rel_one", "body": {"total": 9, "rel_one":"qzaqccwrmva4o1n"}},\n\t\t\t\t\t{"method":"PATCH", "url":"/api/collections/demo5/records/qjeql998mtp1azp?expand=rel_many", "body": {"total": 10}}\n\t\t\t\t]\n\t\t\t}',
        expectedStatus: 200,
        expectedContent: <String>['"body":{', '"id":"qjeql998mtp1azp"', '"id":"qzaqccwrmva4o1n"', '"id":"i9naidtvr6qsgb4"', '"expand":{"rel_one"', '"expand":{"rel_many"'],
        expectedEvents: <String, int>{'*': 0, 'OnBatchRequest': 1, 'OnModelCreate': 1, 'OnModelCreateExecute': 1, 'OnModelAfterCreateSuccess': 1, 'OnModelUpdate': 1, 'OnModelUpdateExecute': 1, 'OnModelAfterUpdateSuccess': 1, 'OnModelValidate': 2, 'OnRecordCreateRequest': 1, 'OnRecordUpdateRequest': 1, 'OnRecordCreate': 1, 'OnRecordCreateExecute': 1, 'OnRecordAfterCreateSuccess': 1, 'OnRecordUpdate': 1, 'OnRecordUpdateExecute': 1, 'OnRecordAfterUpdateSuccess': 1, 'OnRecordValidate': 2, 'OnRecordEnrich': 5},
      ),
      ApiScenario(
        name: 'check body limit middleware',
        method: 'POST',
        url: '/api/batch',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        body: '{\n\t\t\t\t"requests": [\n\t\t\t\t\t{"method":"POST", "url":"/api/collections/demo5/records?expand=rel_one", "body": {"total": 9, "rel_one":"qzaqccwrmva4o1n"}},\n\t\t\t\t\t{"method":"PATCH", "url":"/api/collections/demo5/records/qjeql998mtp1azp?expand=rel_many", "body": {"total": 10}}\n\t\t\t\t]\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().batch.maxBodySize = 10;
			},
        expectedStatus: 413,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
