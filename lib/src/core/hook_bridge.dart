// Dart only: binds the model hooks to the more specific record and collection
// hooks. Go repeats this code 26 times in record_model.go and collection_model.go.
import '../tools/hook/hook.dart';
import 'app_hooks.dart';
import 'events.dart';
import 'future_or.dart';

/// Makes every [model] hook trigger its [pick]ed hook with the event of [convert], and keeps both in sync.
/// [convert] gives null for the models of other types.
void bridgeModelHook<M extends ModelEvent, E extends AppEvent>(
  Hook<M> model,
  String id,
  Hook<E> Function(HookSet hooks) pick,
  E? Function(M me) convert,
  void Function(ModelEvent me, E e) syncModel,
  void Function(E e, ModelEvent me) syncEvent,
) {
  model.bind(
    Handler<M>(
      id: id,
      priority: -99,
      func: (M me) {
        final E? event = convert(me);
        if (event == null) return me.next();
        return withDefer(
          () => pick(me.app.hooks).trigger(event, (E e) {
            syncModel(me, e);
            return withDefer(me.next, () => syncEvent(e, me));
          }),
          () => syncModel(me, event),
        );
      },
    ),
  );
}
