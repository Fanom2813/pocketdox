// Ported from: core/record_proxy.go
import 'base.dart';
import 'db_model.dart';
import 'events.dart';
import 'record_model.dart';

/// RecordProxy defines an interface for a Record proxy/project model,
/// aka. custom model struct that acts on behalf the proxied Record to
/// allow for example typed getter/setters for the Record fields.
///
/// To implement the interface it is usually enough to embed the [BaseRecordProxy] struct.
abstract interface class RecordProxy implements Model {
  Record? proxyRecord();
  void setProxyRecord(Record record);
}

/// BaseRecordProxy implements the RecordProxy interface and it is intended
/// to be used as embed to custom user provided Record proxy structs.
class BaseRecordProxy implements RecordProxy, DBExporter, HookTagger, FilesManager {
  BaseRecordProxy([this._record]);

  Record? _record;

  /// The proxied record.
  Record get record => _record!;

  @override
  Record? proxyRecord() => _record;

  @override
  void setProxyRecord(Record record) => _record = record;

  String get id => record.id;
  set id(String v) => record.id = v;

  @override
  String tableName() => record.tableName();
  @override
  Object? pk() => record.pk();
  @override
  Object? lastSavedPK() => record.lastSavedPK();
  @override
  bool isNew() => record.isNew();
  @override
  void markAsNew() => record.markAsNew();
  @override
  void markAsNotNew() => record.markAsNotNew();

  // Go embeds the record, so a proxy also has these interfaces of it.
  @override
  Map<String, Object?> dbExport(App app) => record.dbExport(app);
  @override
  List<String> hookTags() => record.hookTags();
  @override
  String baseFilesPath() => record.baseFilesPath();
}
