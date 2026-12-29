import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/stock.dart';

const input = """Invoice: INV-4058
Supplier: Oyudent Demo
REF | PRODUCT | QTY | LOT | EXPIRY | UNIT PRICE
ASA-0601 | Dental mirror | 6 | A971 | 2028-05-11 | 15000
VM9-A2-12 | Ceramic powder | 8 | A974 | 2028-08-20 | 28,000""";

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final f = FontLoader('Warehouse');
    for (final file in ['Regular', 'Medium', 'Bold', 'Black']) {
      f.addFont(rootBundle.load('assets/fonts/Roboto-$file.ttf'));
    }
    await f.load();
  });
  const b = Branch.oyudent;
  test(
    'Review validates rows, dates and unknowns before posting any stock',
    () {
      final s = StockBook.demo(), inv = InvoiceBook.demo(s);
      final invalid = ReceiptDraft.parse(
        input.replaceFirst('VM9-A2-12', 'FAKE-2'),
        s,
        b,
      );
      expect(invalid.rows.last.ref, isEmpty);
      expect(() => invalid.post(s, inv, b), throwsArgumentError);
      expect(inv.incoming(b, query: 'INV-4058'), isEmpty);
      expect(s.items.where((i) => i.lot == 'A971'), isEmpty);
      expect(expiryDay('2028-02-31'), isNull);
      final draft = ReceiptDraft.parse(input, s, b);
      expect(draft.total, 314000);
      final (copy, invoice) = draft.post(s, inv, b);
      expect(invoice.lines.map((l) => l.ref), ['ASA-0601', 'VM9-A2-12']);
      expect(copy.items.singleWhere((i) => i.lot == 'A971').qty, 6);
      expect(() => draft.post(copy, inv, b), throwsArgumentError);
      expect(copy.items.singleWhere((i) => i.lot == 'A971').qty, 6);
      expect(inv.incoming(Branch.centech, query: 'INV-4058'), isEmpty);
    },
  );
  Finder k(String key) => find.byKey(ValueKey(key));
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f.first);
    await t.pumpAndSettle();
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  test('Auto lots skip later manual entries and duplicate scans are rejected when ambiguous', () {
    final s = StockBook.demo(), d = ReceiptDraft();
    final code = s.nextLot();
    d.rows.addAll([ReceiptRow(), ReceiptRow()..lot = code, ReceiptRow()]);
    final lots = d.lotsFor(s);
    expect(lots.toSet(), hasLength(3));
    expect(lots[1], code);
    expect(d.lotsFor(s), lots);
    final v = s.variants.first;
    d.rows[0].ref = d.rows[2].ref = v.ref;
    expect(() => d.scan(v.barcode, s, b), throwsArgumentError);
    expect(d.rows.every((r) => r.quantity.isEmpty), isTrue);
  });

  testWidgets(
    'Receipt scanner increments a variant, posts a generated lot and opens its label',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 900);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final w = Workspace(StockBook.demo());
      final v = w.book.registerCatalog(
        name: 'Test scan',
        manufacturer: 'VITA',
        category: 'Equipment',
        first: const VariantInput(label: 'Medium'),
      );
      final code = w.book.nextLot();
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      await tap(t, find.text('Receipts'));
      await tap(t, find.text('New receipt'));
      Future<void> scan(String value) async {
        await t.enterText(k('receipt-scanner'), value);
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
      }

      await tap(t, k('invoice-manufacturer'));
      await tap(t, k('option-manufacturer-VITA'));
      await scan('unknown-X999');
      expect(find.textContaining('No match for'), findsOneWidget);
      await scan(v.barcode);
      await scan(v.barcode);
      expect(find.textContaining('×  2'), findsOneWidget);
      await t.enterText(k('invoice-number'), 'SC-001');
      expect(k('receipt-cost-0'), findsNothing);
      expect(k('receipt-gross-0'), findsNothing);
      await t.enterText(k('receipt-sale-gross-0'), '1100');
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(k('receipt-sale-cost-0')).controller!.text,
        '1000',
      );
      await tap(t, k('shelf-0'));
      await t.enterText(k('search-shelf'), 'A-01');
      await t.pumpAndSettle();
      await tap(t, k('option-shelf-A-01'));
      await tap(t, k('post-invoice'));
      final row = w.items.singleWhere((i) => i.ref == v.ref);
      expect(row.lot, code);
      expect(row.qty, 2);
      expect(row.price, 0);
      expect(row.lotSaleNet, 1000);
      expect(row.shelf, 'A-01');
      await tap(t, find.text('Print label'));
      expect(t.widget<ChoiceChip>(k('encode-lot')).selected, isTrue);
      expect(find.text(code), findsOneWidget);
      expect(k('barcode-art'), findsOneWidget);
    },
  );

  for (final width in [360, 1280]) {
    testWidgets(
      'Receipt search, AI toggle, review and post, both transfer directions $width',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width.toDouble(), 850);
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        String? saved;
        final w = Workspace(
          StockBook.demo(),
          save: (s) async {
            saved = s;
          },
        );
        await t.pumpWidget(WarehouseApp(model: w));
        await t.pumpAndSettle();
        await tap(t, find.text('Receipts'));
        w.hardware = (reader: true, trainer: true, gpu: 'Demo GPU');
        w.commit();
        await t.pumpAndSettle();
        await tap(t, k('ai-switch'));
        expect(w.localAI, isTrue);
        await tap(t, k('ai-switch'));
        expect(w.localAI, isFalse);
        await tap(t, find.text('New receipt'));
        await tap(t, k('paste-data'));
        await t.enterText(k('import-text'), input);
        await t.pumpAndSettle();
        await tap(t, k('match-lines'));
        expect(k('match-1'), findsOneWidget);
        expect(w.items.where((i) => i.lot == 'A971'), isEmpty);
        await tap(t, k('post-invoice'));
        expect(w.items.singleWhere((i) => i.lot == 'A974').qty, 8);
        expect(find.textContaining('LOT A974'), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        for (final s in ['4058', 'VITA', 'A974']) {
          await t.enterText(k('invoice-search'), s);
          await t.pumpAndSettle();
          expect(find.text('INV-4058'), findsOneWidget);
        }
        await w.pending;
        final restored = Workspace(StockBook.demo())..restore(saved!);
        expect(
          restored.invoices.incoming(b, query: 'A971').single.quantity,
          14,
        );
        await tap(t, find.text(width < 930 ? 'Transfer' : 'Transfers'));
        expect(find.text('New transfer'), findsOneWidget);
        final doc = w.invoices.transfers(w.branch).first;
        await tap(t, k('invoice-${doc.id}'));
        expect(
          find.textContaining(doc.lines.first.ref),
          findsAtLeastNWidgets(1),
        );
        expect(t.takeException(), isNull);
      },
    );
  }
  testWidgets('Reference data supplies product picker and is branch scoped', (
    t,
  ) async {
    t.view.physicalSize = const Size(1280, 860);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final w = Workspace(StockBook.demo());
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    await tap(t, find.text('Reference data'));
    await tap(t, find.text('Add value'));
    await t.enterText(k('reference-name'), 'Local Maker');
    await tap(t, k('save-reference'));
    expect(w.choices('manufacturer').first.value, 'Local Maker');
    await tap(t, find.text('Inventory'));
    await tap(t, find.text('Add product'));
    await tap(t, k('add-manufacturer'));
    expect(find.text('Local Maker'), findsOneWidget);
    expect(
      w.refs
          .options('manufacturer', Branch.centech, w.book)
          .any((o) => o.value == 'Local Maker'),
      isFalse,
    );
  });
}
