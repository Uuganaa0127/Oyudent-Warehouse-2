import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/local_receipt_edit.dart';
import 'package:oyudent_warehouse/stock.dart';

void main() {
  const branch = Branch.oyudent;
  final posted = DateTime(2026, 4, 14, 16);
  final corrected = DateTime(2026, 4, 10);
  final expiry = DateTime(2029, 9, 1);
  late StockBook stock;
  late InvoiceBook invoices;
  late Item item;
  late WarehouseInvoice first;

  WarehouseInvoice receive(String number, int quantity, {Item? target}) {
    stock.apply(
      itemId: (target ?? item).id,
      type: ActionType.receive,
      quantity: quantity,
      now: posted,
      note: number,
    );
    return invoices.recordReceipt(
      stock: stock,
      branch: branch,
      number: number,
      supplier: 'VITA',
      movementIds: [stock.movements.first.id],
    );
  }

  setUp(() {
    stock = StockBook.empty();
    invoices = InvoiceBook();
    item = stock.register(
      branch: branch,
      name: 'Ceramic',
      category: 'Ceramics',
      manufacturer: 'VITA',
      first: const VariantInput(
        ref: 'R-1',
        shelf: 'A-1',
        lot: 'LOT-1',
        price: 700,
      ),
    );
    first = receive('INV-A', 5);
  });

  ({StockBook stock, InvoiceBook invoices, WarehouseInvoice invoice}) edit(
    WarehouseInvoice invoice, {
    int qty = 6,
    int price = 777,
    String lot = 'LOT-1',
    String number = 'NEW-1',
    DateTime? until,
  }) => editLocalReceipt(
    stock: stock,
    invoices: invoices,
    invoice: invoice,
    number: number,
    time: corrected,
    lines: [(quantity: qty, price: price, lot: lot, expiry: until)],
  );

  String snapshot() => jsonEncode([stock, invoices]);

  test('Single receipt corrects the original movement, value, lot and date only once', () {
    final before = snapshot();
    final result = edit(first, lot: ' LOT-2 ', until: expiry);
    expect(snapshot(), before);
    stock = result.stock;
    invoices = result.invoices;
    expect(result.invoice.lines.single.lot, 'LOT-2');
    expect(result.invoice.lines.single.expiry, expiry);
    expect(result.invoice.lines.single.price, 777);
    expect(result.invoice.time, corrected);
    expect(result.invoice.number, 'NEW-1');
    expect(result.invoice.total, 6 * 777);
    expect(stock.items.single.qty, 6);
    expect(stock.items.single.price, 777);
    expect(stock.items.single.expiry, expiry);
    expect(stock.items.single.lot, 'LOT-2');
    expect(stock.movements.single.delta, 6);
    expect(stock.movements.single.after, 6);
    expect(stock.movements.single.id, first.movementIds.single);
    expect(stock.movements.single.time, posted);
    expect(stock.movements.single.note, 'NEW-1');
    invoices.sync(stock);
    expect(invoices.incoming(branch), hasLength(1));
    expect(() => edit(first), throwsArgumentError);
    final again = edit(result.invoice, lot: 'LOT-2', until: expiry);
    expect(jsonEncode([again.stock, again.invoices]), snapshot());
    expect(again.invoices.incoming(branch, query: 'NEW-1 lot-2'), hasLength(1));
  });

  test('Quantity adjustments preserve transfer amounts, links and opposite balance', () {
    final transfer = invoices.prepareTransfer(
      stock: stock,
      from: branch,
      quantities: {item.id: 4},
      now: posted,
    );
    stock = transfer.stock;
    invoices = transfer.invoices;
    final before = snapshot();
    expect(() => edit(first, qty: 3), throwsArgumentError);
    expect(() => edit(first, lot: 'NEW'), throwsArgumentError);
    expect(() => edit(transfer.invoice), throwsArgumentError);
    final result = edit(first, qty: 7);
    expect(result.stock.item(item.id).qty, 3);
    expect(
      result.stock.items.singleWhere((i) => i.branch == Branch.centech).qty,
      4,
    );
    final out = result.stock.movements.singleWhere(
      (m) => m.id.endsWith('-OUT'),
    );
    expect(out.delta, -4);
    expect(out.after, 3);
    expect(result.stock.movements.length, stock.movements.length);
    expect(result.invoices.transfers(branch).single.quantity, 4);
    expect(snapshot(), before);
  });

  test('A count locks the reconciled quantity but leaves document corrections available', () {
    stock.apply(
      itemId: item.id,
      type: ActionType.count,
      quantity: 3,
      now: posted,
    );
    final before = snapshot();
    expect(() => edit(first, qty: 8), throwsArgumentError);
    expect(snapshot(), before);
    final result = edit(first, qty: 5, number: 'SI-2');
    expect(result.stock.item(item.id).qty, 3);
    expect(result.stock.movements.first.delta, -2);
    expect(result.invoice.number, 'SI-2');
  });

  test('A shared restock can move into a distinct lot without relabeling the earlier receipt', () {
    final second = receive('INV-B', 2);
    final before = snapshot();
    final result = edit(second, qty: 4, lot: 'LOT-2', until: expiry);
    expect(result.stock.items, hasLength(2));
    expect(result.stock.item(item.id).qty, 5);
    expect(result.stock.item(item.id).price, 700);
    final changed = result.stock.item(result.invoice.lines.single.itemId);
    expect(changed.qty, 4);
    expect(changed.price, 777);
    expect(changed.expiry, expiry);
    expect(result.stock.movements.first.id, second.movementIds.single);
    expect(result.stock.movements.first.itemId, changed.id);
    expect(result.stock.movements.first.after, 4);
    expect(
      result.invoices.incoming(branch, query: 'INV-A').single.lines.single.lot,
      'LOT-1',
    );
    expect(snapshot(), before);
  });

  test('Reject invalid lines, document collisions, conflicting lots and detached movement links', () {
    final other = stock.addLot(
      branch: branch,
      spec: item.spec,
      shelf: item.shelf,
      lot: 'LOT-2',
      price: 900,
      minimum: 0,
    );
    receive('Inv   B', 4, target: other);
    final before = snapshot();
    expect(
      () => edit(first, number: '   inv b '),
      throwsA(
        isA<ArgumentError>().having(
          (e) => e.message,
          'message',
          InvoiceBook.duplicateReceipt,
        ),
      ),
    );
    expect(() => edit(first, number: ' '), throwsArgumentError);
    expect(() => edit(first, qty: 0), throwsArgumentError);
    expect(
      () => edit(first, qty: StockBook.maxQuantity + 1),
      throwsArgumentError,
    );
    expect(() => edit(first, price: -1), throwsArgumentError);
    expect(
      () => edit(first, price: StockBook.maxPrice + 1),
      throwsArgumentError,
    );
    expect(() => edit(first, lot: '  lot-2 '), throwsArgumentError);
    expect(snapshot(), before);
    stock.movements.removeLast();
    expect(() => edit(first), throwsArgumentError);
  });

  test(
    'An incompatible lot on the second shelf rolls back the complete invoice',
    () {
      final other = stock.addLot(
        branch: branch,
        spec: item.spec,
        shelf: 'B-1',
        lot: 'LOT-1',
        price: 700,
        minimum: 0,
      );
      stock.apply(
        itemId: other.id,
        type: ActionType.receive,
        quantity: 4,
        now: posted,
      );
      invoices = InvoiceBook();
      final document = invoices.recordReceipt(
        stock: stock,
        branch: branch,
        number: 'SPLIT',
        supplier: 'VITA',
        movementIds: [first.movementIds.single, stock.movements.first.id],
      );
      final before = snapshot();
      expect(
        () => editLocalReceipt(
          stock: stock,
          invoices: invoices,
          invoice: document,
          time: corrected,
          number: 'B',
          lines: [
            (quantity: 8, price: 900, lot: 'LOT-1', expiry: expiry),
            (quantity: 6, price: 800, lot: 'LOT-1', expiry: null),
          ],
        ),
        throwsArgumentError,
      );
      expect(snapshot(), before);
    },
  );

  test('Demo delivery moves to a new lot while its earlier issues keep their balances', () {
    stock = StockBook.demo(now: posted);
    invoices = InvoiceBook.demo(stock);
    final delivery = invoices
        .incoming(branch)
        .firstWhere(
          (doc) =>
              !doc.transfer &&
              doc.note == 'Restock' &&
              doc.lines.single.ref == 'MED-4904',
        );
    final prior = stock.item(delivery.lines.single.itemId);
    final result = edit(delivery, lot: 'NEW-LOT', until: expiry, qty: 25);
    final split = result.stock.item(result.invoice.lines.single.itemId);
    expect(split.qty, 25);
    expect(split.lot, 'NEW-LOT');
    expect(result.stock.item(prior.id).qty, prior.qty - delivery.quantity);
    expect(result.stock.movements.length, stock.movements.length);
    expect(
      result.invoices.incoming(branch).length,
      invoices.incoming(branch).length,
    );
    final original = stock.movements.where(
      (m) => !delivery.movementIds.contains(m.id),
    );
    final remaining = result.stock.movements.where(
      (m) => !delivery.movementIds.contains(m.id),
    );
    expect(jsonEncode(remaining.toList()), jsonEncode(original.toList()));
  });

  test('Opening stock grouped by category keeps its lines, dates and unrelated movements', () {
    stock = StockBook.demo(now: posted);
    invoices = InvoiceBook.demo(stock);
    final grouped = invoices
        .incoming(branch)
        .firstWhere((d) => d.lines.length > 1 && !d.transfer);
    final before = snapshot();
    final result = editLocalReceipt(
      stock: stock,
      invoices: invoices,
      invoice: grouped,
      number: 'Opening correction',
      time: corrected,
      lines: [
        for (final (i, l) in grouped.lines.indexed)
          (
            quantity: l.quantity,
            price: l.price + (i == 0 ? 1 : 0),
            lot: l.lot,
            expiry: l.expiry,
          ),
      ],
    );
    expect(result.invoice.total, grouped.total + grouped.lines.first.quantity);
    expect(result.invoice.movementIds, grouped.movementIds);
    expect(jsonEncode(result.stock.movements), jsonEncode(stock.movements));
    expect(snapshot(), before);
  });
}
