// Ported from: tools/mailer/sendmail.go
//
// Sent by the SendmailTransport of dox_mailer. Unlike in Go the mail has the attachments
// too, and both the HTML and the text when both are set.
import 'dart:io';

import 'package:dox_mailer/dox_mailer.dart' as dox;
import 'package:path/path.dart' as p;

import '../errors.dart';
import 'mailer.dart';

/// Sendmail defines a mail client that sends emails via the "sendmail" *nix command.
///
/// This client is usually recommended only for development and testing.
class Sendmail extends HookedMailer {
  @override
  Future<void> deliver(Message m) async {
    final String path = await _findSendmailPath();
    final dox.Message message = await toDoxMessage(m, generateText: false);
    await dox.SendmailTransport(
      path: path,
      mode: dox.SendmailMode.pipe,
      mime: await mimeBuilderFor(message, includeBcc: true),
    ).send(message);
  }
}

Future<String> _findSendmailPath() async {
  final List<String> options = <String>[
    '/usr/sbin/sendmail',
    '/usr/bin/sendmail',
    for (final String dir in (Platform.environment['PATH'] ?? '').split(Platform.isWindows ? ';' : ':'))
      if (p.isAbsolute(dir)) p.join(dir, 'sendmail'),
  ];
  for (final String path in options) {
    final FileStat info = await FileStat.stat(path);
    // it must be executable
    if (info.type == FileSystemEntityType.file && info.mode & 0x49 != 0) return path;
  }
  throw const MessageException('failed to locate a sendmail executable path');
}
