import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/transfer_lot.dart';

import 'shared_inbox_test.dart' show Server, settle;

class _Lots extends Server {
  @override
  Future<http.Response> call(http.Request r, String author) async {
    if (r.url.path.endsWith('/order/get-available-stocks')) {
      return reply([
        for (final (id, lot, expiry) in [
          ('s1', 'С-01]', '2029-11-12'),
          ('s2', 'С-02', '2030-01-02'),
        ])
          {
            'stock_id': id,
            'variant_id': 'v1',
            'product_id': 'p1',
            'in_invoice_id': 'receipt-1',
            'quantity': 4,
            'gross_unit_price': 1500,
            'batch_number': lot,
            'expiration_date': '${expiry}T00:00:00+08:00',
            'warehouse_id': 'w1',
            'branch_id': '12',
          },
      ]);
    }
    return super.call(r, author);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Two lots on one invoice stay distinct through POS order save and detail',
    () async {
      final server = _Lots();
      final w = server.device('a');
      await settle(w);
      final first = w.items.singleWhere((item) => item.lot == 'С-01]');
      final second = w.items.singleWhere((item) => item.lot == 'С-02');
      await ConnectedActions(w.remote!).transfer(
        [
          (item: first, quantity: 1, price: 2300),
          (item: second, quantity: 2, price: 2300),
          (item: first, quantity: 1, price: 2300),
        ],
        requestId: '583902b9-08e3-47c1-80ae-d8e549506534',
        day: DateTime(2026, 12, 29),
        note: 'For Centech',
      );
      final order = server.orders.single;
      expect(order['note'], 'For Centech');
      final rows = (order['items'] as List).cast<Map<String, dynamic>>();
      expect(rows, hasLength(2));
      expect(rows.map((r) => r['stockId']), ['s1', 's2']);
      expect(rows.map((r) => r['batchNumber']), ['С-01]', 'С-02']);
      expect(rows.map((r) => r['expirationDate']), [
        '2029-11-12',
        '2030-01-02',
      ]);
      for (final row in rows) {
        expect(row['quantity'], 2);
        expect(row['inInvoiceId'], 'receipt-1');
        final tag = TransferLot.parse(row['note'])!;
        for (final field in tag.fields.entries) {
          expect(row[field.key], field.value);
        }
      }
    },
  );

  test('Malformed, duplicated and invalid calendar dates cannot identify a stock row', () {
    const lot = TransferLot(
      stockId: 's1',
      receiptId: 'i1',
      batch: 'A',
      expiry: '',
    );
    expect(TransferLot.parse('note\n${lot.note}')?.expiry, '');
    for (final value in [
      null,
      '[WH2:1:x]',
      '[WH2:1:invalid]',
      '${lot.note}\n${lot.note}',
      '[WH2:1:${base64Url.encode(utf8.encode(jsonEncode({...lot.fields, 'expirationDate': '2027-02-31'}))).replaceAll('=', '')}]',
    ]) {
      expect(TransferLot.parse(value), isNull);
    }
  });
}
