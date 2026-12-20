// Ported from: tools/router/route_test.go
//
// The excluded middlewares list of a route is private in Dart, so it is checked through the routes that
// Router.compile gives back.
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:test/test.dart';

/// The ids of the middlewares of the only route of [r], in the order they run.
List<String> _compiledIds(Router<Event> r) =>
    r.compile().firstWhere((CompiledRoute<Event> c) => c.pattern == '/test').hook.handlers.map((Handler<Event> h) => h.id).toList();

void main() {
  test('RouteBindFunc', () {
    final Router<Event> router = Router<Event>();
    final Route<Event> r = router.route('GET', '/test', (Event e) {});

    String calls = '';

    // append one function
    r.bindFunc((Event e) {
      calls += 'a';
    });

    // append multiple functions
    r
      ..bindFunc((Event e) {
        calls += 'b';
      })
      ..bindFunc((Event e) {
        calls += 'c';
      });

    expect(r.middlewares.length, 3);

    for (final Handler<Event> h in r.middlewares) {
      h.func(Event());
    }

    expect(calls, 'abc');
  });

  test('RouteBind', () {
    final Router<Event> router = Router<Event>();
    final Route<Event> r = router.route('GET', '/test', (Event e) {});

    // mark test2 as excluded to check whether the entry will be deleted
    r.unbind(<String>['test2']);

    String calls = '';

    // append one handler
    r.bind(<Handler<Event>>[
      Handler<Event>(
        func: (Event e) {
          calls += 'a';
        },
      ),
    ]);

    // append multiple handlers
    r.bind(<Handler<Event>>[
      Handler<Event>(
        id: 'test1',
        func: (Event e) {
          calls += 'b';
        },
      ),
      Handler<Event>(
        id: 'test2',
        func: (Event e) {
          calls += 'c';
        },
      ),
    ]);

    expect(r.middlewares.length, 3);

    for (final Handler<Event> h in r.middlewares) {
      h.func(Event());
    }

    expect(calls, 'abc');

    // ensures that the previously excluded middleware was removed
    expect(_compiledIds(router).contains('test2'), isTrue);
  });

  test('RouteUnbind', () {
    final Router<Event> router = Router<Event>();
    final Route<Event> r = router.route('GET', '/test', (Event e) {});

    String calls = '';

    // anonymous middlewares
    r.bind(<Handler<Event>>[
      Handler<Event>(
        func: (Event e) {
          calls += 'a';
        },
      ),
    ]);

    // middlewares with id
    for (final (String id, String c) in <(String, String)>[('test1', 'b'), ('test2', 'c'), ('test3', 'd')]) {
      r.bind(<Handler<Event>>[
        Handler<Event>(
          id: id,
          func: (Event e) {
            calls += c;
          },
        ),
      ]);
    }

    // remove
    r.unbind(<String>['']); // should be no-op
    r.unbind(<String>['test1', 'test3']);

    expect(r.middlewares.length, 2);

    for (final Handler<Event> h in r.middlewares) {
      h.func(Event());
    }

    expect(calls, 'ac');

    // ensure that the ids were added in the exclude list: a middleware with the same id
    // of a parent group is skipped by the compiled route
    for (final String id in <String>['test1', 'test2', 'test3']) {
      router.bind(<Handler<Event>>[Handler<Event>(id: id, func: (Event e) {})]);
    }
    expect(_compiledIds(router).where((String id) => id.startsWith('test')), <String>['test2']);
  });
}
