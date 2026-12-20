// Ported from: tools/subscriptions/message.go
import 'dart:convert';
import 'dart:typed_data';

/// A client's channel data.
class Message {
  Message({required this.name, required this.data});

  final String name;

  /// The content, usually JSON text.
  final Uint8List data;

  /// The part that is the same for every client of a broadcast.
  late final Uint8List _body = () {
    final BytesBuilder b = BytesBuilder(copy: false)
      ..add(utf8.encode('event:$name\ndata:'))
      ..add(data)
      ..add(const <int>[10, 10]);
    return b.takeBytes();
  }();

  /// The message in the SSE format, in one buffer.
  Uint8List toSSE(String eventId) {
    final Uint8List head = utf8.encode('id:$eventId\n');
    return Uint8List(head.length + _body.length)
      ..setAll(0, head)
      ..setAll(head.length, _body);
  }

  /// The message for a WebSocket: the JSON text `["name", data]`. Data that is not JSON becomes a string.
  late final Uint8List socketText = () {
    final String text = utf8.decode(data, allowMalformed: true);
    bool isJson = true;
    try {
      jsonDecode(text);
    } on FormatException {
      isJson = false;
    }
    return utf8.encode('[${jsonEncode(name)},${isJson ? text : jsonEncode(text)}]');
  }();

  /// Writes the message in the SSE format with one `add` to [w].
  void writeSSE(Sink<List<int>> w, String eventId) => w.add(toSSE(eventId));

  Map<String, String> toJson() => <String, String>{
    'name': name,
    'data': base64.encode(data),
  };
}
