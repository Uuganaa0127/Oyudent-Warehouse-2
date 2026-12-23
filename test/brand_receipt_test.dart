import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/money.dart';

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

  test('MNT supports grouped input and does not relabel other currencies', () {
    for (final amount in [
      '12,400 MNT',
      'MNT 12400',
      '12 400₮',
      '₮ 12,400',
      '12400.00',
    ]) {
      expect(mntInput(amount), '12400');
    }
    for (final amount in ['USD 120', '€ 200', '12,50', '4.75', '45.00 EUR']) {
      expect(mntInput(amount), isEmpty);
    }
    final stock = StockBook.demo();
    const raw =
        'Brand: VITA\nVM9-A2-12 | Base | 5 | L7 | 2027-11-01 | 24,500 MNT';
    final d = ReceiptDraft.parse(raw, stock, Branch.oyudent);
    expect(d.manufacturer, 'VITA');
    expect(d.rows.single.price, '24500');
    final other = ReceiptDraft.parse(
      'Currency: USD\n$raw',
      stock,
      Branch.oyudent,
    );
    expect(other.rows.single.price, isEmpty);
  });

  for (final width in [1280, 360]) {
    testWidgets('Optional manual brand filter and unrestricted import $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(
        width.toDouble(),
        width == 1280 ? 860 : 844,
      );
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final w = Workspace(StockBook.demo(), showLogin: true);
      final vita = w.book.variants.firstWhere((v) => v.ref == 'VM9-A2-12');
      final other = w.book.variants.firstWhere((v) => v.ref == 'MED-4904');
      w.book.addCatalogVariant(
        product: vita.product,
        input: const VariantInput(ref: 'VM9-B7', label: 'B7'),
      );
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

      Future<void> type(String id, String text) async {
        await tester.ensureVisible(k(id));
        await tester.pumpAndSettle();
        await tester.enterText(k(id), text);
        await tester.pumpAndSettle();
      }

      Future<void> scan(String text) async {
        await type('receipt-scanner', text);
        await tester.testTextInput.receiveAction(TextInputAction.done);
        await tester.pumpAndSettle();
      }

      await tap(k('login-local'));
      await tap(find.text('Receipts').first);
      await tap(find.text('New receipt'));
      expect(k('match-parent-0'), findsOneWidget);
      expect(find.text('All brands'), findsWidgets);
      await tap(k('invoice-manufacturer'));
      await tap(k('option-manufacturer-VITA'));
      await tap(k('match-parent-0'));
      expect(k('option-parent-${other.product.id}'), findsNothing);
      await type('search-parent', 'VM9-A2');
      await tap(k('option-parent-${vita.product.id}'));
      await tap(k('match-0'));
      expect(k('option-variant-MED-4904'), findsNothing);
      await tap(k('option-variant-VM9-B7'));
      await scan('MED-4904');
      expect(find.textContaining('No match for'), findsOneWidget);
      expect(w.drafts['receipt:oyudent:new']['rows'].single['ref'], 'VM9-B7');
      await tap(k('invoice-manufacturer'));
      await type('search-manufacturer', 'medesy');
      await tap(k('option-manufacturer-Medesy'));
      await tap(find.text('Cancel'));
      expect(w.drafts['receipt:oyudent:new']['supplier'], 'VITA');
      await tap(k('invoice-manufacturer'));
      await tap(k('option-manufacturer-'));
      expect(w.drafts['receipt:oyudent:new']['rows'].single['ref'], 'VM9-B7');
      await tap(k('invoice-manufacturer'));
      await tap(k('option-manufacturer-VITA'));
      await scan('VM9-B7');
      await tap(k('paste-data'));
      await type(
        'import-text',
        'Invoice: V-88\nManufacturer: Medesy\nMED-4904 | Mirror | 3 | L88 | 2029-01-01 | 9,500 MNT\n'
            'VM9-A2-12 | Base | 2 | L89 | 2029-03-01 | 20,000 MNT',
      );
      await tap(k('match-lines'));
      await tap(find.text('Replace'));
      final data = w.drafts['receipt:oyudent:new'];
      expect(data['brandFilter'], isEmpty);
      expect(data['supplier'], 'Multiple brands');
      expect(data['rows'].first['ref'], 'MED-4904');
      expect(data['rows'].last['ref'], 'VM9-A2-12');
      expect(data['rows'].first['price'], '9500');
      expect(data['rows'].first['qty'], '3');
      await tap(k('post-invoice'));
      final invoice = w.invoices.incoming(w.branch, query: 'V-88').single;
      expect(invoice.lines.map((line) => line.brand), ['Medesy', 'VITA']);
      expect(tester.takeException(), isNull);
    });
  }
}
