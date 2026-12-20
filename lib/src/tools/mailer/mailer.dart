// Ported from: tools/mailer/mailer.go
//
// Dox sends the mails: the classes here are the PocketBase API on top of the transports
// and the MIME builder of dox_mailer.
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dox_core/dox_core.dart' show Dox;
import 'package:dox_mailer/dox_mailer.dart' as dox;

import '../filesystem/mimetype.dart';
import '../hook/hook.dart';
import 'html2text.dart';

export 'sendmail.dart';
export 'smtp.dart' show SMTPClient, smtpAuthLogin, smtpAuthPlain;

/// Address represents a single mail address (Go's net/mail.Address).
class Address {
  const Address(this.address, [this.name = '']);

  /// user@domain
  final String address;

  /// Proper name; may be empty.
  final String name;

  /// String formats the address as a valid RFC 5322 address.
  /// If the address's name contains non-ASCII characters
  /// the name will be rendered according to RFC 2047.
  @override
  String toString() {
    final int at = address.lastIndexOf('@');
    String local = at < 0 ? address : address.substring(0, at);
    // Add quotes if needed
    if (!_dotAtom.hasMatch(local)) local = _quote(local);
    final String s = '<$local@${at < 0 ? '' : address.substring(at + 1)}>';
    if (name == '') return s;
    // If every character is printable ASCII, quoting is simple.
    if (_printable.hasMatch(name)) return '${_quote(name)} $s';
    // Text in an encoded-word in a display-name must not contain certain
    // characters like quotes or parentheses (see RFC 2047 section 5.3).
    // When this is the case encode the name using base64 encoding.
    return name.contains(_special) ? '${_encodeWord(name, _base64)} $s' : '${_encodeWord(name, _qEncode)} $s';
  }

  Map<String, Object?> toJson() => <String, Object?>{'Name': name, 'Address': address};

  static final RegExp _dotAtom = RegExp(r"^(?:[\w!#$%&'*+/=?^`{|}~-]+(?:\.[\w!#$%&'*+/=?^`{|}~-]+)*)?$");
  static final RegExp _printable = RegExp(r'^[\t\x20-\x7E]*$');
  static final RegExp _special = RegExp(r'''["#$%&'(),.:;<>@\[\]^`{|}~]''');

  static String _quote(String s) => '"${s.replaceAllMapped(RegExp(r'["\\]'), (Match m) => '\\${m[0]}')}"';

  static String _base64(List<int> b) => 'b?${base64.encode(b)}';

  static String _qEncode(List<int> bytes) =>
      'q?${bytes.map((int b) {
        if (b == 0x20) return '_';
        final bool plain = b > 0x20 && b < 0x7F && b != 0x3D && b != 0x3F && b != 0x5F;
        return plain ? String.fromCharCode(b) : '=${b.toRadixString(16).toUpperCase().padLeft(2, '0')}';
      }).join()}';

  /// One or more encoded words of at most 75 chars.
  static String _encodeWord(String text, String Function(List<int> bytes) encode) {
    const int max = 75 - '=?utf-8?'.length - '?='.length;
    final List<String> words = <String>[];
    List<int> chunk = <int>[];
    for (final int rune in text.runes) {
      final List<int> next = <int>[...chunk, ...utf8.encode(String.fromCharCode(rune))];
      if (chunk.isNotEmpty && encode(next).length > max) {
        words.add(encode(chunk));
        chunk = utf8.encode(String.fromCharCode(rune));
      } else {
        chunk = next;
      }
    }
    words.add(encode(chunk));
    return words.map((String w) => '=?utf-8?$w?=').join(' ');
  }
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

/// addressesToStrings converts the provided address to a list of serialized RFC 5322 strings.
///
/// To export only the email part of mail.Address, you can set withName to false.
List<String> addressesToStrings(List<Address> addresses, bool withName) => <String>[
  // keep only the email part to avoid wrapping in angle-brackets
  for (final Address a in addresses) withName && a.name != '' ? '$a' : a.address,
];

/// detectReaderMimeType reads the first couple bytes of the reader to detect its MIME type.
///
/// Returns a new combined reader from the partial read + the remaining of the original reader.
Future<(Stream<List<int>>, String)> detectReaderMimeType(Stream<List<int>> r) async {
  final StreamIterator<List<int>> it = StreamIterator<List<int>>(r);
  final BytesBuilder head = BytesBuilder(copy: false);
  while (head.length < readLimit && await it.moveNext()) {
    head.add(it.current);
  }
  final Uint8List first = head.takeBytes();
  Stream<List<int>> all() async* {
    try {
      yield first;
      while (await it.moveNext()) {
        yield it.current;
      }
    } finally {
      await it.cancel();
    }
  }

  return (all(), '${detect(first)}');
}

final RegExp _lineBreaks = RegExp('\r?\n');
String _oneLine(String s) => s.replaceAll(_lineBreaks, '');

/// The Dox message of [m]. With [generateText] a missing plain text is made from the HTML.
Future<dox.Message> toDoxMessage(Message m, {required bool generateText}) async {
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
Future<dox.MimeBuilder> mimeBuilderFor(dox.Message m, {bool includeBcc = false}) async {
  final int size = m.attachments.fold(0, (int n, dox.Attachment a) => max(n, a.bytes.length));
  if (size < 256 << 10) return dox.MimeBuilder();
  return _Built(await _buildInWorker(m, includeBcc));
}

Future<dox.MimeMessage> _buildInWorker(dox.Message m, bool includeBcc) =>
    Dox().compute(() => dox.MimeBuilder().build(m, includeBcc: includeBcc));
