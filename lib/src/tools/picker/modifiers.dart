// Ported from: tools/picker/modifiers.go

import '../cast.dart';
import '../errors.dart';
import '../tokenizer/tokenizer.dart';
import 'excerpt_modifier.dart';

typedef ModifierFactoryFunc = Modifier Function(List<String> args);

/// The available `:name(args)` modifiers of the picked fields.
final Map<String, ModifierFactoryFunc> modifiers =
    <String, ModifierFactoryFunc>{'excerpt': ExcerptModifier.parse};

abstract interface class Modifier {
  /// Executes the modifier and returns a new modified value.
  Object? modify(Object? value);
}

/// Returns the modifier of an expression like `excerpt(200, true)`.
Modifier initModifier(String rawModifier) {
  final List<String> parts =
      (Tokenizer(rawModifier)
            ..separators(<String>['(', ')', ',', ' '])
            ..ignoreParenthesis(true))
          .scanAll();
  if (parts.isEmpty) {
    throw MessageException(
      'invalid or empty modifier expression ${goQuote(rawModifier)}',
    );
  }
  final ModifierFactoryFunc? factory = modifiers[parts[0]];
  if (factory == null) {
    throw MessageException(
      'missing or invalid modifier ${goQuote(parts[0])}',
    );
  }
  return factory(parts.sublist(1));
}
