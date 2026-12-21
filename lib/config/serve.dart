// Ported from: apis/serve.go (the ServeConfig)
import 'dart:async';

import 'package:pocketdox/src/core/base.dart';
import 'package:pocketdox/src/core/errors.dart';

/// Prepares the app of an isolate (hooks, routes, plugins) before its bootstrap.
///
/// It goes to the other isolates, so it must be a top level or static function.
typedef AppSetup = FutureOr<void> Function(BaseApp app);

/// ServeConfig defines a configuration struct for [serve].
class ServeConfig {
  const ServeConfig({
    this.showStartBanner = false,
    this.httpAddr = '',
    this.httpsAddr = '',
    this.certificateDomains = const <String>[],
    this.allowedOrigins = const <String>['*'],
    this.isolates,
  });

  /// ShowStartBanner indicates whether to show or hide the server start console message.
  final bool showStartBanner;

  /// HttpAddr is the TCP address to listen for the HTTP server (eg. "127.0.0.1:80").
  final String httpAddr;

  /// HttpsAddr is the TCP address to listen for the HTTPS server (eg. "127.0.0.1:443").
  final String httpsAddr;

  /// Optional domains list to use when issuing the TLS certificate.
  ///
  /// If not set, the host from the bound server address will be used.
  ///
  /// For convenience, for each "non-www" domain a "www" entry and
  /// redirect will be automatically added.
  final List<String> certificateDomains;

  /// AllowedOrigins is an optional list of CORS origins (default to "*").
  final List<String> allowedOrigins;

  /// The number of isolates (threads) that answer requests. Default: twice the CPUs the process may use, from 2 to 8.
  final int? isolates;

  /// The address of the app itself. With HTTPS the HTTP one only redirects.
  String get mainAddr => httpsAddr == '' ? httpAddr : httpsAddr;

  /// The names for the certificate, without the implicit "www" ones.
  List<String> get _ownNames =>
      certificateDomains.isEmpty ? <String>[splitAddr(mainAddr).$1 ?? ''] : certificateDomains;

  /// The "www" names that are redirected to the name without it.
  List<String> get wwwNames => <String>[
    for (final String host in _ownNames)
      if (!host.startsWith('www.') && !_ownNames.contains('www.$host')) 'www.$host',
  ];

  /// All host names of the server.
  List<String> get hostNames => <String>[..._ownNames, ...wwwNames];
}

/// The host and port of an address like "127.0.0.1:8090", ":http" or "[::1]:443".
(String?, int) splitAddr(String addr) {
  final int colon = addr.lastIndexOf(':');
  final String portText = colon < 0 ? '' : addr.substring(colon + 1);
  final int? port = switch (portText) {
    '' || 'http' => 80,
    'https' => 443,
    _ => int.tryParse(portText),
  };
  if (port == null) throw AppError('listen tcp: invalid address "$addr"');
  String host = colon < 0 ? addr : addr.substring(0, colon);
  if (host.startsWith('[') && host.endsWith(']')) host = host.substring(1, host.length - 1);
  return (host == '' ? null : host, port);
}
