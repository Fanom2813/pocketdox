// Dart only: port of fexpr parser.go.

import '../cast.dart';
import '../errors.dart';
import 'scanner.dart';

const MessageException errEmpty = MessageException('empty filter expression');
const MessageException errIncomplete = MessageException(
  'invalid or incomplete filter expression',
);

/// An individual tokenized expression consisting of a left operand, an operator
/// and a right operand.
final class Expr {
  const Expr(this.left, this.op, this.right);

  final Token left;
  final SignOp op;
  final Token right;

  @override
  String toString() => '{$left $op $right}';
}

/// A wrapped expression and its join type.
final class ExprGroup {
  const ExprGroup(this.join, this.item);

  final JoinOp join;

  /// Either an [Expr] or a `List<ExprGroup>` (for nested expressions).
  final Object item;

  @override
  String toString() => '{$item $join}';
}

enum _Step { beforeSign, sign, afterSign, join }

/// Parses the provided text and returns its processed AST.
///
/// Comments and whitespaces are ignored. Throws when the text is not valid.
List<ExprGroup> parse(String text) {
  final List<ExprGroup> result = <ExprGroup>[];
  final Scanner scanner = Scanner(text);
  _Step step = _Step.beforeSign;
  JoinOp join = JoinOp.and;
  Token? left;
  SignOp? op;

  bool isOperand(Token t) =>
      t.type == TokenType.identifier ||
      t.type == TokenType.text ||
      t.type == TokenType.number ||
      t.type == TokenType.function;

  while (true) {
    final Token t = scanner.scan();
    if (t.type == TokenType.eof) break;
    if (t.type == TokenType.whitespace || t.type == TokenType.comment) {
      continue;
    }
    if (t.type == TokenType.group) {
      result.add(ExprGroup(join, parse(t.literal)));
      step = _Step.join;
      continue;
    }

    switch (step) {
      case _Step.beforeSign:
        if (!isOperand(t)) {
          throw MessageException(
            'expected left operand (identifier, function, text or number), '
            'got ${goQuote(t.literal)} (${t.type})',
          );
        }
        left = t;
        op = null;
        step = _Step.sign;
      case _Step.sign:
        if (t.type != TokenType.sign) {
          throw MessageException(
            'expected a sign operator, got ${goQuote(t.literal)} (${t.type})',
          );
        }
        op = SignOp.tryParse(t.literal);
        step = _Step.afterSign;
      case _Step.afterSign:
        if (!isOperand(t)) {
          throw MessageException(
            'expected right operand (identifier, function text or number), '
            'got ${goQuote(t.literal)} (${t.type})',
          );
        }
        result.add(ExprGroup(join, Expr(left!, op!, t)));
        step = _Step.join;
      case _Step.join:
        if (t.type != TokenType.join) {
          throw MessageException(
            'expected && or ||, got ${goQuote(t.literal)} (${t.type})',
          );
        }
        join = t.literal == '||' ? JoinOp.or : JoinOp.and;
        step = _Step.beforeSign;
    }
  }

  if (step != _Step.join) {
    throw result.isEmpty && left == null ? errEmpty : errIncomplete;
  }
  return result;
}
