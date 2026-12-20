// Ported from: apis/record_auth_impersonate.go
import 'package:pocketdox/app/services/record_auth.service.dart';
import 'package:pocketdox/app/services/record_auth_response.service.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/event_request.dart';
import 'package:pocketdox/src/core/record_model.dart';
import 'package:pocketdox/src/core/record_tokens.dart';
import 'package:pocketdox/src/forms/form_data.dart';
import 'package:pocketdox/src/tools/validation/validation.dart' as validation;

/// POST /api/collections/{collection}/impersonate/{id}
abstract final class ImpersonateController {
  // note: for now allow superusers but it may change in the future to allow access
  // also to users with "Manage API" rule access depending on the use cases that will arise
  static Future<void> store(RequestEvent e) async {
    if (!e.hasSuperuserAuth()) throw e.forbiddenError();

    final Collection collection = findAuthCollection(e);

    final Record record;
    try {
      record = e.app.findRecordById(collection, e.pathValue('id'));
    } on Exception catch (err) {
      throw e.notFoundError('', err);
    }

    // the optional custom token duration in seconds
    final int duration;
    try {
      duration = FormData.of(e).integer('duration');
    } on Exception catch (err) {
      throw e.badRequestError('An error occurred while loading the submitted data.', err);
    }
    try {
      await validation.validateAll(<validation.Field>[
        validation.Field('duration', duration, const <validation.Rule>[validation.Min(0)]),
      ]);
    } on Exception catch (err) {
      throw e.badRequestError('An error occurred while validating the submitted data.', err);
    }

    final String token;
    try {
      token = record.newStaticAuthToken(Duration(seconds: duration));
    } on Exception catch (err) {
      throw e.internalServerError('Failed to generate static auth token', err);
    }

    await recordAuthResponse(e, record, '', null, token: token);
  }
}
