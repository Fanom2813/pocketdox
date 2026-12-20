// Ported from: cmd/serve.go
import 'dart:async';

import 'package:pocketdox/src/serve.dart';
import '../core/base.dart';
import 'command.dart';

/// NewServeCommand creates and returns new command responsible for
/// starting the default PocketBase web server.
///
/// [setup] prepares the apps of the other isolates.
Command newServeCommand(BaseApp app, {required bool showStartBanner, AppSetup? setup}) {
  final Command command = Command(
    use: 'serve [domain(s)]',
    short: 'Starts the web server (default to 127.0.0.1:8090 if no domain is specified)',
    run: (Command c, List<String> args) async {
      String httpAddr = c.persistentFlags.getString('http');
      String httpsAddr = c.persistentFlags.getString('https');
      // set default listener addresses if at least one domain is specified
      if (args.isNotEmpty) {
        if (httpAddr == '') httpAddr = '0.0.0.0:80';
        if (httpsAddr == '') httpsAddr = '0.0.0.0:443';
      } else if (httpAddr == '') {
        httpAddr = '127.0.0.1:8090';
      }
      final int isolates = c.persistentFlags.getInt('isolates');
      await serve(
        app,
        ServeConfig(
          httpAddr: httpAddr,
          httpsAddr: httpsAddr,
          showStartBanner: showStartBanner,
          allowedOrigins: c.persistentFlags.getStringSlice('origins'),
          certificateDomains: args,
          isolates: isolates > 0 ? isolates : null,
        ),
        setup: setup,
      );
      // the server runs until Dox gets a signal, which also ends the process
      await Completer<void>().future;
    },
  );

  command.persistentFlags
    ..stringSliceVar('origins', const <String>['*'], 'CORS allowed domain origins list')
    ..stringVar(
      'http',
      '',
      'TCP address to listen for the HTTP server\n(if domain args are specified - default to 0.0.0.0:80, otherwise - default to 127.0.0.1:8090)',
    )
    ..stringVar(
      'https',
      '',
      'TCP address to listen for the HTTPS server\n(if domain args are specified - default to 0.0.0.0:443, otherwise - default to empty string, aka. no TLS)\nThe incoming HTTP traffic also will be auto redirected to the HTTPS version',
    )
    // not in PocketBase, where the Go runtime decides it
    ..intVar('isolates', 0, 'the number of threads that answer requests (default one per CPU, up to 8)');

  return command;
}
