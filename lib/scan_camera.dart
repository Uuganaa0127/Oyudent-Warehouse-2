import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'scan_decoder.dart';

/// Native capture runs only for a scanner dialog. No camera files are created.
const _channel = MethodChannel('oyudent/scanner');

class ScanDevices {
  const ScanDevices(this.cameras, this.readers);
  final Map<String, String> cameras;
  final List<String> readers;

  static Future<ScanDevices> discover() async {
    final result = await _channel
        .invokeMapMethod<String, dynamic>('devices')
        .timeout(const Duration(seconds: 8));
    return ScanDevices({
      for (final row in (result?['cameras'] as List? ?? const []))
        if (row case {'id': String id, 'name': String name} when id.isNotEmpty)
          id: name,
    }, (result?['readers'] as List? ?? const []).whereType<String>().toList());
  }
}

class ScanCamera {
  ScanCamera(this.id);
  static int _next = 0;
  final int _session = ++_next;
  final String id;
  bool _closed = false;

  Future<void> start() => _channel
      .invokeMethod<void>('start', {'cameraId': id, 'session': _session})
      .timeout(const Duration(seconds: 45));

  Future<ScanFrame?> frame() async {
    if (_closed) return null;
    final data = await _channel
        .invokeMapMethod<String, dynamic>('frame', {'session': _session})
        .timeout(const Duration(seconds: 4));
    if (data == null || _closed) return null;
    if (data case {'width': int w, 'height': int h, 'bytes': Uint8List pixels}
        when w > 0 &&
            h > 0 &&
            w <= 4096 &&
            h <= 4096 &&
            w * h <= 4096 * 2160 &&
            pixels.length == w * h) {
      return ScanFrame(pixels, w, h);
    }
    throw const FormatException('Invalid camera frame');
  }

  Future<void> stop() async {
    if (_closed) return;
    _closed = true;
    try {
      await _channel
          .invokeMethod<void>('stop', {'session': _session})
          .timeout(const Duration(seconds: 4));
    } on Exception {
      // A disconnected device may already be gone.
    }
  }
}

class ScanFrame {
  const ScanFrame(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width, height;

  static String? _decode((ScanFrame, bool) request) {
    final (frame, qrOnly) = request;
    return decodeBarcodeFrame(
      frame.bytes,
      frame.width,
      frame.height,
      qrOnly: qrOnly,
    );
  }

  Future<String?> decode({required bool qrOnly}) =>
      compute(_decode, (this, qrOnly), debugLabel: 'Warehouse scanner');

  // Decode the full luminance plane but bound the cost of painting the preview.
  Future<ui.Image> preview() async {
    final step = (width / 720).ceil();
    final w = width ~/ step, h = (height / step).ceil();
    final rgba = Uint32List(w * h);
    for (var y = 0; y < h; y++) {
      final offset = y * step * width;
      for (var x = 0; x < w; x++) {
        rgba[y * w + x] = 0xff000000 | (bytes[offset + x * step] * 0x010101);
      }
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(
      rgba.buffer.asUint8List(),
    );
    final descriptor = ui.ImageDescriptor.raw(
      buffer,
      width: w,
      height: h,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    try {
      final codec = await descriptor.instantiateCodec();
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } finally {
      descriptor.dispose();
      buffer.dispose();
    }
  }
}
