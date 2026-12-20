// Ported from: forms/test_email_send.go
import '../core/base.dart';
import '../core/errors.dart';
import '../core/field.dart';
import '../core/record_model.dart';
import '../core/record_model_superusers.dart';
import '../mails/record.dart';
import '../tools/types/types.dart';
import '../tools/validation/validation.dart' as validation;
import 'form_data.dart';

const String testTemplateVerification = 'verification';
const String testTemplatePasswordReset = 'password-reset';
const String testTemplateEmailChange = 'email-change';
const String testTemplateOTP = 'otp';
const String testTemplateAuthAlert = 'login-alert';

/// TestEmailSend is a email template test request form.
class TestEmailSend {
  TestEmailSend(this.app);

  final App app;

  String email = '';
  String template = '';
  String collection = ''; // optional, fallbacks to _superusers

  void load(Map<String, Object?> body) {
    final FormData data = FormData(body);
    email = data.string('email');
    template = data.string('template');
    collection = data.string('collection');
  }

  /// Validate makes the form validatable by implementing [validation.Validatable] interface.
  void validate() => validation.validateAll(<validation.Field>[
    validation.Field('collection', collection, <validation.Rule>[
      const validation.Length(1, 255),
      validation.By(_checkAuthCollection),
    ]),
    validation.Field('email', email, const <validation.Rule>[
      validation.required,
      validation.Length(1, 255),
      validation.emailFormat,
    ]),
    validation.Field('template', template, const <validation.Rule>[
      validation.required,
      validation.In(<Object?>[
        testTemplateVerification,
        testTemplatePasswordReset,
        testTemplateEmailChange,
        testTemplateOTP,
        testTemplateAuthAlert,
      ]),
    ]),
  ]);

  void _checkAuthCollection(Object? _) {
    if (collection == '') return; // nothing to check
    try {
      if (app.findCollectionByNameOrId(collection).isAuth()) return;
    } on Exception {
      // not found
    }
    throw const validation.ValidationError(
      'validation_invalid_auth_collection',
      'Must be a valid auth collection id or name.',
    );
  }

  /// Submit validates and sends a test email to the form email address.
  Future<void> submit() async {
    validate();

    final Collection c = app.findCollectionByNameOrId(collection == '' ? collectionNameSuperusers : collection);
    final Record record = newRecord(c);
    for (final Field field in c.fields) {
      if (!field.hidden) record.set(field.name, '__pb_test_${field.name}__');
    }
    record
      ..refreshTokenKey()
      ..setEmail(email);

    await switch (template) {
      testTemplateVerification => sendRecordVerification(app, record),
      testTemplatePasswordReset => sendRecordPasswordReset(app, record),
      testTemplateEmailChange => sendRecordChangeEmail(app, record, email),
      testTemplateOTP => sendRecordOTP(app, record, '_PB_TEST_OTP_ID_', '123456'),
      testTemplateAuthAlert => sendRecordAuthAlert(app, record, '${nowDateTime()} - TEST_IP TEST_USER_AGENT'),
      _ => throw AppError('unknown template $template'),
    };
  }
}
