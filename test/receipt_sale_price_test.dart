import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/stock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('Warehouse');
    for (final file in ['Regular', 'Medium', 'Bold', 'Black']) {
      font.addFont(rootBundle.load('assets/fonts/Roboto-$file.ttf'));
    }
    await font.load();
  });
  const branch = Branch.oyudent;
  test(
    'A connected receipt distinguishes a missing price from explicit zero',
    () {
      final book = StockBook.demo();
      final spec = book.variants.first;
      book.setSalePrice(spec, 0);
      final draft = ReceiptDraft()..number = 'MNT-1';
      final row = ReceiptRow()
        ..select(spec, book, branch)
        ..lot = 'MNT-LOT'
        ..quantity = '1';
      draft.rows.add(row);
      InvoiceLine post() => draft
          .post(book, InvoiceBook(), branch, requireSalePrice: true)
          .$2
          .lines
          .single;
      expect(
        post,
        throwsA(
          isA<ArgumentError>().having((e) => e.message, 'message', 'sale-1'),
        ),
      );
      row.salePrice = '0';
      expect(post().grossUnitPrice, 0);
      row.salePrice = '';
      book.setSalePrice(spec, 1200);
      expect(post().quantity, 1);
    },
  );

  test('Stale gross prices do not survive net or variant changes', () {
    final book = StockBook.demo();
    final row = ReceiptRow()
      ..select(book.variants.first, book, branch)
      ..salePrice = '9095'
      ..saleGross = 10004;
    expect(row.saleGross, 10004);
    row.salePrice = '9095';
    expect(row.saleGross, isNull);
    row.saleGross = 11000;
    expect(row.saleGross, isNull);
    row.saleGross = 10004;
    row.select(book.variants.last, book, branch);
    expect(row.saleGross, isNull);
    expect(row.salePrice, isEmpty);
  });

  test('A lot across shelves requires a single gross even if nets match', () {
    final book = StockBook.demo();
    final draft = ReceiptDraft()..number = 'MNT-2';
    for (final shelf in ['A-01', 'B-02']) {
      draft.rows.add(
        ReceiptRow()
          ..select(book.variants.first, book, branch)
          ..lot = 'ONE-LOT'
          ..shelf = shelf
          ..quantity = '1'
          ..salePrice = '9095',
      );
    }
    draft.rows.last.saleGross = 10004;
    WarehouseInvoice post() =>
        draft.post(book, InvoiceBook(), branch, requireSalePrice: true).$2;
    expect(
      post,
      throwsA(
        isA<ArgumentError>().having((e) => e.message, 'message', 'sale-2'),
      ),
    );
    draft.rows.first.salePrice = '';
    expect(post().lines.map((line) => line.grossUnitPrice), [10004, 10004]);
  });

  testWidgets('An entered gross survives reopening, totals and posting', (
    t,
  ) async {
    t.view.physicalSize = const Size(1280, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final w = Workspace(StockBook.demo());
    Finder key(String id) => find.byKey(ValueKey(id));
    Future<void> tap(String text) async {
      await t.tap(find.text(text));
      await t.pumpAndSettle();
    }

    final gross = key('receipt-sale-gross-0');
    final net = key('receipt-sale-cost-0');
    String value(Finder f) => t.widget<TextField>(f).controller!.text;
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    await tap('Receipts');
    await tap('New receipt');
    await t.enterText(key('invoice-number'), 'MNT-10004');
    await t.tap(key('invoice-manufacturer'));
    await t.pumpAndSettle();
    await t.tap(key('option-manufacturer-VITA'));
    await t.pumpAndSettle();
    await t.enterText(key('receipt-scanner'), w.items.first.ref);
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    await t.enterText(gross, '10004');
    await t.pumpAndSettle();
    expect(value(net), '9095');
    expect(find.textContaining('Incl. VAT  10,004 MNT'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap('New receipt');
    expect(value(gross), '10004');
    await t.enterText(net, '10000');
    await t.pumpAndSettle();
    expect(value(gross), '11000');
    await t.enterText(gross, '10004');
    await t.pumpAndSettle();
    await t.tap(key('post-invoice'));
    await t.pumpAndSettle();
    final invoice = w.invoices.incoming(branch, query: 'MNT-10004').single;
    expect(invoice.lines.single.netUnitPrice, 9095);
    expect(invoice.lines.single.grossUnitPrice, 10004);
    final saved = InvoiceBook.fromJson(jsonDecode(jsonEncode(w.invoices)));
    expect(
      saved
          .incoming(branch, query: 'MNT-10004')
          .single
          .lines
          .single
          .grossUnitPrice,
      10004,
    );
  });
}
