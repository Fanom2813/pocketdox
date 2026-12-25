// The app of PocketBase's benchmark suite (vendor/pocketbase-benchmarks/main.go of PocketBun) for PocketDox.
// Copy it to bin/ to build it.
import 'package:pocketdox/pocketdox.dart';

void setup(BaseApp app) {
  app.onServe().bindFunc((ServeEvent se) {
    app.settings().logs.maxDays = 0;
    se.router
        .get('/go', (RequestEvent e) {
          final int total = e.get('total') as int? ?? 0;
          return e.json(200, e.app.findRecordsByFilter('posts10k', "title != ''", '-created', total, 0));
        })
        .bindFunc((RequestEvent e) {
          e.set('total', 20);
          return e.next();
        });
    return se.next();
  });
  app.onRecordUpdateRequest(<String>['go']).bindFunc((RecordRequestEvent e) {
    if (e.record!.getString('title') != '') e.record!.set('title', 'go_update');
    return e.next();
  });
}

void main(List<String> args) => runPocketBase(args, setup: setup);
