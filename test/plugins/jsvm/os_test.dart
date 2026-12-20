// Dart only: $os, $filepath, $filesystem and $template with the results that Go gives (upstream only counts them).
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pocketdox/src/cmd/command.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late JsApp js;
  setUpAll(() async {
    js = await newJsApp();
    js.host.set('dir', js.dir.path);
  });
  tearDownAll(() => js.close());

  void cases(String name, Map<String, Object?> all) => test(name, () async {
    for (final MapEntry<String, Object?> e in all.entries) {
      if (e.value case final Exception error) {
        await expectLater(
          js.run(e.key),
          throwsA(isA<Exception>().having((Exception e) => '$e', 'message', contains('$error'.replaceFirst('Exception: ', '')))),
          reason: e.key,
        );
      } else {
        expect(await js.run(e.key), e.value, reason: e.key);
      }
    }
  });

  cases(r'$filepath', <String, Object?>{
    r'$filepath.base("/a/b.txt")': 'b.txt',
    r'$filepath.base("")': '.',
    r'$filepath.base("/")': '/',
    r'$filepath.base("a/b/")': 'b',
    r'$filepath.clean("/a/../b//c/.")': '/b/c',
    r'$filepath.clean("")': '.',
    r'$filepath.clean("../a/..")': '..',
    r'$filepath.clean("/..")': '/',
    r'$filepath.dir("/a/b/c.txt")': '/a/b',
    r'$filepath.dir("a")': '.',
    r'$filepath.dir("/a")': '/',
    r'$filepath.ext("a/b.tar.gz")': '.gz',
    r'$filepath.ext("a.b/c")': '',
    r'$filepath.ext(".env")': '.env',
    r'$filepath.isAbs("/a")': true,
    r'$filepath.join("a", "", "../b", "c")': 'b/c',
    r'$filepath.join()': '',
    r'$filepath.match("*.js", "a.js")': true,
    r'$filepath.match("*.js", "a/b.js")': false,
    r'$filepath.match("[a-c]?", "b1")': true,
    r'$filepath.match("[^a]", "a")': false,
    r'$filepath.match("[", "a")': Exception('syntax error in pattern'),
    r'$filepath.rel("/a/b", "/a/c/d")': '../c/d',
    r'$filepath.split("/a/b.txt")': <String>['/a/', 'b.txt'],
    r'$filepath.splitList("/a:/b")': <String>['/a', '/b'],
    r'$filepath.toSlash("a/b")': 'a/b',
  });

  cases(r'$os files', <String, Object?>{
    r'$os.mkdirAll(`${dir}/t/b/c`, 0o755); $os.mkdir(`${dir}/t/a`, 0o755); 1': 1,
    r'$os.mkdir(`${dir}/t/a`, 0o755)': Exception('/t/a: file exists'),
    r'$os.writeFile(`${dir}/t/a/1.txt`, "héllo", 0o644); toString($os.readFile(`${dir}/t/a/1.txt`))': 'héllo',
    r'$os.writeFile(`${dir}/t/b/2.bin`, [1, 2, 255], 0o600); Array.from($os.readFile(`${dir}/t/b/2.bin`))': <int>[1, 2, 255],
    r'$os.stat(`${dir}/t/b/2.bin`).mode() & 0o777': 384,
    r'const s = $os.stat(`${dir}/t/a/1.txt`); [s.name(), s.size(), s.isDir(), s.modTime().year() > 2000]': <Object?>[
      '1.txt', 6, false, true, //
    ],
    r'$os.readDir(`${dir}/t`).map((e) => [e.name(), e.isDir()])': <Object?>[
      <Object?>['a', true],
      <Object?>['b', true],
    ],
    r'$filepath.glob(`${dir}/t/*/*.txt`).map($filepath.base)': <String>['1.txt'],
    r'const seen = []; $filepath.walkDir(`${dir}/t`, (path, d, err) => { seen.push($filepath.rel(dir, path) + (d.isDir() ? "/" : "")); }); seen':
        <String>['t/', 't/a/', 't/a/1.txt', 't/b/', 't/b/2.bin', 't/b/c/'],
    r'$filepath.walk(`${dir}/t`, () => { throw new Error("stop") })': Exception('stop'),
    r'$os.truncate(`${dir}/t/a/1.txt`, 1); toString($os.readFile(`${dir}/t/a/1.txt`))': 'h',
    r'$os.rename(`${dir}/t/a/1.txt`, `${dir}/t/a/3.txt`); $os.readDir(`${dir}/t/a`)[0].name()': '3.txt',
    r'$os.remove(`${dir}/t/b`)': Exception('/t/b: directory not empty'),
    r'$os.remove(`${dir}/t/a/3.txt`); $os.readDir(`${dir}/t/a`).length': 0,
    r'$os.readFile(`${dir}/t/a/3.txt`)': Exception('/t/a/3.txt: no such file or directory'),
    r'$os.removeAll(`${dir}/t`); $os.removeAll(`${dir}/t`); $os.stat(`${dir}/t`)': Exception('no such file or directory'),
    r'typeof $os.getwd() + typeof $os.tempDir() + $os.getenv("PB_NOT_SET") + Array.isArray($os.args)': 'stringstringtrue',
  });

  test(r'$os.openRoot stays in its folder', () async {
    js.write('root/a.txt', 'A');
    js.write('secret.txt', 'S');
    Link(p.join(js.dir.path, 'root', 'link')).createSync(p.join(js.dir.path, 'secret.txt'));
    Link(p.join(js.dir.path, 'root', 'up')).createSync(js.dir.path);
    Future<Object?> read(String name) => js.run('toString(\$os.openRoot(`\${dir}/root`).readFile("$name"))');
    expect(await read('a.txt'), 'A');
    expect(await read('../root/a.txt').then((_) => 'read', onError: (Object e) => '$e'), contains('path escapes from parent'));
    for (final String name in <String>['../secret.txt', 'link', 'up/secret.txt', p.join(js.dir.path, 'secret.txt')]) {
      expect(await read(name).then((_) => 'read', onError: (Object e) => '$e'), contains('path escapes from parent'), reason: name);
      await expectLater(
        js.run('\$os.openRoot(`\${dir}/root`).writeFile("$name", "x", 0o644)'),
        throwsException,
        reason: name,
      );
    }
    expect(File(p.join(js.dir.path, 'secret.txt')).readAsStringSync(), 'S');
    expect(await js.run(r'toString($os.openInRoot(`${dir}/root`, "a.txt"))'), 'A');
  });

  cases(r'$os.cmd', <String, Object?>{
    r'toString($os.cmd("echo", "a b").output())': 'a b\n',
    r'const c = $os.exec("cat"); c.stdin = "from js"; toString(c.output())': 'from js',
    r'const c = $os.cmd("sh", "-c", "echo $X; pwd; echo err >&2"); c.env = ["X=1", "PATH=/bin:/usr/bin"]; c.dir = "/"; toString(c.combinedOutput()).split("\n").sort()':
        <String>['', '/', '1', 'err'],
    r'$os.cmd("sh", "-c", "exit 3").run()': Exception('exit status 3'),
    r'$os.cmd("pb_no_such_command").run()': Exception(r'exec: "pb_no_such_command": executable file not found in $PATH'),
    r'const c = $os.cmd("echo", "piped"); const out = c.stdoutPipe(); c.start(); const text = toString(out); c.wait(); text': 'piped\n',
    r'$os.cmd("a", "b c").string()': 'a b c',
  });

  cases(r'$template', <String, Object?>{
    r'$template.loadString("{{.a}} {{upper .b}} {{raw .c}}").render({ a: 1, b: "x", c: "<b>" })': Exception('upper'),
    r'$template.addFuncs({ upper: (s) => s.toUpperCase(), sum: (...n) => n.reduce((a, b) => a + b, 0) }).loadString("{{.a}} {{upper .b}} {{raw .c}} {{sum 1 2 3}}").render({ a: 1, b: "x", c: "<b>" })':
        '1 X <b> 6',
  });

  cases(r'$app.store()', <String, Object?>{
    r'const s = $app.store(); s.set("a", { b: [1] }); s.set("n", 2); [s.get("a"), s.has("a"), s.has("x"), s.get("x"), s.length()]':
        <Object?>[
          <String, Object?>{'b': <int>[1]},
          true, false, null, 2, //
        ],
    r'$app.store().getOrSet("n", () => 5) + $app.store().getOrSet("m", () => 5)': 7,
    r'$app.store().setFunc("n", (old) => old + 1); $app.store().get("n")': 3,
    r'$app.store().remove("a"); $app.store().has("a")': false,
  });

  test('commands', () async {
    await js.run(r'''
      const cmd = new Command({ use: "hello [name]", short: "Says hello", run: (cmd, args) => {
        globalThis.said = args.join() + cmd.flags().getString("suffix");
      }});
      cmd.flags().string("suffix", "!", "the end");
      $app.rootCmd.addCommand(cmd);
    ''');
    final Command cmd = (await js.run(r'$app.rootCmd.commands().find((c) => c.name() == "hello")'))! as Command;
    expect(cmd.short, 'Says hello');
    await cmd.run!(cmd, <String>['a', 'b']);
    expect(await js.run('said'), 'a,b!');
  });

  test('commands: aliases, checks and what runs around them', () async {
    await js.run(r'''
      globalThis.steps = [];
      const step = (name) => (cmd, args) => { steps.push(name + ":" + args.join()); };
      const parent = new Command({ use: "tool", persistentPreRun: step("first"), persistentPostRun: step("last") });
      const run = new Command({
        use: "run", aliases: ["r"], runE: step("run"), preRun: step("pre"), postRun: step("post"),
        args: (cmd, args) => { if (args.length > 2) throw new Error("too many"); },
      });
      run.flags().string("to", "", "");
      run.markFlagRequired("to");
      parent.addCommand(run);
      $app.rootCmd.addCommand(parent);
    ''');
    final Command root = (await js.run(r'$app.rootCmd'))! as Command;
    await root.execute(<String>['tool', 'r', 'a', '--to=x', 'b']);
    expect(await js.run('steps'), <String>['first:a,b', 'pre:a,b', 'run:a,b', 'post:a,b', 'last:a,b']);
    await expectLater(root.execute(<String>['tool', 'run', '1', '2', '3']), throwsMessage(contains('too many')));
    expect(root.find(<String>['tool', 'run']).help(), contains('Aliases:\n  run, r\n'));
    expect(await js.run(r'$app.rootCmd.commands().find((c) => c.name() == "tool").commands()[0].root().name()'), root.name);
  });

  test('the time limit of a query', () async {
    final Stopwatch w = Stopwatch()..start();
    await expectLater(
      js.run(r'''
        $app.db().newQuery("WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n) SELECT count(*) FROM n")
          .withContext(new TimeoutContext(1)).row()
      '''),
      throwsMessage(contains('interrupted')),
    );
    expect(w.elapsed, lessThan(const Duration(seconds: 10)));
    await expectLater(
      js.run(r'$app.recordQuery("demo2").withContext(new TimeoutContext(0)).all(arrayOf(new Record()))'),
      throwsMessage(contains('context deadline exceeded')),
    );
    expect(
      await js.run(r'$app.recordQuery("demo2").withContext(new TimeoutContext(5)).limit(1).select("id").rows().next()'),
      true,
    );
  });

  test('a wrong argument has a message that helps', () async {
    await expectLater(js.run(r'$app.save(null)'), throwsMessage(contains('argument')));
    await expectLater(js.run(r'$app.onServe()'), throwsMessage(contains('routerAdd()')));
  });

  test('realtime clients', () async {
    expect(
      await js.run(r'''
        const broker = $app.subscriptionsBroker();
        const message = new SubscriptionMessage({ name: "x", data: JSON.stringify({ a: 1 }) });
        for (const id in broker.clients()) broker.clients()[id].send(message);
        [Object.keys(broker.clients()).length, broker.totalClients()]
      '''),
      <int>[0, 0],
    );
  });

  cases('javascript', <String, Object?>{
    'Object.groupBy([1, 2, 3], (n) => n % 2 ? "odd" : "even").odd.length + [3, 1, 2].toSorted()[0]': 3,
    '[..."aé"].length + new Set([1]).union(new Set([2])).size': 4,
    'btoa("a") + new URL("/b?c=1#d", "https://x.y:81/a").href': 'YQ==https://x.y:81/b?c=1#d',
    'new URLSearchParams({ a: "1 2", b: "&" }).toString()': 'a=1+2&b=%26',
    'new TextDecoder().decode(new TextEncoder().encode("é"))': 'é',
    'structuredClone({ a: [1, { b: 2 }] }).a[1].b': 2,
    'JSON.stringify({ d: new DateTime("2023-01-01 00:00:00.000Z"), u: undefined, n: null })': '{"d":"2023-01-01 00:00:00.000Z","n":null}',
    'throw new BadRequestError("x")': Exception('X.'),
  });
}
