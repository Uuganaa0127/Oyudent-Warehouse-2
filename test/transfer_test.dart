import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/main.dart'
    show WarehouseApp, Workspace, openTransfer, appTheme;
import 'package:oyudent_warehouse/stock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Warehouse');
    fonts.addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
    await fonts.load();
  });

  for (final b in Branch.values) {
    test('One invoice, two lots, no stock changes until confirmed from $b', () {
      final stock = StockBook.demo();
      final inv = InvoiceBook.demo(stock);
      final destination = Branch.values.firstWhere((branch) => branch != b);
      final rows = stock.items
          .where((i) => i.branch == b && i.qty > 1)
          .take(2)
          .toList();
      final before = jsonEncode(stock.toJson());
      final count = inv.transfers(b).length;
      final incoming = inv.incoming(destination).length;
      final result = inv.prepareTransfer(
        stock: stock,
        from: b,
        quantities: {rows.first.id: 2, rows.last.id: 1},
        note: 'Lab',
      );
      expect(jsonEncode(stock.toJson()), before);
      expect(inv.transfers(b), hasLength(count));
      expect(result.invoice.quantity, 3);
      expect(result.invoice.from, b);
      expect(result.invoice.to, destination);
      expect(result.invoice.movementIds.toSet(), hasLength(4));
      expect(result.invoice.lines.first.sourceShelf, rows.first.shelf);
      expect(result.invoice.lines.first.expiry, rows.first.expiry);
      expect(result.stock.item(rows.first.id).qty, rows.first.qty - 2);
      expect(result.stock.item(rows.last.id).qty, rows.last.qty - 1);
      final restored = InvoiceBook.fromJson(result.invoices.toJson());
      restored.sync(result.stock);
      restored.sync(result.stock);
      expect(restored.transfers(b), hasLength(count + 1));
      expect(restored.incoming(destination), hasLength(incoming + 1));
      final saved = restored
          .incoming(destination, query: result.invoice.number)
          .single;
      expect(saved.movementIds, result.invoice.movementIds);
      expect(saved.lines.last.sourceShelf, rows.last.shelf);
      for (final l in saved.lines) {
        final dest = result.stock.item(l.itemId);
        final prev = stock.items.where((i) => i.id == l.itemId).firstOrNull;
        expect(dest.branch, destination);
        expect(dest.qty, (prev?.qty ?? 0) + l.quantity);
      }
    });
  }
  test('If the second item is invalid nothing is deducted on the first', () {
    final stock = StockBook.demo();
    final book = InvoiceBook.demo(stock);
    final o = stock.items
        .where((i) => i.branch == Branch.oyudent && i.qty > 0)
        .toList();
    final c = stock.items.firstWhere(
      (i) => i.branch == Branch.centech && i.qty > 0,
    );
    final original = jsonEncode(stock.toJson()),
        invoices = jsonEncode(book.toJson());
    for (final lines in [
      {o.first.id: 1, o.last.id: o.last.qty + 1},
      {o.first.id: 1, c.id: 1},
    ]) {
      expect(
        () => book.prepareTransfer(
          stock: stock,
          from: Branch.oyudent,
          quantities: lines,
        ),
        throwsArgumentError,
      );
      expect(jsonEncode(stock.toJson()), original);
      expect(jsonEncode(book.toJson()), invoices);
    }
  });

  testWidgets('Local invoices have no token field or online invoice controls', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 920);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final w = Workspace(StockBook.demo());
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    for (final page in ['Receipts', 'Transfers']) {
      await t.tap(find.text(page).first);
      await t.pumpAndSettle();
      expect(find.text('Oyudent API access token'), findsNothing);
      expect(find.byKey(const ValueKey('invoice-online-toggle')), findsNothing);
      expect(w.invoices.hasRemote, isFalse);
      expect(
        find.text(page == 'Receipts' ? 'New receipt' : 'New transfer'),
        findsOneWidget,
      );
      final incoming = find.byKey(const ValueKey('receipt-open-incoming'));
      if (page == 'Receipts') {
        await t.tap(incoming);
        await t.pumpAndSettle();
        expect(find.byKey(const ValueKey('new-incoming')), findsOneWidget);
      } else {
        expect(incoming, findsNothing);
      }
    }
  });

  for (final width in [320, 1280]) {
    testWidgets('POS picking, scan, quantity, removal and review at $width', (
      t,
    ) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width.toDouble(), 760);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final w = Workspace(StockBook.demo())..mn = width < 500;
      final a = w.items.firstWhere(
        (i) => i.qty > 2 && w.items.where((r) => r.spec == i.spec).length == 1,
      );
      final b = w.items.firstWhere((i) => i.qty > 0 && i.spec != a.spec);
      final n = w.invoices.transfers(w.branch).length;
      final firstQty = a.qty;
      await t.pumpWidget(
        MaterialApp(
          theme: appTheme(),
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(
                onPressed: () => openTransfer(c, w),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      Finder key(String id) => find.byKey(ValueKey(id));
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      await tap(find.text('Open'));
      final search = key('transfer-search');
      await t.enterText(search, a.spec.barcode);
      await t.pumpAndSettle();
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      await t.enterText(search, b.ref);
      await t.pumpAndSettle();
      await tap(key('transfer-add-${b.id}'));
      if (width < 780) await tap(key('transfer-cart-tab'));
      await tap(key('transfer-remove-${b.id}'));
      expect(key('transfer-line-${b.id}'), findsNothing);
      await t.enterText(key('transfer-qty-${a.id}'), '2');
      await t.pumpAndSettle();
      final number = key('transfer-number');
      final day = key('transfer-date');
      final price = key('transfer-price-${a.id}');
      String value(Finder f) => t.widget<TextField>(f).controller!.text;
      expect(value(number), w.invoices.nextTransferNumber(w.book));
      await t.enterText(number, 'TX-543');
      await t.enterText(day, '2025-02-29');
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(key('transfer-review')).onPressed, isNull);
      await t.enterText(day, '2025-02-28');
      await t.enterText(price, '1000000000');
      await t.pumpAndSettle();
      expect(t.widget<FilledButton>(key('transfer-review')).onPressed, isNull);
      await t.enterText(price, '3210');
      await t.pumpAndSettle();
      expect(t.widget<Text>(key('transfer-total')).data, '6,420 MNT');
      await tap(find.byTooltip(w.mn ? 'Болих' : 'Cancel'));
      expect(w.book.item(a.id).qty, firstQty);
      await tap(find.text('Open'));
      expect(value(number), 'TX-543');
      expect(value(day), '2025-02-28');
      expect(value(price), '3210');
      if (width < 780) await tap(key('transfer-products-tab'));
      await t.enterText(search, b.ref);
      await t.pumpAndSettle();
      await tap(key('transfer-add-${b.id}'));
      await tap(key('transfer-review'));
      expect(key('transfer-summary'), findsOneWidget);
      expect(find.textContaining('TX-543  ·  2025-02-28'), findsOneWidget);
      expect(w.book.item(a.id).qty, firstQty);
      await tap(find.text(w.mn ? 'Засах' : 'Edit'));
      expect(value(number), 'TX-543');
      await t.enterText(number, w.invoices.transfers(w.branch).first.number);
      await t.pumpAndSettle();
      await tap(key('transfer-review'));
      expect(key('transfer-summary'), findsNothing);
      expect(w.book.item(a.id).qty, firstQty);
      await t.enterText(number, 'TX-544');
      await t.enterText(price, '3310');
      await t.pumpAndSettle();
      await tap(key('transfer-review'));
      await tap(key('transfer-post'));
      expect(w.book.item(a.id).qty, firstQty - 2);
      expect(w.invoices.transfers(w.branch), hasLength(n + 1));
      final saved = w.invoices.transfers(w.branch, query: 'TX-544').single;
      expect(saved.quantity, 3);
      expect(saved.total, 6620 + b.price);
      expect(saved.time.day, 28);
      expect(w.drafts, isNot(contains('transfer:${w.branch.name}')));
      expect(t.takeException(), isNull);
    });
  }
}
