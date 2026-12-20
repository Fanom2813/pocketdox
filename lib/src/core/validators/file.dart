// Ported from: core/validators/file.go
import 'dart:async';

import '../../tools/cast.dart';
import '../../tools/filesystem/filesystem.dart';
import '../../tools/validation/errors.dart';
import 'validators.dart';

/// Checks whether the validated [File] size is no more than the provided [maxBytes].
///
/// Example: `Field('file', file, <Rule>[By(uploadedFileSize(1000))])`
FutureOr<void> Function(Object? value) uploadedFileSize(int maxBytes) => (Object? value) {
  if (value == null) return; // nothing to validate
  if (value is! File) throw errUnsupportedValueType;
  if (value.size > maxBytes) {
    throw ValidationError(
      'validation_file_size_limit',
      'Failed to upload {{.file}} - the maximum allowed file size is {{.maxSize}} bytes.',
      params: <String, Object?>{'file': cutStr(value.originalName, 300), 'maxSize': maxBytes},
    );
  }
};

/// Checks whether the validated [File] mimetype is within the provided allowed mime types.
///
/// Example: `await uploadedFileMimeType(<String>['test/plain', 'image/jpeg'])(file)`
FutureOr<void> Function(Object? value) uploadedFileMimeType(List<String> validTypes) => (Object? value) async {
  if (value == null) return; // nothing to validate
  if (value is! File) throw errUnsupportedValueType;

  final ValidationError baseErr = ValidationError(
    'validation_invalid_mime_type',
    'Failed to upload ${goQuote(cutStr(value.originalName, 300))} due to unsupported file type.',
  );
  if (validTypes.isEmpty) throw baseErr;

  final MIME filetype;
  try {
    filetype = await detectReader(value.reader);
  } on Object {
    throw baseErr;
  }
  if (validTypes.any(filetype.is_)) return; // valid

  throw ValidationError(
    'validation_invalid_mime_type',
    '${goQuote(value.name)} mime type must be one of: ${validTypes.join(', ')}.',
  );
};
