// Ported from: apis/record_helpers.go
//
// The auth response with its MFA check and login alert. The rest is in record_helpers.dart.
import 'dart:async';

import 'package:pocketdox/app/http/middleware/rate_limit.middleware.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/forms/form_data.dart';
import 'package:pocketdox/src/mails/record.dart';
import 'package:pocketdox/src/tools/cast.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/security/security.dart';
import 'package:pocketdox/src/tools/types/types.dart';

const AppError errMFA = AppError('mfa required');

/// RecordAuthResponse writes standardized json record auth response
/// into the specified request context.
///
/// The authMethod argument specify the name of the current authentication method (eg. password, oauth2, etc.)
/// that it is used primarily as an auth identifier during MFA and for login alerts.
///
/// Set authMethod to empty string if you want to ignore the MFA checks and the login alerts
/// (can be also adjusted additionally via the OnRecordAuthRequest hook).
///
/// Without a [token] a new auth token is made.
Future<void> recordAuthResponse(
  RequestEvent e,
  Record authRecord,
  String authMethod,
  Object? meta, {
  String? token,
}) async {
  if (token == null) {
    try {
      token = authRecord.newAuthToken();
    } on Exception catch (err) {
      throw e.internalServerError('Failed to create auth token.', err);
    }
  }

  if (authRecord.isSuperuser()) {
    final List<String> allowedIPs = e.app.settings().superuserIPs;
    if (allowedIPs.isNotEmpty && !isIPInList(allowedIPs, e.realIP())) {
      throw e.forbiddenError('', const AppError('superuser IP is not whitelisted'));
    }
  }

  final RequestInfo originalRequestInfo = e.requestInfo();

  bool ok = false;
  Object? accessErr;
  try {
    ok = e.app.canAccessRecord(authRecord, originalRequestInfo, authRecord.collection().authRule);
  } on Exception catch (err) {
    accessErr = err;
  }
  if (!ok) {
    throw firstApiError(
      accessErr,
      e.forbiddenError("The request doesn't satisfy the collection requirements to authenticate.", accessErr),
    );
  }

  final RecordAuthRequestEvent event = RecordAuthRequestEvent(e)
    ..collection = authRecord.collection()
    ..record = authRecord
    ..token = token
    ..meta = meta
    ..authMethod = authMethod;

  await e.app.onRecordAuthRequest().trigger(event, (RecordAuthRequestEvent e) async {
    if (e.written()) return;
    final Record record = e.record!;

    // MFA
    // ---
    final String mfaId = await checkMFA(e, record, e.authMethod);

    // require additional authentication
    if (mfaId != '') {
      // eagerly write the mfa response and return an err so that
      // external middlewars are aware that the auth response requires an extra step
      e.json(401, <String, String>{'mfaId': mfaId});
      throw errMFA;
    }
    // ---

    // a shallow copy of the cached request data, adjusted to the current auth record
    final RequestInfo requestInfo = originalRequestInfo.withContext(
      originalRequestInfo.context,
      auth: record,
      changeAuth: true,
    );

    await triggerRecordEnrichHooks(e.app, requestInfo, <Record>[record], () async {
      if (record.isSuperuser()) record.unhide(record.collection().fields.fieldNames());

      // allow always returning the email address of the authenticated model
      record.ignoreEmailVisibility(true);

      // expand record relations
      final String expands = requestInfo.query[expandQueryParam] ?? '';
      if (expands == '') return;
      final Map<String, Object> failed = await e.app.expandRecord(
        record,
        expands.split(','),
        expandFetch(e.app, requestInfo),
      );
      if (failed.isNotEmpty) {
        e.app.logger().warn('[recordAuthResponse] Failed to expand relations', <Object?>['error', failed]);
      }
    });

    if (e.authMethod != '' && authRecord.collection().authAlert.enabled) {
      try {
        await authAlert(e, record);
      } on Exception catch (err) {
        e.app.logger().warn('[recordAuthResponse] Failed to send login alert', <Object?>['error', err]);
      }
    }

    final Object? meta = e.meta;
    final bool noMeta =
        meta == null || meta == '' || (meta is Map && meta.isEmpty) || (meta is Iterable && meta.isEmpty);
    final Map<String, Object?> result = <String, Object?>{
      if (!noMeta) 'meta': meta,
      'record': record,
      'token': e.token,
    };

    await execAfterSuccessTx(e.app, () => e.json(200, result));
  });
}

/// wantsMFA checks whether to enable MFA for the specified auth record based on its MFA rule
/// (note: it throws when the rule can't be checked, so an error never turns the MFA off).
bool wantsMFA(RequestEvent e, Record record) {
  final Collection collection = record.collection();
  final String rule = collection.mfa.rule;
  if (rule == '') return true;

  final SelectQuery query = e.app
      .recordQuery(collection)
      .select(<String>['(1)'])
      .andWhere(hashExp(<String, Object?>{'${collection.name}.id': record.id}));
  applyRule(e.app, query, collection, e.requestInfo(), rule);
  return query.limit(1).rows().isNotEmpty;
}

/// checkMFA handles any MFA auth checks that needs to be performed for the specified request event.
/// Returns the mfaId that needs to be written as response to the user.
///
/// (note: all auth methods are treated as equal and there is no requirement for "pairing").
Future<String> checkMFA(RequestEvent e, Record authRecord, String currentAuthMethod) async {
  final Collection collection = authRecord.collection();
  if (!collection.mfa.enabled || currentAuthMethod == '') return '';

  try {
    if (!wantsMFA(e, authRecord)) return ''; // no mfa needed for this auth record
  } on Exception catch (err) {
    throw e.badRequestError('Failed to authenticate.', AppError('MFA rule failure: $err', err));
  }

  // read the mfaId either from the query params or request body
  String mfaId = e.requestInfo().query['mfaId'] ?? '';
  if (mfaId == '') {
    try {
      mfaId = FormData.of(e).string('mfaId');
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('Failed to read MFA Id', err));
    }
  }

  // first-time auth
  // ---
  if (mfaId == '') {
    final MFA mfa = newMFA(e.app)
      ..setCollectionRef(collection.id)
      ..setRecordRef(authRecord.id)
      ..setMethod(currentAuthMethod);
    try {
      await e.app.save(mfa);
    } on Exception catch (err) {
      throw firstApiError(err, e.internalServerError('Failed to create MFA record', err));
    }
    return mfa.record.id;
  }

  // second-time auth
  // ---
  final MFA mfa;
  try {
    mfa = e.app.findMFAById(mfaId);
  } on Exception catch (err) {
    throw e.badRequestError('Invalid or expired MFA session.', err);
  }

  Future<void> deleteMFA() async {
    try {
      await e.app.delete(mfa);
    } on Exception catch (err) {
      e.app.logger().warn('Failed to delete expired MFA record', <Object?>['error', err, 'mfaId', mfaId]);
    }
  }

  if (mfa.hasExpired(collection.mfa.durationTime())) {
    await deleteMFA();
    throw e.badRequestError('Invalid or expired MFA session.');
  }
  if (mfa.recordRef() != authRecord.id || mfa.collectionRef() != collection.id) {
    throw e.badRequestError('Invalid MFA session.');
  }
  if (mfa.method() == currentAuthMethod) {
    throw e.badRequestError('A different authentication method is required.');
  }

  await deleteMFA();
  return '';
}

const int _maxAuthOrigins = 5;

/// Sends a mail about a login from a new device or place, and remembers where it came from.
Future<void> authAlert(RequestEvent e, Record authRecord) async {
  // generate fingerprint
  // ---
  final String ip = e.realIP();
  String userAgent = e.requestHeader('user-agent');
  if (byteLength(userAgent) > 200) userAgent = '${cutBytes(userAgent, 200)}...';

  final String fingerprint = md5(ip + userAgent);
  final String alertInfo = '${nowDateTime()} - $ip $userAgent';
  // ---

  final List<AuthOrigin> origins = e.app.findAllAuthOriginsByRecord(authRecord);
  final AuthOrigin? known = origins.where((AuthOrigin o) => o.fingerprint() == fingerprint).firstOrNull;

  // send email alert for the new origin auth (skip first login)
  //
  // Note: after the timeout the sending itself goes on, until the connection ends.
  if (origins.isNotEmpty && known == null && authRecord.email() != '') {
    await sendRecordAuthAlert(e.app, authRecord, alertInfo).timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw const AppError('auth alert mail send wait timeout reached'),
    );
  }

  // try to keep only up to maxAuthOrigins
  // (pop the last used ones; it is not executed in a transaction to avoid unnecessary locks)
  if (known == null) {
    for (int i = origins.length - 1; i >= _maxAuthOrigins - 1; i--) {
      try {
        await e.app.delete(origins[i]);
      } on Exception catch (err) {
        // treat as non-critical error, just log for now
        e.app.logger().warn('Failed to delete old AuthOrigin record', <Object?>[
          'error', err, //
          'authOriginId', origins[i].record.id,
        ]);
      }
    }
  }

  // create/update the origin fingerprint
  await e.app.save(
    known ??
        (newAuthOrigin(e.app)
          ..setCollectionRef(authRecord.collection().id)
          ..setRecordRef(authRecord.id)
          ..setFingerprint(fingerprint)),
  );
}
