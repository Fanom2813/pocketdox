// Dart only: the Dox config of PocketDox.
import 'dart:math';

import 'package:dox_core/dox_core.dart';

import 'package:pocketdox/app/exception_handler.dart';
import 'package:pocketdox/app/http/middleware/body_limit.middleware.dart' show maxRequestBody;
import 'package:pocketdox/providers/pocket_provider.dart';
import 'package:pocketdox/providers/realtime_provider.dart';
import 'package:pocketdox/routes/pocket_router.dart';
import 'package:pocketdox/src/tools/security/security.dart';

/// The config of a Dox app with PocketDox in it. Your own [routers], [providers] and [container] work as in every
/// Dox app, and your routes win over the ones of PocketDox. See docs/dox.md.
class PocketConfig extends AppConfig {
  PocketConfig({
    PocketProvider? provider,
    List<DoxProvider> providers = const <DoxProvider>[],
    List<Router> routers = const <Router>[],
    String? appKey,
    super.host,
    int port = 0,
    int? isolates,
    String? certificatePath,
    String? keyPath,
    super.container,
    super.globalMiddleware,
    super.dtos,
    super.validationMessages,
    super.cors,
    super.logger,
    super.cache,
    super.session,
    super.openApi,
    super.webSocketAllowedOrigins,
    super.exceptionHandler = const PocketExceptionHandler(),
    // higher defaults to accommodate large file uploads/downloads
    super.bodyTimeout = const Duration(minutes: 5),
    // (Go uses the ReadTimeout of apis/serve.go. After a slow query Dox closes the connections that were idle for this long
    // before it reads them, so with its 30 seconds a client could get a reset for a request that it had just sent)
    super.idleTimeout = const Duration(minutes: 5),
    super.shutdownTimeout = const Duration(seconds: 1),
  }) : super(
         // Dox signs sessions and links with it. PocketBase has neither, so only your own routes may need a fixed one.
         appKey: appKey ?? randomString(32),
         serverPort: port,
         http2: certificatePath != null,
         tls: certificatePath == null ? null : TlsOptions(certificatePath: certificatePath, keyPath: keyPath!),
         // One isolate per CPU that the process may use (taskset, cpuset and a cgroup quota count,
         // Platform.numberOfProcessors does not). More of them take turns on the CPUs, and the requests of the one
         // that waits are late (benchmark on 3 CPUs, 3 or 6 isolates: p99 5 or 13 ms, scripts up to 34% faster with 3).
         // The Dart VM runs at most 8 isolates of one program at the same time, more only cost memory.
         totalIsolate: isolates ?? min(max(Processors.available, 2), 8),
         // (the realtime one needs the app of the first)
         providers: <DoxProvider>[
           if (provider != null) ...<DoxProvider>[provider, RealtimeProvider(allowedOrigins: provider.allowedOrigins)],
           ...providers,
         ],
         // (Dox takes the first one of two equal routes)
         routers: <Router>[...routers, PocketRouter()],
       );

  // the limits depend on the collections, so Dox gets the current ones for every request
  @override
  int get maxBodySize => maxRequestBody();

  @override
  int get maxMultipartSize => maxRequestBody();
}
