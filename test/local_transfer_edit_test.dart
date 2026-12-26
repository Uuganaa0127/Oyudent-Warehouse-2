import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/receipt_revision.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/transfer_revision.dart';

void main() {
  final posted = DateTime(2026, 8, 12, 14, 35);
  late StockBook stock;
  late InvoiceBook invoices;
  late WarehouseInvoice invoice;
  late String source, destination;

  void transfer(Branch from) {
    final initial = StockBook.empty();
    source = initial
        .register(
          branch: from,
          name: 'Zirconia',
          category: 'Ceramics',
          manufacturer: 'VITA',
          first: VariantInput(
            ref: 'R-1',
            shelf: 'A-1',
            lot: 'LOT-1',
            expiry: DateTime(2029, 2, 18),
            price: 500,
          ),
        )
        .id;
    initial.apply(
      itemId: source,
      type: ActionType.receive,
      quantity: 10,
      now: posted.subtract(const Duration(days: 1)),
    );
    final result = InvoiceBook().prepareTransfer(
      stock: initial,
      from: from,
      quantities: {source: 4},
      unitPrices: {source: 700},
      number: 'TR-TEST',
      now: posted,
      note: 'Lab delivery',
    );
    stock = result.stock;
    invoices = result.invoices;
    invoice = result.invoice;
    destination = invoice.lines.single.itemId;
  }

  ({StockBook stock, InvoiceBook invoices, WarehouseInvoice invoice}) edit(
    Map<String, String> changes,
  ) => editLocalTransfer(
    stock: stock,
    invoices: invoices,
    invoice: invoice,
    revision: ReceiptRevision.parse(invoice, {
      ...ReceiptRevision.fields(invoice),
      ...changes,
    }),
  );

  String snapshot() => jsonEncode([stock, invoices]);

  for (final branch in Branch.values) {
    test('Correcting a transfer from $branch reconciles both ledgers once', () {
      transfer(branch);
      stock.apply(
        itemId: destination,
        type: ActionType.issue,
        quantity: 2,
        now: posted.add(const Duration(hours: 1)),
      );
      final before = snapshot();
      final result = edit({'quantity-0': '6'});
      expect(snapshot(), before);
      expect(result.stock.item(source).qty, 4);
      expect(result.stock.item(destination).qty, 4);
      expect(result.stock.movements, hasLength(stock.movements.length));
      expect(result.invoice.movementIds, invoice.movementIds);
      final moves = {for (final m in result.stock.movements) m.id: m};
      final out = moves[invoice.movementIds.first]!;
      final incoming = moves[invoice.movementIds.last]!;
      expect((out.itemId, out.delta, out.after), (source, -6, 4));
      expect(
        (incoming.itemId, incoming.delta, incoming.after),
        (destination, 6, 6),
      );
      expect(result.stock.movements.first.after, 4);
      expect(result.invoice.total, 4200);
      final restored = InvoiceBook.fromJson(result.invoices.toJson());
      restored.sync(result.stock);
      restored.sync(result.stock);
      for (final side in Branch.values) {
        expect(restored.transfers(side).single.id, invoice.id);
        expect(restored.transfers(side).single.quantity, 6);
      }
      expect(restored.incoming(invoice.to).single.id, invoice.id);
    });
  }

  test('A stale invoice cannot overwrite a newer correction', () {
    transfer(Branch.oyudent);
    final newer = edit({'cost-0': '850'});
    stock = newer.stock;
    invoices = newer.invoices;
    final before = snapshot();
    expect(() => edit({'quantity-0': '5'}), throwsArgumentError);
    expect(snapshot(), before);
    expect(invoices.transfers(invoice.to).single.total, 3400);
  });

  for (final countedSource in [true, false]) {
    test(
      'A later count on ${countedSource ? "source" : "destination"} locks quantity but allows price and header edits',
      () {
        transfer(Branch.oyudent);
        final item = stock.item(countedSource ? source : destination);
        stock.apply(
          itemId: item.id,
          type: ActionType.count,
          quantity: item.qty,
          now: posted.add(const Duration(days: 1)),
        );
        final before = snapshot();
        expect(() => edit({'quantity-0': '5'}), throwsArgumentError);
        expect(snapshot(), before);
        final result = edit({
          'number': 'TR-CORRECTED',
          'date': '2026-08-02',
          'cost-0': '875',
        });
        expect(result.invoice.id, invoice.id);
        expect(result.invoice.number, 'TR-CORRECTED');
        expect(result.invoice.time, DateTime(2026, 8, 2, 14, 35));
        expect(result.invoice.note, invoice.note);
        expect(result.invoice.lines.single.price, 875);
        expect(result.invoice.total, 3500);
        expect(jsonEncode(result.stock), jsonEncode(stock));
        expect(snapshot(), before);
      },
    );
  }

  test('Reject either branch going negative even if restocked later', () {
    transfer(Branch.oyudent);
    stock.apply(
      itemId: destination,
      type: ActionType.issue,
      quantity: 3,
      now: posted.add(const Duration(days: 1)),
    );
    for (final id in [source, destination]) {
      stock.apply(
        itemId: id,
        type: ActionType.receive,
        quantity: 20,
        now: posted.add(const Duration(days: 2)),
      );
    }
    final before = snapshot();
    expect(() => edit({'quantity-0': '11'}), throwsArgumentError);
    expect(() => edit({'quantity-0': '2'}), throwsArgumentError);
    expect(snapshot(), before);
    final reduced = edit({'quantity-0': '3'});
    expect(reduced.stock.item(source).qty, 27);
    expect(reduced.stock.item(destination).qty, 20);
  });
}
