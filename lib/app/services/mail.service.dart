// Dart only: the mails of Dox with the mail settings of PocketBase, see docs/mail.md.
import 'package:dox_mailer/dox_mailer.dart' as dox;

import 'package:pocketdox/providers/pocket_provider.dart';
import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/tools/mailer/mailer.dart';

/// Sends the mails of Dox (`Mail.send()`, mailables, notifications) like the ones of PocketBase: with the SMTP server
/// of the settings, and the `onMailerSend` hooks.
class PocketTransport extends dox.Transport {
  @override
  Future<dox.SentMessage> send(dox.Message message) async {
    final BaseApp app = PocketProvider.app;
    List<Address> addresses(List<dox.Address> list) => <Address>[
      for (final dox.Address a in list) Address(a.email, a.name ?? ''),
    ];
    final Map<String, Stream<List<int>>> files = <String, Stream<List<int>>>{};
    final Map<String, Stream<List<int>>> inline = <String, Stream<List<int>>>{};
    for (final dox.Attachment a in message.attachments) {
      await a.load();
      final Map<String, Stream<List<int>>> to = a.isInline ? inline : files;
      String name = a.cid ?? a.filename;
      // (PocketBase has one file for a name)
      for (int i = 2; to.containsKey(name); i++) {
        name = '$i-${a.filename}';
      }
      to[name] = Stream<List<int>>.value(a.bytes);
    }
    await app.newMailClient().send(
      Message(
        from: message.from == null
            ? Address(app.settings().meta.senderAddress, app.settings().meta.senderName)
            : addresses(<dox.Address>[message.from!]).single,
        to: addresses(message.to),
        cc: addresses(message.cc),
        bcc: addresses(message.bcc),
        subject: message.subject,
        text: message.text ?? '',
        html: message.html ?? '',
        headers: Map<String, String>.of(message.headers),
        attachments: files,
        inlineAttachments: inline,
        replyTo: addresses(message.replyTo),
        tags: message.tags,
        metadata: message.metadata,
      ),
    );
    return dox.SentMessage(message);
  }
}
