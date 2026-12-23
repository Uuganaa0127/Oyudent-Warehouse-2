import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final f = FontLoader('Warehouse');
    for (final file in ['Regular', 'Medium', 'Bold', 'Black']) {
      f.addFont(rootBundle.load('assets/fonts/Roboto-$file.ttf'));
    }
    await f.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  testWidgets(
    'Custom brand survives conflicting source metadata and reopening registration',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 850);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final w = Workspace(StockBook.demo());
      w.translations.add({
        'brand': 'Distributor Name',
        'title': 'Demo ceramic',
        'ref': 'CR-221',
        'source': 'Ceramic powder',
        'dimensions': '',
        'packaging': '20 g',
        'url': 'https://example.com/ceramic',
        'mnName': 'Керамик',
        'en': 'Ceramic powder',
        'mn': 'Керамик нунтаг',
        'approved': DateTime(2026, 12, 20).toIso8601String(),
      });
      await tester.pumpWidget(WarehouseApp(model: w));
      await tester.pumpAndSettle();
      Finder k(String name) => find.byKey(ValueKey(name));
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f.first);
        await tester.pumpAndSettle();
        await tester.tap(f.first);
        await tester.pumpAndSettle();
      }

      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      void expectBrand(String key, String brand) {
        expect(
          find.descendant(of: k(key), matching: find.text(brand)),
          findsOneWidget,
        );
      }

      await tap(find.text('Add with AI'));
      expect(k('paste-data'), findsNothing);
      await tap(k('ai-learning'));
      await tap(find.text('Distributor Name · Demo ceramic'));
      await tap(k('brand-brand'));
      await tester.enterText(k('search-manufacturer'), 'Example Dental Lab');
      await tester.pumpAndSettle();
      await tap(k('custom-manufacturer'));
      expectBrand('brand-brand', 'Example Dental Lab');
      expect(k('brand-mismatch'), findsOneWidget);
      await back();
      await tap(find.text('Add with AI'));
      expect(k('brand-mismatch'), findsOneWidget);
      expectBrand('brand-brand', 'Example Dental Lab');
      await tap(k('brand-register'));
      expectBrand('add-manufacturer', 'Example Dental Lab');
      await tester.enterText(k('add-name'), 'Demo ceramic powder');
      await back();
      await tap(k('brand-register'));
      expectBrand('add-manufacturer', 'Example Dental Lab');
      expect(
        tester.widget<TextField>(k('add-name')).controller!.text,
        'Demo ceramic powder',
      );
      await tap(k('save-product'));
      expect(w.book.products.last.manufacturer, 'Example Dental Lab');
      expect(w.book.products.last.name, 'Demo ceramic powder');
      expect(w.translations.single['brand'], 'Distributor Name');
      expect(tester.takeException(), isNull);
    },
  );

  for (final width in [1280, 320]) {
    testWidgets('Brand review and approved corrections $width', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(
        width.toDouble(),
        width == 1280 ? 860 : 844,
      );
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final w = Workspace(StockBook.demo())..mn = width == 960 || width == 320;
      await tester.pumpWidget(
        RepaintBoundary(
          key: const ValueKey('frame'),
          child: WarehouseApp(model: w),
        ),
      );
      await tester.pumpAndSettle();
      Finder k(String key) => find.byKey(ValueKey(key));
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f.first);
        await tester.pumpAndSettle();
        await tester.tap(f.first);
        await tester.pumpAndSettle();
      }

      Future<void> page(String title) async {
        if (width < 930) await tap(find.byTooltip(w.mn ? 'Цэс' : 'Menu'));
        final node = find.text(title);
        await tap(
          width < 930
              ? find.descendant(of: find.byType(Drawer), matching: node)
              : node,
        );
      }

      Future<void> back() async {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }

      String t(String en, String mn) => w.mn ? mn : en;

      await page(t('Add with AI', 'AI-аар бараа нэмэх'));
      expect(k('brand-discovery'), findsOneWidget);
      expect(k('brand-brand'), findsNothing);
      expect(k('paste-data'), findsNothing);
      Future<void> type(String key, String text) async {
        await tester.ensureVisible(k(key));
        await tester.pumpAndSettle();
        await tester.enterText(k(key), text);
        await tester.pumpAndSettle();
      }

      await type('brand-query', 'Test ceramic');
      await tap(k('brand-manual'));
      await tap(k('brand-brand'));
      await type('search-manufacturer', 'viTa');
      await tap(k('option-manufacturer-VITA'));
      expect(
        find.descendant(of: k('brand-brand'), matching: find.text('VITA')),
        findsOneWidget,
      );
      await type('brand-ref', 'TC-2026');
      await type('brand-source', 'Ceramic powder 20 g');
      await type('brand-weight', '20 g');
      await type('brand-en', 'Ceramic powder 20 g');
      await type('brand-mnName', 'Керамик нунтаг');
      await type('brand-mn', 'Керамик нунтаг 20 г');
      expect(w.translations, isEmpty);
      await tap(k('brand-approve'));
      expect(w.translations.single['title'], 'Test ceramic');
      await back();
      expect(w.drafts, contains('brand:oyudent'));
      await page(t('Add with AI', 'AI-аар бараа нэмэх'));
      for (final key in ['en', 'mnName', 'mn']) {
        await type('brand-$key', '');
      }
      await tap(k('brand-translate'));
      expect(
        tester.widget<TextField>(k('brand-mn')).controller!.text,
        'Керамик нунтаг 20 г',
      );
      await tap(k('brand-register'));
      expect(
        find.descendant(of: k('add-manufacturer'), matching: find.text('VITA')),
        findsOneWidget,
      );
      expect(k('add-saleGross'), findsNothing);
      await tap(k('save-product'));
      final product = w.book.products.last;
      expect(product.mongolianName, 'Керамик нунтаг');
      expect(product.manufacturer, 'VITA');
      expect(product.descriptionEn, 'Ceramic powder 20 g');
      expect(product.descriptionMn, 'Керамик нунтаг 20 г');
      expect(w.book.variants.last.ref, 'TC-2026');
      expect(w.items.where((i) => i.ref == 'TC-2026'), isEmpty);
      expect(w.drafts, isNot(contains('brand:oyudent')));
      await back();
      expect(tester.takeException(), isNull);
    });
  }
}
