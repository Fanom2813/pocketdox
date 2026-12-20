import 'dart:async';
import 'dart:typed_data';

import 'package:pocketdox/src/native/js_engine.dart';
import 'package:pocketdox/src/native/shared.dart';
import 'package:test/test.dart';

const String prelude = '''
globalThis.__error = e => JSON.stringify(e instanceof Error ? {message: e.name + ': ' + e.message, stack: e.stack, value: e.value} : {message: String(e)});
globalThis.__throw = e => { const x = new Error(e.message); x.value = e; throw x; };
globalThis.sleep = ms => __host(1, ms);
globalThis.later = ms => { const id = ++later.n; return new Promise(r => { later.m[id] = r; __host(2, [id, ms]); }); };
later.n = 0; later.m = {};
globalThis.__fire = id => { const f = later.m[id]; delete later.m[id]; f(id); };
''';

void main() {
  late JsEngine js;
  setUp(() async {
    js = JsEngine((int op, Object? arg, Uint8List? bytes) {
      switch (op) {
        case 1:
          return Future<void>.delayed(Duration(milliseconds: arg! as int));
        case 2:
          final List<dynamic> a = arg! as List<dynamic>;
          Timer(Duration(milliseconds: a[1] as int), () => js.call('__fire', a[0]));
          return null;
        case 3:
          throw JsHostError(<String, Object?>{'message': 'nope', 'status': 403});
        case 4:
          return bytes;
        default:
          return arg;
      }
    }, limitMs: 300);
    await js.eval(prelude, 'prelude.js');
  });
  tearDown(() => js.close());

  test('sync calls answer at once', () async {
    await js.eval('function add(a){ return {sum: a.x + __host(0, a.y), t: "é✓"} }', 'a.js');
    expect(js.call('add', <String, int>{'x': 1, 'y': 2}), <String, Object>{'sum': 3, 't': 'é✓'});
  });

  test('a blocking sleep parks only its own script', () async {
    await js.eval('function s(i){ let a = 0; for (const x of [1,2]) { sleep(50); a += x } return [i, a] }', 'a.js');
    final Stopwatch w = Stopwatch()..start();
    final List<Object?> r = await Future.wait(<Future<Object?>>[
      for (int i = 0; i < 300; i++) Future<Object?>.value(js.call('s', i)),
    ]);
    expect(w.elapsedMilliseconds, lessThan(1500));
    for (int i = 0; i < 300; i++) {
      expect(r[i], <int>[i, 3]);
    }
    expect(js.waiting, 0);
  });

  test('async, await and Promise.all', () async {
    await js.eval('''
      async function a(i){ await later(20); sleep(10); const r = await Promise.all([later(20), later(30)]); return {i, n: r.length} }
      async function bad(){ await later(5); throw new TypeError('x') }
      function mixed(){ return __await(a(7)).i }
    ''', 'a.js');
    final List<Object?> r = await Future.wait(<Future<Object?>>[
      for (int i = 0; i < 100; i++) Future<Object?>.value(js.call('a', i)),
    ]);
    expect(r[42], <String, int>{'i': 42, 'n': 2});
    expect(await js.call('mixed'), 7);
    await expectLater(Future<Object?>.value(js.call('bad')), throwsA(isA<JsException>().having((JsException e) => e.message, 'message', 'TypeError: x')));
  });

  test('host errors reach the script and come back', () async {
    await js.eval('function c(){ try { __host(3) } catch (e) { return e.value.status } } function d(){ sleep(1); __host(3) }', 'a.js');
    expect(js.call('c'), 403);
    await expectLater(Future<Object?>.value(js.call('d')), throwsA(isA<JsException>().having((JsException e) => (e.value! as Map<String, dynamic>)['status'], 'status', 403)));
  });

  test('an endless loop is stopped, also when it follows a wait', () async {
    await js.eval('function l(){ try { for(;;){} } catch(e) { return 1 } } function m(){ sleep(5); for(;;){} } async function n(){ await later(5); for(;;){} } function ok(){ return 1 }', 'a.js');
    expect(() => js.call('l'), throwsA(isA<JsException>()));
    await expectLater(Future<Object?>.value(js.call('m')), throwsA(isA<JsException>()));
    expect(js.call('ok'), 1);
  });

  test('deep recursion is an error, not a crash', () async {
    await js.eval('function r(){ return r() + 1 } function q(){ sleep(1); return r() }', 'a.js');
    expect(() => js.call('r'), throwsA(isA<JsException>()));
    await expectLater(Future<Object?>.value(js.call('q')), throwsA(isA<JsException>()));
  });

  test('bytes', () async {
    await js.eval('function b(){ const r = __host(4, null, new Uint8Array([1,2,255])); return [r instanceof Uint8Array, ...r] }', 'a.js');
    expect(js.call('b'), <Object>[true, 1, 2, 255]);
  });

  test('close stops waiting scripts', () async {
    await js.eval('function s(){ try { sleep(5000) } catch (e) { return 1 } finally { sleep(5000) } }', 'a.js');
    final Future<Object?> f = Future<Object?>.value(js.call('s'));
    final Future<void> check = expectLater(f, throwsA(isA<JsException>()));
    js.close();
    await check;
  });

  test('shared store', () {
    final SharedStore s = SharedStore('t:');
    s.setRaw('a', '1');
    expect(s.addRaw('a', '2'), false);
    expect(s.swapRaw('a', '1', '3'), true);
    expect(s.getRaw('a'), '3');
    expect(s.keys(), <String>['a']);
    expect(s.remove('a'), true);
    expect(s.getRaw('a'), null);
    expect(SharedCounter(5).add(), 1);
    expect(SharedCounter(5).value, 1);
  });
}
