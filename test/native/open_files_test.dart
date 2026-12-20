// Dart only: PocketBase has no counterpart. Go raises the soft RLIMIT_NOFILE to the hard limit at the start of
// every program. This checks that raiseOpenFiles() does it too, and that it never lowers the limit.
import 'dart:io';

import 'package:test/test.dart';

Future<List<int>> _run(String ulimit) async {
  final ProcessResult r = await Process.run('sh', <String>[
    '-c',
    '$ulimit; exec "${Platform.resolvedExecutable}" run test/support/open_files_child.dart',
  ]);
  expect(r.exitCode, 0, reason: '${r.stderr}');
  return (r.stdout as String).trim().split('\n').last.split(' ').map(int.parse).toList();
}

void main() {
  final String? skip = Platform.isWindows ? 'no rlimit on Windows' : null;

  test('raises a low soft limit of open files', () async {
    final int hard =
        int.tryParse((await Process.run('sh', <String>['-c', 'ulimit -Hn'])).stdout.toString().trim()) ?? 1 << 30;
    final List<int> r = await _run('ulimit -Sn 300');
    expect(r[0], 300);
    expect(r[1], greaterThan(300));
    expect(r[1], lessThanOrEqualTo(hard));
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));

  test('does not lower the limit', () async {
    final List<int> r = await _run(r'ulimit -Sn $(ulimit -Hn)');
    expect(r[1], greaterThanOrEqualTo(r[0]));
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));
}
