// Dart only: the parts of Go's net.ParseIP and net/netip that PocketBase uses.

import 'dart:typed_data';

/// Returns the 4 or 16 bytes of an IP address, or null when it is not valid.
///
/// A zone (`fe80::1%eth0`) is accepted only with [allowZone].
Uint8List? parseAddr(String s, {bool allowZone = false}) {
  if (s.length > 100) return null;
  if (!s.contains(':')) return _parseV4(s);
  final int zone = s.indexOf('%');
  if (zone >= 0) {
    if (!allowZone || zone == s.length - 1) return null;
    return _parseV6(s.substring(0, zone));
  }
  return _parseV6(s);
}

/// Same as Go's `net.ParseIP(s) != nil`.
bool isIP(String s) => parseAddr(s) != null;

Uint8List? _parseV4(String s) {
  final Uint8List out = Uint8List(4);
  int part = 0, digits = 0, value = 0;
  for (int i = 0; i < s.length; i++) {
    final int c = s.codeUnitAt(i);
    if (c == 0x2E) {
      if (digits == 0 || part == 3) return null;
      out[part++] = value;
      digits = value = 0;
      continue;
    }
    final int d = c ^ 0x30;
    // no leading zeros
    if (d > 9 || digits == 1 && value == 0) return null;
    value = value * 10 + d;
    digits++;
    if (value > 255) return null;
  }
  if (part != 3 || digits == 0) return null;
  out[3] = value;
  return out;
}

final RegExp _hex = RegExp(r'^[0-9a-fA-F]{1,4}$');

Uint8List? _parseV6(String s) {
  final int gap = s.indexOf('::');
  if (gap >= 0 && s.indexOf('::', gap + 1) >= 0) return null;

  List<int>? groups(String part, {required bool last}) {
    final List<int> bytes = <int>[];
    if (part.isEmpty) return bytes;
    final List<String> items = part.split(':');
    for (int i = 0; i < items.length; i++) {
      final String item = items[i];
      if (last && i == items.length - 1 && item.contains('.')) {
        final Uint8List? v4 = _parseV4(item);
        if (v4 == null) return null;
        bytes.addAll(v4);
      } else {
        if (!_hex.hasMatch(item)) return null;
        final int v = int.parse(item, radix: 16);
        bytes
          ..add(v >> 8)
          ..add(v & 0xFF);
      }
    }
    return bytes;
  }

  if (gap < 0) {
    final List<int>? b = groups(s, last: true);
    return b == null || b.length != 16 ? null : Uint8List.fromList(b);
  }
  final List<int>? head = groups(s.substring(0, gap), last: false);
  final List<int>? tail = groups(s.substring(gap + 2), last: true);
  if (head == null || tail == null || head.length + tail.length > 14) {
    return null;
  }
  return Uint8List(16)
    ..setAll(0, head)
    ..setAll(16 - tail.length, tail);
}

/// An IP network in the CIDR form, eg. `10.0.0.0/8`.
final class Prefix {
  const Prefix._(this.address, this.bits);

  final Uint8List address;
  final int bits;

  /// Same as `netip.ParsePrefix`. Returns null when [s] is not valid.
  static Prefix? tryParse(String s) {
    final int slash = s.lastIndexOf('/');
    if (slash < 0) return null;
    final Uint8List? address = parseAddr(s.substring(0, slash));
    final String bitsText = s.substring(slash + 1);
    if (address == null || !_bits.hasMatch(bitsText)) return null;
    final int bits = int.parse(bitsText);
    return bits > address.length * 8 ? null : Prefix._(address, bits);
  }

  static final RegExp _bits = RegExp(r'^(?:0|[1-9]\d{0,2})$');

  /// Whether the [ip] bytes are in the network. An IPv4 address is never in an
  /// IPv6 network, and the other way round.
  bool contains(Uint8List ip) {
    if (ip.length != address.length) return false;
    final int whole = bits >> 3;
    for (int i = 0; i < whole; i++) {
      if (ip[i] != address[i]) return false;
    }
    final int rest = bits & 7;
    if (rest == 0) return true;
    final int mask = 0xFF << (8 - rest) & 0xFF;
    return (ip[whole] ^ address[whole]) & mask == 0;
  }
}
