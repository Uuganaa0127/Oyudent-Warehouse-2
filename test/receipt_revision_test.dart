import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/receipt_revision.dart';
import 'package:oyudent_warehouse/stock.dart';

WarehouseInvoice invoice({bool blankGross = false}) => WarehouseInvoice(
  id: 'api-receipt-oyudent-142',
  number: 'A-34',
  time: DateTime(2026, 12, 01),
  supplier: 'Supplier',
  to: Branch.oyudent,
  remote: true,
  branchId: '003',
  remoteId: '142',
  detailsLoaded: true,
  lines: [
    for (final index in [1, 2])
      InvoiceLine(
        itemId: '',
        name: 'Tray',
        brand: 'Supplier',
        variant: 'L',
        ref: 'T-L',
        lot: 'LOT-$index',
        shelf: 'A',
        unit: 'pc',
        quantity: 2,
        price: 15,
        originalQuantity: 2.5,
        unitCost: 15.125,
        netUnitPrice: 100,
        grossUnitPrice: blankGross ? null : 110,
        stockId: '00$index',
        productId: 'pr1',
        variantId: 'var1',
        warehouseId: 'w1',
      ),
  ],
);
void main() {
  test(
    'Updating two lots preserves each stock identity and decimal quantities',
    () {
      final doc = invoice();
      final fields = ReceiptRevision.fields(doc);
      final revised = ReceiptRevision.parse(doc, {
        ...fields,
        'quantity-0': '0.75',
      });
      final body = revised.payload(doc, '003');
      expect(body['list'], hasLength(1));
      final row = body['list'].single;
      expect(row['unit_cost'], 15.125);
      expect(row['lines'], [
        {
          'stock_id': '001',
          'warehouse_id': 'w1',
          'quantity': 0.75,
          'batch_number': 'LOT-1',
        },
        {
          'stock_id': '002',
          'warehouse_id': 'w1',
          'quantity': 2.5,
          'batch_number': 'LOT-2',
        },
      ]);
      expect(() => revised.payload(doc, '3'), throwsA(isA<ReceiptEditError>()));
      expect(doc.lines.first.originalQuantity, 2.5);
    },
  );
  test(
    'Missing MNT amounts require input, and duplicate lots cannot collapse',
    () {
      final doc = invoice(blankGross: true);
      final defaults = ReceiptRevision.fields(doc);
      expect(defaults['gross-0'], '');
      expect(
        () => ReceiptRevision.parse(doc, defaults),
        throwsA(isA<ReceiptEditError>()),
      );
      final all = {
        ...defaults,
        'gross-0': '120',
        'gross-1': '120',
        'lot-1': 'LOT-1',
      };
      expect(
        () => ReceiptRevision.parse(doc, all).payload(doc, '003'),
        throwsA(isA<ReceiptEditError>()),
      );
      for (final bad in ['0', '-1', 'NaN', 'Infinity', '1e12', '']) {
        expect(
          () => ReceiptRevision.parse(doc, {...all, 'quantity-0': bad}),
          throwsA(isA<ReceiptEditError>()),
        );
      }
    },
  );
}
