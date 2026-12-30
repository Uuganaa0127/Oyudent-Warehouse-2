import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/barcode128.dart';
import 'package:oyudent_warehouse/scan_decoder.dart';
import 'package:zxing_lib/zxing.dart';

const _width = 960, _height = 600;

Uint8List _frame() =>
    Uint8List(_width * _height)..fillRange(0, _width * _height, 226);

void _draw(
  Uint8List scene,
  int width,
  int height,
  bool Function(int x, int y) dark, {
  bool rotated = false,
  bool inverted = false,
  int offset = 0,
}) {
  final left = (_width - (rotated ? height : width)) ~/ 2 + offset;
  final top = (_height - (rotated ? width : height)) ~/ 2;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final px = left + (rotated ? height - y - 1 : x);
      final py = top + (rotated ? x : y);
      final value = (dark(x, y) ? 19 : 201) + x ~/ 22;
      scene[py * _width + px] = inverted ? 255 - value : value;
    }
  }
}

// Render the actual warehouse label coordinates, including the quiet zone.
Uint8List _qr(
  String value, {
  bool rotated = false,
  bool inverted = false,
  int offset = 0,
}) {
  final qr = QrLabel(value);
  final dark = qr.dark.toSet();
  final side = qr.modules * 5;
  final scene = _frame();
  _draw(
    scene,
    side,
    side,
    (x, y) => dark.contains((x ~/ 5, y ~/ 5)),
    rotated: rotated,
    inverted: inverted,
    offset: offset,
  );
  return scene;
}

String? _read(Uint8List scene) => decodeBarcodeFrame(scene, _width, _height);

void main() {
  test(
    'Warehouse QR labels preserve the shelf key, lot, REF and UTF-8 text',
    () {
      for (final value in [
        'OYSH1-${"0ABCDEF123456789" * 4}',
        'LOT-0005/24',
        'VM9-A2-12',
        'Цуврал-ӨҮ-001',
        'https://example.invalid/sku/001',
      ]) {
        expect(_read(_qr(value)), value);
        expect(_read(_qr(value, rotated: true, inverted: true)), value);
      }
    },
  );

  test('the targeted QR wins over an adjacent EAN crossing the scan line', () {
    final scene = _qr('A-0007');
    final bars = MultiFormatWriter().encode(
      '96385074',
      BarcodeFormat.ean8,
      185,
      100,
    );
    _draw(scene, bars.width, bars.height, bars.get, offset: 190);
    expect(_read(scene), 'A-0007');
    expect(decodeBarcodeFrame(scene, _width, _height, qrOnly: true), 'A-0007');
  });

  test('Code 128 decodes actual printed bars in both orientations and over the square', () {
    const value = 'LOT-003X-778';
    final label = Barcode128(value);
    for (final scale in [2, 4]) {
      final dark = List.filled(label.modules, false);
      for (final (start, count) in label.bars) {
        dark.fillRange(start, start + count, true);
      }
      final scene = _frame();
      _draw(
        scene,
        label.modules * scale,
        96,
        (x, y) => dark[x ~/ scale],
        rotated: scale == 2,
      );
      expect(_read(scene), value);
      expect(decodeBarcodeFrame(scene, _width, _height, qrOnly: true), isNull);
    }
  });

  for (final (format, value) in [
    (BarcodeFormat.ean13, '4006381333931'),
    (BarcodeFormat.ean8, '96385074'),
    (BarcodeFormat.upcA, '036000291452'),
    (BarcodeFormat.upcE, '04252614'),
    (BarcodeFormat.code39, 'LOT-123'),
    (BarcodeFormat.dataMatrix, 'SN-002984'),
  ]) {
    test('decodes ${format.name} in either orientation', () {
      final bits = MultiFormatWriter().encode(
        value,
        format,
        format == BarcodeFormat.dataMatrix ? 200 : 480,
        format == BarcodeFormat.dataMatrix ? 200 : 100,
      );
      for (final rotated in [false, true]) {
        final scene = _frame();
        _draw(scene, bits.width, bits.height, bits.get, rotated: rotated);
        expect(_read(scene), format == BarcodeFormat.upcA ? '0$value' : value);
      }
    });
  }

  test('ignores edge labels, incomplete symbols, invalid frames and multiline input', () {
    expect(_read(_qr('EDGE', offset: 370)), isNull);
    expect(_read(_qr('A-10\nB-20')), isNull);
    final damaged = _qr('LOT-022');
    for (var y = 0; y < _height; y++) {
      damaged.fillRange(y * _width, y * _width + _width ~/ 2, 226);
    }
    expect(_read(damaged), isNull);
    expect(_read(_frame()), isNull);
    expect(decodeBarcodeFrame(Uint8List(3), 1280, 720), isNull);
    expect(decodeBarcodeFrame(Uint8List(0), 0, 0), isNull);
  });
}
