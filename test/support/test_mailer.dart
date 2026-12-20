// Ported from: tests/mailer.go
import 'package:pocketdox/src/tools/mailer/mailer.dart';

/// TestMailer is a mock [Mailer] implementation.
class TestMailer implements Mailer {
  final List<Message> _messages = <Message>[];

  /// send implements the [Mailer] interface.
  @override
  Future<void> send(Message m) async {
    _messages.add(m);
  }

  /// reset clears any previously test collected data.
  void reset() {
    _messages.clear();
  }

  /// totalSend returns the total number of sent messages.
  int totalSend() => _messages.length;

  /// messages returns a shallow copy of all of the collected test messages.
  List<Message> messages() => List<Message>.of(_messages);

  /// firstMessage returns the first sent message.
  ///
  /// Returns an empty Message if there are no sent messages.
  /// (Go returns a struct copy; Dart returns the same instance.)
  Message firstMessage() => _messages.isEmpty ? Message() : _messages.first;

  /// lastMessage returns the last sent message.
  ///
  /// Returns an empty Message if there are no sent messages.
  Message lastMessage() => _messages.isEmpty ? Message() : _messages.last;
}
