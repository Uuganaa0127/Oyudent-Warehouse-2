import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/brand_reader.dart';

void main() {
  const product = BrandProduct(
    title: 'Training tray',
    ref: 'TEST-42',
    brand: 'Example',
    size: '50 mm',
    weight: '12 g',
    source: 'Glass tray for mixing dental porcelain.',
    url: 'https://example.org/PRIVATE',
    photos: ['PRIVATE'],
  );
  Map<String, dynamic> approval(String mn) => product.approval(
    en: 'Dental porcelain mixing tray.',
    mn: mn,
    mnName: 'Шилэн хавтан',
  );

  test('Approving a correction preserves one offline translation and its earlier wording', () async {
    final records = <Map<String, dynamic>>[];
    approveBrandTranslation(
      records,
      approval('Хавтан.'),
      generated: {'mn': 'Анхны хувилбар.'},
    );
    approveBrandTranslation(records, approval('Шилэн хавтан.'));
    expect(records.single['corrections'], hasLength(2));
    expect(
      (await translateBrandProduct(
        product,
        approved: records,
        useAI: false,
      )).mn,
      'Шилэн хавтан.',
    );
  });
  test('Native Warehouse AI language transfer is private, compatible and preview-only', () async {
    final records = <Map<String, dynamic>>[];
    approveBrandTranslation(
      records,
      approval('Шилэн хавтан.'),
      generated: {'mn': 'Хавтан.'},
    );
    final terms = [
      {'en': 'glass tray', 'mn': 'шилэн хавтан'},
    ];
    final text = await brandLanguageFile(records, terms);
    expect(text, isNot(contains('PRIVATE')));
    expect(jsonDecode(text)['type'], 'Oyudent Language');
    final destination = <Map<String, dynamic>>[];
    final preview = await previewBrandLanguage(text, destination, []);
    expect(destination, isEmpty);
    expect(preview.terms, terms);
    expect(preview.corrections, 1);
    expect(preview.records.single['corrections'], hasLength(1));
    expect(preview.records.single['url'], '');
    expect(
      (await translateBrandProduct(
        product,
        approved: preview.records,
        useAI: false,
      )).mn,
      'Шилэн хавтан.',
    );
    final again = await previewBrandLanguage(
      text,
      preview.records,
      preview.terms,
    );
    expect(again.empty, isTrue);
    expect(again.skipped, 2);
    await expectLater(
      previewBrandLanguage('{"type":"Invalid"}', [], []),
      throwsFormatException,
    );
    expect(destination, isEmpty);
  }, skip: Platform.environment['OYUDENT_NODE_TEST'] != '1');
}
