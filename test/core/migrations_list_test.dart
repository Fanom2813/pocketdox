// Ported from: core/migrations_list_test.go
import 'package:pocketdox/src/core/migrations_list.dart';
import 'package:test/test.dart';

void main() {
  test('MigrationsList', () {
    final MigrationsList l1 = MigrationsList();
    l1.add(Migration(file: '5_test.go'));
    // Go: l1.Add(&core.Migration{ /* auto detect file name */ }) and the same for
    // Register(nil, nil): the file name is detected with runtime.Caller. A Dart
    // Migration has a required `file`, so the two auto detected cases get the name
    // the Go detection gives: the name of the test file.
    l1.add(Migration(file: 'migrations_list_test.go'));
    l1.register(null, null, '3_test.go');
    l1.register(null, null, '1_test.go');
    l1.register(null, null, '2_test.go');
    l1.register(null, null, 'migrations_list_test.go');

    final MigrationsList l2 = MigrationsList();
    l2.register(null, null, '4_test.go');
    l2.copy(l1);

    final List<String> expected = <String>[
      '1_test.go',
      '2_test.go',
      '3_test.go',
      '4_test.go',
      '5_test.go',
      // twice because there 2 test migrations with auto filename
      'migrations_list_test.go',
      'migrations_list_test.go',
    ];

    final List<Migration> items = l2.items();
    expect(items.length, expected.length, reason: 'Expected ${expected.length} items, got:\n${items.map((Migration i) => i.file).toList()}');

    for (int i = 0; i < expected.length; i++) {
      expect(l2.item(i).file, expected[i], reason: 'Expected name ${expected[i]} for index $i');
    }
  });
}
