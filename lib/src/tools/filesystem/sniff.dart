// No upstream file: Go's net/http DetectContentType and mime.TypeByExtension.
// Copyright 2011 The Go Authors. BSD licence.
import 'dart:math';

/// The number of bytes that [detectContentType] looks at.
const int sniffLen = 512;

/// DetectContentType implements the algorithm described at https://mimesniff.spec.whatwg.org/
/// to determine the Content-Type of the given data. It always returns a valid MIME type.
String detectContentType(List<int> data) {
  final String s = String.fromCharCodes(data, 0, min(data.length, sniffLen));
  final String text = s.replaceFirst(_leadingSpace, '');
  if (_html.hasMatch(text)) return 'text/html; charset=utf-8';
  if (text.startsWith('<?xml')) return 'text/xml; charset=utf-8';
  for (final (String sig, String type) in _signatures) {
    if (s.startsWith(sig)) return type;
  }
  if (s.length >= 12) {
    final String? type = switch ((s.substring(0, 4), s.substring(8, 12))) {
      ('RIFF', 'WEBP') when s.startsWith('VP', 12) => 'image/webp',
      ('FORM', 'AIFF') => 'audio/aiff',
      ('RIFF', 'AVI ') => 'video/avi',
      ('RIFF', 'WAVE') => 'audio/wave',
      _ => _isMp4(s) ? 'video/mp4' : null,
    };
    if (type != null) return type;
  }
  if (s.startsWith('\x1A\x45\xDF\xA3')) return 'video/webm';
  if (s.length > 35 && s.startsWith('LP', 34)) return 'application/vnd.ms-fontobject';
  for (final (String sig, String type) in _lateSignatures) {
    if (s.startsWith(sig)) return type;
  }
  return text.contains(_binary) ? 'application/octet-stream' : 'text/plain; charset=utf-8';
}

final RegExp _leadingSpace = RegExp('^[\t\n\x0c\r ]+');
final RegExp _binary = RegExp('[\x00-\x08\x0B\x0E-\x1A\x1C-\x1F]');
final RegExp _html = RegExp(
  '^<(?:!DOCTYPE HTML|HTML|HEAD|SCRIPT|IFRAME|H1|DIV|FONT|TABLE|A|STYLE|TITLE|B|BODY|BR|P|!--)[ >]',
  caseSensitive: false,
);

bool _isMp4(String s) {
  final int size = s.codeUnitAt(0) << 24 | s.codeUnitAt(1) << 16 | s.codeUnitAt(2) << 8 | s.codeUnitAt(3);
  if (s.length < size || size % 4 != 0 || !s.startsWith('ftyp', 4)) return false;
  for (int i = 8; i < size; i += 4) {
    // the bytes 12 to 15 are the minor version
    if (i != 12 && s.startsWith('mp4', i)) return true;
  }
  return false;
}

const List<(String, String)> _signatures = <(String, String)>[
  ('%PDF-', 'application/pdf'),
  ('%!PS-Adobe-', 'application/postscript'),
  ('\xFE\xFF', 'text/plain; charset=utf-16be'),
  ('\xFF\xFE', 'text/plain; charset=utf-16le'),
  ('\xEF\xBB\xBF', 'text/plain; charset=utf-8'),
  ('\x00\x00\x01\x00', 'image/x-icon'),
  ('\x00\x00\x02\x00', 'image/x-icon'),
  ('BM', 'image/bmp'),
  ('GIF87a', 'image/gif'),
  ('GIF89a', 'image/gif'),
  ('\x89PNG\r\n\x1A\n', 'image/png'),
  ('\xFF\xD8\xFF', 'image/jpeg'),
  ('ID3', 'audio/mpeg'),
  ('OggS\x00', 'application/ogg'),
  ('MThd\x00\x00\x00\x06', 'audio/midi'),
];

const List<(String, String)> _lateSignatures = <(String, String)>[
  ('\x00\x01\x00\x00', 'font/ttf'),
  ('OTTO', 'font/otf'),
  ('ttcf', 'font/collection'),
  ('wOFF', 'font/woff'),
  ('wOF2', 'font/woff2'),
  ('\x1F\x8B\x08', 'application/x-gzip'),
  ('PK\x03\x04', 'application/zip'),
  ('Rar!\x1A\x07\x00', 'application/x-rar-compressed'),
  ('Rar!\x1A\x07\x01\x00', 'application/x-rar-compressed'),
  ('\x00asm', 'application/wasm'),
];

/// TypeByExtension returns the MIME type associated with the file extension [ext]
/// (with the leading dot), or an empty text. It knows the built in types of Go, not
/// the ones of the operating system.
String typeByExtension(String ext) => _types[ext.toLowerCase()] ?? '';

const Map<String, String> _types = <String, String>{
  '.ai': 'application/postscript',
  '.apk': 'application/vnd.android.package-archive',
  '.apng': 'image/apng',
  '.avif': 'image/avif',
  '.bin': 'application/octet-stream',
  '.bmp': 'image/bmp',
  '.com': 'application/octet-stream',
  '.css': 'text/css; charset=utf-8',
  '.csv': 'text/csv; charset=utf-8',
  '.doc': 'application/msword',
  '.docx': 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  '.ehtml': 'text/html; charset=utf-8',
  '.eml': 'message/rfc822',
  '.eps': 'application/postscript',
  '.exe': 'application/octet-stream',
  '.flac': 'audio/flac',
  '.gif': 'image/gif',
  '.gz': 'application/gzip',
  '.htm': 'text/html; charset=utf-8',
  '.html': 'text/html; charset=utf-8',
  '.ico': 'image/vnd.microsoft.icon',
  '.ics': 'text/calendar; charset=utf-8',
  '.jfif': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.jpg': 'image/jpeg',
  '.js': 'text/javascript; charset=utf-8',
  '.json': 'application/json',
  '.m4a': 'audio/mp4',
  '.mjs': 'text/javascript; charset=utf-8',
  '.mp3': 'audio/mpeg',
  '.mp4': 'video/mp4',
  '.oga': 'audio/ogg',
  '.ogg': 'audio/ogg',
  '.ogv': 'video/ogg',
  '.opus': 'audio/ogg',
  '.pdf': 'application/pdf',
  '.pjp': 'image/jpeg',
  '.pjpeg': 'image/jpeg',
  '.png': 'image/png',
  '.ppt': 'application/vnd.ms-powerpoint',
  '.pptx': 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  '.ps': 'application/postscript',
  '.rdf': 'application/rdf+xml',
  '.rtf': 'application/rtf',
  '.shtml': 'text/html; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.text': 'text/plain; charset=utf-8',
  '.tif': 'image/tiff',
  '.tiff': 'image/tiff',
  '.txt': 'text/plain; charset=utf-8',
  '.vtt': 'text/vtt; charset=utf-8',
  '.wasm': 'application/wasm',
  '.wav': 'audio/wav',
  '.weba': 'audio/webm',
  '.webm': 'video/webm',
  '.webp': 'image/webp',
  '.xbl': 'text/xml; charset=utf-8',
  '.xbm': 'image/x-xbitmap',
  '.xht': 'application/xhtml+xml',
  '.xhtml': 'application/xhtml+xml',
  '.xls': 'application/vnd.ms-excel',
  '.xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  '.xml': 'text/xml; charset=utf-8',
  '.xsl': 'text/xml; charset=utf-8',
  '.zip': 'application/zip',
};
