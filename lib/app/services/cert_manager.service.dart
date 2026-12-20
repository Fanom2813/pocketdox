// No upstream file: golang.org/x/crypto/acme/autocert, the way PocketBase uses it in apis/serve.go.
//
// Differences: Go gets the certificate of a name in the first TLS handshake for it, while that visitor waits, and can
// use port 443 alone. Dox takes one certificate (for all names) from two files. So the server starts at once, with a
// self-signed certificate when there is no other one, and this class gets the real one through port 80 in the
// background. Dox loads it without a restart.
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:pocketdox/src/native/shared.dart';
import 'package:pocketdox/src/tools/acme/acme.dart';
import 'package:pocketdox/src/tools/acme/x509.dart';
import 'package:pocketdox/src/tools/security/jwt_keys.dart';

const String _challengePath = '/.well-known/acme-challenge/';

/// The answers for the challenges. Shared, because another isolate does the work.
final SharedStore _answers = SharedStore('@pocketdox:acme:');

class CertManager {
  CertManager({required this.dir, required List<String> names, String? directoryURL})
    : names = names.where(_canHaveCertificate).toList(),
      directoryURL = directoryURL ?? Platform.environment['PB_ACME_DIRECTORY'] ?? letsEncryptURL;

  /// Where the keys and the certificate are.
  final String dir;

  /// The public host names of the server. The first one is required, the server goes on without the others.
  final List<String> names;

  /// The certificate authority. The env variable PB_ACME_DIRECTORY sets another one, eg. for tests.
  final String directoryURL;

  String get certificatePath => p.join(dir, 'certificate.pem');
  String get keyPath => p.join(dir, 'certificate_key.pem');

  Timer? _timer;
  HttpServer? _server;
  bool _closed = false;

  /// Makes sure that there is a certificate to start with. Returns false when it is only a self-signed one.
  Future<bool> prepare() async {
    await Directory(dir).create(recursive: true);
    _onlyOwner(dir);
    final CertificateInfo? stored = await _stored();
    if (stored != null && DateTime.now().isBefore(stored.notAfter)) return !stored.selfSigned;
    final BigInt key = newECPrivateKey();
    await _save(createSelfSignedCertificate(names, key), key);
    return false;
  }

  Future<CertificateInfo?> _stored() async {
    try {
      final CertificateInfo info = CertificateInfo.parse(await File(certificatePath).readAsString());
      // a stop between the two files of [_save] leaves files that do not belong together
      return info.matches(parseECPrivateKeyFromPEM(await File(keyPath).readAsString())) ? info : null;
    } on Exception {
      return null;
    }
  }

  Future<void> _save(String certificate, BigInt key) async {
    for (final (String path, String text) in <(String, String)>[
      (keyPath, encodeECPrivateKey(key)),
      (certificatePath, certificate),
    ]) {
      await File('$path.tmp').writeAsString(text, flush: true);
      await File('$path.tmp').rename(path);
    }
  }

  /// Answers on port 80: the challenges, and a redirect to HTTPS for everything else.
  Future<void> serveHTTP(String? host, int port) async {
    final HttpServer server = _server = await HttpServer.bind(host ?? InternetAddress.anyIPv6, port);
    server.listen(_handleHTTP, onError: (Object _) {});
  }

  Future<void> _handleHTTP(HttpRequest req) async {
    final HttpResponse res = req.response;
    try {
      final String path = req.uri.path;
      final bool reads = req.method == 'GET' || req.method == 'HEAD';
      String body = '';
      if (path.startsWith(_challengePath)) {
        final String? answer = _answers.getRaw(path.substring(_challengePath.length));
        res.statusCode = answer == null ? 404 : 200;
        body = answer ?? 'acme/autocert: certificate cache miss\n';
      } else if (!reads) {
        res.statusCode = 400;
        body = 'Use HTTPS\n';
      } else {
        final String host = _withoutPort(req.headers.value('host') ?? '');
        if (!_validHost.hasMatch(host)) {
          res.statusCode = 400;
          body = 'Use HTTPS\n';
        } else {
          final String url = 'https://$host${req.uri.hasAuthority ? req.uri.path : req.uri}';
          res
            ..statusCode = 302
            ..headers.set('location', url);
        }
      }
      res.headers.contentType = ContentType.text;
      if (req.method != 'HEAD') res.write(body);
      await res.close();
    } on Exception {
      // the client is gone
    }
  }

  /// Gets the certificate when that is necessary, and again before it ends. [onNew] must load it.
  void start({required Future<void> Function() onNew, required void Function(String message, Object? error) log}) {
    if (names.isEmpty) return; // eg. localhost or an IP address
    int failures = 0;

    Future<void> check() async {
      Duration next;
      try {
        final CertificateInfo? now = await _stored();
        if (now == null || now.selfSigned || !now.names.contains(names.first) || _untilRenewal(now) <= Duration.zero) {
          await _obtain(log);
          await onNew();
        }
        failures = 0;
        next = _untilRenewal((await _stored())!);
      } catch (err) {
        // the authority counts failed requests, so wait longer each time
        next = const <Duration>[Duration(minutes: 1), Duration(minutes: 10), Duration(hours: 1)][min(failures++, 2)];
        log('Failed to get a TLS certificate, next try in ${next.inMinutes} min', err);
      }
      if (_closed) return;
      // (a timer does not count the time in which the computer sleeps)
      _timer = Timer(next < const Duration(hours: 12) ? next : const Duration(hours: 12), check);
    }

    unawaited(check());
  }

  /// The same rule as autocert: in the last third of its life, but not more than 30 days before the end.
  Duration _untilRenewal(CertificateInfo c) {
    final Duration life = c.notAfter.difference(c.notBefore);
    final Duration before = life ~/ 3 < const Duration(days: 30) ? life ~/ 3 : const Duration(days: 30);
    final Duration left = c.notAfter.subtract(before).difference(DateTime.now());
    return left < Duration.zero ? Duration.zero : left;
  }

  Future<void> _obtain(void Function(String message, Object? error) log) async {
    final File accountFile = File(p.join(dir, 'acme_account+key')); // the same file as Go's
    BigInt accountKey;
    try {
      accountKey = parseECPrivateKeyFromPEM(await accountFile.readAsString());
    } on Exception {
      accountKey = newECPrivateKey();
      await accountFile.writeAsString(encodeECPrivateKey(accountKey), flush: true);
    }

    List<String> wanted = names;
    while (true) {
      final BigInt key = newECPrivateKey();
      try {
        await _save(await _run(directoryURL, accountKey, key, wanted), key);
        return;
      } on AcmeError catch (err) {
        // eg. "www." in front of the domain has no DNS entry
        if (err.name == '' || err.name == names.first || !wanted.contains(err.name)) rethrow;
        log('The TLS certificate will not have the name ${err.name}', err);
        wanted = <String>[
          for (final String n in wanted)
            if (n != err.name) n,
        ];
      }
    }
  }

  /// The signatures take some time, so they must not run in an isolate that answers requests.
  static Future<String> _run(String url, BigInt accountKey, BigInt key, List<String> names) => Isolate.run(() async {
    final AcmeClient client = AcmeClient(url, accountKey);
    final List<String> tokens = <String>[];
    try {
      return await client.obtain(
        names,
        key,
        publish: (String token, String answer) {
          tokens.add(token);
          _answers.setRaw(token, answer);
        },
      );
    } finally {
      client.close();
      tokens.forEach(_answers.remove);
    }
  });

  Future<void> close() async {
    _closed = true;
    _timer?.cancel();
    await _server?.close(force: true);
  }
}

/// Only public names: not localhost, not an IP address.
bool _canHaveCertificate(String name) =>
    RegExp(r'^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$').hasMatch(name) && InternetAddress.tryParse(name) == null;

final RegExp _validHost = RegExp(r'^([a-zA-Z0-9._-]+|\[[0-9a-fA-F:.]+\])$');

String _withoutPort(String host) => host.replaceFirst(RegExp(r':\d*$'), '');

void _onlyOwner(String path) {
  if (Platform.isWindows) return;
  final Pointer<Utf8> name = path.toNativeUtf8();
  try {
    DynamicLibrary.process().lookupFunction<
      Int32 Function(Pointer<Utf8>, Uint32),
      int Function(Pointer<Utf8>, int)
    >('chmod')(name, 448 /* 0700 */);
  } finally {
    malloc.free(name);
  }
}
