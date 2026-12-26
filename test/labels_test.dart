import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/barcode128.dart';
import 'package:oyudent_warehouse/label_export_io.dart';
import 'package:oyudent_warehouse/main.dart'
    show Workspace, appTheme, showBarcodeLabel;
import 'package:oyudent_warehouse/stock.dart';

// Reconstruct the run lengths from the actual rendered bar coordinates.
String widths(Barcode128 symbol) {
  final widths = StringBuffer();
  var last = 0;
  for (final (start, width) in symbol.bars) {
    if (last > 0) widths.write(start - last);
    widths.write(width);
    last = start + width;
  }
  expect(symbol.bars.first.$1, greaterThanOrEqualTo(10));
  expect(symbol.modules - last, greaterThanOrEqualTo(10));
  return widths.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Warehouse');
    fonts.addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
    await fonts.load();
  });
  test('Code 128 B and C vectors, checksums and stop bars', () {
    // Symbols 104, 33, 34, 35, check 1, stop 106.
    expect(widths(Barcode128('ABC')), '2112141113231311231313212221222331112');
    // Symbols 105, 00, 12, 34, 56, check 43, stop 106.
    expect(
      widths(Barcode128('00123456')),
      '2112322122221122321311233311211123312331112',
    );
    for (int i = 0; i < 100; i++) {
      final numeric = Barcode128(i.toString().padLeft(2, '0'));
      expect(numeric.modules, 24 + 11 * 3 + 13);
    }
    for (int i = 32; i < 127; i++) {
      final b = Barcode128(String.fromCharCode(i));
      expect(b.modules, 24 + 11 * 3 + 13);
      expect(b.bars.length, 13);
    }
    expect(() => Barcode128(''), throwsFormatException);
    expect(() => Barcode128('A\nB'), throwsFormatException);
  });
  test('QR matrix matches version 1-M byte-mode A, mask 3', () {
    // Independent reference vector from qrcode-terminal, one bit per module.
    final qr = QrLabel('A');
    expect(qr.modules, 29);
    final rows = List.filled(21, 0);
    for (final (x, y) in qr.dark) {
      expect(x, inInclusiveRange(4, 24));
      expect(y, inInclusiveRange(4, 24));
      rows[y - 4] |= 1 << (24 - x);
    }
    expect(rows, [
      0x1fd27f,
      0x105f41,
      0x17455d,
      0x175b5d,
      0x174e5d,
      0x104b41,
      0x1fd57f,
      0x1b00,
      0x16e74b,
      0xb2bc8,
      0x19da0d,
      0x16827c,
      0x13c924,
      0x1649,
      0x1fd328,
      0x105836,
      0x174df1,
      0x175e7e,
      0x175560,
      0x1044a5,
      0x1fd090,
    ]);
  });
  test('QR labels support Cyrillic lots and print in a square', () {
    const lot = 'Цуврал-012';
    final qr = QrLabel(lot);
    final html = barcodeDocument(
      symbol: qr,
      product: '<thing>',
      variant: 'A1',
      ref: 'REF1',
      details: lot,
      lot: true,
      mn: true,
    );
    expect(html, contains('aria-label="QR Code"'));
    expect(html, contains('viewBox="0 0 ${qr.modules} ${qr.modules}"'));
    expect(html, contains('height:auto'));
    expect(html, contains(lot));
    expect(html, contains('&lt;thing&gt;'));
    expect(html, contains(qr.svg));
    expect(() => QrLabel(''), throwsFormatException);
    expect(QrLabel.supports('A' * 412), isTrue);
    expect(QrLabel.supports('A' * 413), isFalse);
    expect(QrLabel('Ю' * 100).modules, 65);
  });
  test(
    'The printable HTML embeds only escaped data and inline vector bars',
    () {
      final html = barcodeDocument(
        symbol: Barcode128('ABC'),
        product: '<script>alert(1)</script>',
        variant: 'A & B',
        ref: '<3>',
        details: 'LOT 001',
        lot: true,
        mn: false,
      );
      expect(html, contains('<svg'));
      expect(html, isNot(contains('<script>')));
      expect(html, contains('A &amp; B'));
      expect(html, contains('&lt;3&gt;'));
      expect(html, contains('LOT 001'));
      expect(html, contains('onclick="window.print()"'));
      expect(html, isNot(contains('onload=')));
      expect(
        labelFileName('../A:B-*1', lot: true),
        matches(RegExp(r'^Oyudent-LOT-[A-Za-z0-9_-]+\.html$')),
      );
    },
  );
  test('Native Save As cancels safely and saved HTML reopens intact', () async {
    final folder = await Directory.systemTemp.createTemp('label-test-');
    final file = File('${folder.path}/label.html');
    const channel = MethodChannel('oyudent/warehouse/labels');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    bool cancel = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'chooseLabelPath');
      return cancel ? null : file.path;
    });
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      if (await file.exists()) await file.delete();
      await folder.delete();
    });
    const html = '<html>Шошго</html>';
    expect(
      await exportLabelDocument('label.html', html, preview: false),
      isFalse,
    );
    expect(await file.exists(), isFalse);
    cancel = false;
    expect(
      await exportLabelDocument('label.html', html, preview: false),
      isTrue,
    );
    expect(await file.readAsString(), html);
  }, skip: !Platform.isWindows);
  testWidgets('Switch label between variant and lot at phone width', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 740);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final w = Workspace(StockBook.demo())..mn = true;
    final item = w.items.firstWhere((i) => i.lot.isNotEmpty);
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme(),
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => showBarcodeLabel(c, w, item.spec, item: item),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('barcode-art')), findsOneWidget);
    expect(find.text(item.spec.barcode), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('encode-lot')));
    await tester.pumpAndSettle();
    expect(find.text(item.lot), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('format-qr')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('qr-art')), findsOneWidget);
    expect(find.byKey(const ValueKey('barcode-art')), findsNothing);
    expect(find.text(item.lot), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('encode-variant')));
    await tester.pumpAndSettle();
    expect(find.text(item.spec.barcode), findsOneWidget);
    expect(find.byKey(const ValueKey('qr-art')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
