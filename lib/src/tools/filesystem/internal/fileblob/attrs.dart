// Ported from: tools/filesystem/internal/fileblob/attrs.go
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../../errors.dart';

const String attrsExt = '.attrs';

const MessageException errAttrsExt = MessageException('file extension ".attrs" is reserved');

/// xattrs stores extended attributes for an object. The format is like
/// filesystem extended attributes, see
/// https://www.freedesktop.org/wiki/CommonExtendedAttributes.
class XAttrs {
  XAttrs({
    this.cacheControl = '',
    this.contentDisposition = '',
    this.contentEncoding = '',
    this.contentLanguage = '',
    this.contentType = '',
    this.metadata = const <String, String>{},
    this.md5,
  });

  factory XAttrs.fromJson(Map<String, Object?> json) {
    String text(String key) => json[key] as String? ?? '';
    final String md5 = text('md5');
    return XAttrs(
      cacheControl: text('user.cache_control'),
      contentDisposition: text('user.content_disposition'),
      contentEncoding: text('user.content_encoding'),
      contentLanguage: text('user.content_language'),
      contentType: text('user.content_type'),
      metadata: (json['user.metadata'] as Map<String, Object?>?)?.cast<String, String>() ?? const <String, String>{},
      md5: md5 == '' ? null : base64.decode(md5),
    );
  }

  final String cacheControl;
  final String contentDisposition;
  final String contentEncoding;
  final String contentLanguage;
  final String contentType;
  final Map<String, String> metadata;
  Uint8List? md5;

  Map<String, Object?> toJson() => <String, Object?>{
    'user.cache_control': cacheControl,
    'user.content_disposition': contentDisposition,
    'user.content_encoding': contentEncoding,
    'user.content_language': contentLanguage,
    'user.content_type': contentType,
    'user.metadata': metadata,
    'md5': base64.encode(md5 ?? const <int>[]),
  };
}

/// setAttrs creates a "path.attrs" file along with blob to store the attributes,
/// it uses JSON format.
Future<void> setAttrs(String path, XAttrs xa) async {
  final File f = File('$path$attrsExt');
  try {
    await f.writeAsBytes(JsonUtf8Encoder().convert(xa));
  } on FileSystemException {
    await f.delete().then<void>((_) {}, onError: (_) {});
    rethrow;
  }
}

/// getAttrs looks at the "path.attrs" file to retrieve the attributes and
/// decodes them into a xattrs struct. It doesn't return error when there is no
/// such .attrs file.
Future<XAttrs> getAttrs(String path) async {
  try {
    return XAttrs.fromJson(jsonDecode(await File('$path$attrsExt').readAsString()) as Map<String, Object?>);
  } on PathNotFoundException {
    // Handle gracefully for non-existent .attr files.
    return XAttrs(contentType: 'application/octet-stream');
  }
}
