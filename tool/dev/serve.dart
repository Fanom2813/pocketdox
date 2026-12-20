// Dart only: starts the server on a data directory, for manual checks until the CLI is there.
import 'package:pocketdox/src/apis/serve.dart';
import 'package:pocketdox/src/core/base.dart';

Future<void> main(List<String> args) async {
  final BaseApp app = BaseApp(BaseAppConfig(dataDir: args[0]));
  await app.bootstrap();
  await serve(app, ServeConfig(httpAddr: args[1], showStartBanner: true, isolates: int.parse(args[2])));
}
