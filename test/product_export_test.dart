import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:oyudent_warehouse/product_export.dart';

void main() {
  final time = DateTime.utc(2026, 12, 23, 12, 34, 56);
  final pixels = image.Image(width: 3, height: 2)
    ..setPixelRgb(0, 0, 200, 20, 120);
  final jpg = image.encodeJpg(pixels), png = image.encodePng(pixels);
  final row = <String, dynamic>{
    'title': 'Dental test',
    'brand': 'Туршилт',
    'ref': 'AB001',
    'size': '32 mm',
    'weight': '16 g',
    'packaging': '2 pcs',
    'mnName': 'Туршилтын бүтээгдэхүүн',
    'en': 'English description',
    'mn': 'Монгол тайлбар',
    'source': 'Supplier catalog',
    'url': 'https://example.invalid/item',
    'photos': [base64Encode(png), base64Encode(jpg)],
    'unrelated': 'Do not export this field',
  };
  Archive decode(List<Map<String, dynamic>> products) =>
      ZipDecoder().decodeBytes(
        buildProductResearchZip(products, createdAt: time),
        verify: true,
      );
  test(
    'a product archive includes bilingual data and unchanged photo bytes',
    () {
      final archive = decode([row]);
      const path = 'Туршилт/AB001 - Dental test';
      String read(String name) =>
          utf8.decode(archive.findFile(name)!.content as List<int>);
      expect(read('Туршилт/Overview.txt'), contains('AB001'));
      expect(read('$path/English.txt'), contains('English description'));
      expect(read('$path/Mongolian.txt'), contains('Монгол тайлбар'));
      expect(read('$path/Mongolian.txt'), contains('Савлагаа  2 pcs'));
      final metadata = jsonDecode(read('$path/Metadata.json')) as Map;
      expect(metadata['ref'], 'AB001');
      expect(metadata['dimensions'], '32 mm');
      expect(metadata['weight'], '16 g');
      expect(metadata['sourceURL'], row['url']);
      expect(metadata['exportedAt'], time.toIso8601String());
      expect(metadata.containsKey('unrelated'), isFalse);
      expect(metadata['photos'], ['Photos/01.png', 'Photos/02.jpg']);
      expect(archive.findFile('$path/Photos/01.png')!.content, png);
      expect(archive.findFile('$path/Photos/02.jpg')!.content, jpg);
    },
  );

  test('Windows folder names are safe and colliding titles stay separate', () {
    final archive = decode([
      {'brand': 'CON', 'title': '../A/B?'},
      {'brand': 'con', 'title': '..\\A\\B*'},
      {'brand': '..', 'title': 'NUL.txt'},
      {'brand': '..', 'title': 'LPT1'},
    ]);
    final names = archive.files.map((entry) => entry.name).toList();
    expect(names.where((name) => name.endsWith('Metadata.json')), hasLength(4));
    expect(
      names.map((name) => name.toLowerCase()).toSet(),
      hasLength(names.length),
    );
    expect(names, contains('_CON/A B (2)/Metadata.json'));
    expect(names, contains('Unbranded/_NUL.txt/Metadata.json'));
    expect(names, contains('Unbranded/_LPT1/Metadata.json'));
    expect(
      names.every(
        (name) => !name.contains(RegExp(r'[:\\?*<>|]')) && !name.contains('..'),
      ),
      isTrue,
    );
  });

  test('invalid inputs fail before any directory or file operation', () {
    expect(() => decode([]), throwsFormatException);
    expect(
      () => decode([
        {
          'photos': [base64Encode(utf8.encode('invalid image'))],
        },
      ]),
      throwsFormatException,
    );
  });
}
