// No upstream file: the old Microsoft Office formats of the Go library
// github.com/gabriel-vasile/mimetype. Copyright (c) 2018-2020 Gabriel Vasile. MIT licence.
//
// The detectors only see the first 4096 bytes of a file, one char per byte.
import 'dart:math';
import 'dart:typed_data';

enum _Type { generic, installer, doc, ppt, xls, msg }

bool isMsi(String s) => _detect(s) == _Type.installer;

bool isDoc(String s) => _typeOrClsid(s, _Type.doc, const <String>[
  '\x06\x09\x02\x00\x00\x00\x00\x00\xc0\x00\x00\x00\x00\x00\x00\x46',
  '\x00\x09\x02\x00\x00\x00\x00\x00\xc0\x00\x00\x00\x00\x00\x00\x46',
  '\x07\x09\x02\x00\x00\x00\x00\x00\xc0\x00\x00\x00\x00\x00\x00\x46',
]);

bool isMsg(String s) =>
    _typeOrClsid(s, _Type.msg, const <String>['\x0B\x0D\x02\x00\x00\x00\x00\x00\xC0\x00\x00\x00\x00\x00\x00\x46']);

bool isPub(String s) => _clsid(s, '\x01\x12\x02\x00\x00\x00\x00\x00\x00\xC0\x00\x00\x00\x00\x00\x46');

bool isPpt(String s) =>
    _typeOrClsid(s, _Type.ppt, const <String>[
      '\x10\x8d\x81\x64\x9b\x4f\xcf\x11\x86\xea\x00\xaa\x00\xb9\x29\xe8',
      '\x70\xae\x7b\xea\x3b\xfb\xcd\x11\xa9\x03\x00\xaa\x00\x51\x0e\xa3',
    ]) ||
    _subHeader(s, const <String>[
      '\xA0\x46\x1D\xF0', '\x00\x6E\x1E\xF0', '\x0F\x00\xE8\x03', //
    ], 'P\x00o\x00w\x00e\x00r\x00P\x00o\x00i\x00n\x00t\x00 D\x00o\x00c\x00u\x00m\x00e\x00n\x00t');

bool isXls(String s) =>
    _typeOrClsid(s, _Type.xls, const <String>[
      '\x10\x08\x02\x00\x00\x00\x00\x00', '\x20\x08\x02\x00\x00\x00\x00\x00', //
    ]) ||
    _subHeader(s, const <String>[
      '\x09\x08\x10\x00\x00\x06\x05\x00', '\xFD\xFF\xFF\xFF\x10', '\xFD\xFF\xFF\xFF\x1F', //
      '\xFD\xFF\xFF\xFF\x22', '\xFD\xFF\xFF\xFF\x23', '\xFD\xFF\xFF\xFF\x28', '\xFD\xFF\xFF\xFF\x29',
    ], 'W\x00k\x00s\x00S\x00S\x00W\x00o\x00r\x00k\x00B\x00o\x00o\x00k');

bool _subHeader(String s, List<String> sigs, String name) =>
    s.length >= 520 &&
    (sigs.any((String sig) => s.startsWith(sig, 512)) ||
        s.length > 1152 && s.substring(1152, min(4096, s.length)).contains(name));

bool _typeOrClsid(String s, _Type want, List<String> clsids) {
  final _Type found = _detect(s);
  return found == want || found == _Type.generic && clsids.any((String c) => _clsid(s, c));
}

int _u32(String s, int i) =>
    s.codeUnitAt(i) | s.codeUnitAt(i + 1) << 8 | s.codeUnitAt(i + 2) << 16 | s.codeUnitAt(i + 3) << 24;

bool _clsid(String s, String clsid) {
  if (s.length < 512) return false;
  final int sector = s[26] == '\x04' && s[27] == '\x00' ? 4096 : 512;
  final int at = sector * (1 + _u32(s, 48)) + 80;
  return s.length > at + 16 && s.startsWith(clsid, at);
}

_Type _detect(String s) {
  if (s.length < 512 || !s.startsWith('\xD0\xCF\x11\xE0\xA1\xB1\x1A\xE1')) return _Type.generic;
  return _Cdf.parse(Uint8List.fromList(s.codeUnits))?.detect() ?? _Type.generic;
}

/// One directory entry.
typedef _Entry = ({String name, int type, int left, int right, int child, int first, int size, String uuid});

/// A reader for the compound document format, for truncated files too.
class _Cdf {
  _Cdf._(this.data, this.sector, this.shortSector, this.minStd);

  static _Cdf? parse(Uint8List raw) {
    final ByteData d = ByteData.sublistView(raw);
    final int p2 = d.getUint16(30, Endian.little), shortP2 = d.getUint16(32, Endian.little);
    if (p2 > 20 || shortP2 > 20 || p2 < 7) return null;
    final _Cdf c = _Cdf._(d, 1 << p2, 1 << shortP2, d.getUint32(56, Endian.little));
    c._buildSat(d.getInt32(68, Endian.little), d.getUint32(72, Endian.little));
    c._buildShortSat(d.getInt32(60, Endian.little));
    c._readDir(c._long(d.getInt32(48, Endian.little), 0));
    return c;
  }

  final ByteData data;
  final int sector;
  final int shortSector;
  final int minStd;

  /// The next sector of each sector.
  final List<int> _sat = <int>[];
  final List<int> _shortSat = <int>[];
  final List<_Entry> _dir = <_Entry>[];
  _Entry? _rootEntry;

  int _id(int at) => data.getInt32(at, Endian.little);

  /// The byte range of a sector, or null when it is not in the data.
  (int, int)? _range(int id) {
    final int start = sector * (1 + id);
    final int end = min(start + sector, data.lengthInBytes);
    return id < 0 || end - start < 4 ? null : (start, end);
  }

  void _buildSat(int firstMaster, int masters) {
    final List<int> secs = <int>[];
    for (int i = 0; i < 109 && _id(76 + 4 * i) >= 0; i++) {
      secs.add(_id(76 + 4 * i));
    }
    final int perSector = sector ~/ 4 - 1;
    final int maxIds = data.lengthInBytes ~/ sector + 1;
    int id = firstMaster;
    for (int j = 0; j < masters && id >= 0; j++) {
      final (int, int)? r = _range(id);
      if (r == null) break;
      int k = 0;
      while (k < perSector && r.$1 + 4 * k + 4 <= r.$2 && _id(r.$1 + 4 * k) >= 0 && secs.length <= maxIds) {
        secs.add(_id(r.$1 + 4 * k++));
      }
      if (k < perSector || r.$1 + 4 * perSector + 4 > r.$2) break;
      id = _id(r.$1 + 4 * perSector);
    }
    for (final int s in secs) {
      final (int, int)? r = _range(s);
      if (r == null) break;
      for (int at = r.$1; at + 4 <= r.$2; at += 4) {
        _sat.add(_id(at));
      }
      if (r.$2 - r.$1 < sector) break;
    }
  }

  void _buildShortSat(int first) {
    for (final int id in _chain(first)) {
      final (int, int)? r = _range(id);
      if (r == null) return;
      for (int at = r.$1; at + 4 <= r.$2; at += 4) {
        _shortSat.add(_id(at));
      }
    }
  }

  /// The sectors of a stream. A chain that is longer than the file is a loop.
  Iterable<int> _chain(int id) sync* {
    int left = data.lengthInBytes ~/ sector + 1;
    while (id >= 0 && id < _sat.length && left-- > 0) {
      yield id;
      id = _sat[id];
    }
  }

  Uint8List _long(int first, int length) {
    final BytesBuilder out = BytesBuilder(copy: false);
    for (final int id in _chain(first)) {
      final (int, int)? r = _range(id);
      if (r == null) break;
      out.add(Uint8List.sublistView(data, r.$1, r.$2));
    }
    return _limit(out.takeBytes(), length);
  }

  static Uint8List _limit(Uint8List b, int length) =>
      length > 0 && length < b.length ? Uint8List.sublistView(b, 0, length) : b;

  late final Uint8List _pool = switch (_rootEntry) {
    final _Entry e when e.first >= 0 => _long(e.first, e.size),
    _ => Uint8List(0),
  };

  Uint8List _short(int id, int length) {
    final BytesBuilder out = BytesBuilder(copy: false);
    while (id >= 0 && (id + 1) * shortSector <= _pool.length) {
      out.add(Uint8List.sublistView(_pool, id * shortSector, (id + 1) * shortSector));
      if (length > 0 && out.length >= length || out.length >= _pool.length) break;
      id = id < _shortSat.length ? _shortSat[id] : -1;
    }
    return _limit(out.takeBytes(), length);
  }

  void _readDir(Uint8List raw) {
    final ByteData d = ByteData.sublistView(raw);
    for (int at = 0; at + 128 <= raw.length; at += 128) {
      final int length = min(d.getUint16(at + 64, Endian.little), 64) ~/ 2;
      final StringBuffer name = StringBuffer();
      for (int j = 0; j < length && d.getUint16(at + 2 * j, Endian.little) != 0; j++) {
        name.writeCharCode(raw[at + 2 * j]);
      }
      _dir.add((
        name: name.toString(),
        type: raw[at + 66],
        left: d.getInt32(at + 68, Endian.little),
        right: d.getInt32(at + 72, Endian.little),
        child: d.getInt32(at + 76, Endian.little),
        first: d.getInt32(at + 116, Endian.little),
        size: d.getUint32(at + 120, Endian.little),
        uuid: String.fromCharCodes(raw, at + 80, at + 96),
      ));
      if (_rootEntry == null && _dir.last.type == 5) _rootEntry = _dir.last;
    }
  }

  /// The entries of the root storage, or all of them without a valid tree.
  late final List<_Entry> _children = _readChildren();

  List<_Entry> _readChildren() {
    final int child = _rootEntry?.child ?? -1;
    if (child < 0 || child >= _dir.length) return _dir;
    final List<int> stack = <int>[child];
    final List<_Entry> out = <_Entry>[];
    while (stack.isNotEmpty && out.length <= _dir.length) {
      final int id = stack.removeLast();
      if (id < 0 || id >= _dir.length) continue;
      out.add(_dir[id]);
      stack
        ..add(_dir[id].left)
        ..add(_dir[id].right);
    }
    return out;
  }

  _Type detect() {
    if (_rootEntry?.uuid == '\x84\x10\x0c\x00\x00\x00\x00\x00\xc0\x00\x00\x00\x00\x00\x00\x46') return _Type.installer;
    for (final String name in const <String>['\x05SummaryInformation', '\x05DocumentSummaryInformation']) {
      for (final _Entry e in _children) {
        if (e.type != 2 || e.name != name) continue;
        final String app = _appName(
          e.size < minStd && (_rootEntry?.first ?? -1) >= 0 ? _short(e.first, e.size) : _long(e.first, e.size),
        ).toUpperCase();
        for (final MapEntry<String, _Type> t in _apps.entries) {
          if (app.contains(t.key)) return t.value;
        }
        for (final _Entry c in _children) {
          for (final MapEntry<String, _Type> t in _names.entries) {
            if (c.name.toUpperCase().contains(t.key)) return t.value;
          }
        }
        return _Type.generic;
      }
    }
    for (final _Entry e in _children) {
      final _Type? t = _sections[(e.name, e.type)];
      if (t != null) return t;
    }
    return _Type.generic;
  }

  static const Map<String, _Type> _apps = <String, _Type>{
    'WORD': _Type.doc,
    'EXCEL': _Type.xls,
    'POWERPOINT': _Type.ppt,
    'ADVANCED INSTALLER': _Type.installer,
    'INSTALLSHIELD': _Type.installer,
    'MICROSOFT PATCH COMPILER': _Type.installer,
    'NANT': _Type.installer,
    'WINDOWS INSTALLER': _Type.installer,
  };

  static const Map<String, _Type> _names = <String, _Type>{
    'BOOK': _Type.xls,
    'WORKBOOK': _Type.xls,
    'WORDDOCUMENT': _Type.doc,
    'POWERPOINT': _Type.ppt,
    'DIGITALSIGNATURE': _Type.installer,
  };

  static const Map<(String, int), _Type> _sections = <(String, int), _Type>{
    ('Book', 2): _Type.xls,
    ('Workbook', 2): _Type.xls,
    ('WordDocument', 2): _Type.doc,
    ('PowerPoint Document', 2): _Type.ppt,
    ('__properties_version1.0', 2): _Type.msg,
    ('__recip_version1.0_#00000000', 1): _Type.msg,
  };

  /// The "name of application" property of a summary stream.
  static String _appName(Uint8List stream) {
    if (stream.length < 48) return '';
    final ByteData d = ByteData.sublistView(stream);
    final int at = d.getUint32(44, Endian.little);
    if (at + 8 > stream.length) return '';
    final int length = d.getUint32(at, Endian.little), count = d.getUint32(at + 4, Endian.little);
    if (at + length > stream.length || count > 1 << 16 || 8 + 8 * count > length) return '';
    for (int i = 0; i < count; i++) {
      if (d.getUint32(at + 8 + 8 * i, Endian.little) != 0x12) continue;
      final int off = d.getUint32(at + 12 + 8 * i, Endian.little);
      if (off + 8 > length) return '';
      final int type = d.getUint32(at + off, Endian.little);
      final int step = type & 0x1000 != 0 ? 0 : const <int, int>{0x1e: 1, 0x1f: 2}[type & 0xfff] ?? 0;
      final int start = off + 8, end = start + d.getUint32(at + off + 4, Endian.little) * step;
      if (step == 0 || end > length) return '';
      final StringBuffer out = StringBuffer();
      for (int p = start; p + step <= end && stream[at + p] != 0; p += step) {
        final int c = stream[at + p];
        if (c >= 0x20 && c < 0x7f) out.writeCharCode(c);
      }
      return out.toString();
    }
    return '';
  }
}
