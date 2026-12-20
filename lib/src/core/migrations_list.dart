// Ported from: core/migrations_list.go
import 'dart:async';

import 'base.dart';
import 'migrations_runner.dart';

class Migration {
  Migration({required this.file, this.up, this.down, this.reapplyCondition});

  final FutureOr<void> Function(App txApp)? up;
  final FutureOr<void> Function(App txApp)? down;
  final String file;
  final FutureOr<bool> Function(App txApp, MigrationsRunner runner, String fileName)? reapplyCondition;
}

/// MigrationsList defines a list with migration definitions
class MigrationsList {
  final List<Migration> _list = <Migration>[];

  /// Item returns a single migration from the list by its index.
  Migration item(int index) => _list[index];

  /// Items returns the internal migrations list slice.
  List<Migration> items() => _list;

  /// Copy copies all provided list migrations into the current one.
  void copy(MigrationsList list) {
    for (final Migration m in list._list) {
      register(m.up, m.down, m.file);
    }
  }

  /// Add adds an existing migration definition to the list.
  ///
  /// If m.file is not provided, it will try to get the name from its .go file.
  ///
  /// The list will be sorted automatically based on the migrations file name.
  void add(Migration m) {
    // stable: a new one goes after its equals
    int i = _list.length;
    while (i > 0 && _list[i - 1].file.compareTo(m.file) > 0) {
      i--;
    }
    _list.insert(i, m);
  }

  /// Register adds new migration definition to the list.
  /// Go takes the name from the calling file, Dart callers always pass it.
  void register(
    FutureOr<void> Function(App txApp)? up,
    FutureOr<void> Function(App txApp)? down,
    String filename,
  ) => add(Migration(file: filename, up: up, down: down));
}
