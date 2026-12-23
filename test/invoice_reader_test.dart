import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/invoice_reader.dart';

// Minimal two-page vector document; each test creates its own fixture.
String _invoicePdf() {
  const pages = [
    'Invoice: INV-4058\nSupplier: Oyudent Demo\nASA-0601  Dental mirror   6   A971   2028-05-11  15000',
    'VM9-A2-12  Ceramic powder   8   A974   2028-08-20  28000',
  ];
  final objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Count 2 /Kids [4 0 R 6 0 R] >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>',
  ];
  for (final page in pages) {
    final lines = page.split('\n').map((line) => '($line) Tj T*').join('\n');
    final content = 'BT /F1 18 Tf 35 TL 36 390 Td\n$lines\nET\n';
    objects.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 768 450] '
      '/Resources << /Font << /F1 3 0 R >> >> '
      '/Contents ${objects.length + 2} 0 R >>',
    );
    objects.add('<< /Length ${content.length} >>\nstream\n${content}endstream');
  }
  final pdf = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[];
  for (final object in objects) {
    offsets.add(pdf.length);
    pdf.write('${offsets.length} 0 obj\n$object\nendobj\n');
  }
  final start = pdf.length;
  pdf.write('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    pdf.write('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  pdf.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$start\n%%EOF\n',
  );
  return pdf.toString();
}

void main() {
  test('unsupported input returns a readable error', () async {
    await expectLater(
      readInvoiceResult(filePath: 'C:\\no-file.csv', ocrOnly: true),
      throwsA(isA<FormatException>()),
    );
  });

  test('Windows renders and recognizes multiple pages locally', () async {
    if (!(await aiStatus()).contains('Windows OCR (en')) {
      markTestSkipped('This integration check needs Windows OCR in English.');
      return;
    }
    final temp = await Directory.systemTemp.createTemp('warehouse-ocr');
    final file = File('${temp.path}/Invoice 4058.pdf');
    addTearDown(() async {
      if (await file.exists()) await file.delete();
      await temp.delete();
    });
    await file.writeAsString(_invoicePdf());
    final result = (await readInvoiceResult(
      filePath: file.path,
      ocrOnly: true,
    ))!;
    expect(result.source, startsWith('Windows OCR'));
    expect(result.text, result.raw);
    expect(result.raw.toLowerCase(), contains('dental mirror'));
    expect(result.raw.toLowerCase(), contains('ceramic powder'));
  }, skip: !Platform.isWindows);
}
