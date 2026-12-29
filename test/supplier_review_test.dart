import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/learning.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/supplier_review.dart';

const _input = '''Invoice: DEMO-400
Supplier: Display Co
Manufacturer: VITA
Product | Unit price | Qty | REF | Batch | Expiry
Dental kit | 5200 | 8 | V-890 | AB-001 | 2029-04-04''';

void main() {
  final book = StockBook.demo();
  final table = SupplierTable.scan(_input)!;
  final layout = table.layout(true, table.suggested);
  final ref = 'VM9-A2-12';
  ReceiptRow parsed() => ReceiptDraft.parse(
    table.convert(layout),
    book,
    Branch.oyudent,
  ).rows.single;

  test(
    'Column profiles map invoice fields without changing catalog prices',
    () {
      expect(table.supplier, 'Display Co');
      expect(table.hasHeading, isTrue);
      expect(table.suggested, [3, 0, 2, 4, 5, 1]);
      final row = parsed();
      expect(row.printedRef, 'V-890');
      expect(row.description, 'Dental kit');
      expect(row.quantity, '8');
      expect(row.invoicePrice, '5200');
      expect(row.lot, 'AB-001');
      expect(row.expiry, '2029-04-04');
      expect(row.ref, isEmpty);
      expect(table.accepts(table.layout(true, [3, 0, 0, 4, 5, 1])), isFalse);
      expect(
        SupplierTable.scan(_input.replaceAll('|', '\t'))!.accepts(layout),
        isFalse,
      );
      expect(
        SupplierTable.scan(_input.replaceAll('|', ';'))!.suggested,
        table.suggested,
      );
      expect(SupplierTable.scan('one|two|three\n1|2'), isNull);
      expect(SupplierTable.scan('text only'), isNull);
      expect(SupplierTable.vendor('Supplier: A\nSupplier: B'), isEmpty);
      expect(
        SupplierTable.scan(_input.replaceAll('Product', 'Name'))!
            .accepts(layout),
        isFalse,
      );
    },
  );
  test('Supplier matches are isolated, require review and retain no amounts or lots', () {
    final memory = MatchLearning()..enabled = true;
    final profile = memory.suppliers;
    final row = parsed()
      ..suggestedRef = ''
      ..ref = ref;
    void remember(String number) => profile.remember(
      'site1',
      'Display Co',
      number,
      [row],
      book,
      layout: layout,
    );
    remember('DEMO-400');
    remember('DEMO-400');
    expect(profile.stats('site1', 'display CO')!.reviewed, 1);
    expect(profile.stats('site1', 'Display Co')!.matched, 0);
    final result = profile.suggest('site1', 'Display Co', parsed(), book);
    expect(result?.ref, ref);
    expect(profile.suggest('site1', 'Other', parsed(), book), isNull);
    expect(profile.suggest('site2', 'Display Co', parsed(), book), isNull);
    expect(
      profile.suggest('site1', 'Display Co', parsed()..conflict = 'OCR', book),
      isNull,
    );
    expect(
      profile.suggest(
        'site1',
        'Display Co',
        parsed(),
        book,
        manufacturer: 'Other',
      ),
      isNull,
    );
    row.suggestedRef = ref;
    remember('DEMO-401');
    final payload = jsonEncode(memory);
    expect(payload, isNot(contains('DEMO-400')));
    expect(payload, isNot(contains('AB-001')));
    expect(payload, isNot(contains('Dental kit')));
    expect(payload, isNot(contains('2029-04-04')));
    final restored = MatchLearning.fromJson(jsonDecode(payload)).suppliers;
    expect(restored.previousLayout('site1', table)?.fields, layout.fields);
    expect(restored.previousLayout('site2', table), isNull);
    expect(restored.summaries('site1').single.percent, 50);
    final unresolved = parsed();
    expect(restored.suggest('site1', 'Display Co', unresolved, book)?.ref, ref);
    expect(unresolved.ref, isEmpty);
    expect(unresolved.price, '5200');
    restored.clear('site2');
    expect(restored.isNotEmpty, isTrue);
    restored.clear('site1');
    expect(restored.isNotEmpty, isFalse);
  });
  test('Conflicting mappings are suppressed and incomplete reviews are not learned', () {
    final memory = SupplierReviews();
    final a = parsed()
      ..ref = ref
      ..suggestedRef = '';
    final b = parsed()
      ..ref = 'ASA-0601'
      ..suggestedRef = '';
    memory.remember('1', 'A', '1', [a..conflict = 'OCR'], book);
    expect(memory.stats('1', 'A'), isNull);
    a.confirmed = true;
    memory.remember('1', 'A', '1', [a], book);
    expect(memory.suggest('1', 'A', parsed(), book)?.ref, ref);
      final automatic = parsed()
        ..ref = 'ASA-0601'
        ..suggestedRef = 'ASA-0601';
      expect(memory.suggest('1', 'A', automatic, book)?.ref, ref);
      expect(automatic.ref, 'ASA-0601');
      automatic.ref = 'manual';
      expect(memory.suggest('1', 'A', automatic, book), isNull);
    memory.remember('1', 'A', '2', [a, b], book);
    expect(memory.suggest('1', 'A', parsed(), book), isNull);
  });
  test('Receipt comparison uses original purchase quantities and weighted MNT costs', () {
    InvoiceLine line(int qty, int cost) => InvoiceLine(
      itemId: '',
      name: '',
      brand: '',
      variant: '',
      ref: '',
      lot: '',
      shelf: '',
      unit: '',
      quantity: 1,
      price: 123456,
      originalQuantity: qty,
      unitCost: cost,
      netUnitPrice: 30000,
      productId: 'product',
      variantId: 'variant',
    );
    WarehouseInvoice doc(
      int day, {
      String site = 'A',
      String number = 'OK',
      bool transfer = false,
      bool partial = false,
      bool mnt = true,
    }) => WarehouseInvoice(
      id: '$day',
      number: number,
      supplier: 'vendor',
      time: DateTime(2026, 1, day),
      to: Branch.centech,
      lines: [line(1, 4000), line(3, 8000)],
      remote: true,
      branchId: site,
      sourceLinked: transfer,
      partial: partial,
      mnt: mnt,
    );
    final recent = PurchaseHistory(
      [
        doc(6, number: 'NEG-STOCK-1'),
        doc(5, transfer: true),
        doc(9, number: 'TR-22'),
        doc(7, site: 'B'),
        doc(8, partial: true),
        doc(10, mnt: false),
        doc(12),
        doc(1),
        doc(3),
      ],
      book,
      Branch.centech,
      'A',
      DateTime(2026, 1, 11),
    );
    final row = recent[('product', 'variant')]!;
    expect(row.date, DateTime(2026, 1, 3));
    expect(row.unitCost, 7000);
    expect(row.quantity, 4);
    expect(row.unusualPrice(8750), isTrue);
    expect(row.unusualPrice(8500), isFalse);
    expect(row.unusualQty(12), isTrue);
    expect(row.unusualQty(1), isTrue);
    expect(row.unusualQty(5), isFalse);
    expect(recent[('different', 'variant')], isNull);
  });
}
