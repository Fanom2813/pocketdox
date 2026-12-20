// Your own compiled Dart code next to the JavaScript in pb_hooks.
//
//   dart build cli -t example/main.dart
import 'package:pocketdox/pocketdox.dart';

// It runs once in every isolate of the server, so it must be a top-level or static function.
Future<void> setup(BaseApp app) async {
  app.onServe().bindFunc((ServeEvent se) {
    se.router.get('/hello/{name}', (RequestEvent e) => e.json(200, <String, Object?>{'hello': e.pathValue('name')}));
    se.router
        .get('/private', (RequestEvent e) => e.json(200, <String, Object?>{'id': e.auth!.id}))
        .bind(<Handler<RequestEvent>>[requireAuth()]);
    return se.next();
  });

  app.onRecordCreate(<String>['demo2']).bindFunc((RecordEvent e) {
    e.record!.set('title', '${e.record!.getString('title')}!');
    return e.next();
  });
}

void main(List<String> args) => runPocketBase(args, setup: setup);
