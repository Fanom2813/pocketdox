// Ported from: tools/hook/event_test.go
//
// The Go test is internal: it sets the private nextFunc of an Event and counts how
// many times Next() calls it. The Dart Event has no nextFunc (it keeps the handler
// chain of its hook), so the same behaviour is checked through a hook: next() of an
// Event that is not in a chain does nothing, and each next() call of a handler runs
// the next link of the chain (the Go test's two direct Next() calls on a bare Event
// are Go-internal and have no Dart counterpart).
import 'package:pocketdox/src/tools/hook/hook.dart';
import 'package:test/test.dart';

void main() {
  test('EventNext', () async {
    final Event free = Event();

    // no chain (Go: nextFunc is nil)
    await free.next();

    int calls = 0;

    final Hook<Event> h = Hook<Event>();
    h.bindFunc((Event e) => e.next());
    h.bindFunc((Event e) {
      calls++;
    });

    await h.trigger(Event());

    expect(calls, 1);

    await h.trigger(Event());
    expect(calls, 2);
  });
}
