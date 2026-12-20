// Ported from: plugins/update/update_test.go
// Ported from: plugins/update/release_test.go
import 'package:pocketdox/src/plugins/update/update.dart';
import 'package:pocketdox/src/plugins/update/updater.dart';
import 'package:test/test.dart';

void main() {
  test('compareVersions', () {
    for (final (String a, String b, int expected) in <(String, String, int)>[
      ('', '', 0),
      ('0', '', 0),
      ('1', '1.0.0', 0),
      ('1.1', '1.1.0', 0),
      ('1.1', '1.1.1', 1),
      ('1.1', '1.0.1', -1),
      ('1.0', '1.0.1', 1),
      ('1.10', '1.9', -1),
      ('1.2', '1.12', 1),
      ('3.2', '1.6', -1),
      ('0.0.2', '0.0.1', -1),
      ('0.16.2', '0.17.0', 1),
      ('1.15.0', '0.16.1', -1),
      ('1.2.9', '1.2.10', 1),
      ('3.2', '4.0', 1),
      ('3.2.4', '3.2.3', -1),
      // not in Go
      ('0.43.3-pocketdox.0', '0.43.3-pocketdox.1', 1),
      ('0.43.3-pocketdox.5', '0.43.4-pocketdox.0', 1),
      ('0.43.3-pocketdox.0', '0.43.3-pocketdox.0', 0),
    ]) {
      expect(compareVersions(a, b), expected, reason: '$a VS $b');
    }
  });

  test('the file of a release', () {
    final Release r = bugStageRelease('http://x', <String, Object?>{
      'id': 'test id',
      'collectionName': 'test collection',
      'files': <Object?>['test1.zip', 'test2.zip', 'test22.zip', 'test3.zip', 'a test file'],
    });
    expect(r.file('2.zip').name, 'test2.zip');
    expect(r.file('test file').url, 'http://x/api/files/test%20collection/test%20id/a%20test%20file');
    expect(() => r.file('nope'), throwsException);
    expect(() => r.file(''), throwsException);
  });
}
