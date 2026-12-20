// Ported from: core/record_model_superusers.go
import 'dart:async';

import '../tools/dbx/dbx.dart';
import '../tools/hook/hook.dart';
import '../tools/router/error.dart';
import 'app_hooks.dart';
import 'base.dart';
import 'collection_model.dart';
import 'db.dart';
import 'db_tx.dart';
import 'errors.dart';
import 'events.dart';
import 'record_model.dart';
import 'record_model_auth.dart';
import 'record_query.dart';

const String collectionNameSuperusers = '_superusers';

/// DefaultInstallerEmail is the default email of the installer superuser
/// that is used only to create the very first real superuser account.
const String defaultInstallerEmail = '__pbinstaller@example.com';

void registerSuperuserHooks(BaseApp app) {
  const List<String> tags = <String>[collectionNameSuperusers];

  app.onRecordDelete(tags).bind(
    Handler<RecordEvent>(
      id: 'pbSuperusersRecordDelete',
      priority: -99,
      func: (RecordEvent e) async {
        final App originalApp = e.app;
        try {
          await e.app.runInTransaction((App txApp) async {
            e.app = txApp;
            if (txApp.countRecords(collectionNameSuperusers) == 1) {
              throw newBadRequestError("You can't delete the only existing superuser");
            }
            await e.next();
          });
        } finally {
          e.app = originalApp;
        }
      },
    ),
  );

  FutureOr<void> recordSaveHandler(RecordEvent e) async {
    e.record!.setVerified(true); // always mark superusers as verified
    await e.next();

    // ensure that the installer superuser is deleted
    if (e.type == modelEventTypeCreate && e.record!.email() != defaultInstallerEmail) {
      try {
        // note: with the transaction app, because the write lock is ours
        await e.app.delete(e.app.findAuthRecordByEmail(collectionNameSuperusers, defaultInstallerEmail));
      } on NoRowsException {
        // already deleted
      } catch (err) {
        e.app.logger().warn('Failed to delete installer superuser', <Object?>['error', err]);
      }
    }
  }

  for (final TaggedHookOf<RecordEvent> h in <TaggedHookOf<RecordEvent>>[
    app.onRecordCreateExecute,
    app.onRecordUpdateExecute,
  ]) {
    h(tags).bind(Handler<RecordEvent>(id: 'pbSuperusersRecordSaveExec', priority: -99, func: recordSaveHandler));
  }

  // prevent sending password reset emails to the installer address
  app.onMailerRecordPasswordResetSend(tags).bind(
    Handler<MailerRecordEvent>(
      id: 'pbSuperusersInstallerPasswordReset',
      func: (MailerRecordEvent e) {
        if (e.record!.email() == defaultInstallerEmail) {
          throw const AppError('cannot reset the password for the installer superuser');
        }
        return e.next();
      },
    ),
  );

  FutureOr<void> collectionSaveHandler(CollectionEvent e) {
    final Collection c = e.collection!;
    c.name = collectionNameSuperusers; // prevent changing the system collection name

    // for now don't allow superusers OAuth2 since we don't want to accidentally create a new superuser by just OAuth2 signin
    c.oauth2.enabled = false;
    c.oauth2.providers = <OAuth2ProviderConfig>[];

    // force password auth
    c.passwordAuth.enabled = true;

    // for superusers we don't allow for now standalone OTP auth and always require to be combined with MFA
    if (c.otp.enabled) c.mfa.enabled = true;

    return e.next();
  }

  for (final TaggedHookOf<CollectionEvent> h in <TaggedHookOf<CollectionEvent>>[
    app.onCollectionCreateExecute,
    app.onCollectionUpdateExecute,
  ]) {
    h(tags).bind(
      Handler<CollectionEvent>(id: 'pbSuperusersCollectionSaveExec', priority: 99, func: collectionSaveHandler),
    );
  }
}

extension RecordSuperuser on Record {
  /// IsSuperuser returns whether the current record is a superuser, aka.
  /// whether the record is from the _superusers collection.
  bool isSuperuser() => collection().name == collectionNameSuperusers;
}
