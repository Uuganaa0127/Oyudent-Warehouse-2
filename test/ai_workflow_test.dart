import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

const mixed = """Invoice: MATCH-42
Supplier: Example dental
REF | PRODUCT | QTY | LOT | EXPIRY | UNIT PRICE
ASA-0601 | ASA Dental Explorer | 6 | A971 | 2028-05-11 | 15000
VM9-B4-12 | VITA VM 9 Base Dentine B4 | 8 | A974 | 2028-08-20 | 28000
Q-99 | New dental resin | 2 | B127 | 2028-03-11 | 7000""";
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
  for (final width in [1280, 390]) {
    testWidgets('Invoice import to registration and receipt $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(
        width.toDouble(),
        width == 1280 ? 860 : 844,
      );
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final w = Workspace(StockBook.demo());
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

      final lots = w.items.length,
          received = w.invoices.incoming(w.branch).length;
      expect(find.text('Stock value (MNT)'), findsNothing);
      for (final label in [
        'Low stock',
        'Near expiry',
        'Incoming products',
        'Recent invoices',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      await page('Receipts');
      w.hardware = (reader: true, trainer: true, gpu: 'Demo GPU');
      w.commit();
      await tester.pumpAndSettle();
      await tap(k('ai-switch'));
      await tap(k('reader-qwen'));
      expect(w.readerModel, 'qwen');
      await tap(k('ai-switch'));
      await tap(find.text('New receipt'));
      expect(k('brand-discovery'), findsNothing);
      await tap(k('paste-data'));
      await tester.enterText(k('import-text'), mixed);
      await tester.pumpAndSettle();
      await tap(k('match-lines'));
      expect(find.text('Registered variant'), findsOneWidget);
      expect(k('register-variant-1'), findsOneWidget);
      expect(k('register-product-2'), findsOneWidget);
      expect(tester.widget<FilledButton>(k('post-invoice')).onPressed, isNull);
      await tap(k('register-variant-1'));
      await tap(k('save-product'));
      final added = w.book.variants.singleWhere((v) => v.ref == 'VM9-B4-12');
      expect(added.product.name, 'VITA VM 9 Base Dentine');
      expect(added.label, 'B4');
      await tap(k('register-product-2'));
      await tap(k('save-product'));
      expect(
        w.book.variants.singleWhere((v) => v.ref == 'Q-99').product.name,
        'New dental resin',
      );
      expect(find.text('Registered variant'), findsNWidgets(3));
      expect(w.items, hasLength(lots));
      expect(w.invoices.incoming(w.branch), hasLength(received));
      expect(k('prepare-receipt'), findsNothing);
      expect(
        tester.widget<FilledButton>(k('post-invoice')).onPressed,
        isNotNull,
      );
      expect(k('receipt-scanner-1'), findsOneWidget);
      expect(k('receipt-scanner-2'), findsOneWidget);
      await tester.ensureVisible(k('receipt-scanner-2'));
      await tester.enterText(k('receipt-scanner-2'), 'Q-99');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      await tap(k('post-invoice'));
      expect(w.items.singleWhere((r) => r.lot == 'B127').qty, 3);
      expect(w.items.singleWhere((r) => r.lot == 'A974').qty, 8);
      expect(w.items.singleWhere((r) => r.lot == 'A971').qty, 6);
      expect(
        w.invoices.incoming(w.branch, query: 'MATCH-42').single.lines,
        hasLength(3),
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await page('Overview');
      expect(find.text('MATCH-42'), findsOneWidget);
      await tap(find.text('MATCH-42'));
      expect(find.textContaining('LOT A974'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await page('Inventory');
      expect(find.text('Stock value'), findsNothing);
      expect(find.textContaining('MNT'), findsNothing);
    });
  }
}
