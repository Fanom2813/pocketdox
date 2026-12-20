// Ported from: plugins/migratecmd/automigrate.go
import 'dart:io';

import 'package:path/path.dart' as p;

import '../../core/base.dart';
import '../../core/collection_model.dart';
import '../../core/collection_query.dart';
import '../../core/db_tx.dart';
import '../../core/errors.dart';
import '../../core/events.dart';
import '../../core/migrations_runner.dart';
import '../../tools/dbx/dbx.dart';
import 'templates.dart';

/// automigrateOnCollectionChange handles the automigration snapshot
/// generation on collection change request event (create/update/delete).
Future<void> automigrateOnCollectionChange(App app, String dir, CollectionRequestEvent e) async {
  final Collection target = e.collection!;
  final Collection? old = target.isNew() ? null : e.app.findCollectionByNameOrId(target.id);

  await e.next();

  Collection? current;
  try {
    current = app.findCollectionByNameOrId(target.id);
  } on NoRowsException {
    // it is deleted
  }

  // for now exclude OAuth2 configs from the migration
  if (old != null && old.isAuth()) old.oauth2.providers = <OAuth2ProviderConfig>[];
  if (current != null && current.isAuth()) current.oauth2.providers = <OAuth2ProviderConfig>[];

  final String? template = jsDiffTemplate(current, old);
  if (template == null) return; // no changes

  final String action = switch ((old, current)) {
    (final Collection old, null) => 'deleted_${_normalizeCollectionName(old.name)}',
    (null, final Collection current) => 'created_${_normalizeCollectionName(current.name)}',
    _ => 'updated_${_normalizeCollectionName(old!.name)}',
  };

  final DateTime now = DateTime.now();
  final String name = '${now.millisecondsSinceEpoch ~/ 1000}_$action.js';

  await app.runInTransaction((App txApp) async {
    // insert the migration entry
    await txApp.db().insert(defaultMigrationsTable, <String, Object?>{
      'file': name,
      // use microseconds for more granular applied time in case
      // multiple collection changes happens at the ~exact time
      'applied': now.microsecondsSinceEpoch,
    }).execute();

    try {
      // ensure that the local migrations dir exist
      await Directory(dir).create(recursive: true);
      await File(p.join(dir, name)).writeAsString(template);
    } on IOException catch (err) {
      throw AppError('failed to save automigrate file: $err', err);
    }
  });
}

/// adds an extra "_" suffix to the name in case the collection ends
/// with "test" to prevent accidentally resulting in "_test.go"/"_test.js" files
String _normalizeCollectionName(String name) => name.toLowerCase().endsWith('test') ? '${name}_' : name;
