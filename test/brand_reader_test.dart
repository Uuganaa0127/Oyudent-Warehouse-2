import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/brand_reader.dart';

void main() {
  const product = BrandProduct(
    title: 'Demo tray',
    brand: 'Demo',
    ref: '42',
    size: '50 mm',
    source: 'A 50 mm glass tray.',
    url: 'https://example.org/tray',
    photos: ['privatePhoto'],
  );
  final approval = product.approval(
    en: 'A glass tray, 50 mm.',
    mn: '50 мм шилэн хавтан.',
    mnName: 'Шилэн хавтан',
  );

  test(
    'An approved translation works offline and takes precedence over the model',
    () async {
      final result = await translateBrandProduct(
        product,
        approved: [approval],
        useAI: false,
      );
      expect(result.mnName, 'Шилэн хавтан');
      expect(result.source, 'Approved translation');
      expect(approval.containsKey('photos'), isFalse);
    },
  );
  test(
    'An unapproved or different-size item cannot become an exact hit',
    () async {
      for (final row in [
        {...approval, 'approved': false},
        {...approval, 'dimensions': '60 mm'},
        {...approval, 'mn': ''},
        {...approval, 'ref': '43'},
      ]) {
        await expectLater(
          translateBrandProduct(product, approved: [row], useAI: false),
          throwsFormatException,
        );
      }
    },
  );
  test('Export matches Warehouse AI, deduplicates, and excludes URLs, photos and drafts', () {
    final result = brandTrainingJsonl([
      approval,
      approval,
      {...approval, 'title': 'Draft', 'approved': false},
    ]);
    expect(result, isNot(contains('privatePhoto')));
    expect(result, isNot(contains('example.org')));
    final messages = jsonDecode(result)['messages'] as List;
    expect(messages.map((m) => m['role']), ['system', 'user', 'assistant']);
    expect(jsonDecode(messages[1]['content'])['dimensions'], '50 mm');
    expect(jsonDecode(messages.last['content'])['mn'], approval['mn']);
  });
  test(
    'Related variants and repeated source text cannot leak into evaluation',
    () async {
      final rows = [
        for (final title in [
          'Tray 1',
          'Tray 2',
          'Brush',
          'Box',
          'Probe',
          'Mirror',
          'Kit',
          'Paste',
          'Floss',
          'Gloves',
        ])
          {
            ...approval,
            'title': title,
            'source': title == 'Probe' ? 'Tray 2' : title,
          },
      ];
      final result = await brandTrainingFiles(rows);
      final train = result['Unsloth-train.jsonl']!,
          evaluation = result['Unsloth-eval.jsonl']!;
      expect(train, isNotEmpty);
      expect(evaluation, isNotEmpty);
      expect(
        const LineSplitter().convert(train + evaluation),
        hasLength(rows.length),
      );
      expect(
        [train, evaluation].any(
          (file) =>
              file.contains('Tray 1') &&
              file.contains('Tray 2') &&
              file.contains('Probe'),
        ),
        isTrue,
      );
    },
  );
  test(
    'Windows bridge rejects private links before making any request',
    () async {
      expect(await hasBrandRuntime(), isTrue);
      await expectLater(
        readBrandProduct('https://127.0.0.1/'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('public HTTPS'),
          ),
        ),
      );
    },
    skip: Platform.environment['OYUDENT_NODE_TEST'] != '1',
  );
  test('Each explicit local export has a fresh directory', () async {
    final first = await exportBrandTraining([approval]);
    final second = await exportBrandTraining([approval]);
    expect(first, isNot(second));
    for (final path in [first, second]) {
      expect(Directory(path).listSync(), hasLength(3));
      expect(
        await File('$path/Approved-training.jsonl').readAsString(),
        brandTrainingJsonl([approval]),
      );
    }
  }, skip: Platform.environment['OYUDENT_EXPORT_TEST'] != '1');
  test(
    'Live local GPU smoke test',
    () async {
      final result = await translateBrandProduct(product);
      expect(result.mn, matches('[А-Яа-яӨөҮү]'));
      expect(result.en, contains('50'));
      expect(result.source, contains('CUDA'));
    },
    skip: Platform.environment['OYUDENT_GPU_TEST'] != '1',
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
