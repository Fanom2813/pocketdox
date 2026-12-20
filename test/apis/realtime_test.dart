// Ported from: apis/realtime_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'package:pocketdox/app/http/controllers/realtime.controller.dart';
import 'package:pocketdox/src/tools/errors.dart';
import 'package:pocketdox/src/tools/subscriptions/client.dart';
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/routes/pocket_router.dart';
import 'package:pocketdox/src/core/collection_model.dart';
import 'package:pocketdox/src/core/db_model.dart';
import 'package:pocketdox/src/core/field_autodate.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/record_proxy.dart';
import 'package:pocketdox/src/tools/dbx/executor.dart' show DbRow;
import 'package:pocketdox/src/tools/dbx/expression.dart';
import 'package:pocketdox/src/tools/subscriptions/message.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('RealtimeConnect', () {
    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        method: 'GET',
        url: '/api/realtime',
        timeout: const Duration(milliseconds: 100),
        headers: <String, String>{'x-test-ip': '127.0.0.2'},
        expectedStatus: 200,
        expectedContent: <String>['id:', 'event:PB_CONNECT', 'data:{"clientId":'],
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeConnectRequest': 1, 'OnRealtimeMessageSend': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().trustedProxy.headers = <String>['x-test-ip'];

				app.onRealtimeConnectRequest().bindFunc((RealtimeConnectRequestEvent e) async {
					{
final Object? ip = e.client.get(realtimeClientIPKey);
if (ip != '127.0.0.2') {
						fail('Expected IP ${'127.0.0.2'}, got $ip');
					}}

					return e.next();
				});
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.subscriptionsBroker().clients().length != 0) {
					fail('Expected the subscribers to be removed after connection close, found ${app.subscriptionsBroker().clients().length}');
				}
			},
      ),
      ApiScenario(
        name: 'PB_CONNECT interrupt',
        method: 'GET',
        url: '/api/realtime',
        timeout: const Duration(milliseconds: 100),
        expectedStatus: 200,
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeConnectRequest': 1, 'OnRealtimeMessageSend': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRealtimeMessageSend().bindFunc((RealtimeMessageEvent e) async {
					if (e.message.name == 'PB_CONNECT') {
						throw const MessageException('PB_CONNECT error');
					}
					return e.next();
				});
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.subscriptionsBroker().clients().length != 0) {
					fail('Expected the subscribers to be removed after connection close, found ${app.subscriptionsBroker().clients().length}');
				}
			},
      ),
      ApiScenario(
        name: 'Skipping/ignoring messages',
        method: 'GET',
        url: '/api/realtime',
        timeout: const Duration(milliseconds: 100),
        expectedStatus: 200,
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeConnectRequest': 1, 'OnRealtimeMessageSend': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.onRealtimeMessageSend().bindFunc((RealtimeMessageEvent e) async {
					return;
				});
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				if (app.subscriptionsBroker().clients().length != 0) {
					fail('Expected the subscribers to be removed after connection close, found ${app.subscriptionsBroker().clients().length}');
				}
			},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  group('RealtimeSubscribe', () {
    final DefaultClient client = DefaultClient();
    
      Future<void> resetClient() async {
        client.unsubscribe();
        client.unset(realtimeClientAuthKey);
        client.unset(realtimeClientIPKey);
      }
    
      final List<String> validSubscriptionsLimit = List<String>.generate(1000, (int i) => '"$i"');
      final List<String> invalidSubscriptionsLimit = List<String>.generate(1001, (int i) => '"$i"');

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'missing client',
        method: 'POST',
        url: '/api/realtime',
        body: '{"clientId":"missing","subscriptions":["test1", "test2"]}',
        expectedStatus: 404,
        expectedContent: <String>['"data":{}'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'empty data',
        method: 'POST',
        url: '/api/realtime',
        body: '{}',
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"clientId":{"code":"validation_required'],
        notExpectedContent: <String>['"subscriptions"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'existing client with invalid subscriptions limit',
        method: 'POST',
        url: '/api/realtime',
        body: '{\n\t\t\t\t"clientId": "' + client.id() + '",\n\t\t\t\t"subscriptions": [' + invalidSubscriptionsLimit.join(',') + ']\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				resetClient();
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"subscriptions":{"code":"validation_length_too_long"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'existing client with valid subscriptions limit',
        method: 'POST',
        url: '/api/realtime',
        body: '{\n\t\t\t\t"clientId": "' + client.id() + '",\n\t\t\t\t"subscriptions": [' + validSubscriptionsLimit.join(',') + ']\n\t\t\t}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeSubscribeRequest': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				client.subscribe(<String>['test0']);
				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				addTearDown(resetClient);

				if (client.subscriptions().length != validSubscriptionsLimit.length) {
					fail('Expected ${validSubscriptionsLimit.length} subscriptions, got ${client.subscriptions().length}');
				}

				if (client.hasSubscription('test0')) {
					fail('Expected old subscriptions to be replaced');
				}
			},
      ),
      ApiScenario(
        name: 'existing client with invalid topic length',
        method: 'POST',
        url: '/api/realtime',
        body: '{\n\t\t\t\t"clientId": "' + client.id() + '",\n\t\t\t\t"subscriptions": ["abc", "' + ('a' * (2501)) + '"]\n\t\t\t}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				resetClient();
			},
        expectedStatus: 400,
        expectedContent: <String>['"data":{', '"subscriptions":{"1":{"code":"validation_length_too_long"'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'existing client with different IP',
        method: 'POST',
        url: '/api/realtime',
        body: '{\n\t\t\t\t"clientId":"' + client.id() + '",\n\t\t\t\t"subscriptions":["test"]\n\t\t\t}',
        headers: <String, String>{'x-test-ip': '127.0.0.2'},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeSubscribeRequest': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().trustedProxy.headers = <String>['x-test-ip'];


				client.set(realtimeClientIPKey, '127.0.0.1');

				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				addTearDown(resetClient);

				final subscriptions = client.subscriptions();
				if (!subscriptions.containsKey('test') || subscriptions.length > 1) {
					fail('Expected to find only subscription \'test\', got $subscriptions');
				}
			},
      ),
      ApiScenario(
        name: 'existing client with valid topic length',
        method: 'POST',
        url: '/api/realtime',
        body: '{\n\t\t\t\t"clientId": "' + client.id() + '",\n\t\t\t\t"subscriptions": ["abc", "' + ('a' * (2500)) + '"]\n\t\t\t}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeSubscribeRequest': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				client.subscribe(<String>['test0']);
				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				addTearDown(resetClient);

				if (client.subscriptions().length != 2) {
					fail('Expected 2 subscriptions, got ${client.subscriptions().length}');
				}

				if (client.hasSubscription('test0')) {
					fail('Expected old subscriptions to be replaced');
				}
			},
      ),
      ApiScenario(
        name: 'existing client - empty subscriptions',
        method: 'POST',
        url: '/api/realtime',
        body: '{"clientId":"' + client.id() + '","subscriptions":[]}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeSubscribeRequest': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				client.subscribe(<String>['test0']);
				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				addTearDown(resetClient);

				if (client.subscriptions().length != 0) {
					fail('Expected no subscriptions, got ${client.subscriptions().length}');
				}
			},
      ),
      ApiScenario(
        name: 'existing client - 2 new subscriptions',
        method: 'POST',
        url: '/api/realtime',
        body: '{"clientId":"' + client.id() + '","subscriptions":["test1", "test2"]}',
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeSubscribeRequest': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				client.subscribe(<String>['test0']);
				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				addTearDown(resetClient);

				final expectedSubs = <String>['test1', 'test2'];
				if (expectedSubs.length != client.subscriptions().length) {
					fail('Expected subscriptions $expectedSubs, got ${client.subscriptions()}');
				}

				for (final s in expectedSubs) {
					if (!client.hasSubscription(s)) {
						fail('Cannot find $s subscription in ${client.subscriptions()}');
					}
				}
			},
      ),
      ApiScenario(
        name: 'existing client - guest -> authorized superuser',
        method: 'POST',
        url: '/api/realtime',
        body: '{"clientId":"' + client.id() + '","subscriptions":["test1", "test2"]}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6InN5d2JoZWNuaDQ2cmhtMCIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoicGJjXzMxNDI2MzU4MjMiLCJleHAiOjI1MjQ2MDQ0NjEsInJlZnJlc2hhYmxlIjp0cnVlfQ.UXgO3j-0BumcugrFjbd7j0M4MQvbrLggLlcu_YNGjoY'},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeSubscribeRequest': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				addTearDown(resetClient);

				final Record? authRecord = client.get(realtimeClientAuthKey) as Record?;
				if (authRecord == null || !authRecord.isSuperuser()) {
					fail('Expected superuser auth record, got $authRecord');
				}
			},
      ),
      ApiScenario(
        name: 'existing client - guest -> authorized regular auth record',
        method: 'POST',
        url: '/api/realtime',
        body: '{"clientId":"' + client.id() + '","subscriptions":["test1", "test2"]}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeSubscribeRequest': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				addTearDown(resetClient);

				final Record? authRecord = client.get(realtimeClientAuthKey) as Record?;
				if (authRecord == null) {
					fail('Expected regular user auth record, got $authRecord');
				}
			},
      ),
      ApiScenario(
        name: 'existing client - same auth',
        method: 'POST',
        url: '/api/realtime',
        body: '{"clientId":"' + client.id() + '","subscriptions":["test1", "test2"]}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 204,
        expectedEvents: <String, int>{'*': 0, 'OnRealtimeSubscribeRequest': 1},
        beforeTestFunc: (TestApp app, ServeEvent e) async {

				final user = app.findAuthRecordByEmail('users', 'test@example.com');


				client.set(realtimeClientAuthKey, user);

				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				addTearDown(resetClient);

				final Record? authRecord = client.get(realtimeClientAuthKey) as Record?;
				if (authRecord == null) {
					fail('Expected auth record model, got nil');
				}
			},
      ),
      ApiScenario(
        name: 'existing client - mismatched auth',
        method: 'POST',
        url: '/api/realtime',
        body: '{"clientId":"' + client.id() + '","subscriptions":["test1", "test2"]}',
        headers: <String, String>{'Authorization': 'eyJhbGciOiJIUzI1NiJ9.eyJpZCI6IjRxMXhsY2xtZmxva3UzMyIsInR5cGUiOiJhdXRoIiwiY29sbGVjdGlvbklkIjoiX3BiX3VzZXJzX2F1dGhfIiwiZXhwIjoyNTI0NjA0NDYxLCJyZWZyZXNoYWJsZSI6dHJ1ZX0.ZT3F0Z3iM-xbGgSG3LEKiEzHrPHr8t8IuHLZGGNuxLo'},
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final user = app.findAuthRecordByEmail('users', 'test2@example.com');


				client.set(realtimeClientAuthKey, user);

				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				addTearDown(resetClient);

				final Record? authRecord = client.get(realtimeClientAuthKey) as Record?;
				if (authRecord == null) {
					fail('Expected auth record model, got nil');
				}
			},
      ),
      ApiScenario(
        name: 'existing client - unauthorized client',
        method: 'POST',
        url: '/api/realtime',
        body: '{"clientId":"' + client.id() + '","subscriptions":["test1", "test2"]}',
        expectedStatus: 403,
        expectedContent: <String>['"data":{}'],
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				final user = app.findAuthRecordByEmail('users', 'test2@example.com');


				client.set(realtimeClientAuthKey, user);

				app.subscriptionsBroker().register(client);
			},
        afterTestFunc: (TestApp app, TestResponse res) async {
				addTearDown(resetClient);

				final Record? authRecord = client.get(realtimeClientAuthKey) as Record?;
				if (authRecord == null) {
					fail('Expected auth record model, got nil');
				}
			},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });

  test('realtimeAuthRecordDeleteEvent', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    // init realtime handlers
    newRouter(testApp);

    final Record authRecord1 = testApp.findAuthRecordByEmail('users', 'test@example.com');
    final Record authRecord2 = testApp.findAuthRecordByEmail('users', 'test2@example.com');

    final DefaultClient client1 = DefaultClient()..set(realtimeClientAuthKey, authRecord1);
    testApp.subscriptionsBroker().register(client1);

    final DefaultClient client2 = DefaultClient()..set(realtimeClientAuthKey, authRecord1);
    testApp.subscriptionsBroker().register(client2);

    final DefaultClient client3 = DefaultClient()..set(realtimeClientAuthKey, authRecord2);
    testApp.subscriptionsBroker().register(client3);

    // mock delete event
    final ModelEvent e = ModelEvent()
      ..app = testApp
      ..type = modelEventTypeDelete
      ..model = authRecord1;

    await testApp.onModelAfterDeleteSuccess().trigger(e);

    final int total = testApp.subscriptionsBroker().clients().length;
    if (total != 3) {
      fail('Expected 3 subscription clients, found $total');
    }

    final Object? auth1 = client1.get(realtimeClientAuthKey);
    if (auth1 != null) {
      fail('[client1] Expected the auth state to be unset, found $auth1');
    }

    final Object? auth2 = client2.get(realtimeClientAuthKey);
    if (auth2 != null) {
      fail('[client2] Expected the auth state to be unset, found $auth2');
    }

    final Object? auth3 = client3.get(realtimeClientAuthKey);
    if (auth3 == null || (auth3 as Record).id != authRecord2.id) {
      fail('[client3] Expected the auth state to be left unchanged, found $auth3');
    }
  });

  test('realtimeAuthRecordUpdateEvent', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    // init realtime handlers
    newRouter(testApp);

    final Record authRecord1 = testApp.findAuthRecordByEmail('users', 'test@example.com');

    final DefaultClient client = DefaultClient()..set(realtimeClientAuthKey, authRecord1);
    testApp.subscriptionsBroker().register(client);

    // refetch the authRecord and change its name
    final Record authRecord2 = testApp.findAuthRecordByEmail('users', 'test@example.com');

    const String newName = 'test_new_name';
    authRecord2.set('name', newName);

    await testApp.save(authRecord2);

    final Record? clientAuthRecord = client.get(realtimeClientAuthKey) as Record?;
    if (clientAuthRecord!.get('name') != newName) {
      fail('Expected authRecord with name $newName, got ${clientAuthRecord.get('name')}');
    }
  });

  test('realtimeRecordHiddenFields', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    // init realtime handlers
    newRouter(testApp);

    // create temp collection with hidden fields
    final Collection testCollection = newBaseCollection('test_realtime')
      ..listRule = "@request.auth.id != ''";
    testCollection.fields
      ..add(TextField()..name = 'public')
      ..add(TextField()
        ..name = 'hidden'
        ..hidden = true);
    await testApp.save(testCollection);

    final String testSubscription = '${testCollection.name}/*';

    // register guest subscriber
    final DefaultClient guestClient = DefaultClient()..subscribe(<String>[testSubscription]);
    testApp.subscriptionsBroker().register(guestClient);

    // register regular user subscriber
    final Record regular = testApp.findAuthRecordByEmail('users', 'test@example.com');
    final DefaultClient regularClient = DefaultClient()
      ..set(realtimeClientAuthKey, regular)
      ..subscribe(<String>[testSubscription]);
    testApp.subscriptionsBroker().register(regularClient);

    // register superuser subscriber
    final Record superuser = testApp.findAuthRecordByEmail(collectionNameSuperusers, 'test@example.com');
    final DefaultClient superuserClient = DefaultClient()
      ..set(realtimeClientAuthKey, superuser)
      ..subscribe(<String>[testSubscription]);
    testApp.subscriptionsBroker().register(superuserClient);

    final Map<String, int> enrichCalls = <String, int>{};
    testApp.onRecordEnrich(<String>[testCollection.name]).bindFunc((RecordEnrichEvent e) async {
      final String id = e.requestInfo.auth?.id ?? '';
      enrichCalls[id] = (enrichCalls[id] ?? 0) + 1;
      return e.next();
    });

    // collect first received messages
    final Future<String> regularMessageData = regularClient.channel().first.then((Message m) => utf8.decode(m.data));
    final Future<String> superuserMessageData = superuserClient.channel().first.then((Message m) => utf8.decode(m.data));

    // broadcast create message
    final Record testRecord = newRecord(testCollection)
      ..set('public', 'test1')
      ..set('hidden', 'test2');
    await testApp.save(testRecord);

    // wait for the events
    final List<String> messages = await Future.wait(<Future<String>>[regularMessageData, superuserMessageData])
        .timeout(const Duration(seconds: 3), onTimeout: () => fail('realtime test messages timeout'));
    final String regularData = messages[0];
    final String superuserData = messages[1];

    if (enrichCalls.length != 2) {
      fail('Expected 2 enrich hook calls, got ${enrichCalls.length}');
    }

    if (enrichCalls[regular.id] != 1) {
      fail('Expected exactly 1 regular user enrich hook call, got ${enrichCalls[regular.id]}');
    }

    if (enrichCalls[superuser.id] != 1) {
      fail('Expected exactly 1 superuser enrich hook call, got ${enrichCalls[superuser.id]}');
    }

    // validate messages content
    final Map<String, bool> scenarios = <String, bool>{
      'regular message public field should exist': regularData.contains('"public":'),
      'regular message hidden field should NOT exist': !regularData.contains('"hidden":'),
      'superuser message public field should exist': superuserData.contains('"public":'),
      'superuser message hidden field should exist': superuserData.contains('"hidden":'),
    };
    scenarios.forEach((String name, bool valid) {
      if (!valid) {
        fail('Invalid realtime message expectation: $name');
      }
    });
  });

  test('realtimeAuthRecordUnsetOnTokenKeyRefresh', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    // init realtime handlers
    newRouter(testApp);

    final Record authRecord1 = testApp.findAuthRecordByEmail('users', 'test@example.com');

    final DefaultClient client = DefaultClient()..set(realtimeClientAuthKey, authRecord1);
    testApp.subscriptionsBroker().register(client);

    // refetch the authRecord and refresh its tokenKey
    final Record authRecord2 = testApp.findAuthRecordByEmail('users', 'test@example.com')..refreshTokenKey();

    await testApp.save(authRecord2);

    final Record? clientAuthRecord = client.get(realtimeClientAuthKey) as Record?;
    if (clientAuthRecord != null) {
      fail('Expected authRecord to be unset, got ${clientAuthRecord.email()}');
    }
  });

  test('realtimeAuthRecordUnsetOnCollectionSecretChange', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    // init realtime handlers
    newRouter(testApp);

    final Collection usersCollection = testApp.findCollectionByNameOrId('users');
    final Collection clientsCollection = testApp.findCollectionByNameOrId('clients');

    final Record authRecord1 = testApp.findAuthRecordByEmail(usersCollection, 'test@example.com');
    final DefaultClient client1 = DefaultClient()..set(realtimeClientAuthKey, authRecord1);

    final Record authRecord2 = testApp.findAuthRecordByEmail(usersCollection, 'test@example.com');
    final DefaultClient client2 = DefaultClient()..set(realtimeClientAuthKey, authRecord2);

    final Record authRecord3 = testApp.findAuthRecordByEmail(clientsCollection, 'test@example.com');
    final DefaultClient client3 = DefaultClient()..set(realtimeClientAuthKey, authRecord3);

    final Map<Record, DefaultClient> clientMocks = <Record, DefaultClient>{
      authRecord1: client1,
      authRecord2: client2,
      authRecord3: client3,
    };
    for (final DefaultClient client in clientMocks.values) {
      testApp.subscriptionsBroker().register(client);
    }

    // change the secret of the users collection (should trigger unset)
    usersCollection.authToken.secret = 'a' * 30;
    await testApp.save(usersCollection);

    // change something else of the clients collection (shouldn't trigger unset)
    clientsCollection.listRule = null;
    await testApp.save(clientsCollection);

    final Map<Record, bool> expectations = <Record, bool>{
      // record -> unset
      authRecord1: true,
      authRecord2: true,
      authRecord3: false,
    };
    expectations.forEach((Record record, bool expectedUnset) {
      final Record? clientAuthRecord = clientMocks[record]!.get(realtimeClientAuthKey) as Record?;
      final bool unset = clientAuthRecord == null;
      if (unset != expectedUnset) {
        fail('Expected unset state $expectedUnset, got $unset ($clientAuthRecord)');
      }
    });
  });

  test('realtimeAuthRecordUnsetOnCollectionDelete', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    // init realtime handlers
    newRouter(testApp);

    final Collection usersCollection = testApp.findCollectionByNameOrId('users');
    final Collection clientsCollection = testApp.findCollectionByNameOrId('clients');

    final Record authRecord1 = testApp.findAuthRecordByEmail(usersCollection, 'test@example.com');
    final DefaultClient client1 = DefaultClient()..set(realtimeClientAuthKey, authRecord1);

    final Record authRecord2 = testApp.findAuthRecordByEmail(usersCollection, 'test@example.com');
    final DefaultClient client2 = DefaultClient()..set(realtimeClientAuthKey, authRecord2);

    final Record authRecord3 = testApp.findAuthRecordByEmail(clientsCollection, 'test@example.com');
    final DefaultClient client3 = DefaultClient()..set(realtimeClientAuthKey, authRecord3);

    final Map<Record, DefaultClient> clientMocks = <Record, DefaultClient>{
      authRecord1: client1,
      authRecord2: client2,
      authRecord3: client3,
    };
    for (final DefaultClient client in clientMocks.values) {
      testApp.subscriptionsBroker().register(client);
    }

    // mock users collection delete event to avoid triggering constraints check
    final ModelEvent e = ModelEvent()
      ..app = testApp
      ..type = modelEventTypeDelete
      ..model = usersCollection;

    await testApp.onModelAfterDeleteSuccess().trigger(e);

    final Map<Record, bool> expectations = <Record, bool>{
      // record -> unset
      authRecord1: true,
      authRecord2: true,
      authRecord3: false,
    };
    expectations.forEach((Record record, bool expectedUnset) {
      final Record? clientAuthRecord = clientMocks[record]!.get(realtimeClientAuthKey) as Record?;
      final bool unset = clientAuthRecord == null;
      if (unset != expectedUnset) {
        fail('Expected unset state $expectedUnset, got $unset ($clientAuthRecord)');
      }
    });
  });

  test('realtimeCustomAuthModelDeleteEvent', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    // init realtime handlers
    newRouter(testApp);

    final Record authRecord1 = testApp.findAuthRecordByEmail('users', 'test@example.com');
    final Record authRecord2 = testApp.findAuthRecordByEmail('users', 'test2@example.com');

    final DefaultClient client1 = DefaultClient()..set(realtimeClientAuthKey, authRecord1);
    testApp.subscriptionsBroker().register(client1);

    final DefaultClient client2 = DefaultClient()..set(realtimeClientAuthKey, authRecord1);
    testApp.subscriptionsBroker().register(client2);

    final DefaultClient client3 = DefaultClient()..set(realtimeClientAuthKey, authRecord2);
    testApp.subscriptionsBroker().register(client3);

    // refetch the authRecord as CustomUser
    final CustomUser customUser = findCustomUserByEmail(testApp, authRecord1.email());

    // delete the custom user (should unset the client auth record)
    await testApp.delete(customUser);

    final int total = testApp.subscriptionsBroker().clients().length;
    if (total != 3) {
      fail('Expected 3 subscription clients, found $total');
    }

    final Object? auth1 = client1.get(realtimeClientAuthKey);
    if (auth1 != null) {
      fail('[client1] Expected the auth state to be unset, found $auth1');
    }

    final Object? auth2 = client2.get(realtimeClientAuthKey);
    if (auth2 != null) {
      fail('[client2] Expected the auth state to be unset, found $auth2');
    }

    final Object? auth3 = client3.get(realtimeClientAuthKey);
    if (auth3 == null || (auth3 as Record).id != authRecord2.id) {
      fail('[client3] Expected the auth state to be left unchanged, found $auth3');
    }
  });

  test('realtimeCustomAuthModelUpdateEvent', () async {
    final TestApp testApp = await newTestApp();
    addTearDown(testApp.cleanup);

    // init realtime handlers
    newRouter(testApp);

    final Record authRecord = testApp.findAuthRecordByEmail('users', 'test@example.com');

    final DefaultClient client = DefaultClient()..set(realtimeClientAuthKey, authRecord);
    testApp.subscriptionsBroker().register(client);

    // refetch the authRecord as CustomUser
    final CustomUser customUser = findCustomUserByEmail(testApp, 'test@example.com');

    // change its email
    customUser.email = 'new@example.com';
    await testApp.save(customUser);

    final Record? clientAuthRecord = client.get(realtimeClientAuthKey) as Record?;
    if (clientAuthRecord!.email() != customUser.email) {
      fail('Expected authRecord with email ${customUser.email}, got ${clientAuthRecord.email()}');
    }
  });

  group('realtimeRecordResolve', () {
    const String testCollectionName = 'realtime_test_collection';

    final String testRecordId = generateDefaultRandomId();

    // Go reuses the same 4 clients for all scenarios. A Dart client channel is a single
    // subscription stream, so each scenario gets its own clients (same subscriptions).
    DefaultClient newClient0() => DefaultClient()
      ..subscribe(<String>['$testCollectionName/*'])
      ..discard();
    DefaultClient newClient1() => DefaultClient()..subscribe(<String>['$testCollectionName/*']);
    DefaultClient newClient2() => DefaultClient()..subscribe(<String>['$testCollectionName/$testRecordId']);
    DefaultClient newClient3() => DefaultClient()..subscribe(<String>['demo1/*']);

    final List<({String name, Future<void> Function(App) op, Map<String, List<String>> Function(DefaultClient, DefaultClient) expected})> scenarios =
        <({String name, Future<void> Function(App) op, Map<String, List<String>> Function(DefaultClient, DefaultClient) expected})>[
      (
        name: 'core.Record',
        op: (App testApp) async {
          final Collection c = testApp.findCollectionByNameOrId(testCollectionName);

          final Record r = newRecord(c)..id = testRecordId;

          // create
          await testApp.save(r);

          // update
          await testApp.save(r);

          // delete
          await testApp.delete(r);
        },
        expected: (DefaultClient client1, DefaultClient client2) => <String, List<String>>{
          client1.id(): <String>['create', 'update', 'delete'],
          client2.id(): <String>['create', 'update', 'delete'],
        },
      ),
      (
        name: 'core.RecordProxy',
        op: (App testApp) async {
          final Collection c = testApp.findCollectionByNameOrId(testCollectionName);

          final Record r = newRecord(c);

          final BaseRecordProxy proxy = BaseRecordProxy()..setProxyRecord(r);
          proxy.id = testRecordId;

          // create
          await testApp.save(proxy);

          // update
          await testApp.save(proxy);

          // delete
          await testApp.delete(proxy);
        },
        expected: (DefaultClient client1, DefaultClient client2) => <String, List<String>>{
          client1.id(): <String>['create', 'update', 'delete'],
          client2.id(): <String>['create', 'update', 'delete'],
        },
      ),
      (
        name: 'custom model struct',
        op: (App testApp) async {
          final CustomModelResolve m = CustomModelResolve(testCollectionName)..id = testRecordId;

          // create
          await testApp.save(m);

          // update
          m.created = '123';
          await testApp.save(m);

          // delete
          await testApp.delete(m);
        },
        expected: (DefaultClient client1, DefaultClient client2) => <String, List<String>>{
          client1.id(): <String>['create', 'update', 'delete'],
          client2.id(): <String>['create', 'update', 'delete'],
        },
      ),
    ];

    for (final ({String name, Future<void> Function(App) op, Map<String, List<String>> Function(DefaultClient, DefaultClient) expected}) s in scenarios) {
      test(s.name, () async {
        final TestApp testApp = await newTestApp();
        addTearDown(testApp.cleanup);

        // init realtime handlers
        newRouter(testApp);

        // create new test collection with public read access
        final Collection testCollection = newBaseCollection(testCollectionName)
          ..listRule = ''
          ..viewRule = '';
        testCollection.fields.add(AutodateField()
          ..name = 'created'
          ..onCreate = true
          ..onUpdate = true);
        await testApp.save(testCollection);

        final DefaultClient client0 = newClient0();
        final DefaultClient client1 = newClient1();
        final DefaultClient client2 = newClient2();
        final DefaultClient client3 = newClient3();
        final Map<String, List<String>> expected = s.expected(client1, client2);

        testApp.subscriptionsBroker().register(client0);
        testApp.subscriptionsBroker().register(client1);
        testApp.subscriptionsBroker().register(client2);
        testApp.subscriptionsBroker().register(client3);

        final Map<String, List<String>> notifications = <String, List<String>>{};

        void notify(String clientId, List<int> eventData) {
          String action = '';
          try {
            action = ((jsonDecode(utf8.decode(eventData)) as Map<String, dynamic>)['action'] ?? '') as String;
          } on Object {
            // ignore, same as the Go `_ = json.Unmarshal`
          }
          (notifications[clientId] ??= <String>[]).add(action);
        }

        final List<StreamSubscription<Message>> subs = <StreamSubscription<Message>>[
          client0.channel().listen((Message m) => notify(client0.id(), m.data)),
          client1.channel().listen((Message m) => notify(client1.id(), m.data)),
          client2.channel().listen((Message m) => notify(client2.id(), m.data)),
          client3.channel().listen((Message m) => notify(client3.id(), m.data)),
        ];

        await s.op(testApp);

        // collect for the same 250ms window as Go
        await Future<void>.delayed(const Duration(milliseconds: 250));
        for (final StreamSubscription<Message> sub in subs) {
          await sub.cancel();
        }

        if (expected.length != notifications.length) {
          fail('Expected ${expected.length} notified clients, got ${notifications.length}:\n$notifications');
        }

        expected.forEach((String id, List<String> events) {
          final List<String> got = notifications[id] ?? <String>[];
          if (events.length != got.length) {
            fail('[$id] Expected ${events.length} events, got ${got.length}:\n$expected\n$notifications');
          }
          for (final String event in events) {
            if (!got.contains(event)) {
              fail('[$id] Missing expected event $event in $got');
            }
          }
        });
      });
    }
  });
}

// Custom auth record model struct
// -------------------------------------------------------------------

class CustomUser extends BaseModel implements RowModel {
  String email = '';

  @override
  String tableName() => 'users';

  @override
  Map<String, Object?> toRow() => <String, Object?>{'id': id, 'email': email};

  @override
  void fromRow(Map<String, Object?> row) {
    id = row['id'] as String;
    email = row['email'] as String;
  }
}

CustomUser findCustomUserByEmail(App app, String email) {
  final CustomUser model = CustomUser();

  final DbRow row = app
      .modelQuery(model)
      .andWhere(hashExp(<String, Object?>{'email': email}))
      .limit(1)
      .one();
  model
    ..fromRow(row)
    ..postScan();

  return model;
}

// -------------------------------------------------------------------

class CustomModelResolve extends BaseModel implements RowModel {
  CustomModelResolve(this._tableName);

  final String _tableName;

  String created = '';

  @override
  String tableName() => _tableName;

  @override
  Map<String, Object?> toRow() => <String, Object?>{'id': id, 'created': created};

  @override
  void fromRow(Map<String, Object?> row) {
    id = row['id'] as String;
    created = row['created'] as String;
  }
}
