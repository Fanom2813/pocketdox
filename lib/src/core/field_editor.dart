// Ported from: core/field_editor.go
import 'dart:async';

import '../tools/cast.dart';
import '../tools/validation/validation.dart' as validation;
import 'base.dart';
import 'collection_model.dart';
import 'field.dart';
import 'json_load.dart';
import 'record_model.dart';
import 'validators/validators.dart' as validators;

const String fieldTypeEditor = 'editor';

const int defaultEditorFieldMaxSize = 5 << 20;

/// The maxSize option of the editor and json fields.
mixin MaxSizeOption on Field implements MaxBodySizeCalculator {
  /// MaxSize specifies the maximum size of the allowed field value (in bytes and up to 2^53-1).
  ///
  /// If zero, a default limit is applied.
  int maxSize = 0;

  int get defaultMaxSize;

  @override
  int calculateMaxBodySize() => maxSize <= 0 ? defaultMaxSize : maxSize;

  @override
  void loadOptions(JsonObject o) {
    super.loadOptions(o);
    maxSize = o.integer('maxSize', maxSize);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{...super.options(), 'maxSize': maxSize};

  @override
  FutureOr<void> validateSettings(App app, Collection collection) => validation.validateAll(<validation.Field>[
    ...commonSettingsRules(),
    validation.Field('maxSize', maxSize, const <validation.Rule>[validation.Min(0), validation.Max(maxSafeJSONInt)]),
  ]);
}

/// Whether [text] has more than [max] bytes as UTF-8. It counts the bytes only when that can matter.
bool isLongerThan(String text, int max) => text.length > max || (text.length * 3 > max && byteLength(text) > max);

/// EditorField defines "editor" type field to store HTML formatted text.
///
/// The respective zero record field value is empty string.
class EditorField extends Field with MaxSizeOption {
  /// ConvertURLs is usually used to instruct the editor whether to
  /// apply url conversion (eg. stripping the domain name in case the
  /// urls are using the same domain as the one where the editor is loaded).
  ///
  /// (see also https://www.tiny.cloud/docs/tinymce/6/url-handling/#convert_urls)
  bool convertURLs = false;

  @override
  String type() => fieldTypeEditor;

  @override
  int get defaultMaxSize => defaultEditorFieldMaxSize;

  @override
  void loadOptions(JsonObject o) {
    super.loadOptions(o);
    convertURLs = o.boolean('convertURLs', convertURLs);
  }

  @override
  Map<String, Object?> options() => <String, Object?>{...super.options(), 'convertURLs': convertURLs};

  @override
  Object? prepareValue(Record record, Object? raw) => raw is String ? raw : toStringValue(raw);

  @override
  void validateValue(App app, Record record) {
    final Object? val = record.getRaw(name);
    if (val is! String) throw validators.errUnsupportedValueType;
    if (required) validation.required.validate(val);

    final int max = calculateMaxBodySize();
    if (isLongerThan(val, max)) {
      throw validation.ValidationError(
        'validation_content_size_limit',
        'The maximum allowed content size is {{.maxSize}} bytes',
        params: <String, Object?>{'maxSize': max},
      );
    }
  }
}
