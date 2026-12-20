// Ported from: tools/osutils/dir.go
import 'dart:io';

import 'package:path/path.dart' as p;

import '../errors.dart';

/// Moves the [src] dir content, that is not listed in [rootExclude], to the
/// [dest] dir (it will be created if missing).
///
/// [rootExclude] is used to specify a list of src root entries to exclude.
///
/// Note that this method doesn't delete the old src dir.
///
/// It is an alternative to a rename for the cases where we can't rename/delete
/// the src dir (see https://ganigeorgiev.com/pocketbase/discussions/2519).
Future<void> moveDirContent(
  String src,
  String dest, [
  List<String> rootExclude = const <String>[],
]) async {
  final List<String> names = <String>[
    await for (final FileSystemEntity e in Directory(src).list(followLinks: false))
      p.basename(e.path),
  ]..sort();

  // make sure that the dest dir exist
  bool createdDest = false;
  if (await FileSystemEntity.type(dest) == FileSystemEntityType.notFound) {
    await Directory(dest).create();
    createdDest = true;
  }

  final Map<String, String> moved = <String, String>{};

  Future<List<Object>> tryRollback() async {
    final List<Object> errors = <Object>[];
    for (final MapEntry<String, String> e in moved.entries) {
      try {
        await _rename(e.value, e.key);
      } catch (err) {
        errors.add(err);
      }
    }
    // try to delete manually the created dest dir if all moved files were restored
    if (createdDest && errors.isEmpty) {
      try {
        await Directory(dest).delete();
      } catch (err) {
        errors.add(err);
      }
    }
    return errors;
  }

  for (final String name in names) {
    if (rootExclude.contains(name)) continue;
    final String from = p.join(src, name), to = p.join(dest, name);
    try {
      await _rename(from, to);
    } catch (err) {
      final List<Object> errors = await tryRollback();
      if (errors.isEmpty) rethrow;
      throw JoinedException(<Object>[...errors, err]);
    }
    moved[from] = to;
  }
}

/// Dart has one rename per kind of entry.
Future<void> _rename(String from, String to) async {
  switch (await FileSystemEntity.type(from, followLinks: false)) {
    case FileSystemEntityType.directory:
      await Directory(from).rename(to);
    case FileSystemEntityType.link:
      await Link(from).rename(to);
    default:
      await File(from).rename(to);
  }
}
