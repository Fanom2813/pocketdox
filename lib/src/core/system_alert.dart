// Ported from: core/system_alert.go
import 'dart:convert';

import '../tools/mailer/mailer.dart' as mailer;
import 'base.dart';
import 'errors.dart';
import 'record_model.dart';
import 'record_model_auth.dart';
import 'record_model_superusers.dart';

// Escapes the same characters as Go's html/template does in a text.
const HtmlEscape _esc = HtmlEscape(HtmlEscapeMode.element);

/// sendSystemAlertToAllSuperusers sends a system error alert to all superusers.
///
/// note: internal for now until there is clarity around the planned log level alerts.
Future<void> sendSystemAlertToAllSuperusers(App app, String subject, String details) async {
  final List<Object> alertErrors = <Object>[];
  for (final Record superuser in app.findAllRecords(collectionNameSuperusers)) {
    try {
      await sendSystemAlert(app, superuser, subject, details);
    } catch (e) {
      alertErrors.add(e);
    }
  }
  final Object? err = joinErrors(alertErrors);
  if (err != null) throw err;
}

/// sendSystemAlert sends a system error alert to a single superuser.
///
/// note: internal for now until there is clarity around the planned log level alerts.
Future<void> sendSystemAlert(App app, Record superuser, String subject, String details) async {
  if (!superuser.isSuperuser()) {
    throw const AppError('system alerts can be sent only to superusers');
  }
  if (subject == '' || details == '') {
    throw const AppError('system alerts subject and details are required');
  }

  final String appName = app.settings().meta.appName;
  await app.newMailClient().send(
    mailer.Message(
      from: mailer.Address(app.settings().meta.senderAddress, app.settings().meta.senderName),
      to: <mailer.Address>[mailer.Address(superuser.email())],
      subject: '[$appName system alert] ${_esc.convert(subject)}',
      html: _systemAlertHTML(appName, details),
    ),
  );
}

String _systemAlertHTML(String appName, String details) => '''
<!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd">
<html xmlns="http://www.w3.org/1999/xhtml">
<head>
    <meta http-equiv="Content-Type" content="text/html; charset=UTF-8" />
    <meta name="viewport" content="width=device-width,initial-scale=1" />
    <style>
        body, html {
            padding: 0;
            margin: 0;
            border: 0;
            color: #16161a;
            background: #fff;
            font-size: 14px;
            line-height: 20px;
            font-weight: normal;
            font-family: Source Sans Pro, sans-serif, emoji;
        }
        body {
            padding: 20px 30px;
        }
        p {
            display: block;
            margin: 10px 0;
            font-family: inherit;
        }
        small {
            font-size: 12px;
            line-height: 16px;
        }
        strong {
            font-weight: bold;
        }
        em, i {
            font-style: italic;
        }
        a {
            color: inherit;
        }
        .alert {
        	padding: 15px;
        	background: #e4e8ec;
        	border-radius: 5px;
        	white-space: pre-wrap;
        }
    </style>
</head>
<body>
	<p>${_esc.convert(appName)} system alert occurred:</p>
	<p class="alert"><strong>${_esc.convert(details)}</strong></p>
	<p>For more information you could explore the logs in the dashboard of your application.</p>
</body>
</html>
''';
