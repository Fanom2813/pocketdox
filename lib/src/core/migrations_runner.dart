// Ported from: core/migrations_runner.go
import 'dart:io';

import '../migrations/migrations.dart';
import '../tools/cast.dart';
import '../tools/color.dart';
import '../tools/dbx/dbx.dart';
import '../tools/osutils/osutils.dart';
import 'base.dart';
import 'db.dart';
import 'db_tx.dart';
import 'errors.dart';
import 'migrations_list.dart';

final MigrationsList appMigrations = MigrationsList();
final MigrationsList systemMigrations = buildSystemMigrations();

const String defaultMigrationsTable = '_migrations';

/// MigrationsRunner defines a simple struct for managing the execution of db migrations.
class MigrationsRunner {
  /// The tables _migrations is created on the first use.
  MigrationsRunner(this.app, this.migrationsList);

  final App app;
  final String tableName = defaultMigrationsTable;
  final MigrationsList migrationsList;
  bool _inited = false;

  /// Run interactively executes the current runner with the provided args.
  ///
  /// The following commands are supported:
  /// - up           - applies all migrations
  /// - down [n]     - reverts the last n (default 1) applied migrations
  /// - history-sync - syncs the migrations table with the runner's migrations list
  Future<void> run([List<String> args = const <String>[]]) async {
    await initMigrationsTable();
    final String cmd = args.isEmpty ? 'up' : args[0];
    switch (cmd) {
      case 'up':
        final List<String> applied = await up();
        if (applied.isEmpty) _green('No new migrations to apply.');
        for (final String file in applied) {
          _green('Applied $file');
        }
      case 'down':
        int toRevertCount = 1;
        if (args.length > 1) {
          toRevertCount = toInt(args[1]);
          // revert all applied migrations
          if (toRevertCount < 0) toRevertCount = migrationsList.items().length;
        }
        final List<String> names = lastAppliedMigrations(toRevertCount);
        final bool confirm = await yesNoPrompt(
          '\n${names.join('\n')}\nDo you really want to revert the last $toRevertCount applied migration(s)?',
          false,
        );
        if (!confirm) {
          stdout.writeln('The command has been cancelled');
          return;
        }
        final List<String> reverted = await down(toRevertCount);
        if (reverted.isEmpty) _green('No migrations to revert.');
        for (final String file in reverted) {
          _green('Reverted $file');
        }
      case 'history-sync':
        await removeMissingAppliedMigrations();
        _green('The $tableName table was synced with the available migrations.');
      default:
        throw AppError('unsupported command: "$cmd"');
    }
  }

  /// Up executes all unapplied migrations for the provided runner.
  ///
  /// On success returns list with the applied migrations file names.
  Future<List<String>> up() async {
    await initMigrationsTable();
    // every isolate and every start comes here: look before taking the write lock
    if (!_hasPending()) return <String>[];

    final List<String> applied = <String>[];
    await app.auxRunInTransaction(
      (App txApp) => txApp.runInTransaction((App txApp) async {
        for (final Migration m in migrationsList.items()) {
          // applied migrations check
          if (isMigrationApplied(txApp, m.file)) {
            // no need to reapply
            if (m.reapplyCondition == null || !await m.reapplyCondition!(txApp, this, m.file)) continue;
            await _saveRevertedMigration(txApp, m.file);
          }
          // ignore empty Up action
          if (m.up != null) {
            try {
              await m.up!(txApp);
            } catch (e) {
              throw AppError('failed to apply migration ${m.file}: $e', e);
            }
          }
          await _saveAppliedMigration(txApp, m.file);
          applied.add(m.file);
        }
      }),
    );
    return applied;
  }

  bool _hasPending() {
    final Set<Object?> done = <Object?>{
      for (final List<Object?> r in app.concurrentDB().newQuery('SELECT file FROM {{$tableName}}').rows().rows) r[0],
    };
    return migrationsList.items().any((Migration m) => m.reapplyCondition != null || !done.contains(m.file));
  }

  /// Down reverts the last [toRevertCount] applied migrations
  /// (in the order they were applied).
  ///
  /// On success returns list with the reverted migrations file names.
  Future<List<String>> down(int toRevertCount) async {
    await initMigrationsTable();
    final List<String> reverted = <String>[];
    final List<String> names = lastAppliedMigrations(toRevertCount);

    await app.auxRunInTransaction(
      (App txApp) => txApp.runInTransaction((App txApp) async {
        for (final String name in names) {
          for (final Migration m in migrationsList.items()) {
            if (m.file != name) continue;
            // revert limit reached
            if (toRevertCount - reverted.length <= 0) return;
            // ignore empty Down action
            if (m.down != null) {
              try {
                await m.down!(txApp);
              } catch (e) {
                throw AppError('failed to revert migration ${m.file}: $e', e);
              }
            }
            await _saveRevertedMigration(txApp, m.file);
            reverted.add(m.file);
          }
        }
      }),
    );
    return reverted;
  }

  /// RemoveMissingAppliedMigrations removes the db entries of all applied migrations
  /// that are not listed in the runner's migrations list.
  Future<void> removeMissingAppliedMigrations() async {
    await app.nonconcurrentDB().delete(tableName, notIn('file', _names())).execute();
  }

  List<String> _names() => <String>[for (final Migration m in migrationsList.items()) m.file];

  Future<void> initMigrationsTable() async {
    if (_inited) return; // already inited
    await app
        .nonconcurrentDB()
        .newQuery(
          'CREATE TABLE IF NOT EXISTS {{$tableName}} (file VARCHAR(255) PRIMARY KEY NOT NULL, applied INTEGER NOT NULL)',
        )
        .execute();
    _inited = true;
  }

  bool isMigrationApplied(App txApp, String file) =>
      txApp.nonconcurrentDB().exists(tableName, hashExp(<String, Object?>{'file': file}));

  Future<void> _saveAppliedMigration(App txApp, String file) async {
    await txApp.nonconcurrentDB().insert(tableName, <String, Object?>{
      'file': file,
      'applied': DateTime.now().microsecondsSinceEpoch,
    }).execute();
  }

  Future<void> _saveRevertedMigration(App txApp, String file) async {
    await txApp.nonconcurrentDB().delete(tableName, hashExp(<String, Object?>{'file': file})).execute();
  }

  List<String> lastAppliedMigrations(int limit) => <String>[
    for (final List<Object?> r
        in app
            .concurrentDB()
            .select(<String>['file'])
            .from(<String>[tableName])
            .where(not(hashExp(<String, Object?>{'applied': null})))
            .andWhere(inExp('file', _names()))
            // unify microseconds and seconds applied time for backward compatibility
            .orderBy(<String>["substr(applied||'0000000000000000', 0, 17) DESC"])
            .andOrderBy(<String>['file DESC'])
            .limit(limit)
            .rows()
            .rows)
      r[0]! as String,
  ];
}

void _green(String text) => stdout.writeln(green(text));
