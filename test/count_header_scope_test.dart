import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

void main() {
  const site = '00000000-0000-4000-8000-000000000101';
  const other = '00000000-0000-4000-8000-000000000102';
  const receipt = '00000000-0000-4000-8000-000000000103';
  const unrelated = '00000000-0000-4000-8000-000000000104';
  const header = {
    'id': receipt,
    'branch_id': site,
    'branch_name': 'Centech',
    'invoice_number': 'NEG-STOCK-00000000-0000-4000-8000-000000000105',
    'invoice_date': '',
    'created_at': '2026-12-29T09:44:00Z',
    'product_line_count': 1,
    'total_quantity': '0',
  };
  const line = {
    'id': '00000000-0000-4000-8000-000000000106',
    'branch_id': site,
    'in_invoice_id': receipt,
    'product_id': '00000000-0000-4000-8000-000000000107',
    'variant_id': '00000000-0000-4000-8000-000000000108',
    'warehouse_id': '00000000-0000-4000-8000-000000000109',
    'first_quantity': '0',
    'quantity': '0',
    'unit_cost': '0',
    'net_unit_price': '0',
    'gross_unit_price': '0',
    'include_in_stock_report': false,
    'expiration_date': '0001-01-01T00:00:00Z',
  };

  Future<InvoiceBook> load(
    String otherReceipt, {
    Map<String, dynamic>? filtered,
    List<String?>? filters,
  }) async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      if (request.url.path.endsWith('/branch/ref')) {
        return http.Response(
          jsonEncode({
            'data': [
              {'id': site, 'name': 'Centech'},
              {'id': other, 'name': 'Oyudent'},
            ],
          }),
          200,
        );
      }
      expect(request.url.queryParameters['branch_id'], site);
      if (request.url.path.endsWith('/in-invoice/list')) {
        final id = request.url.queryParameters['id'];
        filters?.add(id);
        if (id != null && filtered != null) {
          expect(id, receipt);
          return http.Response(jsonEncode(filtered), 200);
        }
        // Some deployments return the full list despite the query filters.
        return http.Response(
          jsonEncode({
            'items': [
              {
                ...header,
                'branch_id': other,
                'branch_name': 'Oyudent',
                'id': otherReceipt,
              },
              header,
            ],
            'total': 2,
            'size': 10,
            'page': 0,
            'total_pages': 1,
          }),
          200,
        );
      }
      expect(request.url.path, endsWith('/in-invoice/stock-detail/list'));
      expect(request.url.queryParameters['in_invoice_id'], receipt);
      return http.Response(
        jsonEncode({
          'items': [line],
        }),
        200,
      );
    });
    addTearDown(client.close);
    final book = InvoiceBook();
    await book.refresh(
      baseUrl: 'https://mock.invalid',
      token: 'demo',
      client: client,
      branchIds: const {Branch.centech: site},
      receiptsOnly: true,
      receiptIds: const {receipt},
    );
    expect(book.incoming(Branch.oyudent), isEmpty);
    if (!book.receiptsIncomplete(site)) {
      final opening = await book.loadReceiptDetails(
        book.incoming(Branch.centech).single,
        api: WarehouseApi('demo', client: client),
        branchId: site,
      );
      expect(opening.canCorrectCountOpening, isTrue);
    }
    return book;
  }

  test('Unrelated foreign headers do not hide an exact POS opening', () async {
    final book = await load(unrelated);
    expect(book.receiptsIncomplete(site), isFalse);
  });

  test(
    'A foreign header claiming the exact same receipt blocks editing',
    () async {
      final book = await load(receipt);
      expect(book.receiptsIncomplete(site), isTrue);
    },
  );

  test('A missing ID filter result retries the verified branch once', () async {
    for (final result in <Map<String, dynamic>>[
      {'items': [], 'total': 0},
      {'items': null, 'total': 0, 'page': 0, 'total_pages': 0},
      {
        'items': [
          {...header, 'id': unrelated},
        ],
      },
    ]) {
      final queries = <String?>[];
      final book = await load(unrelated, filtered: result, filters: queries);
      expect(queries, [receipt, null]);
      expect(book.receiptsIncomplete(site), isFalse);
    }
  });

  test('Conflicting target IDs never trigger an unfiltered retry', () async {
    final queries = <String?>[];
    final book = await load(
      unrelated,
      filters: queries,
      filtered: {
        'items': [
          {...header, 'id': unrelated, 'in_invoice_id': receipt},
          header,
        ],
      },
    );
    expect(queries, [receipt]);
    expect(book.receiptsIncomplete(site), isTrue);
  });

  test('Malformed and foreign empty responses never trigger a retry', () async {
    for (final result in <Map<String, dynamic>>[
      {'items': null, 'total': 1},
      {'items': null, 'total': 0, 'partial': true},
      {
        'items': null,
        'total': 0,
        'errors': ['denied'],
      },
      {'items': null, 'total': 0, 'branch_id': other},
    ]) {
      final queries = <String?>[];
      await expectLater(
        load(unrelated, filtered: result, filters: queries),
        throwsFormatException,
      );
      expect(queries, [receipt]);
    }
  });
}
