// Partial port of: tools/filesystem/filesystem.go (the image part of createThumb)
//
// The resizing is a port of github.com/disintegration/imaging (MIT licence, Copyright (c)
// 2012 Grigory Dryapak), so thumbs have the same pixels as in PocketBase. package:image
// reads and writes the files. Differences from Go:
//  - big JPEG files are decoded at 1/2, 1/4 or 1/8 of their size when this is still
//    twice as big as the thumb, which is many times faster
//  - the GIF writer makes its own palette (Go has a fixed one)
import 'dart:io' show File, Platform;
import 'dart:isolate' show TransferableTypedData;
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../cast.dart';
import '../errors.dart';
import 'mimetype.dart';

/// Where a thumb is cut from a bigger image.
enum Anchor { center, top, bottom }

/// Makes a thumb. Run it in a worker: it blocks while it works.
///
/// The image is in [path] or in [bytes]. [contentType] is the stored type, which decides
/// the format of the thumb.
Uint8List makeThumb({
  String? path,
  TransferableTypedData? bytes,
  required String contentType,
  required int width,
  required int height,
  required String resizeType,
}) {
  final Uint8List data = path != null ? File(path).readAsBytesSync() : bytes!.materialize().asUint8List();
  final Bitmap src = _decode(data, width, height);
  final Bitmap thumb;
  if (width == 0 || height == 0) {
    // force resize preserving aspect ratio
    thumb = src.resize(width, height);
  } else if (resizeType == 'f') {
    thumb = src.fit(width, height);
  } else {
    // fill and crop
    thumb = src.fill(width, height, switch (resizeType) {
      't' => Anchor.top,
      'b' => Anchor.bottom,
      _ => Anchor.center,
    });
  }
  return _encode(thumb, contentType);
}

/// The content type of a thumb of an image of type [original].
String thumbContentType(String original) =>
    const <String>{'image/jpeg', 'image/gif', 'image/tiff', 'image/bmp'}.contains(original)
    ? original
    : 'image/png'; // fallback to PNG (this includes webp!)

Bitmap _decode(Uint8List data, int width, int height) {
  final String type = '${detect(data)}';
  int maxPixels = toInt(Platform.environment['PB_THUMBS_MAX_SOURCE_PIXELS']);
  if (maxPixels <= 0) maxPixels = 100 << 20;
  // read the size of any image first, to give a clear error (the value belongs to this isolate)
  img.Decoder.defaultMaxPixels = 1 << 62;

  img.Decoder decoder({int scale = 1}) => switch (type) {
    'image/png' || 'image/apng' => img.PngDecoder(),
    'image/jpeg' => img.JpegDecoder(scale: scale),
    'image/gif' => img.GifDecoder(),
    'image/webp' => img.WebPDecoder(),
    'image/bmp' => img.BmpDecoder(),
    'image/tiff' => img.TiffDecoder(),
    _ => throw const MessageException('image headers decoding failed: image: unknown format'),
  };

  // check image dimensions to minimize excessive memory usage
  final img.DecodeInfo? info = decoder().startDecode(data);
  if (info == null) throw const MessageException('image headers decoding failed: image: unknown format');
  if (info.width * info.height > maxPixels) {
    throw MessageException(
      'the original image is too large (${info.width}x${info.height}) and exceeds the total max allowed '
      "$maxPixels pixels (you can set the env 'PB_THUMBS_MAX_SOURCE_PIXELS=max' to change the limit)",
    );
  }

  img.Decoder.defaultMaxPixels = maxPixels;

  // the short side can be the width or the height after the EXIF rotation
  final int want = 2 * max(width, height);
  int scale = 8;
  while (scale > 1 && min(info.width, info.height) ~/ scale < want) {
    scale ~/= 2;
  }
  // note: only the first frame for animated image formats
  img.Image? image = decoder(scale: scale).decode(data, frame: 0);
  if (image == null) throw const MessageException('failed to decode the image');
  if (type == 'image/jpeg') image = img.bakeOrientation(image);
  return Bitmap.fromImage(image);
}

Uint8List _encode(Bitmap b, String contentType) {
  final img.Image image = img.Image.fromBytes(
    width: b.width,
    height: b.height,
    bytes: b.pixels.buffer,
    bytesOffset: b.pixels.offsetInBytes,
    numChannels: b.channels,
  );
  return switch (contentType) {
    'image/jpeg' => img.encodeJpg(image, quality: 95, chroma: img.JpegChroma.yuv420),
    'image/gif' => img.encodeGif(image),
    'image/tiff' => img.encodeTiff(image),
    'image/bmp' => img.encodeBmp(image),
    _ => img.encodePng(image),
  };
}

/// Pixels with 3 (RGB) or 4 (RGBA, not premultiplied) bytes, without gaps.
class Bitmap {
  Bitmap(this.width, this.height, this.channels, this.pixels);

  factory Bitmap.fromImage(img.Image image) {
    final int channels = image.hasAlpha ? 4 : 3;
    if (image.format != img.Format.uint8 || image.hasPalette || image.numChannels != channels) {
      image = image.convert(format: img.Format.uint8, numChannels: channels, noAnimation: true);
    }
    return Bitmap(image.width, image.height, channels, image.toUint8List());
  }

  final int width;
  final int height;
  final int channels;
  final Uint8List pixels;

  /// Resize resizes the image to the specified width and height using the linear
  /// filter. If one of width or height is 0, the image aspect ratio is preserved.
  Bitmap resize(int w, int h) {
    if (w == 0) w = max(1, (h * width / height + 0.5).floor());
    if (h == 0) h = max(1, (w * height / width + 0.5).floor());
    final Bitmap b = w == width ? this : _resizeHorizontal(w);
    return h == height ? b : b._resizeVertical(h);
  }

  /// Fit scales down the image to fit the specified maximum width and height.
  Bitmap fit(int maxW, int maxH) {
    if (width <= maxW && height <= maxH) return this;
    final double ratio = width / height;
    // note: a side that becomes 0 is computed again by resize, as in Go
    return ratio > maxW / maxH ? resize(maxW, (maxW / ratio).toInt()) : resize((maxH * ratio).toInt(), maxH);
  }

  /// Fill creates an image with the specified dimensions and fills it with the scaled
  /// source image. To achieve the correct aspect ratio without stretching, the source
  /// image will be cropped.
  Bitmap fill(int w, int h, Anchor anchor) {
    if (width == w && height == h) return this;
    final bool tall = width / height < w / h;
    if (width >= 100 && height >= 100) {
      // crop, then resize
      return (tall
              ? crop(width, (max(1, width * h / w) + 0.5).toInt(), anchor)
              : crop((max(1, height * w / h) + 0.5).toInt(), height, anchor))
          .resize(w, h);
    }
    // This is generally faster and better for small images.
    return (tall ? resize(w, 0) : resize(0, h)).crop(w, h, anchor);
  }

  /// CropAnchor cuts out a rectangular region with the specified size
  /// from the image using the specified anchor point.
  Bitmap crop(int w, int h, Anchor anchor) {
    final int x = (width - w) ~/ 2;
    final int y = switch (anchor) {
      Anchor.top => 0,
      Anchor.bottom => height - h,
      Anchor.center => (height - h) ~/ 2,
    };
    final int x0 = max(0, x), y0 = max(0, y);
    final int cw = min(width, x + w) - x0, ch = min(height, y + h) - y0;
    if (cw == width && ch == height) return this;
    final int stride = cw * channels;
    final Uint8List out = Uint8List(stride * ch);
    for (int row = 0; row < ch; row++) {
      out.setRange(row * stride, (row + 1) * stride, pixels, ((y0 + row) * width + x0) * channels);
    }
    return Bitmap(cw, ch, channels, out);
  }

  Bitmap _resizeHorizontal(int w) {
    final _Weights f = _Weights(w, width);
    final Uint8List src = pixels, out = Uint8List(w * height * channels);
    int d = 0;
    for (int y = 0; y < height; y++) {
      final int row = y * width * channels;
      for (int x = 0; x < w; x++, d += channels) {
        _mix(src, row + f.start[x] * channels, channels, f, x, out, d);
      }
    }
    return Bitmap(w, height, channels, out);
  }

  Bitmap _resizeVertical(int h) {
    final _Weights f = _Weights(h, height);
    final int stride = width * channels;
    final Uint8List src = pixels, out = Uint8List(stride * h);
    int d = 0;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < width; x++, d += channels) {
        _mix(src, f.start[y] * stride + x * channels, stride, f, y, out, d);
      }
    }
    return Bitmap(width, h, channels, out);
  }

  /// The weighted sum of the pixels at [s], [s] + [step], … goes to [d].
  @pragma('vm:prefer-inline')
  void _mix(Uint8List src, int s, int step, _Weights f, int at, Uint8List out, int d) {
    final Float64List weights = f.weights;
    double r = 0, g = 0, b = 0;
    int w = f.offset[at];
    final int end = f.offset[at + 1];
    if (channels == 3) {
      for (; w < end; w++, s += step) {
        final double v = weights[w];
        r += src[s] * v;
        g += src[s + 1] * v;
        b += src[s + 2] * v;
      }
    } else {
      double a = 0;
      for (; w < end; w++, s += step) {
        final double v = src[s + 3] * weights[w];
        r += src[s] * v;
        g += src[s + 1] * v;
        b += src[s + 2] * v;
        a += v;
      }
      if (a == 0) return;
      r /= a;
      g /= a;
      b /= a;
      out[d + 3] = _clamp(a);
    }
    out[d] = _clamp(r);
    out[d + 1] = _clamp(g);
    out[d + 2] = _clamp(b);
  }

  @pragma('vm:prefer-inline')
  static int _clamp(double v) {
    final int i = (v + 0.5).toInt();
    return i > 255 ? 255 : (i < 0 ? 0 : i);
  }
}

/// For each target position: which source positions count, and how much (the linear
/// filter of imaging's precomputeWeights).
class _Weights {
  _Weights(int dst, int src) : start = Int32List(dst), offset = Int32List(dst + 1) {
    final double du = src / dst;
    final double scale = max(1, du);
    final double ru = scale.ceilToDouble();
    final List<double> all = <double>[];
    for (int v = 0; v < dst; v++) {
      final double fu = (v + 0.5) * du - 0.5;
      final int begin = max(0, (fu - ru).ceil()), end = min(src - 1, (fu + ru).floor());
      double sum = 0;
      for (int u = begin; u <= end; u++) {
        final double w = 1 - ((u - fu) / scale).abs();
        if (w <= 0) {
          // only the ends can be outside of the filter
          continue;
        }
        if (all.length == offset[v]) start[v] = u;
        sum += w;
        all.add(w);
      }
      for (int i = offset[v]; i < all.length; i++) {
        all[i] /= sum;
      }
      offset[v + 1] = all.length;
    }
    weights = Float64List.fromList(all);
  }

  final Int32List start;
  final Int32List offset;
  late final Float64List weights;
}
