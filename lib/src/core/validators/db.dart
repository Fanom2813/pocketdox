// Ported from: core/validators/db.go

import '../../tools/dbx/dbx.dart' as dbx;
import '../../tools/validation/errors.dart';
import '../../tools/validation/rules.dart' show RuleFunc;

/// Checks whether a field string id already exists in the specified table.
RuleFunc uniqueId(dbx.Builder db, String tableName) => (Object? value) {
  if (value is! String || value.isEmpty) return; // nothing to check
  bool exists;
  try {
    exists = db
        .select(<String>['id'])
        .from(<String>[tableName])
        .where(dbx.hashExp(<String, Object?>{'id': value}))
        .limit(1)
        .rows()
        .isNotEmpty;
  } on Exception {
    exists = true;
  }
  if (exists) {
    throw const ValidationError(
      'validation_invalid_or_existing_id',
      'The model id is invalid or already exists.',
    );
  }
};

/// Attempts to convert a "unique constraint failed" error into
/// [ValidationErrors].
///
/// The provided [err] is returned as it is without changes if it is null,
/// already [ValidationErrors], or not a "unique constraint failed" error.
Object? normalizeUniqueIndexError(
  Object? err,
  String tableOrAlias,
  List<String> fieldNames,
) {
  if (err == null || err is ValidationErrors) return err;
  String msg = err.toString().toLowerCase();
  if (!msg.contains('unique constraint failed')) return err;

  // note: extra space to unify multi-columns lookup
  msg = '${msg.trim().replaceAll(',', ' ')} ';
  final ValidationErrors normalized = ValidationErrors();
  for (final String name in fieldNames) {
    // note: extra spaces to exclude table name with suffix matching the current
    // one OR other fields starting with the current field name
    if (msg.contains(' $tableOrAlias.$name '.toLowerCase())) {
      normalized[name] = const ValidationError(
        'validation_not_unique',
        'Value must be unique',
      );
    }
  }
  return normalized.isEmpty ? err : normalized;
}
