import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/stock.dart';

void main() {
  const branch = Branch.oyudent;
  late StockBook stock;
  late Variant variant;

  setUp(() {
    stock = StockBook.empty();
    variant = stock.registerCatalog(
      name: 'Test material',
      category: 'Materials',
      manufacturer: 'Demo',
      first: const VariantInput(label: 'Blue', ref: 'BLUE', barcode: '001A'),
    );
  });

  Item addLot(String code) => stock.addLot(
    branch: branch,
    spec: variant,
    shelf: 'A-01',
    lot: code,
    price: 1200,
    minimum: 2,
    expiry: DateTime(2030, 7, 1),
  );

  test('a barcode matching its own lot uses the printed lot once per scan', () {
    addLot(variant.barcode);
    final row = ReceiptRow();
    final draft = ReceiptDraft()..rows.add(row);
    draft.scan(' 001a ', stock, branch, target: row);
    expect(row.ref, variant.ref);
    expect(row.lot, '001A');
    expect(row.expiry, '2030-07-01');
    expect(row.quantity, '1');
    expect(draft.scan('001A', stock, branch), same(row));
    expect(row.quantity, '2');
    expect(draft.rows, hasLength(1));
  });

  test('a different variant barcode or a REF cannot redirect a lot scan', () {
    final other = stock.addCatalogVariant(
      product: variant.product,
      input: const VariantInput(label: 'Red', ref: 'RED', barcode: '002B'),
    );
    final row = ReceiptRow();
    final draft = ReceiptDraft()..rows.add(row);
    for (final code in [other.barcode, other.ref, variant.ref]) {
      addLot(code);
      expect(
        () => draft.scan(code, stock, branch, target: row),
        throwsA(
          isA<ArgumentError>().having((e) => e.message, 'message', 'ambiguous'),
        ),
      );
      expect(row.ref, isEmpty);
      expect(row.quantity, isEmpty);
      expect(row.lot, isEmpty);
    }
  });

  test('the automatic barcode skips reservations and scans after receipt', () {
    final reserved = [stock.nextLot()];
    final draft = ReceiptDraft()..number = 'IN-1';
    final row = draft.scan(variant.barcode, stock, branch)..price = '2000';
    expect(row.lot, isEmpty);
    final code = draft.lotsFor(stock, reserved: reserved).single;
    expect(code, stock.nextLot(reserved));
    expect(code, isNot(reserved.single));
    final (saved, invoice) = draft.post(
      stock,
      InvoiceBook(),
      branch,
      reserved: reserved,
    );
    expect(invoice.lines.single.lot, code);
    expect(saved.items.single.lot, code);
    final scanned = ReceiptDraft().scan(code, saved, branch);
    expect(scanned.ref, variant.ref);
    expect(scanned.lot, code);
    expect(scanned.price, '2000');
  });
}
