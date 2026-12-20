// Partial port of: plugins/migratecmd/migratecmd.go (missing: the Go migration files)
//
// Package migratecmd adds a new "migrate" command support to a PocketBase instance.
//
// It also comes with automigrations support and templates generation.
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../cmd/command.dart';
import '../../core/base.dart';
import '../../core/collection_model.dart';
import '../../core/collection_query.dart';
import '../../core/errors.dart';
import '../../core/events.dart';
import '../../core/migrations_list.dart';
import '../../core/migrations_runner.dart';
import '../../tools/dbx/dbx.dart';
import '../../tools/inflector/inflector.dart';
import '../../tools/osutils/osutils.dart';
import 'automigrate.dart';
import 'templates.dart';

/// Config defines the config options of the migratecmd plugin.
class MigrateCmdConfig {
  const MigrateCmdConfig({this.dir = '', this.automigrate = false});

  /// Dir specifies the directory with the user defined migrations.
  ///
  /// If not set it fallbacks to a relative "pb_data/../pb_migrations" directory.
  final String dir;

  /// Automigrate specifies whether to enable automigrations.
  final bool automigrate;
}

/// Register registers the migratecmd plugin to the provided app instance.
///
/// The other isolates of a server have no [rootCmd].
void registerMigrateCmd(App app, Command? rootCmd, MigrateCmdConfig config) {
  final String dir = config.dir == '' ? p.normalize(p.join(app.dataDir(), '..', 'pb_migrations')) : config.dir;

  // attach the migrate command
  rootCmd?.addCommand(_createCommand(app, dir));

  // watch for collection changes
  if (config.automigrate) {
    Future<void> onChange(CollectionRequestEvent e) => automigrateOnCollectionChange(app, dir, e);
    app.onCollectionCreateRequest().bindFunc(onChange);
    app.onCollectionUpdateRequest().bindFunc(onChange);
    app.onCollectionDeleteRequest().bindFunc(onChange);
  }
}

Command _createCommand(App app, String dir) => Command(
  use: 'migrate',
  short: 'Executes app DB migration scripts',
  long: '''
Supported arguments are:
- up            - runs all available migrations
- down [number] - reverts the last [number] applied migrations
- create name   - creates new blank migration template file
- collections   - creates new migration file with snapshot of the local collections configuration
- history-sync  - ensures that the _migrations history table doesn't have references to deleted migration files
''',
  run: (Command _, List<String> args) async {
    switch (args.firstOrNull) {
      case 'create':
        await _createFile(dir, jsBlankTemplate(), args.sublist(1));
      case 'collections':
        final List<Collection> collections = <Collection>[
          for (final DbRow row in app.collectionQuery().orderBy(<String>['created ASC']).all()) Collection.fromRow(row),
        ];
        await _createFile(dir, jsSnapshotTemplate(collections), <String>['collections_snapshot', ...args.skip(1)]);
      default:
        // note: system migrations are always applied as part of the bootstrap process
        await MigrationsRunner(
          app,
          MigrationsList()
            ..copy(systemMigrations)
            ..copy(appMigrations),
        ).run(args);
    }
  },
);

Future<void> _createFile(String dir, String template, List<String> args) async {
  if (args.isEmpty) throw const AppError('missing migration file name');

  final String path = p.join(dir, '${DateTime.now().millisecondsSinceEpoch ~/ 1000}_${snakecase(args[0])}.js');
  if (!await yesNoPrompt('Do you really want to create migration "$path"?', false)) {
    stdout.writeln('The command has been cancelled');
    return;
  }

  try {
    // ensure that the migrations dir exist
    await Directory(dir).create(recursive: true);
    // save the migration file
    await File(path).writeAsString(template);
  } on IOException catch (err) {
    throw AppError('failed to save migration file "$path": $err', err);
  }
  stdout.writeln('Successfully created file "$path"');
}
