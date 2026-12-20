// Ported from: tools/subscriptions/client_test.go
//
// The Go channel of messages is a Stream in Dart.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pocketdox/src/tools/subscriptions/client.dart';
import 'package:pocketdox/src/tools/subscriptions/message.dart';
import 'package:test/test.dart';

void main() {
  test('NewDefaultClient', () {
    final DefaultClient c = DefaultClient();

    expect(c.channel(), isNotNull, reason: 'Expected channel to be initialized');
    expect(c.subscriptions(), isNotNull, reason: 'Expected subscriptions map to be initialized');
    expect(c.id(), isNot(''), reason: 'Expected unique id to be set');
  });

  test('Id', () {
    final List<DefaultClient> clients = <DefaultClient>[DefaultClient(), DefaultClient(), DefaultClient(), DefaultClient()];

    final Set<String> ids = <String>{};
    for (int i = 0; i < clients.length; i++) {
      final DefaultClient c = clients[i];
      // check uniqueness
      expect(ids.add(c.id()), isTrue, reason: '($i) Expected unique id, got ${c.id()}');

      // check length
      expect(c.id().length, 40, reason: '($i) Expected unique id to have 40 chars length, got ${c.id()}');
    }
  });

  test('Channel', () {
    final DefaultClient c = DefaultClient();

    expect(c.channel(), isNotNull, reason: 'Expected channel to be initialized, got');
  });

  group('Subscriptions', () {
    final DefaultClient c = DefaultClient();

    test('empty', () {
      expect(DefaultClient().subscriptions().length, 0, reason: 'Expected subscriptions to be empty');
    });

    c.subscribe(<String>['sub1', 'sub11', 'sub2']);

    final List<(List<String>?, List<String>)> scenarios = <(List<String>?, List<String>)>[
      (null, <String>['sub1', 'sub11', 'sub2']),
      (<String>['missing'], <String>[]),
      (<String>['sub1'], <String>['sub1', 'sub11']),
      (<String>['sub2'], <String>['sub2']), // with extra query start char
    ];

    for (final (List<String>? prefixes, List<String> expected) in scenarios) {
      test((prefixes ?? <String>[]).join(','), () {
        final Map<String, SubscriptionOptions> subs = c.subscriptions(prefixes ?? const <String>[]);

        expect(subs.length, expected.length);

        for (final String s in expected) {
          expect(subs.containsKey(s), isTrue, reason: 'Missing subscription "$s" in \n$subs');
        }
      });
    }
  });

  test('Subscribe', () {
    final DefaultClient c = DefaultClient();

    final List<String> subs = <String>['', 'sub1', 'sub2', 'sub3'];
    final List<String> expected = <String>['sub1', 'sub2', 'sub3'];

    c.subscribe(subs); // empty string should be skipped

    expect(c.subscriptions().length, 3, reason: 'Expected 3 subscriptions, got ${c.subscriptions()}');

    for (int i = 0; i < expected.length; i++) {
      expect(c.hasSubscription(expected[i]), isTrue, reason: '($i) Expected sub ${expected[i]}');
    }
  });

  group('SubscribeOptions', () {
    final DefaultClient c = DefaultClient();

    const String sub1 = 'test1';
    const String sub2 = 'test2?options={"query":{"name":123},"headers":{"X-Token":456}}';

    c.subscribe(<String>[sub1, sub2]);

    final Map<String, SubscriptionOptions> subs = c.subscriptions();

    final List<(String, String)> scenarios = <(String, String)>[
      (sub1, '{"query":{},"headers":{}}'),
      (sub2, '{"query":{"name":"123"},"headers":{"x_token":"456"}}'),
    ];

    for (final (String name, String expectedOptions) in scenarios) {
      test(name, () {
        expect(subs.containsKey(name), isTrue, reason: 'Missing subscription \n"$name" \nin \n$subs');

        expect(jsonEncode(subs[name]), expectedOptions);
      });
    }
  });

  test('Unsubscribe', () {
    final DefaultClient c = DefaultClient();

    c.subscribe(<String>['sub1', 'sub2', 'sub3']);

    c.unsubscribe(<String>['sub1']);

    expect(c.hasSubscription('sub1'), isFalse, reason: 'Expected sub1 to be removed');

    c.unsubscribe(); // all
    expect(c.subscriptions().length, 0, reason: 'Expected all subscriptions to be removed, got ${c.subscriptions()}');
  });

  test('HasSubscription', () {
    final DefaultClient c = DefaultClient();

    expect(c.hasSubscription('missing'), isFalse);

    c.subscribe(<String>['sub']);

    expect(c.hasSubscription('sub'), isTrue);
  });

  test('SetAndGet', () {
    final DefaultClient c = DefaultClient();

    c.set('demo', 1);

    final int? result = c.get('demo') as int?;

    expect(result, 1);
  });

  test('Discard', () {
    final DefaultClient c = DefaultClient();

    expect(c.isDiscarded(), isFalse);

    c.discard();

    expect(c.isDiscarded(), isTrue);
  });

  test('Send', () async {
    final DefaultClient c = DefaultClient();

    final List<String> received = <String>[];
    final StreamSubscription<Message> sub = c.channel().listen((Message m) => received.add(m.name));

    c.send(Message(name: 'm1', data: Uint8List(0)));
    c.send(Message(name: 'm2', data: Uint8List(0)));
    c.discard();
    c.send(Message(name: 'm3', data: Uint8List(0)));
    c.send(Message(name: 'm4', data: Uint8List(0)));
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await sub.cancel();

    final List<String> expected = <String>['m1', 'm2'];

    expect(received.length, expected.length);
    for (final String name in expected) {
      expect(received.contains(name), isTrue, reason: 'Missing expected "$name" message, got $received');
    }
  });
}
