// Dart only: a Dox app with PocketDox starts with an empty data directory. All of its isolates start together, and only
// one of them may run the migrations.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  test('four isolates start on an empty data directory', () async {
    final Directory dir = await Directory.systemTemp.createTemp('pd_dox_start_');
    addTearDown(() => dir.delete(recursive: true));
    final ServerSocket free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final int port = free.port;
    await free.close();

    final Process child = await Process.start(Platform.resolvedExecutable, <String>[
      'run',
      'test/support/dox_app_child.dart',
      p.join(dir.path, 'pb_data'),
      '$port',
    ]);
    final StringBuffer output = StringBuffer();
    final Future<void> read = Future.wait(<Future<void>>[
      for (final Stream<List<int>> s in <Stream<List<int>>>[child.stdout, child.stderr])
        s.transform(utf8.decoder).forEach(output.write),
    ]);
    int? exit;
    unawaited(child.exitCode.then((int c) => exit = c));
    addTearDown(child.kill);

    Future<(int, String)> get(String path) async {
      final HttpClient http = HttpClient(); // a new connection each time, so that every isolate gets some
      try {
        final HttpClientResponse res = await (await http.get('127.0.0.1', port, path)).close();
        return (res.statusCode, await utf8.decodeStream(res));
      } finally {
        http.close(force: true);
      }
    }

    // the same collections in every isolate
    final Map<int, int> collections = <int, int>{};
    final Stopwatch time = Stopwatch()..start();
    while (collections.length < 4) {
      if (exit != null || time.elapsed > const Duration(minutes: 2)) fail('exit code $exit, $collections\n$output');
      try {
        final Map<String, Object?> r = jsonDecode((await get('/isolate')).$2) as Map<String, Object?>;
        collections[r['id']! as int] = r['collections']! as int;
      } on IOException {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    expect(collections.values.toSet(), hasLength(1), reason: '$collections');
    expect(collections.values.first, greaterThan(0));
    expect((await get('/api/health')).$1, 200);
    expect((await get('/api/collections/users/records')).$1, 200);

    child.kill();
    expect(await child.exitCode.timeout(const Duration(seconds: 20)), 0, reason: '$output');
    await read;
    expect('$output', isNot(contains('Exception')));
    expect('installer http://127.0.0.1:$port'.allMatches('$output'), hasLength(1));
  }, skip: Platform.isWindows ? 'Dox has one isolate on Windows' : null, timeout: const Timeout(Duration(minutes: 4)));
}
