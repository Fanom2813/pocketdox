// Dart only: all routes of the REST API in one place. In Go each file of apis/ binds its own.
import 'package:pocketdox/app/http/controllers/auth/auth_methods.controller.dart';
import 'package:pocketdox/app/http/controllers/auth/auth_refresh.controller.dart';
import 'package:pocketdox/app/http/controllers/auth/email_change.controller.dart';
import 'package:pocketdox/app/http/controllers/auth/impersonate.controller.dart';
import 'package:pocketdox/app/http/controllers/auth/oauth2.controller.dart';
import 'package:pocketdox/app/http/controllers/auth/oauth2_redirect.controller.dart';
import 'package:pocketdox/app/http/controllers/auth/otp.controller.dart';
import 'package:pocketdox/app/http/controllers/auth/password.controller.dart';
import 'package:pocketdox/app/http/controllers/auth/password_reset.controller.dart';
import 'package:pocketdox/app/http/controllers/auth/verification.controller.dart';
import 'package:pocketdox/app/http/controllers/backup.controller.dart';
import 'package:pocketdox/app/http/controllers/batch.controller.dart';
import 'package:pocketdox/app/http/controllers/collection.controller.dart';
import 'package:pocketdox/app/http/controllers/cron.controller.dart';
import 'package:pocketdox/app/http/controllers/file.controller.dart';
import 'package:pocketdox/app/http/controllers/health.controller.dart';
import 'package:pocketdox/app/http/controllers/log.controller.dart';
import 'package:pocketdox/app/http/controllers/realtime.controller.dart';
import 'package:pocketdox/app/http/controllers/record.controller.dart';
import 'package:pocketdox/app/http/controllers/settings.controller.dart';
import 'package:pocketdox/app/http/controllers/sql.controller.dart';
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/app/http/middleware/auth.middleware.dart';
import 'package:pocketdox/app/http/middleware/default.middleware.dart';
import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/tools/router/router.dart';

typedef _Group = RouterGroup<RequestEvent>;
typedef _Middleware = Handler<RequestEvent>;

/// Registers the REST API. [api] is the group "/api".
void apiRoutes(RouterGroup<RequestEvent> api) {
  api.group('/settings').bind(<_Middleware>[requireSuperuserAuth()])
    ..get('', SettingsController.index)
    ..patch('', SettingsController.update)
    ..post('/test/s3', SettingsController.testS3)
    ..post('/test/email', SettingsController.testEmail)
    // @todo move to collections
    ..post('/apple/generate-client-secret', SettingsController.generateAppleClientSecret);

  api.group('/collections').bind(<_Middleware>[requireSuperuserAuth()])
    ..get('', CollectionController.index)
    ..post('', CollectionController.store)
    ..get('/{collection}', CollectionController.show)
    ..patch('/{collection}', CollectionController.update)
    ..delete('/{collection}', CollectionController.destroy)
    ..delete('/{collection}/truncate', CollectionController.truncate)
    ..put('/import', CollectionController.importAll)
    ..get('/meta/scaffolds', CollectionController.scaffolds)
    // @todo experimental
    ..get('/meta/oauth2-providers', CollectionController.oauth2Providers)
    ..post('/meta/dry-run-view', CollectionController.dryRunView);

  // note: the rate limiter is "inlined" because some of the crud actions are also used in the batch APIs
  api.group('/collections/{collection}/records').unbind(<String>[defaultRateLimitMiddlewareId])
    ..get('', RecordController.index)
    ..get('/{id}', RecordController.show)
    ..post('', RecordController.store()).bind(<_Middleware>[dynamicCollectionBodyLimit()])
    ..patch('/{id}', RecordController.update()).bind(<_Middleware>[dynamicCollectionBodyLimit()])
    ..delete('/{id}', RecordController.destroy());

  _authRoutes(api);

  api.group('/logs').bind(<_Middleware>[requireSuperuserAuth(), skipSuccessActivityLog()])
    ..get('', LogController.index)
    ..delete('', LogController.truncate)
    ..get('/stats', LogController.stats)
    ..get('/{id}', LogController.show);

  final _Group backups = api.group('/backups');
  backups.get('', BackupController.index).bind(<_Middleware>[requireSuperuserAuth()]);
  backups.post('', BackupController.store).bind(<_Middleware>[requireSuperuserAuth()]);
  backups.post('/upload', BackupController.upload).bind(<_Middleware>[bodyLimit(0), requireSuperuserAuth()]);
  backups.get('/{key}', BackupController.download); // relies on superuser file token
  backups.delete('/{key}', BackupController.destroy).bind(<_Middleware>[requireSuperuserAuth()]);
  backups.post('/{key}/restore', BackupController.restore).bind(<_Middleware>[requireSuperuserAuth()]);

  api.group('/crons').bind(<_Middleware>[requireSuperuserAuth()])
    ..get('', CronController.index)
    ..post('/{id}', CronController.run);

  final FileController file = FileController();
  final _Group files = api.group('/files');
  files.post('/token', file.token).bind(<_Middleware>[requireAuth()]);
  files.get('/{collection}/{recordId}/{filename}', file.download).bind(_limit(<String>['file']));

  // the body limit is inlined
  api.group('/batch').post('', BatchController.store).unbind(<String>[defaultBodyLimitMiddlewareId]);

  final _Group realtime = api.group('/realtime');
  realtime.get('', RealtimeController.connect).bind(<_Middleware>[skipSuccessActivityLog()]);
  realtime.post('', RealtimeController.subscribe);
  // (not in PocketBase)
  realtime.get('/ws', RealtimeController.connectSocket).bind(<_Middleware>[skipSuccessActivityLog()]);

  api.group('/health').get('', HealthController.index);

  api.group('/sql').bind(<_Middleware>[requireSuperuserAuth()]).post('', SqlController.run);
}

/// The logins of the auth collections.
void _authRoutes(_Group api) {
  // global oauth2 subscription redirect handler
  // (POST in case of response_mode=form_post)
  //
  // skip success log as it could contain sensitive information in the url
  api.get('/oauth2-redirect', OAuth2RedirectController.redirect).bind(<_Middleware>[skipSuccessActivityLog()]);
  api.post('/oauth2-redirect', OAuth2RedirectController.redirect).bind(<_Middleware>[skipSuccessActivityLog()]);
  api.post('/oauth2-redirect/confirm', OAuth2RedirectController.confirm);

  final _Group sub = api.group('/collections/{collection}');

  sub.get('/auth-methods', AuthMethodsController.index).bind(_limit(<String>['listAuthMethods']));

  sub
      .post('/auth-refresh', AuthRefreshController.store)
      .bind(<_Middleware>[..._limit(<String>['authRefresh']), requireSameCollectionContextAuth()]);

  sub.post('/auth-with-password', PasswordController.login).bind(_limit(<String>['authWithPassword', 'auth']));
  sub.post('/auth-with-oauth2', OAuth2Controller.login).bind(_limit(<String>['authWithOAuth2', 'auth']));

  sub.post('/request-otp', OtpController.request).bind(_limit(<String>['requestOTP']));
  sub.post('/auth-with-otp', OtpController.login).bind(_limit(<String>['authWithOTP', 'auth']));

  sub.post('/request-password-reset', PasswordResetController.request).bind(_limit(<String>['requestPasswordReset']));
  sub.post('/confirm-password-reset', PasswordResetController.confirm).bind(_limit(<String>['confirmPasswordReset']));

  sub.post('/request-verification', VerificationController.request).bind(_limit(<String>['requestVerification']));
  sub.post('/confirm-verification', VerificationController.confirm).bind(_limit(<String>['confirmVerification']));

  sub
      .post('/request-email-change', EmailChangeController.request)
      .bind(<_Middleware>[..._limit(<String>['requestEmailChange']), requireSameCollectionContextAuth()]);
  sub.post('/confirm-email-change', EmailChangeController.confirm).bind(_limit(<String>['confirmEmailChange']));

  sub.post('/impersonate/{id}', ImpersonateController.store).bind(<_Middleware>[requireSuperuserAuth()]);
}

List<_Middleware> _limit(List<String> tags) => <_Middleware>[collectionPathRateLimit('', tags)];
