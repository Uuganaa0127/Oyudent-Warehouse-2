import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

const branch = '001';
const receipt = 'a-123';
const supplier = 'VITA';
const header = {
  'id': receipt,
  'branch_id': branch,
  'inInvoiceNumber': 'A-44',
  'in_invoice_date': '2026-11-04',
};
const row = {
  'branch_id': branch,
  'in_invoice_id': receipt,
  'stock_id': 'S1',
  'warehouse_id': 'W1',
  'product_id': 'P1',
  'product_variant_id': 'V1',
  'first_quantity': '2.5',
  'quantity': 0,
  'unit_cost': '1,000.50',
  'net_unit_price': 2000,
  'gross_unit_price': 2200,
  'batch_number': 'L1',
  'expiration_date': '2028-02-29 00:00:00',
  'include_in_stock_report': false,
};
http.Response ok(Object value) => http.Response.bytes(
  utf8.encode(jsonEncode({'status': 'success', 'data': value})),
  200,
);

void main() {
  late InvoiceBook book;
  late WarehouseApi api;
  late MockClient client;
  late List<Map<String, dynamic>> headers, bulk;
  late FutureOr<http.Response> Function(http.Request) detail;
  int requests = 0;
  setUp(() {
    requests = 0;
    book = InvoiceBook();
    headers = [header];
    bulk = [];
    detail = (_) => ok([row]);
    client = MockClient((r) async {
      expect(r.method, 'GET');
      final q = r.url.queryParameters;
      if (r.url.path.endsWith('/branch/ref')) {
        return ok([
          {'id': branch, 'name': 'Oyudent'},
        ]);
      }
      expect(q['branch_id'], branch);
      if (r.url.path.endsWith('/in-invoice/list')) return ok(headers);
      if (r.url.path.endsWith('/in-invoice/stock-detail/list')) {
        if (q['in_invoice_id'] == null) return ok(bulk);
        expect(q['in_invoice_id'], receipt);
        expect(q['no_paginate'], '1');
        requests++;
        return detail(r);
      }
      return ok([]);
    });
    api = WarehouseApi('fixture', client: client);
  });
  Future<WarehouseInvoice> summary() async {
    await book.refresh(
      baseUrl: 'https://fixture.invalid/api',
      token: 'fixture',
      branchIds: {Branch.oyudent: branch},
      client: client,
    );
    return book.incoming(Branch.oyudent).single;
  }

  Future<WarehouseInvoice> open(WarehouseInvoice doc, {StockBook? catalog}) =>
      book.loadReceiptDetails(
        doc,
        api: api,
        branchId: branch,
        catalog: catalog,
      );

  test(
    'A receipt detail cannot contain fewer lots than the Go header count',
    () async {
      headers = [
        {...header, 'product_line_count': 2},
      ];
      final doc = await summary();
      await expectLater(open(doc), throwsFormatException);
      expect(book.incoming(Branch.oyudent).single, same(doc));
      detail = (_) => ok([
        row,
        {...row, 'stock_id': 'S2'},
        {...row, 'stock_id': 'S3'},
      ]);
      expect((await open(doc)).lines, hasLength(3));
    },
  );
  test('Opening a receipt expands grouped stock with exact received amounts and updates search', () async {
    detail = (_) => ok({
      'items': [
        {
          'inInvoice': {'id': receipt, 'branchId': branch},
          'product': {
            'id': 'P1',
            'name': 'Tray',
            'manufacturer': {'name': supplier},
          },
          'productVariant': {
            'id': 'V1',
            'refNumber': 'R-2',
            'color': {'name': 'Red'},
          },
          'unit_cost': '1,000.50',
          'net_unit_price': 2000,
          'gross_unit_price': 2200,
          'lines': [
            {
              'id': 'S1',
              'warehouseId': 'W1',
              'firstQuantity': '2.5',
              'quantity': 0,
              'batchNumber': 'L1',
              'includeInStockReport': false,
              'expirationDate': '2028-02-29 00:00:00',
            },
            {
              'stockId': 'S2',
              'warehouseId': 'W2',
              'first_quantity': 3,
              'batch_number': 'L2',
              'expiration_date': '0001-01-01T00:00:00Z',
            },
            {'stockId': 'S3', 'warehouseId': 'W2', 'first_quantity': 0},
          ],
        },
      ],
    });
    final doc = await summary();
    expect(doc.lines, isEmpty);
    expect(requests, 0);
    final updated = await open(doc);
    expect(updated.number, 'A-44');
    expect(updated.detailsLoaded, isTrue);
    expect(book.partial, isFalse);
    expect(updated.quantity, 5.5);
    expect(updated.canEditReceipt, isTrue);
    expect(updated.lines, hasLength(2));
    final l = updated.lines.first;
    expect(
      [l.name, l.variant, l.ref, l.brand],
      ['Tray', 'Red', 'R-2', supplier],
    );
    expect(
      [l.productId, l.variantId, l.warehouseId, l.stockId],
      ['P1', 'V1', 'W1', 'S1'],
    );
    expect(l.originalQuantity, 2.5);
    expect(l.unitCost, 1000.5);
    expect(l.netUnitPrice, 2000);
    expect(l.grossUnitPrice, 2200);
    expect(l.includeInStockReport, isFalse);
    expect(l.expiry, DateTime(2028, 2, 29));
    expect(updated.lines.last.expiry, isNull);
    expect(
      book.incoming(Branch.oyudent, query: 'L2 VITA Tray R-2').single,
      same(updated),
    );
    expect(jsonEncode(book), isNot(contains('R-2')));
    await open(updated);
    expect(requests, 2);
  });
  test(
    'Receipt detail uses catalog names by IDs without borrowing current stock',
    () async {
      final catalog = StockBook.fromJson({
        'products': [
          {
            'id': 'P1',
            'name': 'Instrument',
            'manufacturer': 'Medesy',
            'category': 'Tool',
          },
        ],
        'variants': [
          {'id': 'V1', 'productId': 'P1', 'label': 'Blue', 'ref': 'RF42'},
        ],
        'items': [],
        'movements': [],
      });
      final doc = await open(await summary(), catalog: catalog);
      expect(doc.canEditReceipt, isTrue);
      final l = doc.lines.single;
      expect(
        [l.name, l.brand, l.ref, l.variant],
        ['Instrument', 'Medesy', 'RF42', 'Blue'],
      );
      expect(l.originalQuantity, 2.5);
      expect(l.lot, 'L1');
      expect(l.expiry, DateTime(2028, 2, 29));
    },
  );
  test(
    'Mismatched, incomplete and duplicate rows cannot replace known details',
    () async {
      bulk = [
        {...row, 'product_name': 'Keep'},
      ];
      final doc = await summary();
      for (final value in <Object>[
        [
          row,
          {...row, 'branch_id': 'different'},
        ],
        [
          row,
          {
            ...row,
            'stock_id': 'S2',
            'inInvoice': {'id': 'other'},
          },
        ],
        [row, row],
        {
          'partial': true,
          'rows': [row],
        },
        {
          'rows': [row],
          'meta': {'partial': true},
        },
        [
          {
            ...row,
            'warehouse': {'branch_id': 'other'},
          },
        ],
        [
          {
            ...row,
            'product': {'id': 'conflict'},
          },
        ],
        [
          {'id': 'S1', 'first_quantity': 10},
        ],
        [
          {...row, 'stock_id': 'other'},
        ],
      ]) {
        detail = (_) => ok(value);
        await expectLater(open(doc), throwsA(anything), reason: '$value');
        expect(book.incoming(Branch.oyudent).single, same(doc));
      }
    },
  );
  test('Missing prices stay blank, invalid prices, original quantities or owners block edits', () async {
    final doc = await summary();
    await expectLater(
      book.loadReceiptDetails(doc, api: api, branchId: '1'),
      throwsFormatException,
    );
    expect(requests, 0);
    for (final changes in [
      {'first_quantity': null, 'quantity': 4},
      {'gross_unit_price': 'bad'},
      {'unit_cost': null},
      {'currency_code': 'USD'},
      {'warehouse_id': null},
      {'stock_id': null, 'id': 'movement-id', 'movement_id': 'm1'},
      {'expiration_date': '2029-02-29'},
    ]) {
      detail = (_) => ok([
        {...row, ...changes},
      ]);
      final current = await open(await summary());
      expect(current.canEditReceipt, isFalse, reason: '$changes');
    }
    detail = (_) => ok([
      {...row, 'gross_unit_price': null, 'net_unit_price': null},
    ]);
    final noPrices = await open(await summary());
    expect(noPrices.canEditReceipt, isTrue);
    expect(noPrices.lines.single.netUnitPrice, isNull);
    expect(noPrices.lines.single.grossUnitPrice, isNull);
    headers = [
      {...header, 'source_order_id': 'out1', 'source_branch_id': 'C'},
    ];
    detail = (_) => ok([
      {
        ...row,
        'order': {'id': 'out1', 'branch_id': 'C'},
      },
    ]);
    final transfer = await open(await summary());
    expect(transfer.lines.single.lot, 'L1');
    expect(transfer.canEditReceipt, isFalse);
  });
  test('A late response cannot overwrite a refreshed book and repeated taps share one request', () async {
    final gate = Completer<http.Response>();
    detail = (_) => gate.future;
    final doc = await summary();
    final pending = open(doc);
    expect(open(doc), same(pending));
    final next = await summary();
    gate.complete(ok([row]));
    await expectLater(pending, throwsFormatException);
    expect(requests, 1);
    expect(book.incoming(Branch.oyudent).single, same(next));
  });
}
