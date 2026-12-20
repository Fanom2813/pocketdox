// Ported from: tools/hook/tagged_test.go
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:pocketdox/src/tools/hook/tagged.dart';
import 'package:test/test.dart';

class MockTagsEvent extends Event implements Tagger {
  MockTagsEvent([this._tags = const <String>[]]);

  final List<String> _tags;

  @override
  List<String> tags() => _tags;
}

void main() {
  test('TaggedHook', () async {
    String calls = '';

    final Hook<MockTagsEvent> base = Hook<MockTagsEvent>();
    base.bindFunc((MockTagsEvent e) {
      calls += 'f0';
      return e.next();
    });

    final TaggedHook<MockTagsEvent> hA = TaggedHook<MockTagsEvent>(base);
    hA.bindFunc((MockTagsEvent e) {
      calls += 'a1';
      return e.next();
    });
    hA.bind(Handler<MockTagsEvent>(
      func: (MockTagsEvent e) {
        calls += 'a2';
        return e.next();
      },
      priority: -1,
    ));

    final TaggedHook<MockTagsEvent> hB = TaggedHook<MockTagsEvent>(base, <String>['b1', 'b2']);
    hB.bindFunc((MockTagsEvent e) {
      calls += 'b1';
      return e.next();
    });
    hB.bind(Handler<MockTagsEvent>(
      func: (MockTagsEvent e) {
        calls += 'b2';
        return e.next();
      },
      priority: -2,
    ));

    final TaggedHook<MockTagsEvent> hC = TaggedHook<MockTagsEvent>(base, <String>['c1', 'c2']);
    hC.bindFunc((MockTagsEvent e) {
      calls += 'c1';
      return e.next();
    });
    hC.bind(Handler<MockTagsEvent>(
      func: (MockTagsEvent e) {
        calls += 'c2';
        return e.next();
      },
      priority: -3,
    ));

    final List<(MockTagsEvent, String)> scenarios = <(MockTagsEvent, String)>[
      (MockTagsEvent(), 'a2f0a1'),
      (MockTagsEvent(<String>['missing']), 'a2f0a1'),
      (MockTagsEvent(<String>['b2']), 'b2a2f0a1b1'),
      (MockTagsEvent(<String>['c1']), 'c2a2f0a1c1'),
      (MockTagsEvent(<String>['b1', 'c2']), 'c2b2a2f0a1b1c1'),
    ];

    for (final (MockTagsEvent event, String expectedCalls) in scenarios) {
      calls = ''; // reset

      await base.trigger(event);

      expect(calls, expectedCalls, reason: event.tags().join('_'));
    }
  });
}
