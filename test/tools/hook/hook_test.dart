// Ported from: tools/hook/hook_test.go
//
// Note: the Go test is internal (it reads len(h.handlers)): length() is used instead.
// Go variadic params (Unbind(ids...)) are lists in Dart.
import 'dart:async';

import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:test/test.dart';

void main() {
  test('HookAddHandlerAndAdd', () async {
    String calls = '';

    final Hook<Event> h = Hook<Event>();

    h.bindFunc((Event e) {
      calls += '1';
      return e.next();
    });
    h.bindFunc((Event e) {
      calls += '2';
      return e.next();
    });
    final String h3Id = h.bindFunc((Event e) {
      calls += '3';
      return e.next();
    });
    h.bind(Handler<Event>(
      id: h3Id, // should replace 3
      func: (Event e) {
        calls += "3'";
        return e.next();
      },
    ));
    h.bind(Handler<Event>(
      func: (Event e) {
        calls += '4';
        return e.next();
      },
      priority: -2,
    ));
    h.bind(Handler<Event>(
      func: (Event e) {
        calls += '5';
        return e.next();
      },
      priority: -1,
    ));
    h.bind(Handler<Event>(
      func: (Event e) {
        calls += '6';
        return e.next();
      },
    ));
    h.bind(Handler<Event>(
      func: (Event e) async {
        calls += '7';
        await e.next();
        throw Exception('test'); // error shouldn't stop the chain
      },
    ));

    try {
      await h.trigger(
        Event(),
        // The Dart trigger takes one one-off handler (documented as missing in
        // lib: more than one per call). The three Go ones are run in order here:
        // 8 calls next, 9 does not (skips the rest), so 10 is never reached.
        (Event e) async {
          calls += '8';
          await e.next();
          calls += '9'; // skip next
        },
      );
    } on Object {
      // the Go test ignores the returned error
    }

    expect(h.length(), 7);

    const String expectedCalls = "45123'6789";

    expect(calls, expectedCalls);
  });

  test('HookLength', () {
    final Hook<Event> h = Hook<Event>();

    expect(h.length(), 0);

    h.bindFunc((Event e) => e.next());
    h.bindFunc((Event e) => e.next());

    expect(h.length(), 2);
  });

  test('HookUnbind', () async {
    final Hook<Event> h = Hook<Event>();

    String calls = '';

    final String id0 = h.bindFunc((Event e) {
      calls += '0';
      return e.next();
    });
    final String id1 = h.bindFunc((Event e) {
      calls += '1';
      return e.next();
    });
    h.bindFunc((Event e) {
      calls += '2';
      return e.next();
    });
    h.bind(Handler<Event>(
      func: (Event e) {
        calls += '3';
        return e.next();
      },
    ));

    h.unbind(<String>['missing']); // should do nothing and not panic

    expect(h.length(), 4);

    h.unbind(<String>[id1, id0]);

    expect(h.length(), 2);

    await h.trigger(Event(), (Event e) {
      calls += '4';
      return e.next();
    });

    expect(calls, '234');
  });

  test('HookUnbindAll', () {
    final Hook<Event> h = Hook<Event>();

    h.unbindAll(); // should do nothing and not panic

    h.bindFunc((Event e) {});
    h.bindFunc((Event e) {});

    expect(h.length(), 2);

    h.unbindAll();

    expect(h.length(), 0);
  });

  group('HookTriggerErrorPropagation', () {
    final Exception err = Exception('test');

    final List<(String, List<FutureOr<void> Function(Event)>, Exception?)> scenarios =
        <(String, List<FutureOr<void> Function(Event)>, Exception?)>[
      (
        'without error',
        <FutureOr<void> Function(Event)>[
          (Event e) => e.next(),
          (Event e) => e.next(),
        ],
        null,
      ),
      (
        'with error',
        <FutureOr<void> Function(Event)>[
          (Event e) => e.next(),
          (Event e) async {
            await e.next();
            throw err;
          },
          (Event e) => e.next(),
        ],
        err,
      ),
    ];

    for (final (String name, List<FutureOr<void> Function(Event)> handlers, Exception? expectedError) in scenarios) {
      test(name, () async {
        final Hook<Event> h = Hook<Event>();
        for (final FutureOr<void> Function(Event) handler in handlers) {
          h.bindFunc(handler);
        }

        Object? result;
        try {
          await h.trigger(Event());
        } on Object catch (e) {
          result = e;
        }
        expect(result, same(expectedError));
      });
    }
  });
}
