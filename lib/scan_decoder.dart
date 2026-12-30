import 'dart:math' as math;
import 'dart:typed_data';

import 'package:zxing_lib/common.dart';
import 'package:zxing_lib/zxing.dart';

const _matrix = DecodeHint(
  possibleFormats: [BarcodeFormat.qrCode, BarcodeFormat.dataMatrix],
  alsoInverted: true,
  tryHarder: true,
);

// UPC-A has the same bars as a zero-prefixed EAN-13. Preserve every digit.
const _linear = DecodeHint(
  possibleFormats: [
    BarcodeFormat.ean13,
    BarcodeFormat.ean8,
    BarcodeFormat.upcE,
    BarcodeFormat.code128,
    BarcodeFormat.code39,
  ],
);

/// Decode the label aimed at the middle of a tightly packed luminance frame.
/// The result is text for the existing lookup controls, never a URL action.
String? decodeBarcodeFrame(
  Uint8List bytes,
  int width,
  int height, {
  bool qrOnly = false,
}) {
  if (width < 16 ||
      height < 16 ||
      width > 4096 ||
      height > 4096 ||
      bytes.length != width * height ||
      !_hasContrast(bytes)) {
    return null;
  }

  final frame = PlanarYUVLuminanceSource(bytes, width, height);
  final side = math.min(width, height);
  final target = frame.crop(
    (width - side) ~/ 2,
    (height - side) ~/ 2,
    side,
    side,
  );
  // Warehouse prints shelf and lot QR labels next to conventional barcodes.
  // Locate the QR first, even when a barcode crosses the center scan line.
  final matrix = _read(target, _matrix);
  if (matrix != null) return matrix;
  if (qrOnly) return width == height ? null : _read(frame, _matrix);

  final horizontal =
      _read(target, _linear) ?? (width > side ? _read(frame, _linear) : null);
  if (horizontal != null) return horizontal;

  // ZXing inspects 15 scan lines from the center out in both directions.
  // For upright bars, transpose only the matching columns of the original.
  final columns = Uint8List(15 * height);
  final step = math.max(1, width ~/ 32);
  for (var i = 0; i < 15; i++) {
    final x = width ~/ 2 + (i - 7) * step;
    for (var y = 0; y < height; y++) {
      columns[i * height + y] = bytes[y * width + x];
    }
  }
  return _read(PlanarYUVLuminanceSource(columns, height, 15), _linear);
}

bool _hasContrast(Uint8List bytes) {
  final step = bytes.length > 16384 ? 37 : 1;
  var low = 255, high = 0;
  for (var i = 0; i < bytes.length; i += step) {
    final sample = bytes[i];
    if (sample < low) low = sample;
    if (sample > high) high = sample;
    if (high - low >= 12) return true;
  }
  return false;
}

String? _read(LuminanceSource source, DecodeHint hints) {
  try {
    final image = BinaryBitmap(HybridBinarizer(source));
    final result = MultiFormatReader().decode(image, hints);
    // Reject a neighboring label wholly outside the central guide. Use the
    // two guard points for bars, ignoring any supplemental UPC digits.
    final points = result.resultPoints?.nonNulls.take(hints == _linear ? 2 : 4);
    if (points == null ||
        points.isEmpty ||
        points.every((p) => p.x < source.width * .25) ||
        points.every((p) => p.x > source.width * .75) ||
        points.every((p) => p.y < source.height * .25) ||
        points.every((p) => p.y > source.height * .75)) {
      return null;
    }
    final text = result.text.trim();
    if (text.isEmpty ||
        text.length > 512 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(text)) {
      return null;
    }
    return text;
  } on ReaderException {
    return null;
  } on ArgumentError {
    // A damaged or cropped symbol can yield out-of-bounds grid coordinates.
    return null;
  } on FormatException {
    return null;
  }
}
