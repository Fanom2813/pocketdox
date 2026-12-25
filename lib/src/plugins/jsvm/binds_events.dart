// Ported from: plugins/jsvm/binds.go (hooksBinds, and the events that Go reads with reflection)
// ignore_for_file: always_specify_types
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show DoxRequest, RequestFile;
import 'package:dox_core/http/request/http_request_body.dart';
import 'package:dox_core/server/dox_server.dart';

import 'package:pocketdox/app/services/static_files.service.dart';
import '../../core/base.dart';
import '../../core/db_model.dart';
import '../../core/errors.dart';
import '../../core/events.dart';
import '../../core/field_file.dart';
import '../../core/record_model.dart';
import '../../core/settings_model.dart';
import '../../tools/auth/auth.dart' as auth;
import '../../tools/filesystem/filesystem.dart' as filesystem;
import '../../tools/hook/tagged.dart';
import '../../tools/inflector/inflector.dart';
import '../../tools/mailer/mailer.dart' as mailer;
import '../../tools/router/response.dart';
import '../../tools/router/router.dart';
import '../../tools/search/search.dart' as search;
import '../../tools/subscriptions/subscriptions.dart' as subscriptions;
import '../../tools/types/types.dart';
import 'binds.dart';
import 'binds_os.dart';
import 'host.dart';

/// Binds a function of a script to a hook. The result takes it off again.
typedef HookBinder = void Function() Function(BaseApp app, ScriptHook h);

/// A handler that a script has bound.
typedef ScriptHook = ({String name, JsFunction f, List<String> tags, String id, int priority});

BaseApp _appOf(Event e) => e is AppEvent ? e.app : (e as RequestEvent).app;

HookBinder _hook<T extends Event>(Hook<T> Function(BaseApp app) pick) => (app, h) {
  final Hook<T> hook = pick(app);
  final String id = hook.bind(Handler<T>(id: h.id, func: (T e) => h.f.handle(_appOf(e), e), priority: h.priority));
  return () => hook.unbind([id]);
};

HookBinder _tagged<T extends Event>(TaggedHook<T> Function(BaseApp app, List<String> tags) pick) => (app, h) {
  final TaggedHook<T> hook = pick(app, h.tags);
  final Handler<T> handler = Handler<T>(id: h.id, func: (T e) => h.f.handle(_appOf(e), e), priority: h.priority);
  if (T == RecordEnrichEvent && h.f.canBatch) handler.batch = h.f;
  final String id = hook.bind(handler);
  return () => hook.unbind([id]);
};

/// A hook for the start or the stop, which scripts handle once for all isolates.
HookBinder _once<T extends AppEvent>(Hook<T> Function(BaseApp app) pick, {bool isStart = false}) => (app, h) {
  final Hook<T> hook = pick(app);
  Future<void> run(T e) async {
    if (e.app.isFollowing) return e.next();
    await h.f.handle(e.app, e);
    // (the other isolates start with the settings that the script has changed in memory)
    if (isStart && e.app.isBootstrapped()) e.app.shareSettings();
  }

  final String id = hook.bind(Handler<T>(id: h.id, func: run, priority: h.priority));
  return () => hook.unbind([id]);
};

/// All hooks of the app but onServe, like in Go.
final Map<String, HookBinder> hookBinders = {
  'onBootstrap': _once((app) => app.onBootstrap(), isStart: true),
  'onBootstrapClear': _once((app) => app.onBootstrapClear()),
  'onTerminate': _once((app) => app.onTerminate()),
  'onBackupCreate': _hook((app) => app.onBackupCreate()),
  'onBackupRestore': _hook((app) => app.onBackupRestore()),
  'onModelCreate': _tagged((app, tags) => app.onModelCreate(tags)),
  'onModelCreateExecute': _tagged((app, tags) => app.onModelCreateExecute(tags)),
  'onModelAfterCreateSuccess': _tagged((app, tags) => app.onModelAfterCreateSuccess(tags)),
  'onModelAfterCreateError': _tagged((app, tags) => app.onModelAfterCreateError(tags)),
  'onModelUpdate': _tagged((app, tags) => app.onModelUpdate(tags)),
  'onModelUpdateExecute': _tagged((app, tags) => app.onModelUpdateExecute(tags)),
  'onModelAfterUpdateSuccess': _tagged((app, tags) => app.onModelAfterUpdateSuccess(tags)),
  'onModelAfterUpdateError': _tagged((app, tags) => app.onModelAfterUpdateError(tags)),
  'onModelValidate': _tagged((app, tags) => app.onModelValidate(tags)),
  'onModelDelete': _tagged((app, tags) => app.onModelDelete(tags)),
  'onModelDeleteExecute': _tagged((app, tags) => app.onModelDeleteExecute(tags)),
  'onModelAfterDeleteSuccess': _tagged((app, tags) => app.onModelAfterDeleteSuccess(tags)),
  'onModelAfterDeleteError': _tagged((app, tags) => app.onModelAfterDeleteError(tags)),
  'onRecordEnrich': _tagged((app, tags) => app.onRecordEnrich(tags)),
  'onRecordValidate': _tagged((app, tags) => app.onRecordValidate(tags)),
  'onRecordCreate': _tagged((app, tags) => app.onRecordCreate(tags)),
  'onRecordCreateExecute': _tagged((app, tags) => app.onRecordCreateExecute(tags)),
  'onRecordAfterCreateSuccess': _tagged((app, tags) => app.onRecordAfterCreateSuccess(tags)),
  'onRecordAfterCreateError': _tagged((app, tags) => app.onRecordAfterCreateError(tags)),
  'onRecordUpdate': _tagged((app, tags) => app.onRecordUpdate(tags)),
  'onRecordUpdateExecute': _tagged((app, tags) => app.onRecordUpdateExecute(tags)),
  'onRecordAfterUpdateSuccess': _tagged((app, tags) => app.onRecordAfterUpdateSuccess(tags)),
  'onRecordAfterUpdateError': _tagged((app, tags) => app.onRecordAfterUpdateError(tags)),
  'onRecordDelete': _tagged((app, tags) => app.onRecordDelete(tags)),
  'onRecordDeleteExecute': _tagged((app, tags) => app.onRecordDeleteExecute(tags)),
  'onRecordAfterDeleteSuccess': _tagged((app, tags) => app.onRecordAfterDeleteSuccess(tags)),
  'onRecordAfterDeleteError': _tagged((app, tags) => app.onRecordAfterDeleteError(tags)),
  'onCollectionValidate': _tagged((app, tags) => app.onCollectionValidate(tags)),
  'onCollectionCreate': _tagged((app, tags) => app.onCollectionCreate(tags)),
  'onCollectionCreateExecute': _tagged((app, tags) => app.onCollectionCreateExecute(tags)),
  'onCollectionAfterCreateSuccess': _tagged((app, tags) => app.onCollectionAfterCreateSuccess(tags)),
  'onCollectionAfterCreateError': _tagged((app, tags) => app.onCollectionAfterCreateError(tags)),
  'onCollectionUpdate': _tagged((app, tags) => app.onCollectionUpdate(tags)),
  'onCollectionUpdateExecute': _tagged((app, tags) => app.onCollectionUpdateExecute(tags)),
  'onCollectionAfterUpdateSuccess': _tagged((app, tags) => app.onCollectionAfterUpdateSuccess(tags)),
  'onCollectionAfterUpdateError': _tagged((app, tags) => app.onCollectionAfterUpdateError(tags)),
  'onCollectionDelete': _tagged((app, tags) => app.onCollectionDelete(tags)),
  'onCollectionDeleteExecute': _tagged((app, tags) => app.onCollectionDeleteExecute(tags)),
  'onCollectionAfterDeleteSuccess': _tagged((app, tags) => app.onCollectionAfterDeleteSuccess(tags)),
  'onCollectionAfterDeleteError': _tagged((app, tags) => app.onCollectionAfterDeleteError(tags)),
  'onMailerSend': _hook((app) => app.onMailerSend()),
  'onMailerRecordPasswordResetSend': _tagged((app, tags) => app.onMailerRecordPasswordResetSend(tags)),
  'onMailerRecordVerificationSend': _tagged((app, tags) => app.onMailerRecordVerificationSend(tags)),
  'onMailerRecordEmailChangeSend': _tagged((app, tags) => app.onMailerRecordEmailChangeSend(tags)),
  'onMailerRecordOTPSend': _tagged((app, tags) => app.onMailerRecordOTPSend(tags)),
  'onMailerRecordAuthAlertSend': _tagged((app, tags) => app.onMailerRecordAuthAlertSend(tags)),
  'onRealtimeConnectRequest': _hook((app) => app.onRealtimeConnectRequest()),
  'onRealtimeMessageSend': _hook((app) => app.onRealtimeMessageSend()),
  'onRealtimeSubscribeRequest': _hook((app) => app.onRealtimeSubscribeRequest()),
  'onSettingsListRequest': _hook((app) => app.onSettingsListRequest()),
  'onSettingsUpdateRequest': _hook((app) => app.onSettingsUpdateRequest()),
  // (once for all isolates, see AppSettings.loadSettings)
  'onSettingsReload': (app, h) {
    final String id = app.onSettingsReload().bind(
      Handler<SettingsReloadEvent>(
        id: h.id,
        func: (SettingsReloadEvent e) {
          if (e.scriptsDone) return e.next();
          e.scriptsRan = true;
          return h.f.handle(e.app, e);
        },
        priority: h.priority,
      ),
    );
    return () => app.onSettingsReload().unbind(<String>[id]);
  },
  'onFileDownloadRequest': _tagged((app, tags) => app.onFileDownloadRequest(tags)),
  'onFileTokenRequest': _tagged((app, tags) => app.onFileTokenRequest(tags)),
  'onRecordAuthRequest': _tagged((app, tags) => app.onRecordAuthRequest(tags)),
  'onRecordAuthWithPasswordRequest': _tagged((app, tags) => app.onRecordAuthWithPasswordRequest(tags)),
  'onRecordAuthWithOAuth2Request': _tagged((app, tags) => app.onRecordAuthWithOAuth2Request(tags)),
  'onRecordAuthRefreshRequest': _tagged((app, tags) => app.onRecordAuthRefreshRequest(tags)),
  'onRecordRequestPasswordResetRequest': _tagged((app, tags) => app.onRecordRequestPasswordResetRequest(tags)),
  'onRecordConfirmPasswordResetRequest': _tagged((app, tags) => app.onRecordConfirmPasswordResetRequest(tags)),
  'onRecordRequestVerificationRequest': _tagged((app, tags) => app.onRecordRequestVerificationRequest(tags)),
  'onRecordConfirmVerificationRequest': _tagged((app, tags) => app.onRecordConfirmVerificationRequest(tags)),
  'onRecordRequestEmailChangeRequest': _tagged((app, tags) => app.onRecordRequestEmailChangeRequest(tags)),
  'onRecordConfirmEmailChangeRequest': _tagged((app, tags) => app.onRecordConfirmEmailChangeRequest(tags)),
  'onRecordRequestOTPRequest': _tagged((app, tags) => app.onRecordRequestOTPRequest(tags)),
  'onRecordAuthWithOTPRequest': _tagged((app, tags) => app.onRecordAuthWithOTPRequest(tags)),
  'onRecordsListRequest': _tagged((app, tags) => app.onRecordsListRequest(tags)),
  'onRecordViewRequest': _tagged((app, tags) => app.onRecordViewRequest(tags)),
  'onRecordCreateRequest': _tagged((app, tags) => app.onRecordCreateRequest(tags)),
  'onRecordUpdateRequest': _tagged((app, tags) => app.onRecordUpdateRequest(tags)),
  'onRecordDeleteRequest': _tagged((app, tags) => app.onRecordDeleteRequest(tags)),
  'onCollectionsListRequest': _hook((app) => app.onCollectionsListRequest()),
  'onCollectionViewRequest': _hook((app) => app.onCollectionViewRequest()),
  'onCollectionCreateRequest': _hook((app) => app.onCollectionCreateRequest()),
  'onCollectionUpdateRequest': _hook((app) => app.onCollectionUpdateRequest()),
  'onCollectionDeleteRequest': _hook((app) => app.onCollectionDeleteRequest()),
  'onCollectionsImportRequest': _hook((app) => app.onCollectionsImportRequest()),
  'onBatchRequest': _hook((app) => app.onBatchRequest()),
};

// -------------------------------------------------------------------

typedef _Props<T> = Map<String, (Getter<T>, Setter<T>?)>;

HostType<T> _event<T extends Event>(String name, _Props<T> props, {String parent = 'AppEvent'}) =>
    HostType<T>(name, parent: parent, props: props);

/// A request event. [props] can have the record and the collection of the mixins.
HostType<T> _request<T extends RequestEvent>(String name, _Props<T> props) =>
    _event<T>(name, props, parent: 'RequestEvent');

_Props<T> _record<T extends RecordEventData>() => {
  'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
};
_Props<T> _collection<T extends CollectionEventData>() => {
  'collection': ((e) => e.collection, (e, a) => e.collection = a.opt<Collection>(0)),
};
_Props<T> _type<T extends Event>(String Function(T e) get, void Function(T e, String v) set) => {
  'type': (get, (e, a) => set(e, a.str(0))),
};
Object? _error(Args a) => a[0];

/// The message of an event, which a script can change.
class _EventMessage extends MessageDraft {
  _EventMessage(this._event, this._message) {
    super.name = _message.name;
    super.data = _message.data;
  }

  final RealtimeMessageEvent _event;
  subscriptions.Message _message;

  static final Expando<_EventMessage> _of = Expando<_EventMessage>();

  factory _EventMessage.of(RealtimeMessageEvent e) {
    final _EventMessage? m = _of[e];
    return m != null && identical(m._message, e.message) ? m : _of[e] = _EventMessage(e, e.message);
  }

  @override
  set name(String v) {
    super.name = v;
    _event.message = _message = build();
  }

  @override
  set data(Uint8List v) {
    super.data = v;
    _event.message = _message = build();
  }
}

Duration _duration(Args a) => a.nanoseconds(0);

final List<HostType<Object>> eventTypes = <HostType<Object>>[
  // ---- app events
  _event<TerminateEvent>('TerminateEvent', {'isRestart': ((e) => e.isRestart, (e, a) => e.isRestart = a.boolean(0))}),
  _event<BackupEvent>('BackupEvent', {
    'name': ((e) => e.name, (e, a) => e.name = a.str(0)),
    'exclude': ((e) => e.exclude, (e, a) => e.exclude = a.strings(0)),
  }),
  _event<MailerRecordEvent>('MailerRecordEvent', {
    ..._record(),
    'meta': ((e) => e.meta, (e, a) => e.meta = a.map(0)),
  }, parent: 'MailerEvent'),
  _event<MailerEvent>('MailerEvent', {
    'mailer': ((e) => e.mailer_, (e, a) => e.mailer_ = a.of<mailer.Mailer>(0)),
    'message': ((e) => e.message, (e, a) => e.message = a.of<mailer.Message>(0)),
  }),
  _event<ModelErrorEvent>('ModelErrorEvent', {
    'error': ((e) => e.error, (e, a) => e.error = _error(a)),
  }, parent: 'ModelEvent'),
  _event<ModelEvent>('ModelEvent', {
    'model': ((e) => e.model, (e, a) => e.model = a.opt<Model>(0)),
    ..._type((e) => e.type, (e, v) => e.type = v),
  }),
  _event<RecordErrorEvent>('RecordErrorEvent', {
    'error': ((e) => e.error, (e, a) => e.error = _error(a)),
  }, parent: 'RecordEvent'),
  _event<RecordEvent>('RecordEvent', {..._record(), ..._type((e) => e.type, (e, v) => e.type = v)}),
  _event<CollectionErrorEvent>('CollectionErrorEvent', {
    'error': ((e) => e.error, (e, a) => e.error = _error(a)),
  }, parent: 'CollectionEvent'),
  _event<CollectionEvent>('CollectionEvent', {..._collection(), ..._type((e) => e.type, (e, v) => e.type = v)}),
  _event<RecordEnrichEvent>('RecordEnrichEvent', {
    ..._record(),
    // (scripts rarely read it, so it does not go with every event)
    '~requestInfo': ((e) => e.requestInfo, (e, a) => e.requestInfo = a.of<RequestInfo>(0)),
  }),
  HostType<AppEvent>(
    'AppEvent',
    parent: 'Event',
    props: {'~app': ((e) => e.app, (e, a) => e.app = a.of<BaseApp>(0))},
  ),

  // ---- request events
  _request<SettingsListRequestEvent>('SettingsListRequestEvent', {
    'settings': ((e) => e.settings, (e, a) => e.settings = a.of<Settings>(0)),
  }),
  _request<SettingsUpdateRequestEvent>('SettingsUpdateRequestEvent', {
    'oldSettings': ((e) => e.oldSettings, (e, a) => e.oldSettings = a.of<Settings>(0)),
    'newSettings': ((e) => e.newSettings, (e, a) => e.newSettings = a.of<Settings>(0)),
  }),
  _request<FileTokenRequestEvent>('FileTokenRequestEvent', {
    ..._record(),
    'token': ((e) => e.token, (e, a) => e.token = a.str(0)),
  }),
  _request<FileDownloadRequestEvent>('FileDownloadRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
    'fileField': ((e) => e.fileField, (e, a) => e.fileField = a.opt<FileField>(0)),
    'servedPath': ((e) => e.servedPath, (e, a) => e.servedPath = a.str(0)),
    'servedName': ((e) => e.servedName, (e, a) => e.servedName = a.str(0)),
    'thumbError': ((e) => e.thumbError, (e, a) => e.thumbError = _error(a)),
  }),
  _request<CollectionsListRequestEvent>('CollectionsListRequestEvent', {
    'collections': ((e) => e.collections, (e, a) => e.collections = a.listOf<Collection>(0)),
    'result': ((e) => e.result, (e, a) => e.result = a.opt<search.Result>(0)),
  }),
  _request<CollectionsImportRequestEvent>('CollectionsImportRequestEvent', {
    'collectionsData': (
      (e) => e.collectionsData,
      (e, a) => e.collectionsData = a.listOf<Map<String, Object?>>(0),
    ),
    'deleteMissing': ((e) => e.deleteMissing, (e, a) => e.deleteMissing = a.boolean(0)),
  }),
  _request<CollectionRequestEvent>('CollectionRequestEvent', _collection()),
  _request<RealtimeConnectRequestEvent>('RealtimeConnectRequestEvent', {
    'client': ((e) => e.client, (e, a) => e.client = a.of<subscriptions.Client>(0)),
    'idleTimeout': ((e) => e.idleTimeout, (e, a) => e.idleTimeout = _duration(a)),
    'maxTimeout': ((e) => e.maxTimeout, (e, a) => e.maxTimeout = _duration(a)),
  }),
  _request<RealtimeMessageEvent>('RealtimeMessageEvent', {
    'client': ((e) => e.client, (e, a) => e.client = a.of<subscriptions.Client>(0)),
    'message': (_EventMessage.of, (e, a) => e.message = sentMessage(a[0])),
  }),
  _request<RealtimeSubscribeRequestEvent>('RealtimeSubscribeRequestEvent', {
    'client': ((e) => e.client, (e, a) => e.client = a.of<subscriptions.Client>(0)),
    'subscriptions': ((e) => e.subscriptions, (e, a) => e.subscriptions = a.strings(0)),
  }),
  _request<RecordsListRequestEvent>('RecordsListRequestEvent', {
    ..._collection(),
    'records': ((e) => e.records, (e, a) => e.records = a.listOf<Record>(0)),
    'result': ((e) => e.result, (e, a) => e.result = a.opt<search.Result>(0)),
  }),
  _request<RecordRequestEvent>('RecordRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
  }),
  _request<RecordCreateOTPRequestEvent>('RecordCreateOTPRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
    'password': ((e) => e.password, (e, a) => e.password = a.str(0)),
  }),
  _request<RecordAuthWithOTPRequestEvent>('RecordAuthWithOTPRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
    'otp': ((e) => e.otp, (e, a) => e.otp = a.opt<OTP>(0)),
  }),
  _request<RecordAuthRequestEvent>('RecordAuthRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
    'token': ((e) => e.token, (e, a) => e.token = a.str(0)),
    'meta': ((e) => e.meta, (e, a) => e.meta = a[0]),
    'authMethod': ((e) => e.authMethod, (e, a) => e.authMethod = a.str(0)),
  }),
  _request<RecordAuthWithPasswordRequestEvent>('RecordAuthWithPasswordRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
    'identity': ((e) => e.identity, (e, a) => e.identity = a.str(0)),
    'identityField': ((e) => e.identityField, (e, a) => e.identityField = a.str(0)),
    'password': ((e) => e.password, (e, a) => e.password = a.str(0)),
  }),
  _request<RecordAuthWithOAuth2RequestEvent>('RecordAuthWithOAuth2RequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
    'providerName': ((e) => e.providerName, (e, a) => e.providerName = a.str(0)),
    'providerClient': ((e) => e.providerClient, (e, a) => e.providerClient = a.opt<auth.Provider>(0)),
    'oAuth2User': ((e) => e.oAuth2User, (e, a) => e.oAuth2User = a.opt<auth.AuthUser>(0)),
    'createData': ((e) => e.createData, (e, a) => e.createData = a.map(0)),
    'isNewRecord': ((e) => e.isNewRecord, (e, a) => e.isNewRecord = a.boolean(0)),
  }),
  _request<RecordAuthRefreshRequestEvent>('RecordAuthRefreshRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
  }),
  _request<RecordRequestPasswordResetRequestEvent>('RecordRequestPasswordResetRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
  }),
  _request<RecordConfirmPasswordResetRequestEvent>('RecordConfirmPasswordResetRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
  }),
  _request<RecordRequestVerificationRequestEvent>('RecordRequestVerificationRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
  }),
  _request<RecordConfirmVerificationRequestEvent>('RecordConfirmVerificationRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
  }),
  _request<RecordRequestEmailChangeRequestEvent>('RecordRequestEmailChangeRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
    'newEmail': ((e) => e.newEmail, (e, a) => e.newEmail = a.str(0)),
  }),
  _request<RecordConfirmEmailChangeRequestEvent>('RecordConfirmEmailChangeRequestEvent', {
    ..._collection(),
    'record': ((e) => e.record, (e, a) => e.record = a.opt<Record>(0)),
    'newEmail': ((e) => e.newEmail, (e, a) => e.newEmail = a.str(0)),
  }),
  _request<BatchRequestEvent>('BatchRequestEvent', {
    'batch': ((e) => e.batch, (e, a) => e.batch = a.listOf<InternalRequest>(0)),
  }),
  HostType<InternalRequest>(
    'InternalRequest',
    props: {
      'method': ((r) => r.method, (r, a) => r.method = a.str(0)),
      'url': ((r) => r.url, (r, a) => r.url = a.str(0)),
      'headers': ((r) => r.headers, (r, a) => r.headers = stringMap(a.map(0))),
      'body': ((r) => r.body, (r, a) => r.body = a.map(0)),
    },
  ),
  HostType<RequestEvent>(
    'RequestEvent',
    parent: 'RouterEvent',
    props: {
      '~app': ((e) => e.app, (e, a) => e.app = a.of<BaseApp>(0)),
      'auth': ((e) => e.auth, (e, a) => e.auth = a.opt<Record>(0)),
    },
    pure: {'realIP': (e, a) => e.realIP(), 'hasSuperuserAuth': (e, a) => e.hasSuperuserAuth()},
    methods: {
      'requestInfo': (e, a) {
        final RequestInfo info = e.requestInfo();
        e.state.headers?.forEach((k, v) => info.headers[snakecase(k)] = v);
        return info;
      },
      'fileFS': (e, a) => e.fileFS(a[0] is DirFS ? a.of<DirFS>(0).dir : a.str(0), a.str(1)),
    },
  ),
  HostType<RouterEvent>(
    'RouterEvent',
    parent: 'Event',
    props: {'~request': ((e) => GoRequest.of(e), null), '~response': ((e) => e.response, null)},
    pure: {
      'written': (e, a) => e.written(),
      'status': (e, a) => e.status(),
      'isTLS': (e, a) => e.isTLS(),
      'remoteIP': (e, a) => e.remoteIP(),
      'get': (e, a) => e.get(a.str(0)),
      'getAll': (e, a) => e.getAll(),
      'findUploadedFiles': (e, a) => e.findUploadedFiles(a.str(0)),
      'error': (e, a) => e.error(a.integer(0), a.str(1), a[2]),
      'badRequestError': (e, a) => e.badRequestError(a.str(0), a[1]),
      'notFoundError': (e, a) => e.notFoundError(a.str(0), a[1]),
      'forbiddenError': (e, a) => e.forbiddenError(a.str(0), a[1]),
      'unauthorizedError': (e, a) => e.unauthorizedError(a.str(0), a[1]),
      'tooManyRequestsError': (e, a) => e.tooManyRequestsError(a.str(0), a[1]),
      'internalServerError': (e, a) => e.internalServerError(a.str(0), a[1]),
    },
    keep: {'set': (e, a) => e.set(a.str(0), a[1]), 'setAll': (e, a) => e.setAll(a.map(0))},
    methods: {
      'string': (e, a) => e.string(a.integer(0), a.str(1)),
      'html': (e, a) => e.html(a.integer(0), a.str(1)),
      'json': (e, a) => e.json(a.integer(0), a[1]),
      'jsonBytes': (e, a) {
        // (the picker needs the values)
        if (e.pickedFields != '') {
          e.json(a.integer(0), jsonDecode(utf8.decode(a.bytes(1))));
        } else {
          e.blob(a.integer(0), 'application/json', a.bytes(1));
        }
        return null;
      },
      'xml': (e, a) => e.blob(a.integer(0), 'application/xml; charset=utf-8', utf8.encode(_xml(a[1]))),
      'stream': (e, a) => e.stream(a.integer(0), a.str(1), openReader(a[2])),
      'blob': (e, a) => e.blob(a.integer(0), a.str(1), a.bytes(2)),
      'noContent': (e, a) => e.noContent(a.integer(0)),
      'redirect': (e, a) => e.redirect(a.integer(0), a.str(1)),
      'flush': (e, a) => e.flush(),
      'setCookie': (e, a) => e.response.header().add('Set-Cookie', cookieText(a.of<Cookie>(0))),
      'bindBody': (e, a) => e.bindBody(),
      'bindBodyTo': (e, a) {
        final Object dst = a.of<Object>(0);
        return a.host.typeOf(dst).call(a.host, dst, 'load', Args(a.host, [e.bindBody()]));
      },
    },
  ),
  HostType<Event>(
    'Event',
    props: {'extra': ((e) => e.extra, (e, a) => e.extra = a.map(0))},
    methods: {'next': (e, a) => e.next()},
    json: (e) => const <String, Object?>{},
  ),
  HostType<search.Result>(
    'SearchResult',
    props: {
      'items': ((r) => r.items, (r, a) => r.items = a.items(0)),
      'page': ((r) => r.page, (r, a) => r.page = a.integer(0)),
      'perPage': ((r) => r.perPage, (r, a) => r.perPage = a.integer(0)),
      'totalItems': ((r) => r.totalItems, (r, a) => r.totalItems = a.integer(0)),
      'totalPages': ((r) => r.totalPages, (r, a) => r.totalPages = a.integer(0)),
    },
    json: (r) => r,
  ),

  // ---- net/http
  HostType<GoRequest>(
    'Request',
    props: {
      'method': ((r) => r.raw.method, null),
      'proto': ((r) => 'HTTP/${r.raw.protocolVersion}', null),
      'host': ((r) => r.raw.httpHeaders.value('host') ?? '', null),
      'remoteAddr': ((r) => r.remoteAddr, null),
      'requestURI': ((r) => '${r.raw.httpRequest.uri}', null),
      'contentLength': ((r) => r.raw.httpRequest.contentLength, null),
      'pattern': ((r) => r.event.state.pattern, null),
      'url': ((r) => r.url, null),
      'header': ((r) => r.header, null),
      '~body': ((r) => r.body, (r, a) => r.body = ReaderOf(() => openReader(a[0]))),
      '~form': ((r) => r.form(true), null),
      '~postForm': ((r) => r.form(false), null),
    },
    pure: {
      'pathValue': (r, a) => r.event.pathValue(a.str(0)),
      'formValue': (r, a) => r.form(true)[a.str(0)]?.firstOrNull ?? '',
      'postFormValue': (r, a) => r.form(false)[a.str(0)]?.firstOrNull ?? '',
      'userAgent': (r, a) => r.event.requestHeader('user-agent'),
      'referer': (r, a) => r.event.requestHeader('referer'),
      'protoAtLeast': (r, a) {
        final List<int> v = [for (final String s in r.raw.protocolVersion.split('.')) int.parse(s)];
        return v[0] > a.integer(0) || v[0] == a.integer(0) && (v.elementAtOrNull(1) ?? 0) >= a.integer(1);
      },
      'basicAuth': (r, a) => r.basicAuth(),
      'cookies': (r, a) => r.cookies,
      'cookiesNamed': (r, a) => [for (final Cookie c in r.cookies) if (c.name == a.str(0)) c],
      'cookie': (r, a) =>
          r.cookies.where((c) => c.name == a.str(0)).firstOrNull ??
          (throw const AppError('http: named cookie not present')),
      'formFile': (r, a) {
        for (final MapEntry<String, Object> p in r.raw.requestBody.parts ?? const <MapEntry<String, Object>>[]) {
          if (p.key == a.str(0) && p.value is RequestFile) {
            return [ReaderOf(() => filesystem.MultipartReader(p.value as RequestFile).open()), p.value];
          }
        }
        throw const AppError('http: no such file');
      },
    },
    methods: {
      'setPathValue': (r, a) => r.event.state.pathValues = {...r.event.state.pathValues, a.str(0): a.str(1)},
      // (Dox has read the body already)
      'parseForm': (r, a) => null,
      'parseMultipartForm': (r, a) => null,
      'setBasicAuth': (r, a) =>
          r.header.set('Authorization', 'Basic ${base64Encode(utf8.encode('${a.str(0)}:${a.str(1)}'))}'),
    },
    json: (r) => const <String, Object?>{},
  ),
  HostType<RequestHeader>(
    'RequestHeader',
    pure: {
      'get': (h, a) => h.values(a.str(0)).firstOrNull ?? '',
      'values': (h, a) => h.values(a.str(0)),
      'toMap': (h, a) => h.toMap(),
    },
    methods: {
      'set': (h, a) => h.set(a.str(0), a.str(1)),
      'add': (h, a) => h.set(a.str(0), [...h.values(a.str(0)), a.str(1)].join(', ')),
      'del': (h, a) => h.set(a.str(0), ''),
    },
    json: (h) => h.toMap(),
  ),
  HostType<RequestFile>(
    'FileHeader',
    props: {'filename': ((f) => f.filename, null), 'size': ((f) => f.size, null)},
    methods: {'open': (f, a) => ReaderOf(() => filesystem.MultipartReader(f).open())},
    json: (f) => {'Filename': f.filename, 'Size': f.size},
  ),
  HostType<ResponseHeader>(
    'ResponseHeader',
    pure: {
      'get': (h, a) => h.get(a.str(0)),
      'values': (h, a) => h.values(a.str(0)),
      'toMap': (h, a) => _headerMap(h),
    },
    methods: {
      'set': (h, a) => h.set(a.str(0), a.str(1)),
      'add': (h, a) => h.add(a.str(0), a.str(1)),
      'del': (h, a) => h.del(a.str(0)),
    },
    json: _headerMap,
  ),
  HostType<ResponseWriter>(
    'ResponseWriter',
    pure: {'header': (w, a) => w.header(), 'written': (w, a) => w.written(), 'status': (w, a) => w.status()},
    methods: {
      'write': (w, a) {
        final Uint8List b = a.bytes(0);
        w.write(b);
        return b.length;
      },
      'writeHeader': (w, a) => w.writeHeader(a.integer(0)),
      'flush': (w, a) => w.flush(),
    },
    json: (w) => const <String, Object?>{},
  ),
  HostType<GoUrl>(
    'GoURL',
    props: {
      'scheme': ((u) => u.uri.scheme, null),
      'host': ((u) => u.uri.hasPort ? '${u.uri.host}:${u.uri.port}' : u.uri.host, null),
      'path': (
        (u) => Uri.decodeFull(u.uri.path),
        (u, a) => u.uri = u.uri.replace(path: a.str(0).split('/').map(Uri.encodeComponent).join('/')),
      ),
      'rawPath': ((u) => Uri.encodeFull(Uri.decodeFull(u.uri.path)) == u.uri.path ? '' : u.uri.path, null),
      'rawQuery': ((u) => u.uri.query, (u, a) => u.uri = u.uri.replace(query: a.str(0))),
      'fragment': ((u) => u.uri.fragment, null),
    },
    pure: {
      'queryAll': (u, a) => u.uri.queryParametersAll,
      'hostname': (u, a) => u.uri.host,
      'port': (u, a) => u.uri.hasPort ? '${u.uri.port}' : '',
      'escapedPath': (u, a) => u.uri.path,
      'requestURI': (u, a) => u.uri.hasQuery ? '${u.uri.path}?${u.uri.query}' : u.uri.path,
      'isAbs': (u, a) => u.uri.hasScheme,
    },
    json: (u) => '${u.uri}',
    text: true,
  ),

  // ---- OAuth2
  HostType<auth.AuthUser>(
    'AuthUser',
    props: {
      'id': ((u) => u.id, (u, a) => u.id = a.str(0)),
      'name': ((u) => u.name, (u, a) => u.name = a.str(0)),
      'username': ((u) => u.username, (u, a) => u.username = a.str(0)),
      'email': ((u) => u.email, (u, a) => u.email = a.str(0)),
      'avatarURL': ((u) => u.avatarURL, (u, a) => u.avatarURL = a.str(0)),
      'avatarUrl': ((u) => u.avatarUrl, (u, a) => u.avatarUrl = a.str(0)),
      'accessToken': ((u) => u.accessToken, (u, a) => u.accessToken = a.str(0)),
      'refreshToken': ((u) => u.refreshToken, (u, a) => u.refreshToken = a.str(0)),
      'expiry': ((u) => u.expiry, (u, a) => u.expiry = DateTimeValue.parse(a[0])),
      'rawUser': ((u) => u.rawUser, (u, a) => u.rawUser = a.map(0)),
    },
  ),
  HostType<auth.Token>(
    'Token',
    props: {
      'accessToken': ((t) => t.accessToken, null),
      'refreshToken': ((t) => t.refreshToken, null),
      'expiry': ((t) => t.expiry, null),
    },
    json: (t) => {'access_token': t.accessToken, 'refresh_token': t.refreshToken},
  ),
  HostType<auth.Provider>(
    'Provider',
    pure: {
      'logo': (p, a) => p.logo(),
      'order': (p, a) => p.order(),
      'pkce': (p, a) => p.pkce(),
      'displayName': (p, a) => p.displayName(),
      'scopes': (p, a) => p.scopes(),
      'clientId': (p, a) => p.clientId(),
      'clientSecret': (p, a) => p.clientSecret(),
      'redirectURL': (p, a) => p.redirectURL(),
      'authURL': (p, a) => p.authURL(),
      'tokenURL': (p, a) => p.tokenURL(),
      'userInfoURL': (p, a) => p.userInfoURL(),
      'extra': (p, a) => p.extra(),
      'buildAuthURL': (p, a) => p.buildAuthURL(a.str(0)),
    },
    methods: {
      'setPKCE': (p, a) => p.setPKCE(a.boolean(0)),
      'setDisplayName': (p, a) => p.setDisplayName(a.str(0)),
      'setScopes': (p, a) => p.setScopes(a.strings(0)),
      'setClientId': (p, a) => p.setClientId(a.str(0)),
      'setClientSecret': (p, a) => p.setClientSecret(a.str(0)),
      'setRedirectURL': (p, a) => p.setRedirectURL(a.str(0)),
      'setAuthURL': (p, a) => p.setAuthURL(a.str(0)),
      'setTokenURL': (p, a) => p.setTokenURL(a.str(0)),
      'setUserInfoURL': (p, a) => p.setUserInfoURL(a.str(0)),
      'setExtra': (p, a) => p.setExtra(a.map(0)),
      'fetchToken': (p, a) => p.fetchToken(a.str(0)),
      'fetchAuthUser': (p, a) => p.fetchAuthUser(a.of<auth.Token>(0)),
    },
    json: (p) => const <String, Object?>{},
  ),
];

Map<String, Object?> _headerMap(ResponseHeader h) {
  final Map<String, Object?> m = <String, Object?>{};
  h.forEach((k, v) => m[canonicalHeader(k)] = v);
  return m;
}

/// "content-type" -> "Content-Type", like textproto.CanonicalMIMEHeaderKey.
String canonicalHeader(String name) => name
    .split('-')
    .map((s) => s == '' ? s : '${s[0].toUpperCase()}${s.substring(1).toLowerCase()}')
    .join('-');

/// What encoding/xml of Go writes for the values that a script can have: it knows no maps.
String _xml(Object? v) {
  String tag(String name, Object value) =>
      '<$name>${const HtmlEscape(HtmlEscapeMode.element).convert('$value')}</$name>';
  String write(Object? v) => switch (v) {
    null => '',
    final String s => tag('string', s),
    final bool b => tag('bool', b),
    final int n => tag('int64', n),
    final double n => tag('float64', n),
    final List<Object?> l => l.map(write).join(),
    _ => throw const AppError('xml: unsupported type: map[string]interface {}'),
  };
  return '<?xml version="1.0" encoding="UTF-8"?>\n${write(v)}';
}

// -------------------------------------------------------------------

/// `e.request`: the parts of http.Request that a script can use.
class GoRequest {
  GoRequest._(this.event);

  factory GoRequest.of(RouterEvent e) => _all[e.state] ??= GoRequest._(e);

  static final Expando<GoRequest> _all = Expando<GoRequest>();

  final RouterEvent event;
  DoxRequest get raw => event.request;

  late final RequestHeader header = RequestHeader(this);
  late final GoUrl url = GoUrl(event);
  late ReaderOf body = ReaderOf(_body);

  String get remoteAddr {
    final HttpConnectionInfo? c = raw.httpRequest.connectionInfo;
    if (c == null) return raw.clientIp ?? '';
    final String ip = c.remoteAddress.address;
    return ip.contains(':') ? '[$ip]:${c.remotePort}' : '$ip:${c.remotePort}';
  }

  Uint8List? _bytes;

  /// The body as it came. Dox gives JSON above 1 MiB only parsed, so that one is written again, and it does not
  /// keep the source of a multipart body.
  Stream<List<int>> _body() async* {
    final RequestBody b = raw.requestBody;
    yield _bytes ??= switch (b.kind) {
      BodyKind.none => Uint8List(0),
      BodyKind.multipart => throw const AppError(
        'a multipart body has no text, use e.findUploadedFiles() or e.bindBody()',
      ),
      BodyKind.urlEncoded => utf8.encode(b.text ?? ''),
      BodyKind.other => await HttpBody.readBytes(raw.httpRequest, _maxBody),
      BodyKind.json || BodyKind.invalidJson => Uint8List.fromList(
        DoxServer.adapter.heldBody(raw.httpRequest) ?? utf8.encode(jsonEncode(b.json)),
      ),
    };
  }

  static const int _maxBody = 32 << 20;

  /// The values of a form body, with the query parameters after them if [query].
  Map<String, List<String>> form(bool query) {
    final Map<String, List<String>> out = <String, List<String>>{};
    void add(String k, Iterable<String> v) => (out[k] ??= <String>[]).addAll(v);
    final RequestBody b = raw.requestBody;
    if (b.kind == BodyKind.urlEncoded) Uri(query: b.text).queryParametersAll.forEach(add);
    for (final MapEntry<String, Object> p in b.parts ?? const <MapEntry<String, Object>>[]) {
      if (p.value is String) add(p.key, [p.value as String]);
    }
    if (query) event.uri.queryParametersAll.forEach(add);
    return out;
  }

  List<Object?> basicAuth() {
    final String h = event.requestHeader('authorization');
    if (h.length < 6 || h.substring(0, 6).toLowerCase() != 'basic ') return const ['', '', false];
    try {
      final String s = utf8.decode(base64Decode(h.substring(6).trim()));
      final int i = s.indexOf(':');
      if (i >= 0) return [s.substring(0, i), s.substring(i + 1), true];
    } on FormatException {
      // not valid
    }
    return const ['', '', false];
  }

  late final List<Cookie> cookies = [
    for (final String part in header.values('cookie').join('; ').split(';'))
      if (part.indexOf('=') case final int i when i > 0)
        if (_cookie(part.substring(0, i).trim(), part.substring(i + 1).trim()) case final Cookie c) c,
  ];

  static Cookie? _cookie(String name, String value) {
    if (value.length > 1 && value.startsWith('"') && value.endsWith('"')) value = value.substring(1, value.length - 1);
    try {
      return Cookie(name, value)..httpOnly = false;
    } on FormatException {
      return null;
    }
  }
}

/// `e.request.url`. A change counts for everything that reads the address later, eg. the filter of a list. (The
/// route is already found then, like in Go.)
class GoUrl {
  GoUrl(this._event);

  final RouterEvent _event;

  Uri get uri => _event.uri;
  set uri(Uri v) => _event.state.uri = v;

  @override
  String toString() => '$uri';
}

/// `e.request.header`
class RequestHeader {
  RequestHeader(this._request);

  final GoRequest _request;

  Map<String, String>? get _changed => _request.event.state.headers;

  List<String> values(String name) {
    final String? v = _changed?[name.toLowerCase()];
    if (v != null) return v == '' ? const [] : [v];
    return _request.raw.httpHeaders[name] ?? const [];
  }

  /// An empty [value] removes it.
  void set(String name, String value) =>
      (_request.event.state.headers ??= <String, String>{})[name.toLowerCase()] = value;

  Map<String, Object?> toMap() {
    final Map<String, Object?> m = <String, Object?>{};
    _request.raw.httpHeaders.forEach((k, v) => m[canonicalHeader(k)] = v);
    _changed?.forEach((k, v) => v == '' ? m.remove(canonicalHeader(k)) : m[canonicalHeader(k)] = [v]);
    return m;
  }
}
