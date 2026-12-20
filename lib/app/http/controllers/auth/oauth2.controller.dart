// Ported from: apis/record_auth_with_oauth2.go
//
// Difference: the avatar is downloaded before the transaction starts, so that a slow server
// does not keep the database locked for all others.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show DoxRequest;
import 'package:path/path.dart' as p;
import 'package:pocketdox/app/http/controllers/auth/oauth2_redirect.controller.dart';
import 'package:pocketdox/app/http/controllers/auth/password.controller.dart' show uniqueValueExp;
import 'package:pocketdox/app/http/controllers/record.controller.dart';
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart';
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/app/services/record_auth_response.service.dart';
import 'package:pocketdox/app/services/record_helpers.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';
import 'package:pocketdox/src/core/events.dart';
import 'package:pocketdox/src/core/field.dart';
import 'package:pocketdox/src/core/field_file.dart';
import 'package:pocketdox/src/core/field_text.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_model_superusers.dart';
import 'package:pocketdox/src/forms/form_data.dart';
import 'package:pocketdox/src/tools/auth/auth.dart' as auth;
import 'package:pocketdox/src/tools/dbutils/dbutils.dart';
import 'package:pocketdox/src/tools/dbx/dbx.dart';
import 'package:pocketdox/src/tools/filesystem/filesystem.dart' as filesystem;
import 'package:pocketdox/src/tools/inflector/inflector.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

/// POST /api/collections/{collection}/auth-with-oauth2
abstract final class OAuth2Controller {
  static Future<void> login(RequestEvent e) async {
    final Collection collection = findAuthCollection(e);
    if (!collection.oauth2.enabled) {
      throw e.forbiddenError('The collection is not configured to allow OAuth2 authentication.');
    }

    final Record? fallbackAuthRecord = e.auth?.collection().id == collection.id ? e.auth : null;

    e.set(requestEventKeyInfoContext, requestInfoContextOAuth2);

    final _RecordOAuth2LoginForm form;
    try {
      form = _RecordOAuth2LoginForm(FormData.of(e));
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
    }

    if (form.redirectUrl != '' && form.redirectURL == '') {
      e.app.logger().warn(
        '[recordAuthWithOAuth2] redirectUrl body param is deprecated and will be removed in the future. Please replace it with redirectURL.',
      );
      form.redirectURL = form.redirectUrl;
    }

    try {
      form.validate(collection);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('An error occurred while loading the submitted data.', err));
    }

    // exchange token for OAuth2 user info and locate existing ExternalAuth rel
    // ---------------------------------------------------------------

    // load provider configuration
    final OAuth2ProviderConfig? providerConfig = collection.oauth2.getProviderConfig(form.provider);
    if (providerConfig == null) throw e.internalServerError('Missing or invalid provider config.');

    final auth.Provider provider;
    try {
      provider = providerConfig.initProvider();
    } on Exception catch (err) {
      throw firstApiError(err, e.internalServerError('Failed to init provider ${form.provider}', err));
    }
    provider.setRedirectURL(form.redirectURL);

    final Stopwatch elapsed = Stopwatch()..start();

    // fetch token
    final auth.Token token;
    try {
      token = await provider
          .fetchToken(form.code, <auth.AuthCodeOption>[
            if (provider.pkce()) auth.setAuthURLParam('code_verifier', form.codeVerifier),
          ])
          .timeout(_providerTimeout);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('Failed to fetch OAuth2 token.', err));
    }

    // fetch external auth user
    final auth.AuthUser authUser;
    try {
      authUser = await provider.fetchAuthUser(token).timeout(_providerTimeout - elapsed.elapsed);
    } on Exception catch (err) {
      throw firstApiError(err, e.badRequestError('Failed to fetch OAuth2 user.', err));
    }

    // Apple currently returns the user's name only as part of the first redirect data response
    // so we try to assign the name that the redirect handler forwarded.
    if (form.provider == auth.nameApple && authUser.name == '') {
      final String? name = takeAppleRedirectName(e.app, form.code);
      if (name != null) {
        authUser.name = name;
      } else {
        e.app.logger().debug("Missing or already removed Apple user's name");
      }
    }

    // check for existing relation with the auth collection
    ExternalAuth? externalAuthRel;
    try {
      externalAuthRel = e.app.findFirstExternalAuthByExpr(
        hashExp(<String, Object?>{
          'collectionRef': collection.id,
          'provider': form.provider,
          'providerId': authUser.id,
        }),
      );
    } on Exception catch (err) {
      if (errorAs<NoRowsException>(err) == null) throw e.internalServerError('Failed OAuth2 relation check.', err);
    }

    Record? authRecord;
    if (externalAuthRel != null) {
      authRecord = e.app.findRecordById(collection, externalAuthRel.recordRef());
    } else if (fallbackAuthRecord != null) {
      // fallback to the logged auth record (if any)
      authRecord = fallbackAuthRecord;
    } else if (authUser.email != '') {
      // look for an existing auth record by the external auth record's email
      try {
        authRecord = e.app.findAuthRecordByEmail(collection.id, authUser.email);
      } on Exception catch (err) {
        if (errorAs<NoRowsException>(err) == null) throw e.internalServerError('Failed OAuth2 auth record check.', err);
      }
    }

    // ---------------------------------------------------------------

    final RecordAuthWithOAuth2RequestEvent event = RecordAuthWithOAuth2RequestEvent(e)
      ..collection = collection
      ..providerName = form.provider
      ..providerClient = provider
      ..oAuth2User = authUser
      ..createData = form.createData
      ..record = authRecord
      ..isNewRecord = authRecord == null;

    await e.app.onRecordAuthWithOAuth2Request().trigger(event, (RecordAuthWithOAuth2RequestEvent e) async {
      try {
        await _oauth2Submit(e, externalAuthRel);
      } on Exception catch (err) {
        throw firstApiError(err, e.badRequestError('Failed to authenticate.', err));
      }

      await recordAuthResponse(e, e.record!, mfaMethodOAuth2, <String, Object?>{
        ...e.oAuth2User!.toJson(),
        'isNew': e.isNewRecord,
      });
    });
  }
}

/// How long all requests to the provider can take together.
const Duration _providerTimeout = Duration(seconds: 30);

// -------------------------------------------------------------------

class _RecordOAuth2LoginForm {
  _RecordOAuth2LoginForm(FormData data)
    : createData = data.map('createData'),
      provider = data.string('provider'),
      code = data.string('code'),
      codeVerifier = data.string('codeVerifier'),
      redirectURL = data.string('redirectURL'),
      redirectUrl = data.string('redirectUrl');

  /// Additional data that will be used for creating a new auth record
  /// if an existing OAuth2 account doesn't exist.
  final Map<String, Object?> createData;

  /// The name of the OAuth2 client provider (eg. "google")
  final String provider;

  /// The authorization code returned from the initial request.
  final String code;

  /// The optional PKCE code verifier as part of the code_challenge sent with the initial request.
  final String codeVerifier;

  /// The redirect url sent with the initial request.
  String redirectURL;

  // @todo
  // deprecated: use RedirectURL instead
  // RedirectUrl will be removed after dropping v0.22 support
  final String redirectUrl;

  void validate(Collection collection) => validation.validateAll(<validation.Field>[
    validation.Field('provider', provider, <validation.Rule>[
      validation.required,
      const validation.Length(0, 100),
      validation.By((Object? _) {
        if (collection.oauth2.getProviderConfig(provider) != null) return;
        throw validation.ValidationError(
          'validation_invalid_provider',
          'Provider with name {{.name}} is missing or is not enabled.',
          params: <String, Object?>{'name': provider},
        );
      }),
    ]),
    validation.Field('code', code, const <validation.Rule>[validation.required]),
  ]);
}

/// @todo evaluate if it is still worth keeping as this exists only for backward-compatibility with pre v0.23 versions
bool _oldCanAssignUsername(App txApp, Collection collection, String username) {
  final Field? field = collection.fields.getByName(collection.oauth2.mappedFields.username);
  if (field == null) return false;

  // ensure that the value matches the pattern of the username field (if text)
  if (field is TextField) {
    try {
      field.validatePlainValue(username);
    } on Exception {
      return false;
    }
  }

  // ensure that username is unique
  final Index? index = findSingleColumnUniqueIndex(collection.indexes, field.name);
  if (index == null) return true;
  try {
    return txApp
        .recordQuery(collection)
        .select(<String>['(1)'])
        // it is not required because collection fields are already sanitized
        // but normalize as an extra precaution in case of a custom validator
        .andWhere(uniqueValueExp(index, columnify(field.name), username))
        .limit(1)
        .rows()
        .isEmpty;
  } on Exception {
    return true;
  }
}

Future<void> _oauth2Submit(RecordAuthWithOAuth2RequestEvent e, ExternalAuth? optExternalAuth) async {
  final Collection collection = e.collection!;
  final auth.AuthUser user = e.oAuth2User!;

  // extra check to prevent creating a superuser record via
  // OAuth2 in case the method is used by another action
  if (e.record == null && collection.name == collectionNameSuperusers) {
    throw const AppError('superusers are not allowed to sign-up with OAuth2');
  }

  final Object? avatar = e.record == null ? await _avatarValue(e, collection, user) : null;

  await e.app.runInTransaction((App txApp) async {
    ExternalAuth? externalAuth = optExternalAuth;

    if (e.record == null) {
      final OAuth2KnownFields mapped = collection.oauth2.mappedFields;
      final Map<String, Object?> payload = <String, Object?>{...e.createData};

      // assign the OAuth2 user email only if the user hasn't submitted one
      // (ignore empty/invalid values for consistency with the OAuth2->existing user update flow)
      final Object? email = payload[fieldNameEmail];
      if (email is! String || email == '') payload[fieldNameEmail] = user.email;

      // map known fields (unless the field was explicitly submitted as part of CreateData)
      bool isFree(String name) => name != '' && !payload.containsKey(name);
      if (isFree(mapped.id)) payload[mapped.id] = user.id;
      if (isFree(mapped.name)) payload[mapped.name] = user.name;
      // extra checks for backward compatibility with earlier versions
      if (isFree(mapped.username) && _oldCanAssignUsername(txApp, collection, user.username)) {
        payload[mapped.username] = user.username;
      }
      if (avatar != null && isFree(mapped.avatarURL)) payload[mapped.avatarURL] = avatar;

      final Record created = e.record = await _sendRecordCreateRequest(txApp, e, payload);

      if (created.email() == user.email && !created.verified()) {
        // mark as verified as long as it matches the OAuth2 data (even if the email is empty)
        created.setVerified(true);
        await txApp.save(created);
      }
    } else {
      final Record record = e.record!;
      bool needUpdate = false;

      final bool isLoggedAuthRecord =
          e.auth != null && e.auth!.id == record.id && e.auth!.collection().id == record.collection().id;

      // prevent pre-hijacking with password auth
      //
      // reset the unverified user password in case the record was precreated by a malicious actor
      if (!isLoggedAuthRecord && !record.verified()) {
        needUpdate = true;
        record.setRandomPassword();
      }

      // prevent pre-hijacking with different OAuth2 provider
      //
      // delete all other previous OAuth2 record links for the cases
      // when the user was precreated by malicious OAuth2 auth with custom payload data
      //
      // while this would be also done automatically on unverified -> verified upgrade,
      // doing it manually here ensures that a single unverified record could have
      // max 1 OAuth2 link to prevent further abuse when mixed with other auth flows
      if (!record.verified()) {
        await txApp.deleteAllExternalAuthsByRecord(record);
        externalAuth = null; // clear to allow recreate below
      }

      // update the existing auth record empty email if the OAuth2 user has one
      // (this is in case previously the auth record was created
      // with an OAuth2 provider that didn't return an email address)
      if (record.email() == '' && user.email != '') {
        needUpdate = true;
        record.setEmail(user.email);
      }

      // update the existing auth record verified state
      // (only if the auth record doesn't have an email or the auth record email match with the one of the OAuth2 user)
      if (!record.verified() && (record.email() == '' || record.email() == user.email)) {
        needUpdate = true;
        record.setVerified(true);
      }

      if (needUpdate) await txApp.save(record);
    }

    // create ExternalAuth relation if missing
    if (externalAuth == null) {
      final ExternalAuth rel = newExternalAuth(txApp)
        ..setCollectionRef(e.record!.collection().id)
        ..setRecordRef(e.record!.id)
        ..setProvider(e.providerName)
        ..setProviderId(user.id);
      try {
        await txApp.save(rel);
      } on Exception catch (err) {
        throw AppError('failed to save linked rel: $err', err);
      }
    }
  });
}

/// The value for the avatar field of a new record: the downloaded image for a file field, else the url.
/// Null when there is no avatar, no field for it, or when the client has submitted its own value.
Future<Object?> _avatarValue(RecordAuthWithOAuth2RequestEvent e, Collection collection, auth.AuthUser user) async {
  final String name = collection.oauth2.mappedFields.avatarURL;
  if (name == '' || user.avatarURL == '' || e.createData.containsKey(name)) return null;
  if (collection.fields.getByName(name) is! FileField) return user.avatarURL;
  try {
    // the extra checks are not required because the OAuth2 APIs are trusted vendor
    // but are here to minimize the impact in case the provider is vulnerable
    return await safeFileFromURL(user.avatarURL, const Duration(seconds: 10));
  } catch (err) {
    e.app.logger().warn('Failed to retrieve OAuth2 avatar', <Object?>['error', '$err']);
    return null;
  }
}

/// Creates the record with the handler of the create endpoint, as a request inside of the current one.
Future<Record> _sendRecordCreateRequest(
  App txApp,
  RecordAuthWithOAuth2RequestEvent e,
  Map<String, Object?> payload,
) async {
  final String name = e.collection!.name;
  final String path = '/api/collections/$name/records';
  final DoxRequest base = e.request;

  final RequestEvent event =
      RequestEvent.detached(
          txApp,
          DoxRequest(
            route: base.route,
            uri: base.uri.resolve(path),
            httpHeaders: base.httpHeaders,
            httpRequest: base.httpRequest,
            contentType: base.contentType,
            clientIp: base.clientIp,
            scheme: base.scheme(),
          )..method = 'POST',
        )
        ..auth = e.auth
        ..setAll(e.getAll())
        ..set(requestEventKeyInfoContext, requestInfoContextOAuth2);

  final Map<String, Object?> body = <String, Object?>{};
  final Map<String, List<filesystem.File>> files = <String, List<filesystem.File>>{};
  payload.forEach((String k, Object? v) {
    if (v is filesystem.File) {
      files[k] = <filesystem.File>[v];
    } else {
      body[k] = v;
    }
  });
  event.state
    ..pattern = 'POST $path'
    ..pathValues = <String, String>{'collection': name}
    ..body = body
    ..files = files;

  Record? created;
  await RecordController.store(responseWriteAfterTx: false, optFinalizer: (Record r) => created = r)(event);

  final int status = event.response.status();
  if ((status != 0 && status != 200) || created == null) {
    throw const AppError('failed to create OAuth2 auth record');
  }
  return created!;
}

// -------------------------------------------------------------------

/// safeFileFromURL downloads the file from the specified url and creates a new filesystem File
/// from its content (limited to [defaultMaxBodySize]).
///
/// It has extra host checks to prevent internal network probing requests
/// (aka. disallow loopback, private, multicast, etc. requests).
///
/// NB! The host checks are not perfect and there are probably edge cases that are not covered,
/// so if you plan using with untrusted user URL, consider performing additional whitelist checks.
Future<filesystem.File> safeFileFromURL(String url, Duration timeout) async {
  final HttpClient client = HttpClient()
    ..findProxy = null
    // every connection, also the one of a redirect
    ..connectionFactory = _connectToPublicHost;

  Future<filesystem.File> download() async {
    final Uri uri = Uri.parse(url);
    if (!uri.isScheme('http') && !uri.isScheme('https')) throw AppError('unsupported protocol scheme "${uri.scheme}"');

    final HttpClientRequest req = await client.getUrl(uri);
    req.maxRedirects = 10;
    final HttpClientResponse res = await req.close();
    if (res.statusCode < 200 || res.statusCode > 399) {
      throw AppError('failed to download url $url (${res.statusCode})');
    }

    final BytesBuilder buf = BytesBuilder(copy: false);
    await for (final List<int> chunk in res) {
      buf.add(chunk);
      if (buf.length >= defaultMaxBodySize) break;
    }
    Uint8List bytes = buf.takeBytes();
    if (bytes.length > defaultMaxBodySize) bytes = Uint8List.sublistView(bytes, 0, defaultMaxBodySize);

    return filesystem.newFileFromBytes(bytes, p.posix.basename(url));
  }

  try {
    return await download().timeout(timeout);
  } finally {
    client.close(force: true);
  }
}

/// Connects to the address that was checked, so that a second DNS answer can not change it (dns rebinding).
Future<ConnectionTask<Socket>> _connectToPublicHost(Uri uri, String? proxyHost, int? proxyPort) async {
  final List<InternetAddress> allowed = <InternetAddress>[
    for (final InternetAddress ip in await InternetAddress.lookup(uri.host))
      if (!isInternalIP(ip)) ip,
  ];
  if (allowed.isEmpty) throw AppError('address "${uri.host}" is invalid or resolve to disallowed IP');

  final ConnectionTask<Socket> task = await Socket.startConnect(allowed.first, uri.port);
  if (!uri.isScheme('https')) return task;
  return ConnectionTask.fromSocket<Socket>(
    task.socket.then((Socket s) => SecureSocket.secure(s, host: uri.host)),
    task.cancel,
  );
}

/// Whether [ip] is a loopback, unspecified, private, link-local, multicast or other reserved address.
///
/// Dart: stricter than Go (see docs/DIFFERENCES.md). It also rejects the shared (100.64.0.0/10), benchmarking
/// (198.18.0.0/15), IETF (192.0.0.0/24), "this network" (0.0.0.0/8) and reserved (240.0.0.0/4) IPv4 ranges and the
/// IPv6 addresses that carry an IPv4 address (::ffff:0:0/96, ::/96, 64:ff9b::/96, 2002::/16) when that IPv4
/// address is internal, as well as the local-use NAT64 prefix 64:ff9b:1::/48.
bool isInternalIP(InternetAddress ip) {
  final Uint8List b = ip.rawAddress;
  if (b.length == 4) return _isInternalIPv4(b, 0);

  // :: and ::1
  if (b.take(15).every((int x) => x == 0) && b[15] < 2) return true;
  if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7
  if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return true; // fe80::/10
  if (b[0] == 0xff) return true; // ff00::/8

  // 64:ff9b:1::/48 (local use NAT64)
  if (b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && b[4] == 0 && b[5] == 1) return true;

  final bool zeroPrefix = b.take(10).every((int x) => x == 0);
  // ::ffff:0:0/96 (IPv4-mapped) and ::/96 (IPv4-compatible)
  if (zeroPrefix && ((b[10] == 0xff && b[11] == 0xff) || (b[10] == 0 && b[11] == 0))) {
    return _isInternalIPv4(b, 12);
  }
  // 64:ff9b::/96 (NAT64)
  if (b[0] == 0 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b && b.getRange(4, 12).every((int x) => x == 0)) {
    return _isInternalIPv4(b, 12);
  }
  // 2002::/16 (6to4)
  if (b[0] == 0x20 && b[1] == 0x02) return _isInternalIPv4(b, 2);
  return false;
}

/// Checks the IPv4 address that starts at [i] of [b].
bool _isInternalIPv4(Uint8List b, int i) {
  final int a0 = b[i];
  final int a1 = b[i + 1];
  return a0 == 0 || // 0.0.0.0/8
      a0 == 10 ||
      (a0 == 100 && (a1 & 0xc0) == 64) || // 100.64.0.0/10
      a0 == 127 ||
      (a0 == 169 && a1 == 254) ||
      (a0 == 172 && (a1 & 0xf0) == 16) ||
      (a0 == 192 && a1 == 0 && b[i + 2] == 0) || // 192.0.0.0/24
      (a0 == 192 && a1 == 168) ||
      (a0 == 198 && (a1 & 0xfe) == 18) || // 198.18.0.0/15
      a0 >= 224; // multicast 224.0.0.0/4 and reserved 240.0.0.0/4
}
