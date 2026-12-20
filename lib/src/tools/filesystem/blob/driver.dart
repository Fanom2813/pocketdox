// Ported from: tools/filesystem/blob/driver.go
import 'dart:async';

import 'bucket.dart';

/// ReaderAttributes contains a subset of attributes about a blob that are
/// accessible from Reader.
typedef ReaderAttributes = ({String contentType, DateTime modTime, int size});

/// Reads the bytes of a blob from [start] (inclusive) to [end] (exclusive, or to the
/// end of the blob when it is null).
typedef RangeOpener = Stream<List<int>> Function(int start, int? end);

/// DriverWriter writes an object to the blob.
abstract interface class DriverWriter {
  /// Completes when the driver is ready for more bytes. Do not change [data] afterwards.
  FutureOr<void> write(List<int> data);

  /// Finishes the blob. Nothing is stored before this call.
  Future<void> close();

  /// Ends the writing without storing anything (the cancel of Go's context).
  Future<void> abort();
}

/// Driver provides read, write and delete operations on objects within it on the
/// blob service. A missing blob throws [NotFoundException].
abstract interface class Driver {
  /// Attributes returns attributes for the blob.
  Future<Attributes> attributes(String key);

  /// ListPaged lists objects in the bucket, in lexicographical order by
  /// UTF-8-encoded key, returning pages of objects at a time.
  Future<ListPage> listPaged(ListOptions opts);

  /// All the objects with the prefix of [opts], without keeping them in memory.
  Stream<ListObject> list(ListOptions opts);

  /// Opens a blob for reading. With [lazy] a remote driver asks only for the
  /// attributes, and gets the bytes when they are read.
  Future<(ReaderAttributes, RangeOpener)> newReader(String key, {bool lazy = false});

  /// NewTypedWriter returns Writer that writes to an object associated with key.
  ///
  /// A new object will be created unless an object with this key already exists.
  /// Otherwise any previous object with the same key will be replaced.
  Future<DriverWriter> newTypedWriter(String key, String contentType, WriterOptions opts);

  /// Copy copies the object associated with srcKey to dstKey.
  Future<void> copy(String dstKey, String srcKey);

  /// Delete deletes the object associated with key.
  Future<void> delete(String key);

  /// The path of the blob on this computer, or null when it is somewhere else.
  String? localPath(String key);

  Future<void> close();
}
