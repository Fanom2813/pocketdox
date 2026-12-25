// Ported from: core/events.go
import 'dart:async';
import '../tools/auth/auth.dart' as auth;
import '../tools/filesystem/filesystem.dart' as filesystem;
import '../tools/hook/hook.dart';
import '../tools/hook/tagged.dart';
import '../tools/mailer/mailer.dart' as mailer;
import '../tools/search/search.dart' as search;
import '../tools/subscriptions/subscriptions.dart' as broker;
import 'base.dart';
import 'db_model.dart';
import 'event_request.dart';
import 'field_file.dart';
import 'record_model.dart';
import 'record_proxy.dart';
import 'settings_model.dart';

export 'event_request.dart';
export 'event_request_batch.dart';
export 'serve_event.dart';

abstract interface class HookTagger {
  List<String> hookTags();
}

// -------------------------------------------------------------------

mixin ModelEventData implements Tagger {
  Model? model;

  @override
  List<String> tags() => switch (model) {
    null => const <String>[],
    final HookTagger t => t.hookTags(),
    final Model m => <String>[m.tableName()],
  };
}

mixin RecordEventData implements Tagger {
  Record? record;

  @override
  List<String> tags() => record?.hookTags() ?? const <String>[];
}

mixin CollectionEventData implements Tagger {
  Collection? collection;

  @override
  List<String> tags() => collection?.hookTags() ?? const <String>[];
}

// -------------------------------------------------------------------
// App events data
// -------------------------------------------------------------------

/// An event that only knows its app.
abstract class AppEvent extends Event {
  late App app;
}

class BootstrapEvent extends AppEvent {}

class TerminateEvent extends AppEvent {
  bool isRestart = false;
}

class BackupEvent extends AppEvent {
  /// the name of the backup to create/restore.
  String name = '';

  /// list of dir entries to exclude from the backup create/restore.
  List<String> exclude = <String>[];
}

class SettingsReloadEvent extends AppEvent {
  /// Dart only: the scripts of another isolate have already handled this change, and their result is loaded.
  bool scriptsDone = false;

  /// Dart only: whether a script has handled the event in this isolate.
  bool scriptsRan = false;
}

// -------------------------------------------------------------------
// Mailer events data
// -------------------------------------------------------------------

class MailerEvent extends AppEvent {
  late mailer.Mailer mailer_;
  late mailer.Message message;
}

class MailerRecordEvent extends MailerEvent with RecordEventData {
  Map<String, Object?> meta = <String, Object?>{};
}

// -------------------------------------------------------------------
// Filesystem events data
// -------------------------------------------------------------------

class FilesystemNewWriterEvent extends AppEvent {
  FilesystemNewWriterEvent(this.event);

  final filesystem.NewWriterEvent event;
}

class FilesystemDeleteEvent extends AppEvent {
  FilesystemDeleteEvent(this.event);

  final filesystem.DeleteEvent event;
}

// -------------------------------------------------------------------
// Model events data
// -------------------------------------------------------------------

const String modelEventTypeCreate = 'create';
const String modelEventTypeUpdate = 'update';
const String modelEventTypeDelete = 'delete';
const String modelEventTypeValidate = 'validate';

class ModelEvent extends AppEvent with ModelEventData {
  /// Could be any of the modelEventType* constants, like:
  /// - create
  /// - update
  /// - delete
  /// - validate
  String type = '';
}

class ModelErrorEvent extends ModelEvent {
  ModelErrorEvent([this.error]);

  ModelErrorEvent.from(ModelEvent e, this.error) {
    app = e.app;
    type = e.type;
    model = e.model;
  }

  Object? error;
}

// -------------------------------------------------------------------
// Record events data
// -------------------------------------------------------------------

class RecordEvent extends AppEvent with RecordEventData {
  /// Could be any of the modelEventType* constants, see [ModelEvent.type].
  String type = '';
}

class RecordErrorEvent extends RecordEvent {
  Object? error;
}

// @todo enable and make use of the Context field of ModelEvent/RecordEvent/CollectionEvent

/// The record of a model event: the model itself or the record behind a proxy. Null for other models.
Record? recordOfModelEvent(ModelEvent me) => switch (me.model) {
  final Record r => r,
  final RecordProxy p => p.proxyRecord(),
  _ => null,
};

void syncModelEventWithRecordEvent(ModelEvent me, RecordEvent re) {
  me
    ..app = re.app
    ..type = re.type;

  // @todo enable if after profiling doesn't have significant impact
  // skip for now to avoid excessive checks and assume that the
  // Model and the Record fields still points to the same instance
  if (me is ModelErrorEvent && re is RecordErrorEvent) me.error = re.error;
}

void syncRecordEventWithModelEvent(RecordEvent re, ModelEvent me) {
  re
    ..app = me.app
    ..type = me.type;
  if (me is ModelErrorEvent && re is RecordErrorEvent) re.error = me.error;
}

// -------------------------------------------------------------------
// Collection events data
// -------------------------------------------------------------------

class CollectionEvent extends AppEvent with CollectionEventData {
  /// Could be any of the modelEventType* constants, see [ModelEvent.type].
  String type = '';
}

class CollectionErrorEvent extends CollectionEvent {
  Object? error;
}

void syncModelEventWithCollectionEvent(ModelEvent me, CollectionEvent ce) {
  me
    ..app = ce.app
    ..type = ce.type
    ..model = ce.collection;
  if (me is ModelErrorEvent && ce is CollectionErrorEvent) me.error = ce.error;
}

void syncCollectionEventWithModelEvent(CollectionEvent ce, ModelEvent me) {
  ce
    ..app = me.app
    ..type = me.type;
  final Model? m = me.model;
  if (m is Collection) ce.collection = m;
  if (me is ModelErrorEvent && ce is CollectionErrorEvent) ce.error = me.error;
}

// -------------------------------------------------------------------
// Record enrich
// -------------------------------------------------------------------

class RecordEnrichEvent extends AppEvent with RecordEventData {
  late RequestInfo requestInfo;
}

/// Dart only: runs the enrich hooks of a whole list in one call. A `Handler.batch` of the hook has one.
abstract interface class EnrichBatcher {
  /// The most handlers of one call.
  static const int maxHandlers = 10;

  /// Does the same as the `trigger` of each event, one in the other, and then [last]. The [handlers] are the
  /// `Handler.batch` of this batcher, and all [records] are of one collection.
  FutureOr<void> enrich(
    App app,
    RequestInfo info,
    List<Record> records,
    List<Object> handlers,
    FutureOr<void> Function() last,
  );
}

/// A `Handler.batch` of an enrich hook.
abstract interface class EnrichBatchHandler {
  EnrichBatcher get batcher;
}

// -------------------------------------------------------------------
// Request events data (Settings, File, Collection, Realtime, Record CRUD and Auth)
// -------------------------------------------------------------------

class SettingsListRequestEvent extends RequestEvent {
  SettingsListRequestEvent(super.e) : super.of();

  late Settings settings;
}

class SettingsUpdateRequestEvent extends RequestEvent {
  SettingsUpdateRequestEvent(super.e) : super.of();

  late Settings oldSettings;
  late Settings newSettings;
}

class FileTokenRequestEvent extends RequestEvent with RecordEventData {
  FileTokenRequestEvent(super.e) : super.of();

  String token = '';
}

class FileDownloadRequestEvent extends RequestEvent with CollectionEventData {
  FileDownloadRequestEvent(super.e) : super.of();

  Record? record;
  FileField? fileField;
  String servedPath = '';
  String servedName = '';
  Object? thumbError;
}

class CollectionsListRequestEvent extends RequestEvent {
  CollectionsListRequestEvent(super.e) : super.of();

  List<Collection> collections = <Collection>[];
  search.Result? result;
}

class CollectionsImportRequestEvent extends RequestEvent {
  CollectionsImportRequestEvent(super.e) : super.of();

  List<Map<String, Object?>> collectionsData = <Map<String, Object?>>[];
  bool deleteMissing = false;
}

class CollectionRequestEvent extends RequestEvent with CollectionEventData {
  CollectionRequestEvent(super.e) : super.of();
}

class RealtimeConnectRequestEvent extends RequestEvent {
  RealtimeConnectRequestEvent(super.e) : super.of();

  late broker.Client client;
  Duration idleTimeout = Duration.zero;
  Duration maxTimeout = Duration.zero;
}

class RealtimeMessageEvent extends RequestEvent {
  RealtimeMessageEvent(super.e) : super.of();

  late broker.Client client;
  late broker.Message message;
}

class RealtimeSubscribeRequestEvent extends RequestEvent {
  RealtimeSubscribeRequestEvent(super.e) : super.of();

  late broker.Client client;
  List<String> subscriptions = <String>[];
}

class RecordsListRequestEvent extends RequestEvent with CollectionEventData {
  RecordsListRequestEvent(super.e) : super.of();

  List<Record> records = <Record>[];
  search.Result? result;
}

class RecordRequestEvent extends RequestEvent with CollectionEventData {
  RecordRequestEvent(super.e) : super.of();

  Record? record;
}

class RecordCreateOTPRequestEvent extends RequestEvent with CollectionEventData {
  RecordCreateOTPRequestEvent(super.e) : super.of();

  Record? record;
  String password = '';
}

class RecordAuthWithOTPRequestEvent extends RequestEvent with CollectionEventData {
  RecordAuthWithOTPRequestEvent(super.e) : super.of();

  Record? record;
  OTP? otp;
}

class RecordAuthRequestEvent extends RequestEvent with CollectionEventData {
  RecordAuthRequestEvent(super.e) : super.of();

  Record? record;
  String token = '';
  Object? meta;
  String authMethod = '';
}

class RecordAuthWithPasswordRequestEvent extends RequestEvent with CollectionEventData {
  RecordAuthWithPasswordRequestEvent(super.e) : super.of();

  Record? record;
  String identity = '';
  String identityField = '';
  String password = '';
}

class RecordAuthWithOAuth2RequestEvent extends RequestEvent with CollectionEventData {
  RecordAuthWithOAuth2RequestEvent(super.e) : super.of();

  String providerName = '';
  auth.Provider? providerClient;
  Record? record;
  auth.AuthUser? oAuth2User;
  Map<String, Object?> createData = <String, Object?>{};
  bool isNewRecord = false;
}

class RecordAuthRefreshRequestEvent extends RequestEvent with CollectionEventData {
  RecordAuthRefreshRequestEvent(super.e) : super.of();

  Record? record;
}

class RecordRequestPasswordResetRequestEvent extends RequestEvent with CollectionEventData {
  RecordRequestPasswordResetRequestEvent(super.e) : super.of();

  Record? record;
}

class RecordConfirmPasswordResetRequestEvent extends RequestEvent with CollectionEventData {
  RecordConfirmPasswordResetRequestEvent(super.e) : super.of();

  Record? record;
}

class RecordRequestVerificationRequestEvent extends RequestEvent with CollectionEventData {
  RecordRequestVerificationRequestEvent(super.e) : super.of();

  Record? record;
}

class RecordConfirmVerificationRequestEvent extends RequestEvent with CollectionEventData {
  RecordConfirmVerificationRequestEvent(super.e) : super.of();

  Record? record;
}

class RecordRequestEmailChangeRequestEvent extends RequestEvent with CollectionEventData {
  RecordRequestEmailChangeRequestEvent(super.e) : super.of();

  Record? record;
  String newEmail = '';
}

class RecordConfirmEmailChangeRequestEvent extends RequestEvent with CollectionEventData {
  RecordConfirmEmailChangeRequestEvent(super.e) : super.of();

  Record? record;
  String newEmail = '';
}
