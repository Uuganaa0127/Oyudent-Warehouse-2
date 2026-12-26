import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

const _site = '15';
const _branch = Branch.oyudent;
const _directory = [
  {'id': _site, 'name': 'Oyudent'},
  {'id': '16', 'name': 'Centech'},
];

http.Response _ok(Object value) =>
    http.Response(jsonEncode({'status': 'success', 'data': value}), 200);

Map<String, Object> _header(int index) => {
  'id': 'r$index',
  'branch_id': _site,
  'invoice_number': 'IN-$index',
  'in_invoice_date': '2026-01-01',
  'items': [
    {'first_quantity': 2, 'unit_cost': 5, 'product_name': 'Example'},
  ],
};

Future<InvoiceBook> _read(
  http.Response Function(Map<String, String>) response, {
  List<WarehouseInvoice> previous = const [],
}) async {
  final book = InvoiceBook();
  await book.refresh(
    baseUrl: 'https://fixture.invalid',
    token: 'fixture',
    branchIds: {_branch: _site},
    previousReceipts: previous,
    client: MockClient((request) async {
      expect(request.method, 'GET');
      expect(request.url.host, 'fixture.invalid');
      if (request.url.path == '/branch/ref') return _ok(_directory);
      final q = request.url.queryParameters;
      expect(q['branch_id'], _site);
      if (request.url.path == '/in-invoice/list') return response(q);
      return _ok([]);
    }),
  );
  return book;
}

void main() {
  test(
    'Nested paging reads all pages including headers past page 200',
    () async {
      final calls = <String?>[];
      final book = await _read((q) {
        calls.add(q['page']);
        final page = int.parse(q['page'] ?? '1');
        return _ok({
          'data': {
            'records': [_header(page)],
            'meta': {
              'paginator': {
                'pageNumber': page,
                'totalRows': 201,
                if (page < 201) 'nextPageUrl': 'https://other.invalid/?page=2',
              },
            },
          },
        });
      });
      expect(calls.take(3), [null, '1', '2']);
      expect(calls.last, '201');
      expect(book.incoming(_branch), hasLength(201));
      expect(book.receiptsIncomplete(_site), isFalse);
      expect(book.listPartial, isFalse);
    },
  );

  test('Oversized list falls back to the default page and observes zero-based indexing', () async {
    final queries = <Map<String, String>>[];
    final book = await _read((q) {
      queries.add(q);
      if (q.containsKey('no_paginate')) return http.Response('', 413);
      final page = int.parse(q['page'] ?? '0');
      return _ok({
        'branch': {'id': _site},
        'items': [_header(page)..remove('branch_id')],
        'size': 1,
        'page': page,
        'total': 2,
      });
    });
    expect(queries.map((q) => q['page']), [null, null, '1']);
    expect(book.incoming(_branch), hasLength(2));
    expect(book.receiptsIncomplete(_site), isFalse);
  });

  test(
    'Nested truncation restarts without retaining an unpaged subset',
    () async {
      final book = await _read(
        (q) => _ok(
          q.containsKey('no_paginate')
              ? {
                  'items': [_header(99)],
                  'meta': {'truncated': true},
                }
              : {
                  'items': [_header(1), _header(2)],
                },
        ),
      );
      expect(
        book.incoming(_branch).map((d) => d.number),
        unorderedEquals(['IN-1', 'IN-2']),
      );
      expect(book.receiptsIncomplete(_site), isFalse);
    },
  );

  test(
    'A failed receipt read retains this session’s verified headers only',
    () async {
      final original = await _read((_) => _ok([_header(1), _header(2)]));
      final previous = original.incoming(_branch);
      final failed = await _read(
        (_) => http.Response('private error', 503),
        previous: previous,
      );
      expect(failed.listPartial, isTrue);
      expect(failed.receiptsIncomplete(_site), isTrue);
      expect(failed.receiptHttpError(_site), 503);
      expect(failed.incoming(_branch), hasLength(2));
      expect(failed.toJson()['invoices'], isEmpty);
      final denied = await _read(
        (_) => http.Response('denied', 403),
        previous: previous,
      );
      expect(denied.incoming(_branch), isEmpty);
      final empty = await _read((_) => _ok([]), previous: previous);
      expect(empty.incoming(_branch), isEmpty);
      expect(empty.receiptsIncomplete(_site), isFalse);
    },
  );

  test(
    'Repeated pages cannot hide a previous receipt or revive a cancellation',
    () async {
      final original = await _read((_) => _ok([_header(1), _header(2)]));
      final book = await _read(
        (q) => _ok({
          'rows': [
            {..._header(1), 'status': 'CANCELLED'},
            _header(3),
          ],
          'totalCount': 4,
        }),
        previous: original.incoming(_branch),
      );
      expect(book.receiptsIncomplete(_site), isTrue);
      expect(
        book.incoming(_branch).map((d) => d.number),
        unorderedEquals(['IN-2', 'IN-3']),
      );
    },
  );

  test(
    'Go detail pages start from zero even for the strict receipt editor',
    () async {
      final calls = <String?>[];
      final api = WarehouseApi(
        'fixture',
        client: MockClient((request) async {
          final q = request.url.queryParameters;
          expect(q['in_invoice_id'], 'r1');
          expect(q['branch_id'], _site);
          calls.add(q['page']);
          final page = int.parse(q['page'] ?? '0');
          return _ok({
            'items': [
              {'stock_id': 's$page', 'in_invoice_id': 'r1', 'branch_id': _site},
            ],
            'page': page,
            'size': 1,
            'total': 2,
            'total_pages': 2,
          });
        }),
      );
      final rows = await api.stockDetails(
        _site,
        invoiceId: 'r1',
        requireComplete: true,
      );
      expect(calls, [null, '0', '1']);
      expect(rows.map((row) => row['stock_id']), ['s0', 's1']);
    },
  );

  test('Returned transfers retain their exact sending site', () async {
    final book = InvoiceBook();
    await book.refresh(
      baseUrl: 'https://fixture.invalid',
      token: 'fixture',
      client: MockClient((request) async {
        final uri = request.url;
        if (uri.path == '/branch/ref') return _ok(_directory);
        if (uri.path == '/order/list' &&
            uri.queryParameters['branch_id'] == _site) {
          return _ok([
            {
              'id': 'o1',
              'branch_id': _site,
              'company_name': 'Centech',
              'status_code': 'ORDER_STATUS_RETURNED',
              'invoice_number': 'OUT-1',
              'items': [
                {
                  'quantity': 1,
                  'product_name': 'Example',
                  'gross_unit_price': 10,
                },
              ],
            },
          ]);
        }
        return _ok([]);
      }),
    );
    final outgoing = book.transfers(_branch).single;
    expect(outgoing.status, 'RETURNED');
    expect(outgoing.branchId, _site);
    expect(outgoing.to, Branch.centech);
    expect(book.incoming(Branch.centech), isEmpty);
  });
}
