// Partial port of: core/base.go (missing: see base.dart)
import 'dart:io';

import '../tools/hook/hook.dart';
import '../tools/mailer/mailer.dart' as mailer;
import 'base.dart';
import 'events.dart';
import 'settings_model.dart';

/// Returns a new SMTP or Sendmail client based on the settings of [app].
mailer.Mailer createMailClient(App app) {
  final SMTPConfig smtp = app.settings().smtp;
  final mailer.SendInterceptor client = smtp.enabled
      ? mailer.SMTPClient(
          host: smtp.host,
          port: smtp.port,
          username: smtp.username,
          password: smtp.password,
          tls: smtp.tls,
          authMethod: smtp.authMethod,
          localName: smtp.localName,
        )
      : mailer.Sendmail();

  // register the app level hook
  client.onSend().bind(
    Handler<mailer.SendEvent>(
      id: '__pbMailerOnSend__',
      func: (mailer.SendEvent e) => app.onMailerSend().trigger(
        MailerEvent()
          ..app = app
          ..mailer_ = client
          ..message = e.message,
        (MailerEvent ae) {
          e.message = ae.message;

          // print the mail in the console to assist with the debugging
          if (app.isDev()) stdout.writeln('\x1b[90m${_formatMail(ae.message)}\x1b[0m');

          // send the mail with the new mailer in case it was replaced
          return identical(client, ae.mailer_) ? e.next() : ae.mailer_.send(e.message);
        },
      ),
    ),
  );

  return client;
}

String _formatMail(mailer.Message m) {
  final String date = DateTime.now().toIso8601String().substring(0, 19).replaceAll('-', '/').replaceAll('T', ' ');
  final StringBuffer log = StringBuffer('$date Mail sent\n')
    ..write('├─ From: ${m.from}\n')
    ..write('├─ To: ${m.to}\n')
    ..write('├─ Cc: ${m.cc}\n')
    ..write('├─ Bcc: ${m.bcc}\n')
    ..write('├─ Subject: ${m.subject}\n');
  if (m.attachments.isNotEmpty) log.write('├─ Attachments: ${m.attachments.keys.toList()}\n');
  if (m.inlineAttachments.isNotEmpty) log.write('├─ InlineAttachments: ${m.inlineAttachments.keys.toList()}\n');

  const String indentation = '        ';
  final bool hasText = m.text != '';
  final String body = (hasText ? m.text : m.html).trim().replaceAll('\n', '\n$indentation');
  log.write('└─ ${hasText ? 'Text' : 'HTML'}:\n$indentation$body');
  return log.toString();
}
