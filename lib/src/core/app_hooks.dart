// Partial port of: core/base.go (missing: see base.dart)
//
// The hooks of an app. Internal code triggers the plain hook (`hooks.onRecordCreate`), app code binds
// through the methods of [AppHooks], with optional collection or table tags.
import '../tools/hook/hook.dart';
import '../tools/hook/tagged.dart';
import 'events.dart';

class HookSet {
  final Hook<BootstrapEvent> onBootstrap = Hook<BootstrapEvent>();
  final Hook<BootstrapEvent> onBootstrapClear = Hook<BootstrapEvent>();
  final Hook<ServeEvent> onServe = Hook<ServeEvent>();
  final Hook<TerminateEvent> onTerminate = Hook<TerminateEvent>();
  final Hook<BackupEvent> onBackupCreate = Hook<BackupEvent>();
  final Hook<BackupEvent> onBackupRestore = Hook<BackupEvent>();
  final Hook<ModelEvent> onModelCreate = Hook<ModelEvent>();
  final Hook<ModelEvent> onModelCreateExecute = Hook<ModelEvent>();
  final Hook<ModelEvent> onModelAfterCreateSuccess = Hook<ModelEvent>();
  final Hook<ModelErrorEvent> onModelAfterCreateError = Hook<ModelErrorEvent>();
  final Hook<ModelEvent> onModelUpdate = Hook<ModelEvent>();
  final Hook<ModelEvent> onModelUpdateExecute = Hook<ModelEvent>();
  final Hook<ModelEvent> onModelAfterUpdateSuccess = Hook<ModelEvent>();
  final Hook<ModelErrorEvent> onModelAfterUpdateError = Hook<ModelErrorEvent>();
  final Hook<ModelEvent> onModelValidate = Hook<ModelEvent>();
  final Hook<ModelEvent> onModelDelete = Hook<ModelEvent>();
  final Hook<ModelEvent> onModelDeleteExecute = Hook<ModelEvent>();
  final Hook<ModelEvent> onModelAfterDeleteSuccess = Hook<ModelEvent>();
  final Hook<ModelErrorEvent> onModelAfterDeleteError = Hook<ModelErrorEvent>();
  final Hook<RecordEnrichEvent> onRecordEnrich = Hook<RecordEnrichEvent>();
  final Hook<RecordEvent> onRecordValidate = Hook<RecordEvent>();
  final Hook<RecordEvent> onRecordCreate = Hook<RecordEvent>();
  final Hook<RecordEvent> onRecordCreateExecute = Hook<RecordEvent>();
  final Hook<RecordEvent> onRecordAfterCreateSuccess = Hook<RecordEvent>();
  final Hook<RecordErrorEvent> onRecordAfterCreateError = Hook<RecordErrorEvent>();
  final Hook<RecordEvent> onRecordUpdate = Hook<RecordEvent>();
  final Hook<RecordEvent> onRecordUpdateExecute = Hook<RecordEvent>();
  final Hook<RecordEvent> onRecordAfterUpdateSuccess = Hook<RecordEvent>();
  final Hook<RecordErrorEvent> onRecordAfterUpdateError = Hook<RecordErrorEvent>();
  final Hook<RecordEvent> onRecordDelete = Hook<RecordEvent>();
  final Hook<RecordEvent> onRecordDeleteExecute = Hook<RecordEvent>();
  final Hook<RecordEvent> onRecordAfterDeleteSuccess = Hook<RecordEvent>();
  final Hook<RecordErrorEvent> onRecordAfterDeleteError = Hook<RecordErrorEvent>();
  final Hook<CollectionEvent> onCollectionValidate = Hook<CollectionEvent>();
  final Hook<CollectionEvent> onCollectionCreate = Hook<CollectionEvent>();
  final Hook<CollectionEvent> onCollectionCreateExecute = Hook<CollectionEvent>();
  final Hook<CollectionEvent> onCollectionAfterCreateSuccess = Hook<CollectionEvent>();
  final Hook<CollectionErrorEvent> onCollectionAfterCreateError = Hook<CollectionErrorEvent>();
  final Hook<CollectionEvent> onCollectionUpdate = Hook<CollectionEvent>();
  final Hook<CollectionEvent> onCollectionUpdateExecute = Hook<CollectionEvent>();
  final Hook<CollectionEvent> onCollectionAfterUpdateSuccess = Hook<CollectionEvent>();
  final Hook<CollectionErrorEvent> onCollectionAfterUpdateError = Hook<CollectionErrorEvent>();
  final Hook<CollectionEvent> onCollectionDelete = Hook<CollectionEvent>();
  final Hook<CollectionEvent> onCollectionDeleteExecute = Hook<CollectionEvent>();
  final Hook<CollectionEvent> onCollectionAfterDeleteSuccess = Hook<CollectionEvent>();
  final Hook<CollectionErrorEvent> onCollectionAfterDeleteError = Hook<CollectionErrorEvent>();
  final Hook<MailerEvent> onMailerSend = Hook<MailerEvent>();
  final Hook<MailerRecordEvent> onMailerRecordPasswordResetSend = Hook<MailerRecordEvent>();
  final Hook<MailerRecordEvent> onMailerRecordVerificationSend = Hook<MailerRecordEvent>();
  final Hook<MailerRecordEvent> onMailerRecordEmailChangeSend = Hook<MailerRecordEvent>();
  final Hook<MailerRecordEvent> onMailerRecordOTPSend = Hook<MailerRecordEvent>();
  final Hook<MailerRecordEvent> onMailerRecordAuthAlertSend = Hook<MailerRecordEvent>();
  final Hook<FilesystemNewWriterEvent> onFilesystemNewWriter = Hook<FilesystemNewWriterEvent>();
  final Hook<FilesystemDeleteEvent> onFilesystemDelete = Hook<FilesystemDeleteEvent>();
  final Hook<RealtimeConnectRequestEvent> onRealtimeConnectRequest = Hook<RealtimeConnectRequestEvent>();
  final Hook<RealtimeMessageEvent> onRealtimeMessageSend = Hook<RealtimeMessageEvent>();
  final Hook<RealtimeSubscribeRequestEvent> onRealtimeSubscribeRequest = Hook<RealtimeSubscribeRequestEvent>();
  final Hook<SettingsListRequestEvent> onSettingsListRequest = Hook<SettingsListRequestEvent>();
  final Hook<SettingsUpdateRequestEvent> onSettingsUpdateRequest = Hook<SettingsUpdateRequestEvent>();
  final Hook<SettingsReloadEvent> onSettingsReload = Hook<SettingsReloadEvent>();
  final Hook<FileDownloadRequestEvent> onFileDownloadRequest = Hook<FileDownloadRequestEvent>();
  final Hook<FileTokenRequestEvent> onFileTokenRequest = Hook<FileTokenRequestEvent>();
  final Hook<RecordAuthRequestEvent> onRecordAuthRequest = Hook<RecordAuthRequestEvent>();
  final Hook<RecordAuthWithPasswordRequestEvent> onRecordAuthWithPasswordRequest = Hook<RecordAuthWithPasswordRequestEvent>();
  final Hook<RecordAuthWithOAuth2RequestEvent> onRecordAuthWithOAuth2Request = Hook<RecordAuthWithOAuth2RequestEvent>();
  final Hook<RecordAuthRefreshRequestEvent> onRecordAuthRefreshRequest = Hook<RecordAuthRefreshRequestEvent>();
  final Hook<RecordRequestPasswordResetRequestEvent> onRecordRequestPasswordResetRequest = Hook<RecordRequestPasswordResetRequestEvent>();
  final Hook<RecordConfirmPasswordResetRequestEvent> onRecordConfirmPasswordResetRequest = Hook<RecordConfirmPasswordResetRequestEvent>();
  final Hook<RecordRequestVerificationRequestEvent> onRecordRequestVerificationRequest = Hook<RecordRequestVerificationRequestEvent>();
  final Hook<RecordConfirmVerificationRequestEvent> onRecordConfirmVerificationRequest = Hook<RecordConfirmVerificationRequestEvent>();
  final Hook<RecordRequestEmailChangeRequestEvent> onRecordRequestEmailChangeRequest = Hook<RecordRequestEmailChangeRequestEvent>();
  final Hook<RecordConfirmEmailChangeRequestEvent> onRecordConfirmEmailChangeRequest = Hook<RecordConfirmEmailChangeRequestEvent>();
  final Hook<RecordCreateOTPRequestEvent> onRecordRequestOTPRequest = Hook<RecordCreateOTPRequestEvent>();
  final Hook<RecordAuthWithOTPRequestEvent> onRecordAuthWithOTPRequest = Hook<RecordAuthWithOTPRequestEvent>();
  final Hook<RecordsListRequestEvent> onRecordsListRequest = Hook<RecordsListRequestEvent>();
  final Hook<RecordRequestEvent> onRecordViewRequest = Hook<RecordRequestEvent>();
  final Hook<RecordRequestEvent> onRecordCreateRequest = Hook<RecordRequestEvent>();
  final Hook<RecordRequestEvent> onRecordUpdateRequest = Hook<RecordRequestEvent>();
  final Hook<RecordRequestEvent> onRecordDeleteRequest = Hook<RecordRequestEvent>();
  final Hook<CollectionsListRequestEvent> onCollectionsListRequest = Hook<CollectionsListRequestEvent>();
  final Hook<CollectionRequestEvent> onCollectionViewRequest = Hook<CollectionRequestEvent>();
  final Hook<CollectionRequestEvent> onCollectionCreateRequest = Hook<CollectionRequestEvent>();
  final Hook<CollectionRequestEvent> onCollectionUpdateRequest = Hook<CollectionRequestEvent>();
  final Hook<CollectionRequestEvent> onCollectionDeleteRequest = Hook<CollectionRequestEvent>();
  final Hook<CollectionsImportRequestEvent> onCollectionsImportRequest = Hook<CollectionsImportRequestEvent>();
  final Hook<BatchRequestEvent> onBatchRequest = Hook<BatchRequestEvent>();
}

mixin AppHooks {
  HookSet get hooks;

  Hook<BootstrapEvent> onBootstrap() => hooks.onBootstrap;
  Hook<BootstrapEvent> onBootstrapClear() => hooks.onBootstrapClear;
  Hook<ServeEvent> onServe() => hooks.onServe;
  Hook<TerminateEvent> onTerminate() => hooks.onTerminate;
  Hook<BackupEvent> onBackupCreate() => hooks.onBackupCreate;
  Hook<BackupEvent> onBackupRestore() => hooks.onBackupRestore;
  TaggedHook<ModelEvent> onModelCreate([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelEvent>(hooks.onModelCreate, tags);
  TaggedHook<ModelEvent> onModelCreateExecute([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelEvent>(hooks.onModelCreateExecute, tags);
  TaggedHook<ModelEvent> onModelAfterCreateSuccess([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelEvent>(hooks.onModelAfterCreateSuccess, tags);
  TaggedHook<ModelErrorEvent> onModelAfterCreateError([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelErrorEvent>(hooks.onModelAfterCreateError, tags);
  TaggedHook<ModelEvent> onModelUpdate([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelEvent>(hooks.onModelUpdate, tags);
  TaggedHook<ModelEvent> onModelUpdateExecute([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelEvent>(hooks.onModelUpdateExecute, tags);
  TaggedHook<ModelEvent> onModelAfterUpdateSuccess([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelEvent>(hooks.onModelAfterUpdateSuccess, tags);
  TaggedHook<ModelErrorEvent> onModelAfterUpdateError([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelErrorEvent>(hooks.onModelAfterUpdateError, tags);
  TaggedHook<ModelEvent> onModelValidate([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelEvent>(hooks.onModelValidate, tags);
  TaggedHook<ModelEvent> onModelDelete([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelEvent>(hooks.onModelDelete, tags);
  TaggedHook<ModelEvent> onModelDeleteExecute([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelEvent>(hooks.onModelDeleteExecute, tags);
  TaggedHook<ModelEvent> onModelAfterDeleteSuccess([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelEvent>(hooks.onModelAfterDeleteSuccess, tags);
  TaggedHook<ModelErrorEvent> onModelAfterDeleteError([List<String> tags = const <String>[]]) =>
      TaggedHook<ModelErrorEvent>(hooks.onModelAfterDeleteError, tags);
  TaggedHook<RecordEnrichEvent> onRecordEnrich([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEnrichEvent>(hooks.onRecordEnrich, tags);
  TaggedHook<RecordEvent> onRecordValidate([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEvent>(hooks.onRecordValidate, tags);
  TaggedHook<RecordEvent> onRecordCreate([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEvent>(hooks.onRecordCreate, tags);
  TaggedHook<RecordEvent> onRecordCreateExecute([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEvent>(hooks.onRecordCreateExecute, tags);
  TaggedHook<RecordEvent> onRecordAfterCreateSuccess([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEvent>(hooks.onRecordAfterCreateSuccess, tags);
  TaggedHook<RecordErrorEvent> onRecordAfterCreateError([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordErrorEvent>(hooks.onRecordAfterCreateError, tags);
  TaggedHook<RecordEvent> onRecordUpdate([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEvent>(hooks.onRecordUpdate, tags);
  TaggedHook<RecordEvent> onRecordUpdateExecute([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEvent>(hooks.onRecordUpdateExecute, tags);
  TaggedHook<RecordEvent> onRecordAfterUpdateSuccess([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEvent>(hooks.onRecordAfterUpdateSuccess, tags);
  TaggedHook<RecordErrorEvent> onRecordAfterUpdateError([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordErrorEvent>(hooks.onRecordAfterUpdateError, tags);
  TaggedHook<RecordEvent> onRecordDelete([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEvent>(hooks.onRecordDelete, tags);
  TaggedHook<RecordEvent> onRecordDeleteExecute([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEvent>(hooks.onRecordDeleteExecute, tags);
  TaggedHook<RecordEvent> onRecordAfterDeleteSuccess([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordEvent>(hooks.onRecordAfterDeleteSuccess, tags);
  TaggedHook<RecordErrorEvent> onRecordAfterDeleteError([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordErrorEvent>(hooks.onRecordAfterDeleteError, tags);
  TaggedHook<CollectionEvent> onCollectionValidate([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionEvent>(hooks.onCollectionValidate, tags);
  TaggedHook<CollectionEvent> onCollectionCreate([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionEvent>(hooks.onCollectionCreate, tags);
  TaggedHook<CollectionEvent> onCollectionCreateExecute([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionEvent>(hooks.onCollectionCreateExecute, tags);
  TaggedHook<CollectionEvent> onCollectionAfterCreateSuccess([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionEvent>(hooks.onCollectionAfterCreateSuccess, tags);
  TaggedHook<CollectionErrorEvent> onCollectionAfterCreateError([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionErrorEvent>(hooks.onCollectionAfterCreateError, tags);
  TaggedHook<CollectionEvent> onCollectionUpdate([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionEvent>(hooks.onCollectionUpdate, tags);
  TaggedHook<CollectionEvent> onCollectionUpdateExecute([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionEvent>(hooks.onCollectionUpdateExecute, tags);
  TaggedHook<CollectionEvent> onCollectionAfterUpdateSuccess([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionEvent>(hooks.onCollectionAfterUpdateSuccess, tags);
  TaggedHook<CollectionErrorEvent> onCollectionAfterUpdateError([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionErrorEvent>(hooks.onCollectionAfterUpdateError, tags);
  TaggedHook<CollectionEvent> onCollectionDelete([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionEvent>(hooks.onCollectionDelete, tags);
  TaggedHook<CollectionEvent> onCollectionDeleteExecute([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionEvent>(hooks.onCollectionDeleteExecute, tags);
  TaggedHook<CollectionEvent> onCollectionAfterDeleteSuccess([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionEvent>(hooks.onCollectionAfterDeleteSuccess, tags);
  TaggedHook<CollectionErrorEvent> onCollectionAfterDeleteError([List<String> tags = const <String>[]]) =>
      TaggedHook<CollectionErrorEvent>(hooks.onCollectionAfterDeleteError, tags);
  Hook<MailerEvent> onMailerSend() => hooks.onMailerSend;
  TaggedHook<MailerRecordEvent> onMailerRecordPasswordResetSend([List<String> tags = const <String>[]]) =>
      TaggedHook<MailerRecordEvent>(hooks.onMailerRecordPasswordResetSend, tags);
  TaggedHook<MailerRecordEvent> onMailerRecordVerificationSend([List<String> tags = const <String>[]]) =>
      TaggedHook<MailerRecordEvent>(hooks.onMailerRecordVerificationSend, tags);
  TaggedHook<MailerRecordEvent> onMailerRecordEmailChangeSend([List<String> tags = const <String>[]]) =>
      TaggedHook<MailerRecordEvent>(hooks.onMailerRecordEmailChangeSend, tags);
  TaggedHook<MailerRecordEvent> onMailerRecordOTPSend([List<String> tags = const <String>[]]) =>
      TaggedHook<MailerRecordEvent>(hooks.onMailerRecordOTPSend, tags);
  TaggedHook<MailerRecordEvent> onMailerRecordAuthAlertSend([List<String> tags = const <String>[]]) =>
      TaggedHook<MailerRecordEvent>(hooks.onMailerRecordAuthAlertSend, tags);
  Hook<FilesystemNewWriterEvent> onFilesystemNewWriter() => hooks.onFilesystemNewWriter;
  Hook<FilesystemDeleteEvent> onFilesystemDelete() => hooks.onFilesystemDelete;
  Hook<RealtimeConnectRequestEvent> onRealtimeConnectRequest() => hooks.onRealtimeConnectRequest;
  Hook<RealtimeMessageEvent> onRealtimeMessageSend() => hooks.onRealtimeMessageSend;
  Hook<RealtimeSubscribeRequestEvent> onRealtimeSubscribeRequest() => hooks.onRealtimeSubscribeRequest;
  Hook<SettingsListRequestEvent> onSettingsListRequest() => hooks.onSettingsListRequest;
  Hook<SettingsUpdateRequestEvent> onSettingsUpdateRequest() => hooks.onSettingsUpdateRequest;
  Hook<SettingsReloadEvent> onSettingsReload() => hooks.onSettingsReload;
  TaggedHook<FileDownloadRequestEvent> onFileDownloadRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<FileDownloadRequestEvent>(hooks.onFileDownloadRequest, tags);
  TaggedHook<FileTokenRequestEvent> onFileTokenRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<FileTokenRequestEvent>(hooks.onFileTokenRequest, tags);
  TaggedHook<RecordAuthRequestEvent> onRecordAuthRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordAuthRequestEvent>(hooks.onRecordAuthRequest, tags);
  TaggedHook<RecordAuthWithPasswordRequestEvent> onRecordAuthWithPasswordRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordAuthWithPasswordRequestEvent>(hooks.onRecordAuthWithPasswordRequest, tags);
  TaggedHook<RecordAuthWithOAuth2RequestEvent> onRecordAuthWithOAuth2Request([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordAuthWithOAuth2RequestEvent>(hooks.onRecordAuthWithOAuth2Request, tags);
  TaggedHook<RecordAuthRefreshRequestEvent> onRecordAuthRefreshRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordAuthRefreshRequestEvent>(hooks.onRecordAuthRefreshRequest, tags);
  TaggedHook<RecordRequestPasswordResetRequestEvent> onRecordRequestPasswordResetRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordRequestPasswordResetRequestEvent>(hooks.onRecordRequestPasswordResetRequest, tags);
  TaggedHook<RecordConfirmPasswordResetRequestEvent> onRecordConfirmPasswordResetRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordConfirmPasswordResetRequestEvent>(hooks.onRecordConfirmPasswordResetRequest, tags);
  TaggedHook<RecordRequestVerificationRequestEvent> onRecordRequestVerificationRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordRequestVerificationRequestEvent>(hooks.onRecordRequestVerificationRequest, tags);
  TaggedHook<RecordConfirmVerificationRequestEvent> onRecordConfirmVerificationRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordConfirmVerificationRequestEvent>(hooks.onRecordConfirmVerificationRequest, tags);
  TaggedHook<RecordRequestEmailChangeRequestEvent> onRecordRequestEmailChangeRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordRequestEmailChangeRequestEvent>(hooks.onRecordRequestEmailChangeRequest, tags);
  TaggedHook<RecordConfirmEmailChangeRequestEvent> onRecordConfirmEmailChangeRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordConfirmEmailChangeRequestEvent>(hooks.onRecordConfirmEmailChangeRequest, tags);
  TaggedHook<RecordCreateOTPRequestEvent> onRecordRequestOTPRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordCreateOTPRequestEvent>(hooks.onRecordRequestOTPRequest, tags);
  TaggedHook<RecordAuthWithOTPRequestEvent> onRecordAuthWithOTPRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordAuthWithOTPRequestEvent>(hooks.onRecordAuthWithOTPRequest, tags);
  TaggedHook<RecordsListRequestEvent> onRecordsListRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordsListRequestEvent>(hooks.onRecordsListRequest, tags);
  TaggedHook<RecordRequestEvent> onRecordViewRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordRequestEvent>(hooks.onRecordViewRequest, tags);
  TaggedHook<RecordRequestEvent> onRecordCreateRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordRequestEvent>(hooks.onRecordCreateRequest, tags);
  TaggedHook<RecordRequestEvent> onRecordUpdateRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordRequestEvent>(hooks.onRecordUpdateRequest, tags);
  TaggedHook<RecordRequestEvent> onRecordDeleteRequest([List<String> tags = const <String>[]]) =>
      TaggedHook<RecordRequestEvent>(hooks.onRecordDeleteRequest, tags);
  Hook<CollectionsListRequestEvent> onCollectionsListRequest() => hooks.onCollectionsListRequest;
  Hook<CollectionRequestEvent> onCollectionViewRequest() => hooks.onCollectionViewRequest;
  Hook<CollectionRequestEvent> onCollectionCreateRequest() => hooks.onCollectionCreateRequest;
  Hook<CollectionRequestEvent> onCollectionUpdateRequest() => hooks.onCollectionUpdateRequest;
  Hook<CollectionRequestEvent> onCollectionDeleteRequest() => hooks.onCollectionDeleteRequest;
  Hook<CollectionsImportRequestEvent> onCollectionsImportRequest() => hooks.onCollectionsImportRequest;
  Hook<BatchRequestEvent> onBatchRequest() => hooks.onBatchRequest;
}

/// A hook getter of [AppHooks] that takes tags.
typedef TaggedHookOf<T extends Event> = TaggedHook<T> Function([List<String> tags]);
