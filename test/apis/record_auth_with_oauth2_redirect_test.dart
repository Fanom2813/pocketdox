// Ported from: apis/record_auth_with_oauth2_redirect_test.go

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/serve_event.dart';
import 'dart:async';
import 'dart:convert';

import 'package:pocketdox/app/http/controllers/realtime.controller.dart';
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/app/services/static_files.service.dart';
import 'package:pocketdox/app/http/controllers/auth/oauth2_redirect.controller.dart';
import 'package:pocketdox/src/tools/subscriptions/client.dart';
import 'package:pocketdox/src/tools/subscriptions/message.dart';
import 'package:pocketdox/src/ui/ui.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

void main() {
  group('RecordAuthWithOAuth2Redirect', () {
    StaticFiles? uiFS;
    final List<Map<String, DefaultClient>> clientStubs = <Map<String, DefaultClient>>[];

    for (int i = 0; i < 16; i++) {
      final DefaultClient c1 = DefaultClient();

      final DefaultClient c2 = DefaultClient()..subscribe(<String>['@oauth2']);

      final DefaultClient c3 = DefaultClient()..subscribe(<String>['test1', '@oauth2']);

      final DefaultClient c4 = DefaultClient()..subscribe(<String>['test1', 'test2']);

      final DefaultClient c5 = DefaultClient()
        ..subscribe(<String>['@oauth2'])
        ..discard();

      clientStubs.add(<String, DefaultClient>{'c1': c1, 'c2': c2, 'c3': c3, 'c4': c4, 'c5': c5});
    }

    // note: don't exit because it is usually called as part of a separate goroutine
    void checkClientMessages(String clientId, Message msg, Map<String, List<String>>? expectedMessages) {
      if ((expectedMessages?[clientId] ?? <String>[]).isEmpty) {
        fail('Unexpected client $clientId message, got ${msg.name}:\n${utf8.decode(msg.data)}');
      }

      if (msg.name != '@oauth2') {
        fail('Expected @oauth2 msg.Name, got ${msg.name}');
      }

      for (final String txt in expectedMessages![clientId]!) {
        if (!utf8.decode(msg.data).contains(txt)) {
          fail('Failed to find $txt in \n${utf8.decode(msg.data)}');
        }
      }
    }

    FutureOr<void> Function(TestApp, ServeEvent) beforeTestFunc(
      Map<String, DefaultClient> clients,
      Map<String, List<String>>? expectedMessages,
    ) {
      return (TestApp app, ServeEvent e) async {
        for (final DefaultClient client in clients.values) {
          app.subscriptionsBroker().register(client);
        }

        // Go reads the clients channels in a goroutine for 100ms (context.WithTimeout) and then discards them.
        final List<StreamSubscription<Message>> subs = <StreamSubscription<Message>>[];
        for (final String name in <String>['c1', 'c2', 'c3', 'c4']) {
          subs.add(clients[name]!.channel().listen(
            (Message msg) => checkClientMessages(name, msg, expectedMessages),
            onDone: () => fail('Unexpected $name closed channel'),
          ));
        }
        subs.add(clients['c5']!.channel().listen((Message _) => fail('Expected c5 channel to be closed')));

        bool cancelled = false;
        void cancelFunc() {
          if (cancelled) return;
          cancelled = true;
          // (onDone of the discarded clients is expected from now on)
          for (final StreamSubscription<Message> sub in subs) {
            sub.onDone(null);
          }
          for (final DefaultClient c in clients.values) {
            c.discard();
          }
        }

        // add to the app store so that it can be cancelled manually after test completion
        app.store().set('cancelFunc', cancelFunc);
        Timer(const Duration(milliseconds: 100), cancelFunc);
      };
    }

    void cancel(TestApp app) => (app.store().get('cancelFunc') as void Function())();

    final List<ApiScenario> scenarios = <ApiScenario>[
      ApiScenario(
        name: 'no state query param',
        method: 'GET',
        url: '/api/oauth2-redirect?code=123',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				await beforeTestFunc(clientStubs[0], null)(app, e);

				uiFS = dashboard;
				dashboard = null; // mock at least once no_ui build tag
			},
        expectedStatus: 400,
        expectedContent: <String>['Authentication failed', '<script>window.close()</script>'],
        notExpectedContent: <String>['<link'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				dashboard = uiFS; // restore
				cancel(app);
			},
      ),
      ApiScenario(
        name: 'invalid or missing client',
        method: 'GET',
        url: '/api/oauth2-redirect?code=123&state=missing',
        beforeTestFunc: beforeTestFunc(clientStubs[1], null),
        expectedStatus: 400,
        expectedContent: <String>['Authentication failed', '<script>window.close()</script>', '<link rel="stylesheet" type="text/css" href="/_/assets/index-'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);
			},
      ),
      ApiScenario(
        name: 'no code query param',
        method: 'GET',
        url: '/api/oauth2-redirect?state=' + clientStubs[2]['c3']!.id(),
        beforeTestFunc: beforeTestFunc(clientStubs[2], <String, List<String>>{

				'c3': <String>['"state":"' + clientStubs[2]['c3']!.id(), '"code":""'],}),
        expectedStatus: 400,
        expectedContent: <String>['Authentication failed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);

				if (clientStubs[2]['c3']!.hasSubscription('@oauth2')) {
					fail('Expected oauth2 subscription to be removed');
				}
			},
      ),
      ApiScenario(
        name: 'error query param',
        method: 'GET',
        url: '/api/oauth2-redirect?error=example&code=123&state=' + clientStubs[3]['c3']!.id(),
        beforeTestFunc: beforeTestFunc(clientStubs[3], <String, List<String>>{

				'c3': <String>['"state":"' + clientStubs[3]['c3']!.id(), '"code":"123"', '"error":"example"'],}),
        expectedStatus: 400,
        expectedContent: <String>['Authentication failed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);

				if (clientStubs[3]['c3']!.hasSubscription('@oauth2')) {
					fail('Expected oauth2 subscription to be removed');
				}
			},
      ),
      ApiScenario(
        name: 'discarded client with @oauth2 subscription',
        method: 'GET',
        url: '/api/oauth2-redirect?code=123&state=' + clientStubs[4]['c5']!.id(),
        beforeTestFunc: beforeTestFunc(clientStubs[4], null),
        expectedStatus: 400,
        expectedContent: <String>['Authentication failed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);
			},
      ),
      ApiScenario(
        name: 'client without @oauth2 subscription',
        method: 'GET',
        url: '/api/oauth2-redirect?code=123&state=' + clientStubs[5]['c4']!.id(),
        beforeTestFunc: beforeTestFunc(clientStubs[5], null),
        expectedStatus: 400,
        expectedContent: <String>['Authentication failed', '<script>window.close()</script>'],
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);
			},
      ),
      ApiScenario(
        name: 'client with @oauth2 subscription',
        method: 'GET',
        url: '/api/oauth2-redirect?code=123&state=' + clientStubs[6]['c3']!.id(),
        beforeTestFunc: beforeTestFunc(clientStubs[6], <String, List<String>>{

				'c3': <String>['"state":"' + clientStubs[6]['c3']!.id(), '"code":"123"'],}),
        expectedStatus: 200,
        expectedContent: <String>['Authentication completed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);

				if (clientStubs[6]['c3']!.hasSubscription('@oauth2')) {
					fail('Expected oauth2 subscription to be removed');
				}
			},
      ),
      ApiScenario(
        name: '(POST) client with @oauth2 subscription',
        method: 'POST',
        url: '/api/oauth2-redirect',
        body: 'code=123&state=' + clientStubs[7]['c3']!.id(),
        headers: <String, String>{'content-type': 'application/x-www-form-urlencoded'},
        beforeTestFunc: beforeTestFunc(clientStubs[7], <String, List<String>>{

				'c3': <String>['"state":"' + clientStubs[7]['c3']!.id(), '"code":"123"'],}),
        expectedStatus: 200,
        expectedContent: <String>['Authentication completed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);

				if (clientStubs[7]['c3']!.hasSubscription('@oauth2')) {
					fail('Expected oauth2 subscription to be removed');
				}
			},
      ),
      ApiScenario(
        name: '(POST) Apple user\'s name json (nameKey error)',
        method: 'POST',
        url: '/api/oauth2-redirect',
        body: Uri(queryParameters: <String, String>{
          'code': ('a' * (986)),
          'state': clientStubs[8]['c3']!.id(),
          'user': '{"name":{"firstName":"aaa","lastName":"' + ('b' * (200)) + '"}}',
        }).query,
        headers: <String, String>{'content-type': 'application/x-www-form-urlencoded'},
        beforeTestFunc: beforeTestFunc(clientStubs[8], <String, List<String>>{

				'c3': <String>['"state":"' + clientStubs[8]['c3']!.id(), '"code":"' + ('a' * (986)) + '"'],}),
        expectedStatus: 200,
        expectedContent: <String>['Authentication completed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);

				if (clientStubs[8]['c3']!.hasSubscription('@oauth2')) {
					fail('Expected oauth2 subscription to be removed');
				}

				{
final Object? storedName = getTemporary(app, '@redirect_name_' + ('a' * 986));
if (storedName != null) {
					fail('Didn\'t expect stored name, got $storedName');
				}}
			},
      ),
      ApiScenario(
        name: '(POST) Apple user\'s name json',
        method: 'POST',
        url: '/api/oauth2-redirect',
        body: Uri(queryParameters: <String, String>{
          'code': ('a' * (985)),
          'state': clientStubs[9]['c3']!.id(),
          'user': '{"name":{"firstName":"aaa","lastName":"' + ('b' * (200)) + '"}}',
        }).query,
        headers: <String, String>{'content-type': 'application/x-www-form-urlencoded'},
        beforeTestFunc: beforeTestFunc(clientStubs[9], <String, List<String>>{

				'c3': <String>['"state":"' + clientStubs[9]['c3']!.id(), '"code":"' + ('a' * (985)) + '"'],}),
        expectedStatus: 200,
        expectedContent: <String>['Authentication completed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);

				if (clientStubs[9]['c3']!.hasSubscription('@oauth2')) {
					fail('Expected oauth2 subscription to be removed');
				}

				final String storedName = (getTemporary(app, '@redirect_name_' + ('a' * 985)) as String?) ?? '';
				final expectedName = 'aaa ' + ('b' * (146));
				if (storedName != expectedName) {
					fail('Expected stored name\n$expectedName\ngot\n$storedName');
				}
			},
      ),
      ApiScenario(
        name: 'redirect confirmation - client with different IP',
        method: 'GET',
        url: '/api/oauth2-redirect?code=123&state=' + clientStubs[10]['c3']!.id(),
        headers: <String, String>{'x-test-ip': '127.0.0.2'},
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				app.settings().trustedProxy.headers = <String>['x-test-ip'];

				clientStubs[10]['c3']!.set(realtimeClientIPKey, '127.0.0.1');

				await beforeTestFunc(clientStubs[10], <String, List<String>>{

					'c3': <String>['"state":"' + clientStubs[10]['c3']!.id(), '"code":"123"'],})(app, e);
			},
        expectedStatus: 200,
        expectedContent: <String>['Confirm authentication', '<form action="/api/oauth2-redirect/confirm" method="POST"', '<input type="hidden" name="state" value="' + clientStubs[10]['c3']!.id() + '">', '<button type="submit" class="btn lg block transparent danger">Cancel authentication</button>', '<button type="submit" name="key" value="', '>Confirm authentication</button>'],
        notExpectedContent: <String>['<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {


				if (!clientStubs[10]['c3']!.hasSubscription('@oauth2')) {
					fail('Expected oauth2 subscription to not be removed');
				}

				final String body = res.body;



				final RegExpMatch? matches = RegExp('name="key" value="(.*?)"').firstMatch(body);
				if (matches == null) {
					fail('Expected body to match key input regex');
				}
				final String key = matches[1]!;

				final String dataStr = jsonEncode(clientStubs[10]['c3']!.get(key));

				final expectedParts = <String>[
					'"state":"' + clientStubs[10]['c3']!.id() + '"',
					'"code":"123"',
				];
				for (final part in expectedParts) {
					if (!dataStr.contains(part)) {
						fail('Expected to find $part in\n$dataStr');
					}
				}
			},
      ),
      ApiScenario(
        name: 'redirect confirmation - confirm',
        method: 'POST',
        url: '/api/oauth2-redirect/confirm',
        body: '{"state":"' + clientStubs[11]['c3']!.id() + '","key":"abc"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				clientStubs[11]['c3']!.set('abc', OAuth2RedirectData(code: 'test').toJson());

				await beforeTestFunc(clientStubs[11], <String, List<String>>{

					'c3': <String>['"code":"test"'],})(app, e);
			},
        expectedStatus: 200,
        expectedContent: <String>['Authentication completed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);

				if (clientStubs[11]['c3']!.hasSubscription('@oauth2')) {
					fail('Expected oauth2 subscription to be removed');
				}
			},
      ),
      ApiScenario(
        name: 'redirect confirmation - cancel',
        method: 'POST',
        url: '/api/oauth2-redirect/confirm',
        body: '{"state":"' + clientStubs[12]['c3']!.id() + '"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				clientStubs[12]['c3']!.set('abc', OAuth2RedirectData(code: 'test').toJson());

				await beforeTestFunc(clientStubs[12], <String, List<String>>{

					'c3': <String>['"state":"' + clientStubs[12]['c3']!.id() + '"', '"error":"Cancelled authentication.'],})(app, e);
			},
        expectedStatus: 400,
        expectedContent: <String>['Authentication failed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);

				if (clientStubs[12]['c3']!.hasSubscription('@oauth2')) {
					fail('Expected oauth2 subscription to be removed');
				}
			},
      ),
      ApiScenario(
        name: 'redirect confirmation - client with discarded @oauth2 subscription',
        method: 'POST',
        url: '/api/oauth2-redirect/confirm',
        body: '{"state":"' + clientStubs[13]['c5']!.id() + '"}',
        beforeTestFunc: beforeTestFunc(clientStubs[13], null),
        expectedStatus: 400,
        expectedContent: <String>['Authentication failed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);
			},
      ),
      ApiScenario(
        name: 'redirect confirmation - missing client',
        method: 'POST',
        url: '/api/oauth2-redirect/confirm',
        body: '{"state":"missing"}',
        beforeTestFunc: beforeTestFunc(clientStubs[14], null),
        expectedStatus: 400,
        expectedContent: <String>['Authentication failed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
      ),
      ApiScenario(
        name: 'redirect confirmation - confirm (different key)',
        method: 'POST',
        url: '/api/oauth2-redirect/confirm',
        body: '{"state":"' + clientStubs[15]['c3']!.id() + '","key":"invalid"}',
        beforeTestFunc: (TestApp app, ServeEvent e) async {
				clientStubs[15]['c3']!.set('abc', OAuth2RedirectData(code: 'test').toJson());

				await beforeTestFunc(clientStubs[15], <String, List<String>>{

					'c3': <String>['"state":"' + clientStubs[15]['c3']!.id() + '"', '"error":"Missing or invalid OAuth2 client data."'],})(app, e);
			},
        expectedStatus: 400,
        expectedContent: <String>['Authentication failed', '<script>window.close()</script>'],
        expectedEvents: <String, int>{'*': 0},
        afterTestFunc: (TestApp app, TestResponse res) async {
				cancel(app);

				if (clientStubs[15]['c3']!.hasSubscription('@oauth2')) {
					fail('Expected oauth2 subscription to be removed');
				}
			},
      ),
    ];

    for (final ApiScenario s in scenarios) {
      s.test();
    }
  });
}
