// Ported from: tools/hook/tagged.go
import 'dart:async';

import 'hook.dart';

/// For events that support tags/groups/categories/etc.
/// Usually used together with [TaggedHook].
abstract interface class Tagger {
  List<String> tags();
}

/// A proxy hook which registers handlers that are triggered only if its tags
/// are empty or include at least one of the event data tag(s).
///
/// With tags, the events must implement [Tagger].
class TaggedHook<T extends Event> {
  TaggedHook(this._mainHook, [this._tags = const <String>[]]);

  final Hook<T> _mainHook;
  final List<String> _tags;

  /// Checks if the current hook can be triggered with the provided event data
  /// tags. It returns always true if the hook doesn't have any tags.
  bool canTriggerOn(List<String> tagsToCheck) {
    if (_tags.isEmpty) return true; // match all
    for (final String t in tagsToCheck) {
      if (_tags.contains(t)) return true;
    }
    return false;
  }

  FutureOr<void> Function(T) _wrap(FutureOr<void> Function(T) fn) =>
      _tags.isEmpty
      ? fn
      : (T e) => canTriggerOn((e as Tagger).tags()) ? fn(e) : e.next();

  /// Similar to [Hook.bind] with the difference that the handler function is
  /// invoked only if the event data tags satisfy [canTriggerOn].
  String bind(Handler<T> handler) {
    handler
      ..func = _wrap(handler.func)
      ..batchTags = _tags;
    return _mainHook.bind(handler);
  }

  /// Similar to [Hook.bindFunc] with the difference that the handler function
  /// is invoked only if the event data tags satisfy [canTriggerOn].
  String bindFunc(FutureOr<void> Function(T) fn) =>
      _mainHook.bindFunc(_wrap(fn));

  /// See [Hook.unbind].
  void unbind(List<String> ids) => _mainHook.unbind(ids);

  /// See [Hook.unbindAll].
  void unbindAll() => _mainHook.unbindAll();

  /// See [Hook.length].
  int length() => _mainHook.length();

  /// See [Hook.batchable].
  List<Handler<T>>? get batchable => _mainHook.batchable;

  /// See [Hook.trigger].
  FutureOr<void> trigger(T event, [FutureOr<void> Function(T)? last]) =>
      _mainHook.trigger(event, last);
}
