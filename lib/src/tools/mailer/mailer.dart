// Ported from: tools/mailer/mailer.go
// Ported from: tools/mailer/smtp.go
// Ported from: tools/mailer/sendmail.go
//
// The mail API of PocketBase. Dox writes and sends the mails, with any of its transports, see docs/mail.md.
// Differences from Go (github.com/domodwyer/mailyak):
//  - no answer in 30 seconds is an error (Go waits without an end)
//  - HTML and text are a multipart/alternative, with the inline files in a multipart/related (Go puts everything in a
//    multipart/mixed). With sendmail too, where Go sends only one of them and no attachments
//  - normal attachments have no Content-ID, so `cid:` links need an inline attachment
//  - a custom header replaces a standard header with the same name (Go sends both)
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show Dox;
import 'package:dox_mailer/dox_mailer.dart' as dox;
import 'package:path/path.dart' as p;

import '../errors.dart';
import '../filesystem/mimetype.dart';
import '../hook/hook.dart';
import 'html2text.dart';

const String smtpAuthPlain = 'PLAIN';
const String smtpAuthLogin = 'LOGIN';

/// Address represents a single mail address (Go's net/mail.Address).
class Address {
  const Address(this.address, [this.name = '']);

  /// user@domain
  final String address;

  /// Proper name; may be empty.
  final String name;

  /// Only for people to read. The mail gets the one of Dox, which also encodes other characters.
  @override
  String toString() => name == '' ? '<$address>' : '"$name" <$address>';

  Map<String, Object?> toJson() => <String, Object?>{'Name': name, 'Address': address};
}

/// Message defines a generic email message struct.
class Message {
  Message({
    this.from = const Address(''),
    List<Address>? to,
    List<Address>? bcc,
    List<Address>? cc,
    this.subject = '',
    this.html = '',
    this.text = '',
    Map<String, String>? headers,
    Map<String, Stream<List<int>>>? attachments,
    Map<String, Stream<List<int>>>? inlineAttachments,
    this.replyTo = const <Address>[],
    this.tags = const <String>[],
    this.metadata = const <String, String>{},
  }) : to = to ?? <Address>[],
       bcc = bcc ?? <Address>[],
       cc = cc ?? <Address>[],
       headers = headers ?? <String, String>{},
       attachments = attachments ?? <String, Stream<List<int>>>{},
       inlineAttachments = inlineAttachments ?? <String, Stream<List<int>>>{};

  Address from;
  List<Address> to;
  List<Address> bcc;
  List<Address> cc;
  String subject;
  String html;
  String text;
  Map<String, String> headers;
  Map<String, Stream<List<int>>> attachments;
  Map<String, Stream<List<int>>> inlineAttachments;

  /// From Dox: the addresses for answers, and what some mail services use for their reports.
  List<Address> replyTo;
  List<String> tags;
  Map<String, String> metadata;

  Map<String, Object?> toJson() => <String, Object?>{
    'from': from,
    'to': to,
    'bcc': bcc,
    'cc': cc,
    'subject': subject,
    'html': html,
    'text': text,
    'headers': headers,
    'attachments': <String, Object?>{for (final String k in attachments.keys) k: null},
    'inlineAttachments': <String, Object?>{for (final String k in inlineAttachments.keys) k: null},
  };
}

/// Mailer defines a base mail client interface.
abstract interface class Mailer {
  /// Send sends an email with the provided Message.
  Future<void> send(Message message);
}

/// SendInterceptor is optional interface for registering mail send hooks.
abstract interface class SendInterceptor implements Mailer {
  Hook<SendEvent> onSend();
}

class SendEvent extends Event {
  SendEvent(this.message);

  Message message;
}

/// What the mail clients share: the hook, and the call of it around the real sending.
abstract class HookedMailer implements SendInterceptor {
  Hook<SendEvent>? _onSend;

  /// OnSend implements [SendInterceptor].
  @override
  Hook<SendEvent> onSend() => _onSend ??= Hook<SendEvent>();

  /// Send implements [Mailer].
  @override
  Future<void> send(Message m) async {
    final Hook<SendEvent>? hook = _onSend;
    if (hook == null) return deliver(m);
    await hook.trigger(SendEvent(m), (SendEvent e) => deliver(e.message));
  }

  /// Sends the mail without the hook.
  Future<void> deliver(Message m);
}

final RegExp _lineBreaks = RegExp('\r?\n');
String _oneLine(String s) => s.replaceAll(_lineBreaks, '');

/// The Dox message of [m]. With [generateText] a missing plain text is made from the HTML.
Future<dox.Message> _toDox(Message m, {required bool generateText}) async {
  List<dox.Address> addresses(List<Address> list) => <dox.Address>[
    for (final Address a in list)
      if (_oneLine(a.address) != '') _toDoxAddress(a),
  ];
  Future<dox.Attachment> attachment(String name, Stream<List<int>> data, {required bool inline}) async {
    final BytesBuilder bytes = BytesBuilder(copy: false);
    await data.forEach(bytes.add);
    final Uint8List all = bytes.takeBytes();
    return dox.Attachment(all, name, contentType: '${detect(all)}', cid: inline ? name : null);
  }

  final String text = m.text == '' && generateText ? html2Text(m.html) : m.text;
  return dox.Message(
    from: _toDoxAddress(m.from),
    to: addresses(m.to),
    cc: addresses(m.cc),
    bcc: addresses(m.bcc),
    subject: _oneLine(m.subject),
    text: text == '' && m.html != '' ? null : text,
    html: m.html == '' ? null : m.html,
    attachments: <dox.Attachment>[
      for (final MapEntry<String, Stream<List<int>>> e in m.attachments.entries)
        await attachment(e.key, e.value, inline: false),
      for (final MapEntry<String, Stream<List<int>>> e in m.inlineAttachments.entries)
        await attachment(e.key, e.value, inline: true),
    ],
    headers: <String, String>{
      for (final MapEntry<String, String> e in m.headers.entries) _oneLine(e.key): _oneLine(e.value),
    },
    replyTo: addresses(m.replyTo),
    tags: m.tags,
    metadata: m.metadata,
  );
}

dox.Address _toDoxAddress(Address a) => dox.Address(_oneLine(a.address), a.name == '' ? null : _oneLine(a.name));

/// A MIME builder that gives an already built text, so that mails with big attachments
/// can be encoded by a worker.
class _Built implements dox.MimeBuilder {
  _Built(this._mime);
  final dox.MimeMessage _mime;

  @override
  dox.MimeMessage build(dox.Message message, {bool includeBcc = false}) => _mime;
}

/// The builder for [m]: a worker encodes the attachments when they are big.
Future<dox.MimeBuilder> _mimeBuilder(dox.Message m, {bool includeBcc = false}) async {
  final int size = m.attachments.fold(0, (int n, dox.Attachment a) => max(n, a.bytes.length));
  if (size < 256 << 10) return dox.MimeBuilder();
  return _Built(await _buildInWorker(m, includeBcc));
}

Future<dox.MimeMessage> _buildInWorker(dox.Message m, bool includeBcc) =>
    Dox().compute(() => dox.MimeBuilder().build(m, includeBcc: includeBcc));

/// Sends with any transport of Dox, eg. `DoxMailer(ResendTransport(apiKey: '...'))`.
class DoxMailer extends HookedMailer {
  DoxMailer(this.transport);

  final dox.Transport transport;

  @override
  Future<void> deliver(Message m) async => transport.send(await _toDox(m, generateText: true));
}

/// SMTPClient defines a SMTP mail client structure that implements [Mailer].
class SMTPClient extends HookedMailer {
  SMTPClient({
    this.host = '',
    this.port = 0,
    this.username = '',
    this.password = '',
    this.tls = false,
    this.authMethod = '',
    this.localName = '',
  });

  bool tls;
  int port;
  String host;
  String username;
  String password;

  /// SMTP auth method to use
  /// (if not explicitly set, defaults to "PLAIN")
  String authMethod;

  /// LocalName is optional domain name used for the EHLO/HELO exchange
  /// (if not explicitly set, defaults to "localhost").
  ///
  /// This is required only by some SMTP servers, such as Gmail SMTP-relay.
  String localName;

  bool get _hasAuth => username != '' || password != '';

  @override
  Future<void> deliver(Message m) async {
    final dox.Message message = await _toDox(m, generateText: true);
    final dox.MimeBuilder mime = await _mimeBuilder(message);
    if (tls) return _send(message, mime, dox.SmtpEncryption.tls);

    // STARTTLS is used when the server has it, like in Go
    try {
      await _send(message, mime, dox.SmtpEncryption.starttls);
    } on dox.MailException catch (e) {
      // this comes before the login, so nothing was sent
      if (!e.message.endsWith('does not support STARTTLS')) rethrow;
      // without TLS the password may only go to this computer
      if (_hasAuth && !const <String>['localhost', '127.0.0.1', '::1'].contains(host)) {
        throw const MessageException('unencrypted connection');
      }
      await _send(message, mime, dox.SmtpEncryption.none);
    }
  }

  Future<void> _send(dox.Message message, dox.MimeBuilder mime, dox.SmtpEncryption encryption) => dox.SmtpTransport(
    host: host,
    port: port,
    username: _hasAuth ? username : null,
    password: _hasAuth ? password : null,
    encryption: encryption,
    auth: authMethod == smtpAuthLogin ? dox.SmtpAuth.login : dox.SmtpAuth.plain,
    localDomain: localName == '' ? 'localhost' : localName.replaceAll(RegExp('[\r\n]'), ''),
    mime: mime,
  ).send(message);
}

/// Sendmail defines a mail client that sends emails via the "sendmail" *nix command.
///
/// This client is usually recommended only for development and testing.
class Sendmail extends HookedMailer {
  @override
  Future<void> deliver(Message m) async {
    final String path = await _findSendmailPath();
    final dox.Message message = await _toDox(m, generateText: false);
    await dox.SendmailTransport(
      path: path,
      mode: dox.SendmailMode.pipe,
      mime: await _mimeBuilder(message, includeBcc: true),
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
