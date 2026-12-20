// Ported from: tools/router/group_test.go
//
// The children and the excluded middlewares of a group are private in Dart, so they are checked through
// Router.compile (which flattens the tree) and hasRoute.
import 'package:pocketdox/src/tools/router/router.dart';
import 'package:test/test.dart';

/// The compiled routes without the catch-all route that compile adds.
List<CompiledRoute<Event>> _routes(Router<Event> r) =>
    r.compile().where((CompiledRoute<Event> c) => c.pattern != '/').toList();

void main() {
  test('RouterGroupGroup', () {
    final RouterGroup<Event> g0 = RouterGroup<Event>();

    final RouterGroup<Event> g1 = g0.group('test1');
    final RouterGroup<Event> g2 = g0.group('test2');

    expect(g1.prefix, 'test1');
    expect(g2.prefix, 'test2');

    // both are registered as children of g0
    g1.get('/a', (Event e) {});
    g2.get('/b', (Event e) {});
    expect(g0.hasRoute('GET', 'test1/a'), isTrue);
    expect(g0.hasRoute('GET', 'test2/b'), isTrue);
  });

  test('RouterGroupBindFunc', () {
    final RouterGroup<Event> g = RouterGroup<Event>();

    String calls = '';

    // append one function
    g.bindFunc((Event e) {
      calls += 'a';
    });

    // append multiple functions
    g
      ..bindFunc((Event e) {
        calls += 'b';
      })
      ..bindFunc((Event e) {
        calls += 'c';
      });

    expect(g.middlewares.length, 3);

    for (final Handler<Event> h in g.middlewares) {
      h.func(Event());
    }

    expect(calls, 'abc');
  });

  test('RouterGroupBind', () {
    final Router<Event> r = Router<Event>();
    final RouterGroup<Event> g = r.group('/g');

    // mark test2 as excluded to check whether the entry will be deleted
    // (before the route, because unbind also marks the existing children)
    g.unbind(<String>['test2']);
    g.get('/test', (Event e) {});

    String calls = '';

    // append one handler
    g.bind(<Handler<Event>>[
      Handler<Event>(
        func: (Event e) {
          calls += 'a';
        },
      ),
    ]);

    // append multiple handlers
    g.bind(<Handler<Event>>[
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

    expect(g.middlewares.length, 3);

    for (final Handler<Event> h in g.middlewares) {
      h.func(Event());
    }

    expect(calls, 'abc');

    // ensures that the previously excluded middleware was removed
    final List<String> ids = _routes(r).single.hook.handlers.map((Handler<Event> h) => h.id).toList();
    expect(ids.contains('test2'), isTrue);
  });

  test('RouterGroupUnbind', () {
    final Router<Event> r = Router<Event>();
    final RouterGroup<Event> g = r.group('/g');
    g.get('/test', (Event e) {});

    String calls = '';

    // anonymous middlewares
    g.bind(<Handler<Event>>[
      Handler<Event>(
        func: (Event e) {
          calls += 'a';
        },
      ),
    ]);

    // middlewares with id
    for (final (String id, String c) in <(String, String)>[('test1', 'b'), ('test2', 'c'), ('test3', 'd')]) {
      g.bind(<Handler<Event>>[
        Handler<Event>(
          id: id,
          func: (Event e) {
            calls += c;
          },
        ),
      ]);
    }

    // remove
    g.unbind(<String>['']); // should be no-op
    g.unbind(<String>['test1', 'test3']);

    expect(g.middlewares.length, 2);

    for (final Handler<Event> h in g.middlewares) {
      h.func(Event());
    }

    expect(calls, 'ac');

    // ensure that the ids were added in the exclude list: a parent middleware with the same id is skipped
    r.bind(<Handler<Event>>[
      for (final String id in <String>['test1', 'test2', 'test3']) Handler<Event>(id: id, func: (Event e) {}),
    ]);
    final List<String> ids = _routes(r).single.hook.handlers.map((Handler<Event> h) => h.id).toList();
    expect(ids.where((String id) => id.startsWith('test')), <String>['test2']);
  });

  test('RouterGroupRoute', () {
    final RouterGroup<Event> group = RouterGroup<Event>();

    final RouterGroup<Event> sub = group.group('sub');

    bool called = false;
    final Route<Event> route = group.route('POST', '/test', (Event e) {
      called = true;
    });

    // ensure that the route was registered only to the main one
    expect(sub.hasRoute('POST', '/test'), isFalse);
    expect(group.hasRoute('POST', '/test'), isTrue);

    // check the registered route
    expect(route.method, 'POST');
    expect(route.path, '/test');

    route.action(Event());
    expect(called, isTrue);
  });

  group('RouterGroupRouteAliases', () {
    final RouterGroup<Event> group = RouterGroup<Event>();

    final StateError testErr = StateError('test');

    void testAction(Event e) => throw testErr;

    final List<(Route<Event>, String, String)> scenarios = <(Route<Event>, String, String)>[
      (group.any('/test', testAction), '', '/test'),
      (group.get('/test', testAction), 'GET', '/test'),
      (group.search('/test', testAction), 'SEARCH', '/test'),
      (group.post('/test', testAction), 'POST', '/test'),
      (group.delete('/test', testAction), 'DELETE', '/test'),
      (group.patch('/test', testAction), 'PATCH', '/test'),
      (group.put('/test', testAction), 'PUT', '/test'),
      (group.head('/test', testAction), 'HEAD', '/test'),
      (group.options('/test', testAction), 'OPTIONS', '/test'),
    ];

    for (int i = 0; i < scenarios.length; i++) {
      final (Route<Event> route, String expectMethod, String expectPath) = scenarios[i];
      test('${i}_${expectMethod}_$expectPath', () {
        expect(route.method, expectMethod);
        expect(route.path, expectPath);
        expect(() => route.action(Event()), throwsA(same(testErr)));
      });
    }
  });

  group('RouterGroupHasRoute', () {
    final RouterGroup<Event> group = RouterGroup<Event>();

    void noop(Event e) {}

    group.any('/any', noop);

    group.get('/base', noop);
    group.delete('/base', noop);

    final RouterGroup<Event> sub = group.group('/sub1');
    sub.get('/a', noop);
    sub.post('/a', noop);

    final RouterGroup<Event> sub2 = sub.group('/sub2');
    sub2.get('/b', noop);
    sub2.get('/b/{test}', noop);

    // special cases to test the normalizations
    group.get('/c/', noop); // the same as /c/{test...}
    group.get('/d/{test...}', noop); // the same as /d/

    final List<(String, String, bool)> scenarios = <(String, String, bool)>[
      ('GET', '', false),
      ('', '/any', true),
      ('POST', '/base', false),
      ('GET', '/base', true),
      ('DELETE', '/base', true),
      ('GET', '/sub1', false),
      ('GET', '/sub1/a', true),
      ('POST', '/sub1/a', true),
      ('DELETE', '/sub1/a', false),
      ('GET', '/sub2/b', false),
      ('GET', '/sub1/sub2/b', true),
      ('GET', '/sub1/sub2/b/{test}', true),
      ('GET', '/sub1/sub2/b/{test2}', false),
      ('GET', '/c/{test...}', true),
      ('GET', '/d/', true),
    ];

    for (final (String method, String path, bool expected) in scenarios) {
      test('${method}_$path', () {
        expect(group.hasRoute(method, path), expected);
      });
    }
  });
}
