// Ported from: core/view.go
import '../tools/dbutils/dbutils.dart';
import '../tools/dbx/dbx.dart';
import '../tools/inflector/inflector.dart';
import '../tools/security/security.dart';
import '../tools/tokenizer/tokenizer.dart';
import 'base.dart';
import 'collection_model.dart';
import 'collection_query.dart';
import 'db_table.dart';
import 'db_tx.dart';
import 'errors.dart';
import 'field.dart';
import 'field_bool.dart';
import 'field_json.dart';
import 'field_number.dart';
import 'field_relation.dart';
import 'field_text.dart';
import 'record_model.dart';
import 'record_query.dart';

class DryRunViewResult {
  DryRunViewResult(this.fields, this.sample);

  final FieldsList fields;
  final List<Record> sample;

  Map<String, Object?> toJson() => <String, Object?>{'fields': fields.toJson(), 'sample': sample};
}

extension AppViews on BaseApp {
  /// DeleteView drops the specified view name.
  ///
  /// This method is a no-op if a view with the provided name doesn't exist.
  ///
  /// NB! Be aware that this method is vulnerable to SQL injection and the
  /// "dangerousViewName" argument must come only from trusted input!
  Future<void> deleteView(String dangerousViewName) async {
    await db().newQuery('DROP VIEW IF EXISTS {{$dangerousViewName}}').execute();
  }

  /// SaveView creates (or updates already existing) persistent SQL view.
  ///
  /// NB! Be aware that this method is vulnerable to SQL injection and
  /// its arguments must come only from trusted input!
  Future<void> saveView(String dangerousViewName, String dangerousSelectQuery) =>
      runInTransaction((App txApp) async {
        // delete old view (if exists)
        await txApp.deleteView(dangerousViewName);

        final String query = normalizeViewSelectQuery(dangerousSelectQuery);

        // (re)create the view
        //
        // note: the query is wrapped in a secondary SELECT as a rudimentary
        // measure to discourage multiple inline sql statements execution
        await txApp.db().newQuery('CREATE VIEW {{$dangerousViewName}} AS SELECT * FROM ($query)').execute();

        // fetch the view table info to ensure that the view was created
        // because missing tables or columns won't return an error
        try {
          txApp.tableInfo(dangerousViewName);
        } catch (_) {
          // manually cleanup previously created view in case the func
          // is called in a nested transaction and the error is discarded
          await txApp.deleteView(dangerousViewName);
          rethrow;
        }
      });

  /// CreateViewFields creates a new FieldsList from the provided select query.
  ///
  /// There are some caveats:
  /// - The select query must have an "id" column.
  /// - Wildcard ("*") columns are not supported to avoid accidentally leaking sensitive data.
  ///
  /// NB! Be aware that this method is vulnerable to SQL injection and the
  /// "dangerousSelectQuery" argument must come only from trusted input!
  Future<FieldsList> createViewFields(String dangerousSelectQuery) async {
    final FieldsList result = FieldsList();
    final Map<String, _QueryField> suggested = _parseQueryToFields(this, dangerousSelectQuery);

    // note wrap in a transaction in case the dangerousSelectQuery contains
    // multiple statements allowing us to rollback on any error
    await runInTransaction((App txApp) async {
      bool hasId = false;
      for (final TableInfoRow row in await getQueryTableInfo(txApp, dangerousSelectQuery)) {
        if (row.name == fieldNameId) hasId = true;
        result.add(suggested[row.name]?.field ?? _defaultViewField(row.name));
      }
      if (!hasId) {
        throw const AppError(
          "missing required id column (you can use `(ROW_NUMBER() OVER()) as id` if you don't have one)",
        );
      }
    });
    return result;
  }

  /// DryRunView executes the provided query by creating a temporary view
  /// collection and returning a sample of the resulting query records (if valid).
  ///
  /// The same caveats from createViewFields apply here too.
  ///
  /// NB! Be aware that this method is vulnerable to SQL injection and the
  /// "dangerousSelectQuery" argument must come only from trusted input!
  Future<DryRunViewResult> dryRunView(String dangerousSelectQuery, int sampleSize) async {
    final String query = normalizeViewSelectQuery(dangerousSelectQuery);
    final FieldsList fields = await createViewFields(query);

    final String tempName = 'temp_view_${randomString(5)}';
    final Collection temp = newViewCollection(tempName)..fields = fields;

    // validate generated view fields
    for (final (int i, Field f) in fields.indexed) {
      try {
        await f.validateSettings(this, temp);
      } on Exception catch (e) {
        throw AppError('invalid field "${f.name}" ($i): $e', e);
      }
    }

    // apply the same normalization as in the collection view query
    final String normalized;
    try {
      normalized = await normalizeViewQueryId(this, query);
    } on Exception catch (e) {
      throw AppError('failed to normalize view query id: $e', e);
    }

    final List<Record> records;
    try {
      // note: the query is wrapped in a secondary SELECT as a rudimentary
      // measure to discourage multiple inline sql statements execution
      records = recordQuery(
        temp,
      ).from(<String>['(SELECT * FROM ($normalized)) as $tempName']).limit(sampleSize).records(temp);
    } on Exception catch (e) {
      throw AppError('failed to retrieve query records: $e', e);
    }

    // warn for possible empty or duplicated record ids found in the sample
    // (it is not intended for security and it is here to quickly provide a
    // helpful error message without doing multiple query executions)
    final Set<String> ids = <String>{};
    for (final Record r in records) {
      if (r.id == '') throw const AppError('the query could return records with empty or invalid ids');
      if (!ids.add(r.id)) throw const AppError('the query could return records with non-unique ids');
    }
    return DryRunViewResult(fields, records);
  }

  /// FindRecordByViewFile returns the original Record of the provided view collection file.
  Record findRecordByViewFile(Object? viewCollectionModelOrIdentifier, String fileFieldName, String filename) {
    Collection view = getCollectionByModelOrIdentifier(this, viewCollectionModelOrIdentifier);
    if (!view.isView()) throw const AppError('not a view collection');

    _QueryField find(int level) {
      // check the level depth to prevent infinite circular recursion
      // (the limit is arbitrary and may change in the future)
      if (level > 5) {
        throw const AppError('reached the max recursion level of view collection file field queries');
      }
      for (final _QueryField item in _parseQueryToFields(this, view.viewQuery).values) {
        final Collection? c = item.collection;
        if (c == null || item.original == null || item.field.name != fileFieldName) continue;
        if (c.isView()) {
          view = c;
          fileFieldName = item.original!.name;
          return find(level + 1);
        }
        return item;
      }
      throw const AppError('no query file field found');
    }

    final _QueryField qf = find(1);
    final Field original = qf.original!;
    final String name = columnify(original.name);
    final SelectQuery q = recordQuery(qf.collection).limit(1);
    if (original is MultiValuer && (original as MultiValuer).isMultiple()) {
      q.innerJoin('${jsonEach(name)} as {{_je_file}}', hashExp(<String, Object?>{'_je_file.value': filename}));
    } else {
      q.andWhere(hashExp(<String, Object?>{name: filename}));
    }
    return q.record(qf.collection!);
  }
}

// -------------------------------------------------------------------
// Raw query to schema helpers
// -------------------------------------------------------------------

/// The query without the spaces and semicolons around it.
String trimQuery(String query) => query.trim().replaceAll(RegExp(r'^;+|;+$'), '');

/// loosely normalizes the specified view query and warn against multiple inline statements
/// (the check is not perfect and it is NOT intended as a security measure; it is done primarily to provide a helpful error message)
String normalizeViewSelectQuery(String dangerousSelectQuery) {
  final String query = trimQuery(dangerousSelectQuery);
  final Tokenizer tk = Tokenizer(query)..separators(<String>[';']);
  List<String> parts = const <String>[];
  try {
    parts = tk.scanAll();
  } on Exception {
    // SQLite reports the mistake
  }
  if (parts.length > 1) throw const AppError('multiple statements are not supported');
  return query;
}

class _QueryField {
  _QueryField(this.field, {this.collection, this.original});

  /// field is the final resolved field.
  final Field field;

  /// collection refers to the original field's collection model.
  /// It could be null if the found query field is not from a collection
  final Collection? collection;

  /// original is the original found collection field.
  /// It could be null if the found query field is not from a collection
  final Field? original;
}

Field _defaultViewField(String name) => name == fieldNameId
    ? _defaultViewIdField()
    : (JSONField()
        ..name = name
        ..maxSize = 1); // unused for views

Field _defaultViewIdField() => TextField()
  ..name = fieldNameId
  ..system = true
  ..required = true
  ..primaryKey = true
  ..pattern = defaultLowercaseRecordIdPattern;

final RegExp _castRegex = RegExp(r'^cast\s*\(.*\s+as\s+(\w+)\s*\)$', caseSensitive: false, dotAll: true);

/// The type of a plain SQL expression, when it is clear from its text.
Field? _fieldOfExpression(String expression) {
  // numeric aggregations
  if (expression.startsWith('count(')) return NumberField()..onlyInt = true;
  if (expression.startsWith('total(')) return NumberField();
  // casts
  return switch (_castRegex.firstMatch(expression)?[1]) {
    'real' || 'decimal' || 'numeric' => NumberField(),
    'int' || 'integer' => NumberField()..onlyInt = true,
    'text' => TextField(),
    'boolean' || 'bool' => BoolField(),
    _ => null,
  };
}

Map<String, _QueryField> _parseQueryToFields(App app, String selectQuery) {
  final IdentifiersParser p = IdentifiersParser(selectQuery);
  final Map<String, Collection> collections = _findCollectionsByIdentifiers(app, p.tables);
  final String mainAlias = p.tables.isEmpty ? '' : p.tables.first.alias;

  _QueryField resolve(Identifier col) {
    // pk (always assume text field for now)
    if (col.alias == fieldNameId) return _QueryField(_defaultViewIdField());

    final Field? plain = _fieldOfExpression(col.original.toLowerCase());
    if (plain != null) return _QueryField(plain..name = col.alias);

    final List<String> parts = col.original.split('.');
    final String fieldName = parts.length == 2 ? parts[1] : parts[0];
    final Collection? collection = collections[parts.length == 2 ? parts[0] : mainAlias];

    // fallback to the default field
    if (collection == null) return _QueryField(_defaultViewField(col.alias));

    // find the first field by name (case insensitive)
    final Field? field = collection.fields
        .where((Field f) => f.name.toLowerCase() == fieldName.toLowerCase())
        .firstOrNull;

    // fallback to the default field
    if (field == null) return _QueryField(_defaultViewField(col.alias), collection: collection);

    // convert to relation since it is an id reference
    if (fieldName.toLowerCase() == fieldNameId) {
      return _QueryField(
        RelationField()
          ..name = col.alias
          ..maxSelect = 1
          ..collectionId = collection.id,
        collection: collection,
      );
    }

    final Field clone = fieldFromJson(field.toJson())
      // set new random id to prevent duplications if the same field is aliased multiple times
      ..id = '_clone_${pseudorandomString(4)}'
      ..name = col.alias;
    return _QueryField(clone, original: field, collection: collection);
  }

  final Map<String, _QueryField> result = <String, _QueryField>{};
  for (final Identifier col in p.columns) {
    // note: it should be safe to use the already parsed alias as there
    // is no valid SQL where * column can be aliased to something else
    if (col.alias == '*') {
      throw const AppError(
        'wildcard columns (*) are not supported - manually type the collection field names you want the view query to have',
      );
    }
    result[col.alias] = resolve(col);
  }
  return result;
}

Map<String, Collection> _findCollectionsByIdentifiers(App app, List<Identifier> tables) {
  final List<String> names = <String>[
    for (final Identifier t in tables)
      if (!t.alias.contains('(')) t.original, // skip expressions
  ];
  if (names.isEmpty) return const <String, Collection>{};

  final List<Collection> collections = app
      .collectionQuery()
      .andWhere(inExp('name', names))
      .all()
      .map(Collection.fromRow)
      .toList();
  return <String, Collection>{
    for (final Identifier t in tables)
      for (final Collection c in collections)
        if (c.name == t.original) t.alias: c,
  };
}

Future<List<TableInfoRow>> getQueryTableInfo(App app, String selectQuery) {
  final String tempView = '_temp_${pseudorandomString(6)}';
  return app.runInTransaction((App txApp) async {
    // create a temp view with the provided query
    await txApp.saveView(tempView, selectQuery);
    // extract the generated view table info
    try {
      return txApp.tableInfo(tempView);
    } finally {
      await txApp.deleteView(tempView);
    }
  });
}

// -------------------------------------------------------------------
// Raw query identifiers parser
// -------------------------------------------------------------------

final RegExp _joinReplaceRegex = RegExp(
  r'\s+(full\s+outer\s+join|left\s+outer\s+join|right\s+outer\s+join|full\s+join|cross\s+join|inner\s+join|outer\s+join|left\s+join|right\s+join|join)\s+?',
  caseSensitive: false,
  multiLine: true,
);
final RegExp _discardReplaceRegex = RegExp(
  r'\s+(where|group\s+by|having|order|limit|with)\s+?',
  caseSensitive: false,
  multiLine: true,
);
final RegExp _commentsReplaceRegex = RegExp(r'(\/\*[\s\S]*?\*\/)|(--.+$)', multiLine: true);

typedef Identifier = ({String original, String alias});

class IdentifiersParser {
  IdentifiersParser(String selectQuery) {
    final String str = trimQuery(selectQuery)
        .replaceAll(_commentsReplaceRegex, ' ')
        .replaceAll(_joinReplaceRegex, ' __pb_join__ ')
        .replaceAll(_discardReplaceRegex, ' __pb_discard__ ');

    final Tokenizer tk = Tokenizer(str)
      ..separators(<String>[',', ' ', '\n', '\t'])
      ..keepSeparator(true);

    final StringBuffer selects = StringBuffer();
    final StringBuffer froms = StringBuffer();
    final StringBuffer joins = StringBuffer();
    StringBuffer? active;
    bool skip = false;

    for (String? token = tk.scan(); token != null; token = tk.scan()) {
      final String trimmed = token.trim().toLowerCase();
      switch (trimmed) {
        case 'select':
          skip = false;
          active = selects;
        case 'distinct':
          break; // ignore as it is not important for the identifiers parsing
        case 'from':
          skip = false;
          active = froms;
        case '__pb_join__':
          skip = false;
          // the previous part was also a join
          if (identical(active, joins)) joins.write(',');
          active = joins;
        case '__pb_discard__':
          // skip following tokens
          skip = true;
        default:
          if (trimmed == 'on' && identical(active, joins)) skip = true;
          if (!skip) active?.write(' $token');
      }
    }

    columns = _extract(selects.toString());
    tables = <Identifier>[..._extract(froms.toString()), ..._extract(joins.toString())];
  }

  late final List<Identifier> columns;
  late final List<Identifier> tables;

  static List<Identifier> _extract(String raw) => <Identifier>[
    for (final String part in (Tokenizer(raw)..separators(<String>[','])).scanAll())
      _fromParts((Tokenizer(part)..separators(<String>[' ', '\n', '\t'])).scanAll()),
  ];

  static Identifier _fromParts(List<String> parts) {
    final String original;
    final String alias;
    switch (parts) {
      case [final String a, final String as_, final String b]:
        if (as_.toLowerCase() != 'as') throw AppError('invalid identifier part - expected "as", got $as_');
        original = a;
        alias = b;
      case [final String a, final String b]:
        original = a;
        alias = b;
      case [final String a]:
        original = a;
        alias = a.split('.').last;
      default:
        throw AppError('invalid identifier parts $parts');
    }
    // we trim the single quote even though it is not a valid column quote character
    // because SQLite allows it if the context expects an identifier and not string literal
    // (https://www.sqlite.org/lang_keywords.html)
    return (original: _trim(original, '`"[];'), alias: _trim(alias, '`"[];\''));
  }

  static String _trim(String raw, String chars) => raw
      .split('.')
      .map((String p) {
        int start = 0;
        int end = p.length;
        while (start < end && chars.contains(p[start])) {
          start++;
        }
        while (end > start && chars.contains(p[end - 1])) {
          end--;
        }
        return p.substring(start, end);
      })
      .join('.');
}
