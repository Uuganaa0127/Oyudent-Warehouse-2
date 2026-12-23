import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/brand_models.dart';
import 'package:oyudent_warehouse/brand_reader.dart';

void main() {
  for (final width in [250.0, 340.0]) {
    testWidgets(
      'Model controls switch to explicit CPU and show paths at $width',
      (tester) async {
        var enabled = false;
        var selection = 'auto';
        const path = r'D:\Installed models\Qwen3-4B-Instruct-2507-Q4_K_M.gguf';
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: width,
                  child: StatefulBuilder(
                    builder: (context, change) => BrandModelControls(
                      enabled: enabled,
                      model: selection,
                      mn: width < 300,
                      onChanged: (v, id) => change(() {
                        enabled = v;
                        selection = id;
                      }),
                      probe: (id) async => {
                        'gpu': 'NVIDIA GeForce RTX 4070',
                        'totalMiB': 12282,
                        'freeMiB': 285,
                        'requiredMiB': 5200,
                        'runtime': true,
                        'eligible': true,
                        'cuda': true,
                        'ready': id.startsWith('cpu:'),
                        'model': 'Qwen3 4B Instruct',
                        'location': path,
                        'models': [
                          {
                            'id': 'qwen4b',
                            'name': 'Qwen3 4B Instruct',
                            'path': path,
                          },
                        ],
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('5200'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('brand-model-CPU')));
        await tester.pumpAndSettle();
        expect(selection, 'cpu:auto');
        await tester.tap(find.byKey(const ValueKey('brand-model-enabled')));
        await tester.pumpAndSettle();
        expect(enabled, isTrue);
        await tester.tap(find.text(width < 300 ? 'Байршил' : 'Location'));
        await tester.pumpAndSettle();
        expect(find.text(path), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
  test(
    'Installed local Qwen3 detection and optional CPU translation',
    () async {
      final status = await brandModelStatus('cpu:qwen4b');
      expect(status['model'], 'Qwen3 4B Instruct');
      expect(status['ready'], true);
      expect(status['cpu'], true);
      expect(
        status['location'],
        endsWith('Qwen3-4B-Instruct-2507-Q4_K_M.gguf'),
      );
      const item = BrandProduct(
        title: 'Glass tray',
        brand: 'Example',
        source: 'A 50 mm glass tray for mixing dental porcelain.',
      );
      final result = await translateBrandProduct(item, model: 'cpu:qwen4b');
      expect(result.source, contains('CPU'));
      expect(result.en, contains('50'));
      expect(result.mn, matches('[А-Яа-яӨөҮү]'));
      expect(result.mnName, isNotEmpty);
      // The text is a fixed public test fixture containing no user information.
      // ignore: avoid_print
      print(
        '${result.source} | ${result.en} | ${result.mnName} | ${result.mn}',
      );
    },
    skip: Platform.environment['OYUDENT_TEST_QWEN_CPU'] != '1',
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
