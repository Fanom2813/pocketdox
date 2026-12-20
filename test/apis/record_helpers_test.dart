// Ported from: apis/record_helpers_test.go
//
// Go builds a core.RequestEvent by hand (httptest request + recorder) and calls the helpers directly.
// A RequestEvent of this port needs a real Dox request, so the same calls are made from a test route
// (registered in beforeTestFunc) and the result is inspected from the response / captured state.
import 'dart:async';

import 'package:dox_core/testing.dart' show TestResponse;
import 'package:pocketdox/app/services/record_auth_response.service.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/tools/router/error.dart';
import 'package:pocketdox/src/tools/types/datetime.dart';
import 'package:test/test.dart';

import '../support/api_scenario.dart';
import '../support/test_app.dart';

typedef _Send = Future<TestResponse> Function(String method, String url, {Object? body, Map<String, String> headers});

void main() {
  group('EnrichRecords', () {
    // Go also updates the demo4 view rule ("@request.context = 'expand'") here, but on the outer app
    // instance only (every scenario below creates its own app), so it has no effect and is not ported.
    final List<({
      String name,
      String? auth,
      String records,
      String queryExpand,
      List<String> defaultExpands,
      List<String> expected,
      List<String> notExpected,
    })> scenarios = <({
      String name,
      String? auth,
      String records,
      String queryExpand,
      List<String> defaultExpands,
      List<String> expected,
      List<String> notExpected,
    })>[
      (
        name: '[emailVisibility] guest',
        auth: null,
        records: 'usersRecords',
        queryExpand: '',
        defaultExpands: <String>[],
        expected: <String>['"customField":"123"',
          '"test3@example.com"'],
        notExpected: <String>['"test@example.com"'],
      ),
      (
        name: '[emailVisibility] owner',
        auth: 'user',
        records: 'usersRecords',
        queryExpand: '',
        defaultExpands: <String>[],
        expected: <String>['"customField":"123"',
          '"test3@example.com"',
          '"test@example.com"'],
        notExpected: <String>[],
      ),
      (
        name: '[emailVisibility] manager',
        auth: 'user',
        records: 'nologinRecords',
        queryExpand: '',
        defaultExpands: <String>[],
        expected: <String>['"customField":"123"',
          '"test3@example.com"',
          '"test@example.com"'],
        notExpected: <String>[],
      ),
      (
        name: '[emailVisibility] superuser',
        auth: 'superuser',
        records: 'nologinRecords',
        queryExpand: '',
        defaultExpands: <String>[],
        expected: <String>['"customField":"123"',
          '"test3@example.com"',
          '"test@example.com"'],
        notExpected: <String>[],
      ),
      (
        name: '[emailVisibility + expand] recursive auth rule checks (regular user)',
        auth: 'user',
        records: 'demo1Records',
        queryExpand: '',
        defaultExpands: <String>['rel_many'],
        expected: <String>['"customField":"123"',
          '"expand":{"rel_many"',
          '"expand":{}',
          '"test@example.com"'],
        notExpected: <String>['"id":"bgs820n361vj1qd"',
          '"id":"oap640cot4yru2s"'],
      ),
      (
        name: '[emailVisibility + expand] recursive auth rule checks (superuser)',
        auth: 'superuser',
        records: 'demo1Records',
        queryExpand: '',
        defaultExpands: <String>['rel_many'],
        expected: <String>['"customField":"123"',
          '"test@example.com"',
          '"expand":{"rel_many"',
          '"id":"bgs820n361vj1qd"',
          '"id":"4q1xlclmfloku33"',
          '"id":"oap640cot4yru2s"'],
        notExpected: <String>['"expand":{}'],
      ),
      (
        name: '[expand] guest (query)',
        auth: null,
        records: 'usersRecords',
        queryExpand: 'rel',
        defaultExpands: <String>[],
        expected: <String>['"customField":"123"',
          '"expand":{"rel"',
          '"id":"llvuca81nly1qls"',
          '"id":"0yxhwia2amd8gec"'],
        notExpected: <String>['"expand":{}'],
      ),
      (
        name: '[expand] guest (default expands)',
        auth: null,
        records: 'usersRecords',
        queryExpand: '',
        defaultExpands: <String>['rel'],
        expected: <String>['"customField":"123"',
          '"expand":{"rel"',
          '"id":"llvuca81nly1qls"',
          '"id":"0yxhwia2amd8gec"'],
        notExpected: <String>[],
      ),
      (
        name: '[expand] @request.context=expand check',
        auth: null,
        records: 'demo5Records',
        queryExpand: 'rel_one',
        defaultExpands: <String>['rel_many'],
        expected: <String>['"customField":"123"',
          '"expand":{}',
          '"expand":{"',
          '"rel_many":[{',
          '"rel_one":{',
          '"id":"i9naidtvr6qsgb4"',
          '"id":"qzaqccwrmva4o1n"'],
        notExpected: <String>[],
      ),

    ];

    const Map<String, (String, List<String>)> recordsData = <String, (String, List<String>)>{
      'usersRecords': ('users', <String>['4q1xlclmfloku33', 'bgs820n361vj1qd']),
      'nologinRecords': ('nologin', <String>['dc49k6jgejn40h3', 'oos036e9xvqeexy']),
      'demo1Records': ('demo1', <String>['al1h9ijdeojtsjy', '84nmscqy84lsi1t']),
      'demo5Records': ('demo5', <String>['la4y2w4o98acwuj', 'qjeql998mtp1azp']),
    };

    for (final ({String? auth, List<String> defaultExpands, List<String> expected, String name, List<String> notExpected, String queryExpand, String records}) s in scenarios) {
      ApiScenario(
        name: s.name,
        sequenceFunc: (TestApp app, _Send send) async {
          final TestApp testApp = app;
          testApp.onRecordEnrich().bindFunc((RecordEnrichEvent e) async {
            e.record!.withCustomData(true);
            e.record!.set('customField', '123');
            return e.next();
          });

          final TestResponse res = await send('GET', '/enrich?expand=${Uri.encodeQueryComponent(s.queryExpand)}');

          final String rawStr = res.body;
          if (res.status != 200) {
            fail('Expected 200, got ${res.status}: $rawStr');
          }

          for (final String str in s.expected) {
            if (!rawStr.contains(str)) {
              fail('Expected\n$str\nin\n$rawStr');
            }
          }

          for (final String str in s.notExpected) {
            if (rawStr.contains(str)) {
              fail("Didn't expected\n$str\nin\n$rawStr");
            }
          }
        },
        beforeTestFunc: (TestApp app, ServeEvent e) async {
          final (String collection, List<String> ids) = recordsData[s.records]!;

          e.router.get('/enrich', (RequestEvent e) async {
            final List<Record> records = e.app.findRecordsByIds(collection, ids);

            if (s.auth == 'user') {
              e.auth = e.app.findAuthRecordByEmail('users', 'test@example.com');
            } else if (s.auth == 'superuser') {
              e.auth = e.app.findAuthRecordByEmail(collectionNameSuperusers, 'test@example.com');
            }

            await enrichRecords(e, records, s.defaultExpands);

            e.json(200, records);
          });
        },
      ).test();
    }
  });

  group('HiddenRelationEnrichExpand', () {
    // Go shares a single app between the sub-tests; every scenario here has its own app,
    // so the demo4 stub is applied in each one of them.
    Future<void> Function(TestApp app, ServeEvent e) stub(String expand, String? auth, void Function(Map<String, Object?> res) check) {
      return (TestApp app, ServeEvent e) async {
        final Collection demo4 = app.findCollectionByNameOrId('demo4');
        // stub hidden relation fields
        demo4.fields.getByName('self_rel_one')!.hidden = true;
        await app.save(demo4);

        e.router.get('/enrich-one', (RequestEvent e) async {
          if (auth == 'user') {
            e.auth = e.app.findAuthRecordByEmail('users', 'test@example.com');
          } else {
            e.auth = e.app.findAuthRecordByEmail(collectionNameSuperusers, 'test@example.com');
          }

          final Record record = e.app.findRecordById(e.app.findCollectionByNameOrId('demo4'), 'qzaqccwrmva4o1n');

          await enrichRecord(e, record);

          e.json(200, <String, Object?>{
            'one': record.expandedOne('self_rel_one')?.publicExport(),
            'all': record.expandedAll('demo4_via_self_rel_one')?.map((Record r) => r.publicExport()).toList(),
          });
        });
      };
    }

    ApiScenario hiddenScenario(
      String name,
      String expand,
      String auth,
      void Function(Map<String, Object?> res) check,
    ) {
      return ApiScenario(
        name: name,
        beforeTestFunc: stub(expand, auth, check),
        sequenceFunc: (TestApp app, _Send send) async {
          final TestResponse res = await send('GET', '/enrich-one?expand=$expand');
          expect(res.status, 200, reason: res.body);
          check(res.json as Map<String, Object?>);
        },
        // routes are registered by beforeTestFunc
        method: 'GET',
        url: '/enrich-one',
      );
    }

    hiddenScenario('direct relation (regular user)', 'self_rel_one', 'user', (Map<String, Object?> res) {
      if (res['one'] != null) {
        fail('Expected expand to not succeed, got\n${res['one']}');
      }
    }).test();

    hiddenScenario('direct relation (superuser)', 'self_rel_one', 'superuser', (Map<String, Object?> res) {
      if (res['one'] == null) {
        fail('Expected expand to succeed, got nil');
      }
    }).test();

    hiddenScenario('back relation (regular user)', 'demo4_via_self_rel_one', 'user', (Map<String, Object?> res) {
      final List<Object?>? expanded = res['all'] as List<Object?>?;
      if (expanded != null && expanded.isNotEmpty) {
        fail('Expected expand to not succeed, got\n$expanded');
      }
    }).test();

    hiddenScenario('back relation (superuser)', 'demo4_via_self_rel_one', 'superuser', (Map<String, Object?> res) {
      final List<Object?>? expanded = res['all'] as List<Object?>?;
      if (expanded == null || expanded.isEmpty) {
        fail('Expected expand to succeed');
      }
    }).test();
  });

  // The helper below runs `recordAuthResponse` from a test route. Go builds the RequestEvent by hand
  // (httptest request + recorder); here the event is the one of a real request, sent by [send], and the
  // returned error / written body are captured.
  group('RecordAuthResponseAuthRuleCheck', () {
    final List<({String name, String? rule, bool expectError})> scenarios = <({String name, String? rule, bool expectError})>[
      (name: 'admin only rule', rule: null, expectError: true),
      (name: 'empty rule', rule: '', expectError: false),
      (name: 'false rule', rule: '1=2', expectError: true),
      (name: 'true rule', rule: '1=1', expectError: false),
    ];

    // Go reuses one app (and the cached collection) in all sub-tests.
    final _Harness h = _Harness();

    for (final ({bool expectError, String name, String? rule}) s in scenarios) {
      h.scenario(s.name, (TestApp app, _Call call) async {
        final Record user = app.findAuthRecordByEmail('users', 'test@example.com');
        user.collection().authRule = s.rule;

        final _Result r = await call(user, '');

        final bool hasErr = r.err != null;
        if (s.expectError != hasErr) {
          fail('Expected hasErr ${s.expectError}, got $hasErr (${r.err})');
        }

        // in all cases login alert shouldn't be send because of the empty auth method
        if (app.testMailer.totalSend() != 0) {
          fail('Expected no emails send, got ${app.testMailer.totalSend()}:\n${app.testMailer.lastMessage().html}');
        }

        if (!hasErr) return;

        final Object? apiErr = r.err;
        if (apiErr is! ApiError) {
          fail('Expected ApiError, got $apiErr');
        }

        if (apiErr.status != 403) {
          fail('Expected ApiError.Status 403, got ${apiErr.status}');
        }
      });
    }
  });

  group('RecordAuthResponseAuthAlertCheck', () {
    const String testFingerprint = 'd0f88d6c87767262ba8e93d6acccd784';

    final List<({String name, List<String> devices, List<String> expectDevices, bool enabled, bool expectEmail})> scenarios =
        <({String name, List<String> devices, List<String> expectDevices, bool enabled, bool expectEmail})>[
      (name: 'first login', devices: <String>[], expectDevices: <String>[testFingerprint], enabled: true, expectEmail: false),
      (
        name: 'existing device',
        devices: <String>['1', testFingerprint],
        expectDevices: <String>['1', testFingerprint],
        enabled: true,
        expectEmail: false,
      ),
      (
        name: 'new device (< 5)',
        devices: <String>['1', '2'],
        expectDevices: <String>['1', '2', testFingerprint],
        enabled: true,
        expectEmail: true,
      ),
      (
        name: 'new device (>= 5)',
        devices: <String>['1', '2', '3', '4', '5'],
        expectDevices: <String>['2', '3', '4', '5', testFingerprint],
        enabled: true,
        expectEmail: true,
      ),
      (
        name: 'with disabled auth alert collection flag',
        devices: <String>['1', '2'],
        expectDevices: <String>['1', '2'],
        enabled: false,
        expectEmail: false,
      ),
    ];

    for (final ({List<String> devices, bool enabled, List<String> expectDevices, bool expectEmail, String name}) s in scenarios) {
      _Harness().scenario(s.name, (TestApp app, _Call call) async {
        final Record user = app.findAuthRecordByEmail('users', 'test@example.com');

        user.collection().mfa.enabled = false;
        user.collection().authRule = '';
        user.collection().authAlert.enabled = s.enabled;

        // ensure that there are no other auth origins
        await app.deleteAllAuthOriginsByRecord(user);

        DateTimeValue mockCreated = nowDateTime().add(Duration(seconds: -(s.devices.length + 1)));
        // insert the mock devices
        for (final String fingerprint in s.devices) {
          mockCreated = mockCreated.add(const Duration(seconds: 1));
          final AuthOrigin d = newAuthOrigin(app);
          d.setCollectionRef(user.collection().id);
          d.setRecordRef(user.id);
          d.setFingerprint(fingerprint);
          d.record.setRaw('created', mockCreated);
          d.record.setRaw('updated', mockCreated);
          await app.save(d);
        }

        // httptest.NewRequest has RemoteAddr "192.0.2.1:1234" and no User-Agent, which the fingerprint
        // constant above is made from; the same is sent here through a trusted proxy header.
        app.settings().trustedProxy.headers = <String>['x-test-ip'];

        final _Result r = await call(
          user,
          'example',
          headers: const <String, String>{'x-test-ip': '192.0.2.1', 'user-agent': ''},
        );
        if (r.err != null) {
          fail('Failed to resolve auth response: ${r.err}');
        }

        final int expectTotalSend = s.expectEmail ? 1 : 0;
        final int total = app.testMailer.totalSend();
        if (total != expectTotalSend) {
          fail('Expected $expectTotalSend sent emails, got $total');
        }

        final List<AuthOrigin> devices = app.findAllAuthOriginsByRecord(user);

        if (devices.length != s.expectDevices.length) {
          fail('Expected ${s.expectDevices.length} devices, got ${devices.length}');
        }

        for (final String fingerprint in s.expectDevices) {
          bool exists = false;
          final List<String> fingerprints = <String>[];
          for (final AuthOrigin d in devices) {
            if (d.fingerprint() == fingerprint) {
              exists = true;
              break;
            }
            fingerprints.add(d.fingerprint());
          }
          if (!exists) {
            fail('Missing device with fingerprint "$fingerprint":\n$fingerprints');
          }
        }
      });
    }
  });

  group('RecordAuthResponseMFACheck', () {
    // Go runs all sub-tests one after another on a single app; the same is done here in one scenario,
    // with the sub-tests as `step`s (a failed step fails the test with its name).
    _Harness().scenario('MFA checks', (TestApp app, _Call call) async {
      final Record user = app.findAuthRecordByEmail('users', 'test@example.com');
      final Record user2 = app.findAuthRecordByEmail('users', 'test2@example.com');

      Future<void> resetMFAs(Record authRecord) async {
        // ensure that mfa is enabled
        user.collection().mfa.enabled = true;
        user.collection().mfa.duration = 5;
        user.collection().mfa.rule = '';

        for (final MFA mfa in app.findAllMFAsByRecord(authRecord)) {
          await app.delete(mfa);
        }
      }

      int totalMFAs(Record authRecord) => app.findAllMFAsByRecord(authRecord).length;

      Future<MFA> dummyMFA(Record owner, String method, {DateTimeValue? created}) async {
        final MFA mfa = newMFA(app);
        mfa.setCollectionRef(owner.collection().id);
        mfa.setRecordRef(owner.id);
        mfa.setMethod(method);
        if (created != null) {
          mfa.record.setRaw('created', created);
          mfa.record.setRaw('updated', created);
        }
        await app.save(mfa);
        return mfa;
      }

      Future<void> noMfaCase(String step, {String method = 'example', void Function()? prepare}) async {
        await resetMFAs(user);
        prepare?.call();

        final _Result r = await call(user, method);
        if (r.err != null) fail('$step: Expected nil, got error: ${r.err}');

        if (r.body.contains('mfaId')) {
          fail('$step: Expected no mfaId in the response body, got\n${r.body}');
        }
        if (!r.body.contains('token')) {
          fail('$step: Expected auth token in the response body, got\n${r.body}');
        }

        final int total = totalMFAs(user);
        if (total != 0) fail('$step: Expected no mfa records to be created, got $total');
      }

      // no collection MFA enabled
      await noMfaCase('no collection MFA enabled', prepare: () => user.collection().mfa.enabled = false);

      // no explicit auth method
      await noMfaCase('no explicit auth method', method: '');

      // no mfa wanted (mfa rule check failure)
      await noMfaCase('no mfa wanted (mfa rule check failure)', prepare: () => user.collection().mfa.rule = '1=2');

      Future<void> mfaWanted(String step, {String? rule}) async {
        await resetMFAs(user);
        if (rule != null) user.collection().mfa.rule = rule;

        final _Result r = await call(user, 'example');
        if (r.err != errMFA) fail('$step: Expected ErrMFA, got: ${r.err}');

        if (!r.body.contains('mfaId')) {
          fail('$step: Expected the created mfaId to be returned in the response body, got\n${r.body}');
        }

        final int total = totalMFAs(user);
        if (total != 1) fail('$step: Expected a single mfa record to be created, got $total');
      }

      await mfaWanted('mfa wanted (mfa rule check success)', rule: '1=1');
      await mfaWanted('mfa first-time');

      // mfa second-time with the same auth method
      {
        await resetMFAs(user);
        final MFA mfa = await dummyMFA(user, 'example');

        final _Result r = await call(user, 'example', query: 'mfaId=${mfa.id}');
        if (r.err == null) fail('mfa second-time with the same auth method: Expected error, got nil');

        final int total = totalMFAs(user);
        if (total != 1) fail('Expected only 1 mfa record (the existing one), got $total');
      }

      // mfa second-time with the different auth method (query param)
      {
        await resetMFAs(user);
        final MFA mfa = await dummyMFA(user, 'example1');

        final _Result r = await call(user, 'example2', query: 'mfaId=${mfa.id}');
        if (r.err != null) fail('Expected nil, got error: ${r.err}');

        final int total = totalMFAs(user);
        if (total != 0) fail('Expected the dummy mfa record to be deleted, found $total');
      }

      // mfa second-time with the different auth method (body param)
      {
        await resetMFAs(user);
        final MFA mfa = await dummyMFA(user, 'example1');

        // POST because the test route also reads the body of the request
        final _Result r = await call(user, 'example2', body: '{"mfaId":"${mfa.id}"}');
        if (r.err != null) fail('Expected nil, got error: ${r.err}');

        final int total = totalMFAs(user);
        if (total != 0) fail('Expected the dummy mfa record to be deleted, found $total');
      }

      // missing mfa
      {
        await resetMFAs(user);

        final _Result r = await call(user, 'example2', query: 'mfaId=missing');
        if (r.err == null) fail('missing mfa: Expected error, got nil');

        final int total = totalMFAs(user);
        if (total != 0) fail('Expected 0 mfa records, got $total');
      }

      // expired mfa
      {
        await resetMFAs(user);
        final MFA mfa = await dummyMFA(user, 'example1', created: nowDateTime().add(const Duration(hours: -1)));

        final _Result r = await call(user, 'example2', query: 'mfaId=${mfa.id}');
        if (r.err == null) fail('expired mfa: Expected error, got nil');

        if (totalMFAs(user) != 0) fail('Expected the expired mfa record to be deleted');
      }

      // mfa for different auth record
      {
        await resetMFAs(user);
        final MFA mfa = await dummyMFA(user2, 'example1');

        final _Result r = await call(user, 'example2', query: 'mfaId=${mfa.id}');
        if (r.err == null) fail('mfa for different auth record: Expected error, got nil');

        final int total = totalMFAs(user);
        if (total != 0) fail('Expected no user mfas, got $total');

        final int total2 = totalMFAs(user2);
        if (total2 != 1) fail('Expected only 1 user2 mfa, got $total2');
      }
    });
  });

  group('RecordAuthResponseSuperuserIPsWhitelistCheck', () {
    _Harness().scenario('superuser ips', (TestApp app, _Call call) async {
      final Record superuser = app.findAuthRecordByEmail(collectionNameSuperusers, 'test@example.com');

      app.settings().trustedProxy.headers = <String>['x-test-ip'];
      const Map<String, String> headers = <String, String>{'x-test-ip': '127.0.0.1'};

      // non-whitelisted
      app.settings().superuserIPs = <String>['0.0.0.0'];
      _Result r = await call(superuser, 'example', headers: headers);
      if (r.err == null) fail('non-whitelisted: Expected response error, got nil');

      // whitelisted
      app.settings().superuserIPs = <String>['0.0.0.0', '127.0.0.1'];
      r = await call(superuser, 'example', headers: headers);
      if (r.err != null) fail('whitelisted: ${r.err}');
    });
  });
}

class _Result {
  _Result(this.err, this.body);
  final Object? err;
  final String body;
}

typedef _Call = Future<_Result> Function(
  Record user,
  String authMethod, {
  String query,
  String? body,
  Map<String, String> headers,
});

/// Registers a test route that calls recordAuthResponse and captures its error.
class _Harness {
  void scenario(String name, Future<void> Function(TestApp app, _Call call) run) {
    Record? user;
    String method = '';
    Object? lastErr;

    ApiScenario(
      name: name,
      method: 'GET',
      url: '/auth-response',
      beforeTestFunc: (TestApp app, ServeEvent e) {
        Future<void> handler(RequestEvent e) async {
          lastErr = null;
          try {
            await recordAuthResponse(e, user!, method, null);
          } on Object catch (err) {
            lastErr = err;
            if (!e.written()) e.noContent(204);
          }
        }

        e.router.get('/auth-response', handler);
        e.router.post('/auth-response', handler);
      },
      sequenceFunc: (TestApp app, _Send send) async {
        Future<_Result> call(
          Record u,
          String authMethod, {
          String query = '',
          String? body,
          Map<String, String> headers = const <String, String>{},
        }) async {
          user = u;
          method = authMethod;
          final TestResponse res = await send(
            body == null ? 'GET' : 'POST',
            query == '' ? '/auth-response' : '/auth-response?$query',
            body: body,
            headers: headers,
          );
          return _Result(lastErr, res.body);
        }
        await run(app, call);
      },
    ).test();
  }
}
