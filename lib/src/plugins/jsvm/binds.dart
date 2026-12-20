// Partial port of: plugins/jsvm/binds.go (missing: the completion, help template and flag group methods of cobra.Command)
//
// What scripts can reach: the types of this file and of binds_app.dart, binds_events.dart and binds_os.dart.
// The globals themselves are in js/api.js.
// ignore_for_file: always_specify_types
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show RequestFile;
import 'package:dox_mailer/dox_mailer.dart' as dox;

import 'package:pocketdox/app/http/middleware/auth.middleware.dart' as apis;
import 'package:pocketdox/app/http/middleware/default.middleware.dart' as apis;
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart' as apis;
import 'package:pocketdox/app/http/middleware/gzip.middleware.dart' as apis;
import 'package:pocketdox/app/services/record_auth_response.service.dart' as apis;
import 'package:pocketdox/app/services/record_helpers.service.dart' as apis;
import 'package:pocketdox/app/services/static_files.service.dart' as apis;
import '../../core/base.dart';
import '../../core/db_connect.dart' show executeResult, queryWhenFree;
import '../../core/db_model.dart';
import '../../core/errors.dart';
import '../../core/event_request.dart';
import '../../core/field.dart';
import '../../core/field_autodate.dart';
import '../../core/field_bool.dart';
import '../../core/field_date.dart';
import '../../core/field_editor.dart';
import '../../core/field_email.dart';
import '../../core/field_file.dart';
import '../../core/field_geo_point.dart';
import '../../core/field_json.dart';
import '../../core/field_number.dart';
import '../../core/field_password.dart';
import '../../core/field_relation.dart';
import '../../core/field_select.dart';
import '../../core/field_text.dart';
import '../../core/field_url.dart';
import '../../core/log_model.dart';
import '../../core/record_model.dart';
import '../../core/record_model_superusers.dart';
import '../../core/record_proxy.dart';
import '../../core/record_ref.dart';
import '../../core/record_tokens.dart';
import '../../core/settings_model.dart';
import '../../forms/apple_client_secret_create.dart';
import '../../forms/record_upsert.dart';
import '../../forms/test_email_send.dart';
import '../../forms/test_s3_filesystem.dart';
import '../../mails/record.dart' as mails;
import '../../native/js_engine.dart' show JsException;
import '../../tools/cast.dart';
import '../../tools/timezone.dart';
import '../../tools/dbx/dbx.dart' as dbx;
import '../../tools/filesystem/filesystem.dart' as filesystem;
import '../../tools/mailer/mailer.dart' as mailer;
import '../../tools/router/router.dart';
import '../../tools/security/security.dart' as security;
import '../../tools/subscriptions/subscriptions.dart' as subscriptions;
import '../../tools/template/registry.dart' as template;
import '../../tools/types/types.dart';
import '../../tools/validation/validation.dart' as validation;
import 'binds_app.dart';
import 'binds_events.dart';
import 'binds_os.dart';
import 'go_time_format.dart';
import 'host.dart';

/// All types, the special ones before the general ones.
final List<HostType<Object>> hostTypes = <HostType<Object>>[
  ...eventTypes,
  ...appTypes,
  ...osTypes,
  ..._types,
  // (everything else has its JSON and its text)
  HostType<Object>('Unknown'),
];

/// All functions of the namespaces and constructors.
final Map<String, FutureOr<Object?> Function(Args a)> hostFunctions = {
  ..._core,
  ..._constructors,
  ..._dbx,
  ..._mails,
  ..._security,
  ..._apis,
  ...osFunctions,
};

/// The collection of the queries that `$app.recordQuery()` made, to know what the rows are.
final Expando<Collection> queryCollection = Expando<Collection>();

/// An error that a function of a script returned (and not threw) counts too.
Object? orThrow(Object? result) => result is Exception ? throw result : result;

FutureOr<Object?> callChecked(JsFunction f, List<Object?> args) {
  final FutureOr<Object?> r = f.call(args);
  return r is Future<Object?> ? r.then(orThrow) : orThrow(r);
}

/// For functions that Dart calls in the middle of its work, so their script can not wait.
Object? callNow(JsFunction f, List<Object?> args) {
  final FutureOr<Object?> r = f.call(args);
  if (r is Future<Object?>) {
    unawaited(r.catchError((Object _) => null));
    throw const AppError('this function can not be async or call something that waits');
  }
  return orThrow(r);
}

/// The functions on a query of `$app.findRecordById(...)` and others.
List<QueryFilter> queryFilters(Args a, int from) => <QueryFilter>[
  for (final JsFunction f in a.restOf<JsFunction>(from)) (q) => callNow(f, [q]),
];

List<dbx.Expression?> expressions(Args a, int from) => <dbx.Expression?>[...a.restOf<dbx.Expression>(from)];

/// Reads the value of [key] with [read]. The hash of a new password ("password:hash") is made on another isolate
/// first, where Dart code that can not wait makes it on this one.
FutureOr<Object?> _afterHash(Record r, String key, Object? Function() read) {
  if (!key.endsWith(':hash')) return read();
  final Object? raw = r.getRaw(key.substring(0, key.length - ':hash'.length));
  final FutureOr<void> hashing = raw is PasswordFieldValue ? raw.ensureHash() : null;
  return hashing is Future<void> ? hashing.then((_) => read()) : read();
}

/// The plain values of a record for js/api.js (a script asks for the others when it reads them), so the snapshot is
/// small and quick to read.
Map<String, Object?> recordSnapshot(Record r) {
  final Map<String, Object?> m = <String, Object?>{'id': r.id};
  r.fieldsData().forEach((String k, Object? v) {
    if (v == null || v is String || v is bool || v is int || v is double && v.isFinite || v is List<String>) m[k] = v;
  });
  return m;
}

Field _field(Object? v) => v is Field ? v : fieldFromJson(v);

FieldsList _fieldsList(Object? v) =>
    v is FieldsList
    ? v
    : FieldsList(<Field>[for (final Object? f in v as List<Object?>? ?? const <Object?>[]) _field(f)]);

Map<String, Object?> _withFields(Map<String, Object?> data) =>
    data['fields'] is List<Object?> || data['fields'] is FieldsList
    ? {...data, 'fields': _fieldsList(data['fields']).toJson()}
    : data;

// -------------------------------------------------------------------

HostType<T> _fieldType<T extends Field>(String name, Field Function() sample) => HostType<T>(
  name,
  parent: 'Field',
  doc: (f) => f.toJson()..remove('type'),
  load: (f, data) => f.fromJson(data),
  docKeys: () => sample().toJson().keys.where((k) => k != 'type').toList(),
);

/// What the proxies of the system records (OTP, MFA...) have in common.
HostType<T> _refProxy<T extends RecordRefProxy>(
  String name,
  Map<String, Object? Function(T p, Args a)> pure,
  Map<String, Object? Function(T p, Args a)> methods,
) => HostType<T>(
  name,
  props: {'id': ((p) => p.id, (p, a) => p.id = a.str(0))},
  pure: {
    'proxyRecord': (p, a) => p.proxyRecord(),
    'collectionRef': (p, a) => p.collectionRef(),
    'recordRef': (p, a) => p.recordRef(),
    'created': (p, a) => p.created(),
    'updated': (p, a) => p.updated(),
    'isNew': (p, a) => p.isNew(),
    ...pure,
  },
  methods: {
    'setProxyRecord': (p, a) => p.setProxyRecord(a.of<Record>(0)),
    'setCollectionRef': (p, a) => p.setCollectionRef(a.str(0)),
    'setRecordRef': (p, a) => p.setRecordRef(a.str(0)),
    ...methods,
  },
  json: (p) => p.record.toJson(),
);

Map<String, Method<T>> _model<T extends Model>() => {
  'tableName': (m, a) => m.tableName(),
  'pk': (m, a) => m.pk(),
  'lastSavedPK': (m, a) => m.lastSavedPK(),
  'isNew': (m, a) => m.isNew(),
};

mailer.Address _address(Object? v) => switch (v) {
  final mailer.Address a => a,
  final Map<String, Object?> m => mailer.Address(
    toStringValue(m['address'] ?? m['Address']),
    toStringValue(m['name'] ?? m['Name']),
  ),
  null => const mailer.Address(''),
  _ => mailer.Address(toStringValue(v)),
};
List<mailer.Address> _addresses(Args a) => [for (final Object? v in a.items(0)) _address(v)];
Map<String, Object?> _addressJson(mailer.Address a) => {'name': a.name, 'address': a.address};
Map<String, String> stringMap(Map<String, Object?> m) => {for (final e in m.entries) e.key: toStringValue(e.value)};
Map<String, Stream<List<int>>> _attachments(Args a) => {for (final e in a.map(0).entries) e.key: openReader(e.value)};

void _scanOne(Args a, Object query, dbx.DbRow Function() row, Record Function(Collection c) record) {
  final Object dst = a.of<Object>(0);
  final Object found = switch (dst) {
    Record() => record(queryCollection[query] ?? dst.collection()),
    Collection() => Collection.fromRow(row())..postScan(),
    Log() => Log.fromRow(row()),
    _ => throw AppError('unsupported query destination ${a.host.describeValue(dst)}'),
  };
  a.host.replace(dst, found);
}

List<Object> _scanAll(
  Args a,
  Object query,
  List<dbx.DbRow> Function() rows,
  List<Record> Function(Collection c) records,
) {
  final Object dst = a.of<Object>(0);
  return switch (dst) {
    Record() => records(queryCollection[query] ?? dst.collection()),
    Collection() => [for (final r in rows()) Collection.fromRow(r)..postScan()],
    Log() => [for (final r in rows()) Log.fromRow(r)],
    _ => throw AppError('unsupported query destination ${a.host.describeValue(dst)}'),
  };
}

/// The record of a query whose collection a script forgot (`new Record()`).
final List<HostType<Object>> _types = <HostType<Object>>[
  // ---- models
  HostType<Record>(
    'Record',
    pure: {
      ..._model<Record>(),
      'get': (r, a) => _afterHash(r, a.str(0), () => r.get(a.str(0))),
      'getRaw': (r, a) => r.getRaw(a.str(0)),
      'getString': (r, a) => _afterHash(r, a.str(0), () => r.getString(a.str(0))),
      'getBool': (r, a) => r.getBool(a.str(0)),
      'getInt': (r, a) => r.getInt(a.str(0)),
      'getInt64': (r, a) => r.getInt(a.str(0)),
      'getFloat': (r, a) => r.getFloat(a.str(0)),
      'getDateTime': (r, a) => r.getDateTime(a.str(0)),
      'getGeoPoint': (r, a) => r.getGeoPoint(a.str(0)),
      'getStringSlice': (r, a) => r.getStringSlice(a.str(0)),
      'getUnsavedFiles': (r, a) => r.getUnsavedFiles(a.str(0)),
      'getUploadedFiles': (r, a) => r.getUnsavedFiles(a.str(0)),
      'jsonField': (r, a) => Plain(switch (r.get(a.str(0))) {
        final JsonRaw j => j.decoded,
        final Object? v => v,
      }),
      'collection': (r, a) => r.collection(),
      'expand': (r, a) => r.expand(),
      'expandedOne': (r, a) => r.expandedOne(a.str(0)),
      'expandedAll': (r, a) => r.expandedAll(a.str(0)),
      'fieldsData': (r, a) => r.fieldsData(),
      'customData': (r, a) => r.customData(),
      'publicExport': (r, a) => r.publicExport(),
      'baseFilesPath': (r, a) => r.baseFilesPath(),
      'findFileFieldByFile': (r, a) => r.findFileFieldByFile(a.str(0)),
      'hookTags': (r, a) => r.hookTags(),
      'original': (r, a) => r.original(),
      'fresh': (r, a) => r.fresh(),
      'clone': (r, a) => r.clone(),
      'replaceModifiers': (r, a) => r.replaceModifiers(a.map(0)),
      // auth
      'email': (r, a) => r.email(),
      'emailVisibility': (r, a) => r.emailVisibility(),
      'verified': (r, a) => r.verified(),
      'tokenKey': (r, a) => r.tokenKey(),
      'isSuperuser': (r, a) => r.isSuperuser(),
      'validatePassword': (r, a) => r.validatePassword(a.str(0)),
      'newStaticAuthToken': (r, a) => r.newStaticAuthToken(a.nanoseconds(0)),
      'newAuthToken': (r, a) => r.newAuthToken(),
      'newVerificationToken': (r, a) => r.newVerificationToken(),
      'newPasswordResetToken': (r, a) => r.newPasswordResetToken(),
      'newEmailChangeToken': (r, a) => r.newEmailChangeToken(a.str(0)),
      'newFileToken': (r, a) => r.newFileToken(),
    },
    self: {
      // (set has no result in Go, see js/api.js)
      'set': (r, a) => r..set(a.str(0), a[1]),
      'hide': (r, a) => r.hide(a.restStrings(0)),
      'unhide': (r, a) => r.unhide(a.restStrings(0)),
      'withCustomData': (r, a) => r.withCustomData(a.boolean(0)),
      'ignoreEmailVisibility': (r, a) => r.ignoreEmailVisibility(a.boolean(0)),
      'ignoreUnchangedFields': (r, a) => r.ignoreUnchangedFields(a.boolean(0)),
    },
    methods: {
      'load': (r, a) => r.load(a.map(0)),
      'setRaw': (r, a) => r.setRaw(a.str(0), a[1]),
      'setIfFieldExists': (r, a) => r.setIfFieldExists(a.str(0), a[1]),
      'setExpand': (r, a) => r.setExpand(a.map(0)),
      'mergeExpand': (r, a) => r.mergeExpand(a.map(0)),
      'markAsNew': (r, a) => r.markAsNew(),
      'markAsNotNew': (r, a) => r.markAsNotNew(),
      'setEmail': (r, a) => r.setEmail(a.str(0)),
      'setEmailVisibility': (r, a) => r.setEmailVisibility(a.boolean(0)),
      'setVerified': (r, a) => r.setVerified(a.boolean(0)),
      'setTokenKey': (r, a) => r.setTokenKey(a.str(0)),
      'refreshTokenKey': (r, a) => r.refreshTokenKey(),
      'setPassword': (r, a) => r.setPassword(a.str(0)),
      'setRandomPassword': (r, a) => r.setRandomPassword(),
    },
    json: (r) => r,
  ),
  HostType<Collection>(
    'Collection',
    props: {'~fields': ((c) => Ref(c.fields), (c, a) => c.fields = _fieldsList(a[0]))},
    doc: (c) => {
      ...c.toJson()..remove('fields'),
      if (c.isAuth()) ...c.authOptionsJson(withSecrets: true),
      'created': c.created,
      'updated': c.updated,
    },
    load: (c, data) {
      c.load(_withFields(data));
    },
    docKeys: () => {
      for (final type in const ['base', 'auth', 'view'])
        ...((newCollection(type, 'x')..id = 'x').toJson()..remove('fields')).keys,
      'viewQuery',
    }.toList(),
    pure: {
      ..._model<Collection>(),
      'baseFilesPath': (c, a) => c.baseFilesPath(),
      'isBase': (c, a) => c.isBase(),
      'isAuth': (c, a) => c.isAuth(),
      'isView': (c, a) => c.isView(),
      'getIndex': (c, a) => c.getIndex(a.str(0)),
      'hookTags': (c, a) => c.hookTags(),
    },
    methods: {
      'integrityChecks': (c, a) => c.integrityChecks(a.boolean(0)),
      'addIndex': (c, a) => c.addIndex(a.str(0), a.boolean(1), a.str(2), a.str(3)),
      'removeIndex': (c, a) => c.removeIndex(a.str(0)),
      'updateGeneratedIdIfExists': (c, a) => c.updateGeneratedIdIfExists(a.of<BaseApp>(0)),
      'markAsNew': (c, a) => c.markAsNew(),
      'markAsNotNew': (c, a) => c.markAsNotNew(),
    },
    json: (c) => c.toJson(),
    text: true,
  ),
  HostType<FieldsList>(
    'FieldsList',
    pure: {
      'items': (l, a) => l.toList(),
      'getById': (l, a) => l.getById(a.str(0)),
      'getByName': (l, a) => l.getByName(a.str(0)),
      'fieldNames': (l, a) => l.fieldNames(),
      'asMap': (l, a) => l.asFieldMap(),
      'clone': (l, a) => Ref(l.clone()),
      'marshalJSON': (l, a) => utf8.encode('$l'),
    },
    methods: {
      'setItems': (l, a) {
        final List<Field> items = [for (final Object? f in a.items(0)) if (f != null) _field(f)];
        l
          ..clear()
          ..addAll(items);
        return null;
      },
      'add': (l, a) => l.addAll([for (final Object? f in a.rest(0)) _field(f)]),
      'addAt': (l, a) => l.addAt(a.integer(0), [for (final Object? f in a.rest(1)) _field(f)]),
      'addMarshaledJSON': (l, a) => l.addMarshaledJSON(_jsonText(a, 0)),
      'addMarshaledJSONAt': (l, a) => l.addMarshaledJSONAt(a.integer(0), _jsonText(a, 1)),
      'removeById': (l, a) => l.removeById(a.str(0)),
      'removeByName': (l, a) => l.removeByName(a.str(0)),
    },
    json: (l) => l.toJson(),
    text: true,
  ),
  for (final MapEntry<String, HostType<Object> Function()> e in _fieldTypes.entries) e.value(),
  HostType<Field>(
    'Field',
    pure: {
      'type': (f, a) => f.type(),
      'getId': (f, a) => f.id,
      'getName': (f, a) => f.name,
      'getSystem': (f, a) => f.system,
      'getHidden': (f, a) => f.hidden,
      'columnType': (f, a) => f.columnType(a.of<BaseApp>(0)),
      'prepareValue': (f, a) => f.prepareValue(a.of<Record>(0), a[1]),
      'isMultiple': (f, a) => isMultipleField(f),
    },
    methods: {
      'setId': (f, a) => f.id = a.str(0),
      'setName': (f, a) => f.name = a.str(0),
      'setSystem': (f, a) => f.system = a.boolean(0),
      'setHidden': (f, a) => f.hidden = a.boolean(0),
      'validateValue': (f, a) => f.validateValue(a.of<BaseApp>(1), a.of<Record>(2)),
      'validateSettings': (f, a) => f.validateSettings(a.of<BaseApp>(1), a.of<Collection>(2)),
    },
    json: (f) => f.toJson(),
  ),
  _refProxy<ExternalAuth>(
    'ExternalAuth',
    {'provider': (p, a) => p.provider(), 'providerId': (p, a) => p.providerId()},
    {'setProvider': (p, a) => p.setProvider(a.str(0)), 'setProviderId': (p, a) => p.setProviderId(a.str(0))},
  ),
  _refProxy<MFA>(
    'MFA',
    {'method': (p, a) => p.method(), 'hasExpired': (p, a) => p.hasExpired(a.nanoseconds(0))},
    {'setMethod': (p, a) => p.setMethod(a.str(0))},
  ),
  _refProxy<OTP>(
    'OTP',
    {
      'sentTo': (p, a) => p.sentTo(),
      'hasExpired': (p, a) => p.hasExpired(a.nanoseconds(0)),
      'validatePassword': (p, a) => p.record.validatePassword(a.str(0)),
    },
    {'setSentTo': (p, a) => p.setSentTo(a.str(0)), 'setPassword': (p, a) => p.record.setPassword(a.str(0))},
  ),
  _refProxy<RecordRefProxy>(
    'AuthOrigin',
    {'fingerprint': (p, a) => p.record.getString('fingerprint')},
    {'setFingerprint': (p, a) => p.record.set('fingerprint', a.str(0))},
  ),
  HostType<BaseRecordProxy>(
    'RecordProxy',
    props: {'id': ((p) => p.id, (p, a) => p.id = a.str(0))},
    pure: {'proxyRecord': (p, a) => p.proxyRecord()},
    json: (p) => p.record,
  ),
  HostType<Log>(
    'Log',
    props: {
      'id': ((l) => l.id, null),
      'created': ((l) => l.created, null),
      'data': ((l) => l.data, null),
      'message': ((l) => l.message, null),
      'level': ((l) => l.level, null),
    },
  ),
  HostType<RequestInfo>(
    'RequestInfo',
    props: {
      'context': ((i) => i.context, (i, a) => i.context = a.str(0)),
      'method': ((i) => i.method, (i, a) => i.method = a.str(0)),
      'auth': ((i) => i.auth, (i, a) => i.auth = a.opt<Record>(0)),
      '~query': ((i) => i.query, (i, a) => i.query = stringMap(a.map(0))),
      '~headers': ((i) => i.headers, (i, a) => i.headers = stringMap(a.map(0))),
      '~body': (
        (i) => i.body,
        (i, a) {
          // (the event has the same map)
          final Map<String, Object?> data = a.map(0);
          i.body
            ..clear()
            ..addAll(data);
        },
      ),
    },
    pure: {'hasSuperuserAuth': (i, a) => i.hasSuperuserAuth(), 'clone': (i, a) => i.clone()},
  ),
  HostType<Settings>(
    'Settings',
    doc: (s) => {
      'superuserIPs': s.superuserIPs,
      'smtp': s.smtp.toJson(),
      'backups': s.backups.toJson(),
      's3': s.s3.toJson(),
      'meta': s.meta.toJson(),
      'rateLimits': s.rateLimits.toJson(),
      'trustedProxy': s.trustedProxy.toJson(),
      'batch': s.batch.toJson(),
      'logs': s.logs.toJson(),
    },
    load: (s, data) => s.load(data),
    docKeys: () => Settings().toJson().keys.toList(),
    pure: {..._model<Settings>(), 'clone': (s, a) => s.clone()},
    methods: {'merge': (s, a) => s.merge(a.of<Settings>(0))},
    json: (s) => s.toJson(),
    text: true,
  ),

  // ---- queries
  HostType<dbx.SelectQuery>(
    'SelectQuery',
    self: {
      'select': (q, a) => q.select(a.restStrings(0)),
      'andSelect': (q, a) => q.andSelect(a.restStrings(0)),
      'distinct': (q, a) => q.distinct(a.boolean(0)),
      'selectOption': (q, a) => q.selectOption(a.str(0)),
      'from': (q, a) => q.from(a.restStrings(0)),
      'where': (q, a) => q.where(a.opt<dbx.Expression>(0)),
      'andWhere': (q, a) => q.andWhere(a.opt<dbx.Expression>(0)),
      'orWhere': (q, a) => q.orWhere(a.opt<dbx.Expression>(0)),
      'join': (q, a) => q.join(a.str(0), a.str(1), a.opt<dbx.Expression>(2)),
      'innerJoin': (q, a) => q.innerJoin(a.str(0), a.opt<dbx.Expression>(1)),
      'leftJoin': (q, a) => q.leftJoin(a.str(0), a.opt<dbx.Expression>(1)),
      'rightJoin': (q, a) => q.rightJoin(a.str(0), a.opt<dbx.Expression>(1)),
      'orderBy': (q, a) => q.orderBy(a.restStrings(0)),
      'andOrderBy': (q, a) => q.andOrderBy(a.restStrings(0)),
      'groupBy': (q, a) => q.groupBy(a.restStrings(0)),
      'andGroupBy': (q, a) => q.andGroupBy(a.restStrings(0)),
      'having': (q, a) => q.having(a.opt<dbx.Expression>(0)),
      'andHaving': (q, a) => q.andHaving(a.opt<dbx.Expression>(0)),
      'orHaving': (q, a) => q.orHaving(a.opt<dbx.Expression>(0)),
      'union': (q, a) => q.union(a.of<dbx.Query>(0)),
      'unionAll': (q, a) => q.unionAll(a.of<dbx.Query>(0)),
      'limit': (q, a) => q.limit(a.integer(0)),
      'offset': (q, a) => q.offset(a.integer(0)),
      'bind': (q, a) => q.bind(a.map(0)),
      'andBind': (q, a) => q.andBind(a.map(0)),
      'preFragment': (q, a) => q.preFragment(a.str(0)),
      'postFragment': (q, a) => q.postFragment(a.str(0)),
      'deadline': (q, a) => q.deadline = _deadline(a),
    },
    make: {
      'build|Query': (q, a) => q.toQuery(),
      'clone|SelectQuery': (q, a) {
        final dbx.SelectQuery c = q.clone();
        queryCollection[c] = queryCollection[q];
        return c;
      },
    },
    methods: {
      'rowsOf': (q, a) => q.all(),
      'oneOf': (q, a) => q.one(),
      'rowsRaw': (q, a) => _rows(q.rows()),
      'all': (q, a) => _scanAll(a, q, q.all, q.records),
      'one': (q, a) => _scanOne(a, q, q.one, q.record),
      'row': (q, a) => q.row(),
      'column': (q, a) => q.column<Object?>(),
      'execute': (q, a) => _execute(q.toQuery()),
    },
  ),
  HostType<dbx.Query>(
    'Query',
    self: {
      'bind': (q, a) => q.bind(a.map(0)),
      'deadline': (q, a) => q.deadline = _deadline(a),
    },
    pure: {
      'sql': (q, a) => q.rawSql,
      'params': (q, a) => q.params,
      'logSQL': (q, a) => q.logSql(),
    },
    methods: {
      'execute': (q, a) => _execute(q),
      'rowsOf': (q, a) => _whenFree(q, (q) => q.all()),
      'oneOf': (q, a) => _whenFree(q, (q) => q.one()),
      'rowsRaw': (q, a) => _whenFree(q, (q) => _rows(q.rows())),
      'all': (q, a) => _whenFree(q, (q) => _scanAll(a, q, q.all, (c) => newRecordsFromRows(c, q.rows()))),
      'one': (q, a) => _whenFree(q, (q) => _scanOne(a, q, q.one, (c) {
        final List<Record> r = newRecordsFromRows(c, q.rows());
        return r.isEmpty ? throw const dbx.NoRowsException() : r.first;
      })),
      'row': (q, a) => _whenFree(q, (q) => q.row()),
      'column': (q, a) => _whenFree(q, (q) => q.column<Object?>()),
    },
  ),
  HostType<SqlResult>(
    'SqlResult',
    pure: {
      'rowsAffected': (r, a) => r.rowsAffected,
      'lastInsertId': (r, a) => r.lastInsertId,
    },
  ),
  HostType<dbx.LikeExp>(
    'LikeExp',
    parent: 'Expression',
    self: {'escape': (e, a) => e.escape(a.restStrings(0)), 'match': (e, a) => e.match(a.boolean(0), a.boolean(1))},
  ),
  HostType<dbx.Expression>(
    'Expression',
    pure: {'build': (e, a) => e.build(a[1] is Map<String, Object?> ? a.map(1) : <String, Object?>{})},
  ),

  // ---- errors
  HostType<ApiError>(
    'ApiError',
    props: {
      'status': ((e) => e.status, (e, a) => e.status = a.integer(0)),
      'message': ((e) => e.message, (e, a) => e.message = a.str(0)),
      'data': ((e) => e.data, (e, a) => e.data = a.map(0)),
    },
    pure: {'rawData': (e, a) => e.rawData, 'error': (e, a) => '$e', 'is': (e, a) => identical(e, a[0])},
    text: true,
  ),
  HostType<validation.ValidationError>(
    'ValidationError',
    pure: {
      'code': (e, a) => e.code,
      'message': (e, a) => e.message,
      'params': (e, a) => e.params,
      'error': (e, a) => '$e',
    },
    make: {
      'setCode|ValidationError': (e, a) => e.setCode(a.str(0)),
      'setMessage|ValidationError': (e, a) => e.setMessage(a.str(0)),
      'setParams|ValidationError': (e, a) => e.setParams(a.map(0)),
      'addParam|ValidationError': (e, a) => e.addParam(a.str(0), a[1]),
    },
    text: true,
  ),
  HostType<validation.ValidationErrors>(
    'ValidationErrors',
    pure: {'error': (e, a) => '$e', 'get': (e, a) => e[a.str(0)], 'toMap': (e, a) => e.toMap()},
    text: true,
  ),
  HostType<Exception>('Error', pure: {'error': (e, a) => errorMessage(e)}, json: (e) => const {}, text: true),

  // ---- mail and realtime
  HostType<mailer.Message>(
    'MailerMessage',
    props: {
      'from': ((m) => _addressJson(m.from), (m, a) => m.from = _address(a[0])),
      'to': ((m) => m.to.map(_addressJson).toList(), (m, a) => m.to = _addresses(a)),
      'bcc': ((m) => m.bcc.map(_addressJson).toList(), (m, a) => m.bcc = _addresses(a)),
      'cc': ((m) => m.cc.map(_addressJson).toList(), (m, a) => m.cc = _addresses(a)),
      'subject': ((m) => m.subject, (m, a) => m.subject = a.str(0)),
      'html': ((m) => m.html, (m, a) => m.html = a.str(0)),
      'text': ((m) => m.text, (m, a) => m.text = a.str(0)),
      'headers': ((m) => m.headers, (m, a) => m.headers = stringMap(a.map(0))),
      'attachments': ((m) => m.attachments, (m, a) => m.attachments = _attachments(a)),
      'inlineAttachments': ((m) => m.inlineAttachments, (m, a) => m.inlineAttachments = _attachments(a)),
      'replyTo': ((m) => m.replyTo.map(_addressJson).toList(), (m, a) => m.replyTo = _addresses(a)),
      'tags': ((m) => m.tags, (m, a) => m.tags = a.strings(0)),
      'metadata': ((m) => m.metadata, (m, a) => m.metadata = stringMap(a.map(0))),
    },
  ),
  HostType<mailer.Mailer>('Mailer', methods: {'send': (m, a) => m.send(a.of<mailer.Message>(0))}),
  HostType<MessageDraft>(
    'SubscriptionMessage',
    props: {
      'name': ((m) => m.name, (m, a) => m.name = a.str(0)),
      'data': ((m) => Ref(m.data), (m, a) => m.data = a.bytes(0)),
    },
  ),
  HostType<subscriptions.Message>(
    'SentMessage',
    props: {'name': ((m) => m.name, null), 'data': ((m) => Ref(m.data), null)},
  ),
  HostType<subscriptions.Client>(
    'Client',
    pure: {
      'id': (c, a) => c.id(),
      'subscriptions': (c, a) => {
        for (final e in c.subscriptions(a.restStrings(0)).entries) e.key: Plain(e.value.toJson()).value,
      },
      'hasSubscription': (c, a) => c.hasSubscription(a.str(0)),
      'get': (c, a) => c.get(a.str(0)),
      'isDiscarded': (c, a) => c.isDiscarded(),
    },
    methods: {
      'subscribe': (c, a) => c.subscribe(a.restStrings(0)),
      'unsubscribe': (c, a) => c.unsubscribe(a.restStrings(0)),
      'unset': (c, a) => c.unset(a.str(0)),
      'discard': (c, a) => c.discard(),
      'send': (c, a) => c.send(sentMessage(a[0])),
    },
    keep: {'set': (c, a) => c.set(a.str(0), a[1])},
    json: (c) => {'id': c.id()},
  ),
  HostType<subscriptions.Broker>(
    'Broker',
    pure: {
      'clients': (b, a) => b.clients(),
      'chunkedClients': (b, a) => b.chunkedClients(a.integer(0)),
      'totalClients': (b, a) => b.totalClients(),
      'clientById': (b, a) => b.clientById(a.str(0)),
    },
    methods: {
      'register': (b, a) => b.register(a.of<subscriptions.Client>(0)),
      'unregister': (b, a) => b.unregister(a.str(0)),
    },
  ),

  // ---- others
  HostType<Handler<RequestEvent>>(
    'Middleware',
    props: {
      'id': ((h) => h.id, (h, a) => h.id = a.str(0)),
      'priority': ((h) => h.priority, (h, a) => h.priority = a.integer(0)),
    },
    methods: {'func': (h, a) => h.func(a.of<RequestEvent>(0))},
  ),
  HostType<FutureOr<void> Function(RequestEvent)>('Func', methods: {'call': (f, a) => f(a.of<RequestEvent>(0))}),
  HostType<Function>('Func', methods: {'call': (f, a) => Function.apply(f, a.list)}),
  HostType<Cookie>(
    'Cookie',
    props: {
      'name': ((c) => c.name, (c, a) => c.name = a.str(0)),
      'value': ((c) => c.value, (c, a) => c.value = a.str(0)),
      'path': ((c) => c.path ?? '', (c, a) => c.path = a.str(0)),
      'domain': ((c) => c.domain ?? '', (c, a) => c.domain = a.str(0) == '' ? null : a.str(0)),
      'expires': (
        (c) => c.expires,
        (c, a) => c.expires = switch (a[0]) {
          final DateTime t => t,
          null => null,
          final Object v => DateTimeValue.parse(v).time(),
        },
      ),
      'maxAge': ((c) => c.maxAge ?? 0, (c, a) => c.maxAge = a.integer(0) == 0 ? null : a.integer(0)),
      'secure': ((c) => c.secure, (c, a) => c.secure = a.boolean(0)),
      'httpOnly': ((c) => c.httpOnly, (c, a) => c.httpOnly = a.boolean(0)),
      'sameSite': (
        (c) => switch (c.sameSite) {
          SameSite.lax => 2,
          SameSite.strict => 3,
          SameSite.none => 4,
          _ => 0,
        },
        (c, a) => c.sameSite = switch (a.integer(0)) {
          2 => SameSite.lax,
          3 => SameSite.strict,
          4 => SameSite.none,
          _ => null,
        },
      ),
    },
    pure: {'string': (c, a) => cookieText(c), 'toString': (c, a) => cookieText(c)},
    text: true,
  ),
  HostType<template.Renderer>('Renderer', pure: {'render': (r, a) => r.render(a[0])}),
  HostType<RecordUpsert>(
    'RecordUpsertForm',
    methods: {
      'setApp': (f, a) => f.setApp(a.of<BaseApp>(0)),
      'setRecord': (f, a) => f.setRecord(a.of<Record>(0)),
      'resetAccess': (f, a) => f.resetAccess(),
      'grantManagerAccess': (f, a) => f.grantManagerAccess(),
      'grantSuperuserAccess': (f, a) => f.grantSuperuserAccess(),
      'hasManageAccess': (f, a) => f.hasManageAccess(),
      'load': (f, a) => f.load(a.map(0)),
      'submit': (f, a) => f.submit(),
    },
  ),
  HostType<AppleClientSecretCreate>(
    'AppleClientSecretCreateForm',
    props: {
      'clientId': ((f) => f.clientId, (f, a) => f.clientId = a.str(0)),
      'teamId': ((f) => f.teamId, (f, a) => f.teamId = a.str(0)),
      'keyId': ((f) => f.keyId, (f, a) => f.keyId = a.str(0)),
      'privateKey': ((f) => f.privateKey, (f, a) => f.privateKey = a.str(0)),
      'duration': ((f) => f.duration, (f, a) => f.duration = a.integer(0)),
    },
    methods: {'load': (f, a) => f.load(a.map(0)), 'validate': (f, a) => f.validate(), 'submit': (f, a) => f.submit()},
  ),
  HostType<TestEmailSend>(
    'TestEmailSendForm',
    props: {
      'email': ((f) => f.email, (f, a) => f.email = a.str(0)),
      'template': ((f) => f.template, (f, a) => f.template = a.str(0)),
      'collection': ((f) => f.collection, (f, a) => f.collection = a.str(0)),
    },
    methods: {'load': (f, a) => f.load(a.map(0)), 'validate': (f, a) => f.validate(), 'submit': (f, a) => f.submit()},
  ),
  HostType<TestS3Filesystem>(
    'TestS3FilesystemForm',
    props: {'filesystem': ((f) => f.filesystem_, (f, a) => f.filesystem_ = a.str(0))},
    methods: {'load': (f, a) => f.load(a.map(0)), 'validate': (f, a) => f.validate(), 'submit': (f, a) => f.submit()},
  ),
  HostType<JsException>('Error', pure: {'error': (e, a) => e.message}, text: true),
];

String _jsonText(Args a, int i) => a[i] is String ? a.str(i) : utf8.decode(a.bytes(i));

final Map<String, HostType<Object> Function()> _fieldTypes = {
  'NumberField': () => _fieldType<NumberField>('NumberField', NumberField.new),
  'BoolField': () => _fieldType<BoolField>('BoolField', BoolField.new),
  'TextField': () => _fieldType<TextField>('TextField', TextField.new),
  'URLField': () => _fieldType<URLField>('URLField', URLField.new),
  'EmailField': () => _fieldType<EmailField>('EmailField', EmailField.new),
  'EditorField': () => _fieldType<EditorField>('EditorField', EditorField.new),
  'PasswordField': () => _fieldType<PasswordField>('PasswordField', PasswordField.new),
  'DateField': () => _fieldType<DateField>('DateField', DateField.new),
  'AutodateField': () => _fieldType<AutodateField>('AutodateField', AutodateField.new),
  'JSONField': () => _fieldType<JSONField>('JSONField', JSONField.new),
  'RelationField': () => _fieldType<RelationField>('RelationField', RelationField.new),
  'SelectField': () => _fieldType<SelectField>('SelectField', SelectField.new),
  'FileField': () => _fieldType<FileField>('FileField', FileField.new),
  'GeoPointField': () => _fieldType<GeoPointField>('GeoPointField', GeoPointField.new),
};

/// What `execute()` gives.
class SqlResult {
  SqlResult(this._r);

  final (int, int) _r;
  int get rowsAffected => _r.$1;
  int get lastInsertId => _r.$2;
}

List<Object?> _rows(dbx.QueryRows r) => <Object?>[r.columns, r.rows];

DateTime? _deadline(Args a) => a[0] == null ? null : DateTime.fromMillisecondsSinceEpoch(a.integer(0));

/// Reads the rows of [q] with [read]. One that also writes (eg. INSERT ... RETURNING) waits for its turn first.
FutureOr<Object?> _whenFree(dbx.Query q, Object? Function(dbx.Query q) read) {
  final (String sql, List<Object?> params) = q.build();
  final FutureOr<dbx.QueryRows> r = dbx.withDeadline(q.deadline, () => queryWhenFree(q.executor, sql, params));
  Object? use(dbx.QueryRows rows) => read(dbx.Query(_Fetched(rows), sql));
  return r is Future<dbx.QueryRows> ? r.then(use) : use(r);
}

/// Gives rows that are already there.
class _Fetched implements dbx.DbExecutor {
  _Fetched(this._rows);

  final dbx.QueryRows _rows;

  @override
  dbx.QueryRows query(String sql, List<Object?> params) => _rows;

  @override
  int execute(String sql, List<Object?> params) => throw UnsupportedError('execute');
}

FutureOr<Object?> _execute(dbx.Query q) {
  final (String sql, List<Object?> params) = q.build();
  final FutureOr<(int, int)> r = dbx.withDeadline(q.deadline, () => executeResult(q.executor, sql, params));
  return r is Future<(int, int)> ? r.then(SqlResult.new) : SqlResult(r);
}

/// A message that a script makes: the real one can not change.
class MessageDraft {
  String name = '';
  Uint8List data = Uint8List(0);

  subscriptions.Message build() => subscriptions.Message(name: name, data: data);
}

subscriptions.Message sentMessage(Object? v) => switch (v) {
  final MessageDraft d => d.build(),
  final subscriptions.Message m => m,
  _ => throw const AppError('invalid argument 1: expected a SubscriptionMessage'),
};

/// The Set-Cookie value in the order of Go.
String cookieText(Cookie c) => [
  '${c.name}=${c.value}',
  if (c.path case final String p when p != '') 'Path=$p',
  if (c.domain case final String d when d != '') 'Domain=$d',
  if (c.expires case final DateTime t) 'Expires=${HttpDate.format(t)}',
  if (c.maxAge case final int n) 'Max-Age=${n < 0 ? 0 : n}',
  if (c.httpOnly) 'HttpOnly',
  if (c.secure) 'Secure',
  if (c.sameSite case final SameSite s) 'SameSite=${s.name}',
].join('; ');

// -------------------------------------------------------------------

/// Sets the properties of a new object from the first argument, like structConstructor in Go.
Object _struct(Args a, Object o) {
  a.host.typeOf(o).assign(a.host, o, a.map(0));
  return o;
}

Timezone _zone(String name) {
  try {
    return Timezone.load(name);
  } on Exception {
    return Timezone.utc;
  }
}

/// A date text with the time of [zone], if it has no own one.
int _parseTime(String text, String zone) {
  final DateTimeValue plain = DateTimeValue.parse(text);
  if (zone == '' || plain.isZero() || RegExp(r'(Z|UTC|GMT|[+-]\d\d:?\d\d)\s*$').hasMatch(text.trim())) {
    return plain.time().millisecondsSinceEpoch;
  }
  final Timezone z = _zone(zone);
  final DateTime wall = plain.time();
  // (like time.Date in Go: guess with the offset of the wall time, then correct it)
  DateTime t = wall.subtract(Duration(seconds: z.offsetAt(wall)));
  t = wall.subtract(Duration(seconds: z.offsetAt(t)));
  return t.millisecondsSinceEpoch;
}

DateTime _ms(Args a) => DateTime.fromMillisecondsSinceEpoch(a.integer(0), isUtc: true);

final Map<String, FutureOr<Object?> Function(Args a)> _core = {
  'records': (a) => [for (final Object? id in a.items(0)) recordSnapshot(a.host.objectAt(id! as int) as Record)],
  'sleep': (a) => Future<void>.delayed(Duration(milliseconds: a.integer(0) < 0 ? 0 : a.integer(0))),
  'timer': (a) => a.host.startTimer(a.integer(0), a.integer(1), a.boolean(2), a.of<JsFunction>(3)),
  'clearTimer': (a) => a.host.clearTimer(a.integer(0)),
  'time.parse': (a) => _parseTime(a.str(0), a.str(1)),
  'time.zone': (a) => _zone(a.str(0)).name,
  'time.offset': (a) => [_zone(a.str(1)).offsetAt(_ms(a))],
  'time.format': (a) => goTimeFormat(_ms(a), _zone(a.str(1)), a.str(2)),
  'url.parse': (a) {
    final Uri? base = a.str(1) == '' ? null : Uri.tryParse(a.str(1));
    final Uri? u = Uri.tryParse(a.str(0).trim());
    final Uri? r = u == null || base == null ? u : base.resolveUri(u);
    if (r == null || !r.hasScheme) return null;
    if (r.host == '' && const {'http', 'https', 'ws', 'wss'}.contains(r.scheme)) return null;
    final List<String> user = r.userInfo.split(':');
    return [
      '${r.scheme}:', user.first, user.skip(1).join(':'), r.host, r.hasPort ? '${r.port}' : '',
      r.path == '' && r.host != '' ? '/' : r.path, r.hasQuery && r.query != '' ? '?${r.query}' : '',
      r.hasFragment && r.fragment != '' ? '#${r.fragment}' : '', //
    ];
  },
};

Object _newField(Args a, Field f) => f..fromJson({...a.map(0)}..remove('type'));

final Map<String, FutureOr<Object?> Function(Args a)> _constructors = {
  'new.Record': (a) {
    final Collection? c = a[0] is Collection ? a[0]! as Collection : null;
    final Record r = Record(c ?? newBaseCollection(''));
    if (c != null && a[1] is Map<String, Object?>) r.load(a.map(1));
    return r;
  },
  'new.Collection': (a) => Collection()..load(_withFields(a.map(0))),
  'new.FieldsList': (a) => Ref(_fieldsList(a[0])),
  'new.Field': (a) => _field(a.map(0)),
  for (final String name in _fieldTypes.keys) 'new.$name': (a) => _newField(a, _fieldFactories[name]!()),
  'new.MailerMessage': (a) => _struct(a, mailer.Message()),
  'new.Command': (a) => newCommand(a),
  'new.RequestInfo': (a) => _struct(a, RequestInfo()),
  // ```js
  // new Middleware((e) => {
  //    return e.next()
  // }, 100, "example_middleware")
  // ```
  'new.Middleware': (a) {
    if (a[0] is! JsFunction) throw const AppError('missing or invalid Middleware function');
    return requestHandler(a.of<JsFunction>(0), id: a.str(2), priority: a.integer(1));
  },
  'wsSend': (a) {
    socketSend(a.host.app, a.map(0), a[1]!);
    return null;
  },
  'new.ValidationError': (a) => validation.ValidationError(a.str(0), a.str(1)),
  'new.Cookie': (a) => _struct(a, Cookie('_', '')..httpOnly = false),
  'new.SubscriptionMessage': (a) => _struct(a, MessageDraft()),

  // These bindings are mostly used internally and/or preserved for backward compatibility with earlier versions.
  'new.AppleClientSecretCreateForm': (a) => AppleClientSecretCreate(a.of<BaseApp>(0)),
  'new.RecordUpsertForm': (a) => RecordUpsert(a.of<BaseApp>(0), a.of<Record>(1)),
  'new.TestEmailSendForm': (a) => TestEmailSend(a.of<BaseApp>(0)),
  'new.TestS3FilesystemForm': (a) => TestS3Filesystem(a.of<BaseApp>(0)),

  // api errors
  'new.ApiError': (a) => ApiError(a.integer(0), a.str(1), a[2]),
  'new.NotFoundError': (a) => newNotFoundError(a.str(0), a[1]),
  'new.BadRequestError': (a) => newBadRequestError(a.str(0), a[1]),
  'new.ForbiddenError': (a) => newForbiddenError(a.str(0), a[1]),
  'new.UnauthorizedError': (a) => newUnauthorizedError(a.str(0), a[1]),
  'new.TooManyRequestsError': (a) => newTooManyRequestsError(a.str(0), a[1]),
  'new.InternalServerError': (a) => newInternalServerError(a.str(0), a[1]),
};

final Map<String, Field Function()> _fieldFactories = {
  'NumberField': NumberField.new,
  'BoolField': BoolField.new,
  'TextField': TextField.new,
  'URLField': URLField.new,
  'EmailField': EmailField.new,
  'EditorField': EditorField.new,
  'PasswordField': PasswordField.new,
  'DateField': DateField.new,
  'AutodateField': AutodateField.new,
  'JSONField': JSONField.new,
  'RelationField': RelationField.new,
  'SelectField': SelectField.new,
  'FileField': FileField.new,
  'GeoPointField': GeoPointField.new,
};

/// A handler of a route or middleware: a function of a script, or one of `$apis`.
Handler<RequestEvent> requestHandler(Object? v, {String id = '', int priority = 0}) => switch (v) {
  final Handler<RequestEvent> h => h,
  final JsFunction f => Handler<RequestEvent>(id: id, priority: priority, func: (e) => f.handle(e.app, e)),
  final FutureOr<void> Function(RequestEvent) f => Handler<RequestEvent>(id: id, priority: priority, func: f),
  _ => throw const AppError('unsupported handler type'),
};

/// BindDbx registers $dbx.* namespaced object with dbx database builder related methods.
///
/// See https://pocketbase.io/jsvm/modules/_dbx.html.
final Map<String, FutureOr<Object?> Function(Args a)> _dbx = {
  r'$dbx.exp': (a) => dbx.newExp(a.str(0), a.map(1)),
  r'$dbx.hashExp': (a) => dbx.hashExp(a.map(0)),
  r'$dbx.not': (a) => dbx.not(a.of<dbx.Expression>(0)),
  r'$dbx.and': (a) => dbx.and(expressions(a, 0)),
  r'$dbx.or': (a) => dbx.or(expressions(a, 0)),
  r'$dbx.in': (a) => dbx.inExp(a.str(0), a.rest(1)),
  r'$dbx.notIn': (a) => dbx.notIn(a.str(0), a.rest(1)),
  r'$dbx.like': (a) => dbx.like(a.str(0), a.restStrings(1)),
  r'$dbx.orLike': (a) => dbx.orLike(a.str(0), a.restStrings(1)),
  r'$dbx.notLike': (a) => dbx.notLike(a.str(0), a.restStrings(1)),
  r'$dbx.orNotLike': (a) => dbx.orNotLike(a.str(0), a.restStrings(1)),
  r'$dbx.exists': (a) => dbx.exists(a.of<dbx.Expression>(0)),
  r'$dbx.notExists': (a) => dbx.notExists(a.of<dbx.Expression>(0)),
  r'$dbx.between': (a) => dbx.between(a.str(0), a[1], a[2]),
  r'$dbx.notBetween': (a) => dbx.notBetween(a.str(0), a[1], a[2]),
};

/// BindMails registers $mail.* namespaced object with common mail related helpers.
///
/// See https://pocketbase.io/jsvm/modules/_mails.html.
final Map<String, FutureOr<Object?> Function(Args a)> _mails = {
  r'$mails.sendRecordPasswordReset': (a) => mails.sendRecordPasswordReset(a.of<BaseApp>(0), a.of<Record>(1)),
  r'$mails.sendRecordVerification': (a) => mails.sendRecordVerification(a.of<BaseApp>(0), a.of<Record>(1)),
  r'$mails.sendRecordChangeEmail': (a) => mails.sendRecordChangeEmail(a.of<BaseApp>(0), a.of<Record>(1), a.str(2)),
  r'$mails.sendRecordOTP': (a) => mails.sendRecordOTP(a.of<BaseApp>(0), a.of<Record>(1), a.str(2), a.str(3)),
  r'$mails.sendRecordAuthAlert': (a) => mails.sendRecordAuthAlert(a.of<BaseApp>(0), a.of<Record>(1), a.str(2)),
  r'$mails.transport': (a) => _ScriptMailer(a.str(0), a.map(1)),
};

/// A mailer with a transport of Dox. A script can not close it, so every mail has its own.
class _ScriptMailer extends mailer.HookedMailer {
  _ScriptMailer(this._name, this._options) {
    unawaited(_transport().close()); // (an unknown name or a missing option fails here)
  }

  final String _name;
  final Map<String, Object?> _options;

  @override
  Future<void> deliver(mailer.Message m) async {
    final dox.Transport transport = _transport();
    try {
      await mailer.DoxMailer(transport).deliver(m);
    } finally {
      await transport.close();
    }
  }

  String? _text(String key) => _options[key] == null ? null : toStringValue(_options[key]);

  String _required(String key) => switch (_text(key)) {
    null || '' => throw AppError('the "$_name" mail transport needs the option "$key"'),
    final String v => v,
  };

  dox.Transport _transport() {
    final Uri? endpoint = _name == 'azure' || _text('endpoint') == null ? null : Uri.parse(_text('endpoint')!);
    return switch (_name) {
      'smtp' => dox.SmtpTransport(
        host: _required('host'),
        port: _options['port'] == null ? null : toInt(_options['port']),
        username: _text('username'),
        password: _text('password'),
        encryption: dox.SmtpEncryption.values.byName(_text('encryption') ?? 'starttls'),
        auth: _text('auth') == null ? null : dox.SmtpAuth.values.byName(_text('auth')!),
        localDomain: _text('localDomain') ?? 'localhost',
      ),
      'ses' => dox.SesV2Transport(
        key: _required('key'),
        secret: _required('secret'),
        sessionToken: _text('sessionToken'),
        region: _text('region') ?? 'us-east-1',
        configurationSet: _text('configurationSet'),
        endpoint: endpoint,
      ),
      'resend' => dox.ResendTransport(apiKey: _required('apiKey'), endpoint: endpoint),
      'mailgun' => dox.MailgunTransport(
        apiKey: _required('apiKey'),
        domain: _required('domain'),
        region: dox.MailgunRegion.values.byName(_text('region') ?? 'us'),
        endpoint: endpoint,
      ),
      'postmark' => dox.PostmarkTransport(
        serverToken: _required('serverToken'),
        messageStream: _text('messageStream'),
        endpoint: endpoint,
      ),
      'azure' => dox.AzureTransport(endpoint: _required('endpoint'), accessKey: _required('accessKey')),
      'cloudflare' => dox.CloudflareTransport(
        accountId: _required('accountId'),
        apiToken: _required('apiToken'),
        endpoint: endpoint,
      ),
      _ => throw AppError('unknown mail transport "$_name"'),
    };
  }
}

/// BindSecurity registers $security.* namespaced object with common security related helpers.
///
/// See https://pocketbase.io/jsvm/modules/_security.html.
final Map<String, FutureOr<Object?> Function(Args a)> _security = {
  // crypto
  r'$security.md5': (a) => security.md5(a.str(0)),
  r'$security.sha256': (a) => security.sha256(a.str(0)),
  r'$security.sha512': (a) => security.sha512(a.str(0)),
  r'$security.hs256': (a) => security.hs256(a.str(0), a.str(1)),
  r'$security.hs512': (a) => security.hs512(a.str(0), a.str(1)),
  r'$security.equal': (a) => security.equal(a.str(0), a.str(1)),
  // random
  r'$security.randomString': (a) => security.randomString(a.integer(0)),
  r'$security.randomStringByRegex': (a) =>
      security.randomStringByRegex(a.str(0), [for (final Object? v in a.rest(1)) toInt(v)]),
  r'$security.randomStringWithAlphabet': (a) => security.randomStringWithAlphabet(a.integer(0), a.str(1)),
  r'$security.pseudorandomString': (a) => security.pseudorandomString(a.integer(0)),
  r'$security.pseudorandomStringWithAlphabet': (a) => security.pseudorandomStringWithAlphabet(a.integer(0), a.str(1)),
  // jwt
  r'$security.parseUnverifiedJWT': (a) => security.parseUnverifiedJWT(a.str(0)),
  r'$security.parseJWT': (a) => security.parseJWT(a.str(0), a.str(1)),
  r'$security.createJWT': (a) => security.newJWT(a.map(0), a.str(1), Duration(seconds: a.integer(2))),
  // encryption
  r'$security.encrypt': (a) => security.encrypt(a.bytes(0), a.str(1)),
  r'$security.decrypt': (a) => utf8.decode(security.decrypt(a.str(0), a.str(1)), allowMalformed: true),
};

/// BindApis registers $apis.* namespaced object with reusable Web API
/// handlers, middlewares and other related helpers.
///
/// See https://pocketbase.io/jsvm/modules/_apis.html.
final Map<String, FutureOr<Object?> Function(Args a)> _apis = {
  r'$apis.static': (a) => switch (a[0]) {
    final String dir => apis.static(dir, indexFallback: a.boolean(1)),
    final DirFS fs => apis.static(fs.dir, indexFallback: a.boolean(1)),
    _ => throw const AppError(
      r'$apis.static expects the first argument to be either a plain string path or fs.FS value',
    ),
  },
  // middlewares
  r'$apis.requireGuestOnly': (a) => apis.requireGuestOnly(),
  r'$apis.requireAuth': (a) => apis.requireAuth(a.restStrings(0)),
  r'$apis.requireSuperuserAuth': (a) => apis.requireSuperuserAuth(),
  r'$apis.requireSuperuserOrOwnerAuth': (a) => apis.requireSuperuserOrOwnerAuth(a.str(0)),
  r'$apis.skipSuccessActivityLog': (a) => apis.skipSuccessActivityLog(),
  r'$apis.gzip': (a) => apis.gzip(),
  r'$apis.bodyLimit': (a) => apis.bodyLimit(a.integer(0)),
  // record helpers
  r'$apis.recordAuthResponse': (a) => apis.recordAuthResponse(a.of<RequestEvent>(0), a.of<Record>(1), a.str(2), a[3]),
  r'$apis.enrichRecord': (a) => apis.enrichRecord(a.of<RequestEvent>(0), a.of<Record>(1), a.restStrings(2)),
  r'$apis.enrichRecords': (a) => apis.enrichRecords(a.of<RequestEvent>(0), a.listOf<Record>(1), a.restStrings(2)),
};

/// The `$template` functions of one engine.
Map<String, FutureOr<Object?> Function(Args a)> templateFunctions(template.Registry registry) => {
  r'$template.addFuncs': (a) {
    registry.addFuncs({
      for (final e in a.map(0).entries)
        e.key: switch (e.value) {
          final JsFunction f => _variadic((args) => callNow(f, args)),
          final Function f => f,
          _ => throw AppError('the template function ${e.key} is not a function'),
        },
    });
    return null;
  },
  r'$template.addGlobals': (a) {
    registry.addGlobals(a.map(0));
    return null;
  },
  r'$template.view': (a) => registry.view(a.str(0)),
  r'$template.loadFiles': (a) => registry.loadFiles(a.restStrings(0)),
  r'$template.loadString': (a) => registry.loadString(a.str(0)),
  r'$template.loadFS': (a) => registry.loadFS(a[0] is DirFS ? a.of<DirFS>(0).dir : a.str(0), a.restStrings(1)),
};

const Object _missing = Object();

/// A function that takes up to 8 arguments and gives them as a list.
Function _variadic(Object? Function(List<Object?> args) f) =>
    ([
      Object? a = _missing,
      Object? b = _missing,
      Object? c = _missing,
      Object? d = _missing,
      Object? e = _missing,
      Object? g = _missing,
      Object? h = _missing,
      Object? i = _missing,
    ]) => f([
      for (final Object? v in [a, b, c, d, e, g, h, i])
        if (!identical(v, _missing)) v,
    ]);

/// A file of a multipart form for `$filesystem.fileFromMultipart`.
filesystem.File fileOf(Object? v) => switch (v) {
  final filesystem.File f => f,
  final RequestFile f => filesystem.newFileFromMultipart(f),
  _ => throw const AppError('invalid argument 1: expected a multipart file'),
};
