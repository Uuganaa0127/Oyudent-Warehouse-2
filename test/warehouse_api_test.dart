import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

http.Response _json(Object? value) =>
    http.Response.bytes(utf8.encode(jsonEncode(value)), 200);
http.Response _ok(Object? data) => _json({'status': 'success', 'data': data});
dynamic _body(http.Request request) =>
    jsonDecode(utf8.decode(request.bodyBytes));

const _branch = 'A 1';
const _product = {'name': 'Бараа', 'categoryCode': 'C', 'supplierCode': 'S'};
const _variant = {'productId': 'p', 'barCode': '0012'};
const _line = {
  'warehouse_id': 'w',
  'quantity': 1.5,
  'batch_number': 'lot',
  'stock_id': 'stock',
  'include_in_stock_report': true,
};
const _item = {
  'product_id': 'p',
  'product_variant_id': 'v',
  'unit_cost': 1000,
  'net_unit_price': 1100,
  'gross_unit_price': 1210,
  'expiration_date': '2027-09-15',
  'lines': [_line],
};
const _receipt = {
  'id': 'invoice',
  'invoice_number': 'INV-1',
  'in_invoice_date': '2026-12-23',
  'list': [_item],
};
final _fails = throwsA(isA<WarehouseApiException>());
final _unconfirmed = throwsA(
  isA<WarehouseApiException>().having(
    (e) => e.uncertain,
    'unknown write outcome',
    true,
  ),
);

WarehouseApi _api(
  http.Response Function(http.Request request, String path) handler,
) {
  final root = Uri.parse(InvoiceBook.defaultBaseUrl);
  final client = MockClient((request) async {
    expect(request.followRedirects, isFalse);
    expect(request.headers['Authorization'], 'Bearer fixture');
    expect(request.headers['Accept'], 'application/json');
    expect(request.url.origin, root.origin);
    expect(request.url.path, startsWith('${root.path}/'));
    expect(request.url.queryParameters.containsKey('token'), isFalse);
    return handler(request, request.url.path.substring(root.path.length));
  });
  addTearDown(client.close);
  return WarehouseApi(' Bearer fixture ', client: client);
}

void main() {
  test(
    'warehouse layout sends its original version and rejects stale saves',
    () async {
      var calls = 0;
      final api = _api((req, path) {
        expect(req.method, 'PUT');
        expect(path, '/warehouse/w/layout');
        expect(req.url.queryParameters['branch_id'], _branch);
        expect(_body(req)['version'], 2);
        expect(_body(req)['layout']['shelf_ids'], {'A': 's'});
        return ++calls == 1 ? _ok({'version': 3}) : http.Response('', 409);
      });
      Future<void> save() => api.saveLayout(_branch, 'w', 2, {
        'shelf_ids': {'A': 's'},
      });
      await save();
      await expectLater(
        save(),
        throwsA(
          isA<WarehouseApiException>().having(
            (e) => e.statusCode,
            'status',
            409,
          ),
        ),
      );
      expect(calls, 2);
    },
  );

  test('complete Go receipt list retains its branch filter', () async {
    final api = _api((req, path) {
      expect(req.url.queryParameters['branch_id'], _branch);
      expect(req.url.queryParameters['no_paginate'], '1');
      return _json({
        'items': [
          {'id': 'a', 'branch_id': _branch},
          {'id': 'b', 'branch_id': _branch},
        ],
        'page': 0,
        'size': 1,
        'total': 2,
        'total_pages': 2,
      });
    });
    expect(await api.receipts(_branch), hasLength(2));
  });

  test(
    'shared catalog retries null branch response and filters foreign rows',
    () async {
      final calls = <String?>[];
      final api = _api((req, path) {
        calls.add(req.url.queryParameters['branch_id']);
        if (calls.length == 1) {
          return _json({
            'items': null,
            'total': 0,
            'page': 0,
            'total_pages': 0,
          });
        }
        return _json({
          'items': [
            {'id': 'shared'},
            {'id': 'wrong', 'branch_id': 'B'},
          ],
          'page': 0,
          'size': 1,
          'total': 2,
          'total_pages': 2,
        });
      });
      expect((await api.products(_branch)).single['id'], 'shared');
      expect(calls, [_branch, null]);
    },
  );
  test(
    'localized site names use only a unique branch directory match',
    () async {
      final api = _api((req, path) {
        switch (path) {
          case '/branch/ref':
            return _ok([
              {'id': _branch, 'name': 'Centech'},
              {'id': 'B', 'name': 'Oyudent'},
            ]);
          case '/branch/list':
            return _ok([
              {'id': 'C', 'name': 'Centech South'},
            ]);
          case '/warehouse/ref/list':
            return _ok([
              {'id': 'w', 'name': 'Сентех агуулах'},
              {'id': 'other', 'name': 'Оюудент агуулах'},
            ]);
          case '/order/list':
            return _ok([
              {'id': 'order', 'branch_name': 'Сэнтех'},
            ]);
          default:
            fail(path);
        }
      });
      await api.branches();
      expect((await api.warehouses(_branch)).single['id'], 'w');
      expect((await api.orders(_branch)).single['id'], 'order');
      await api.branchList();
      expect(await api.orders(_branch), isEmpty);
    },
  );

  test('branch names are resolved from the authenticated directory and foreign IDs win over matching labels', () async {
    final api = _api((req, path) {
      switch (path) {
        case '/branch/ref':
        case '/branch/list':
          expect(
            req.url.queryParameters,
            path == '/branch/list' ? {'no_paginate': '1'} : {},
          );
          return _ok([
            {'id': _branch, 'name': 'Centech'},
            {'id': 'B', 'name': 'Oyudent'},
          ]);
        case '/company/ref':
        case '/order/internal-transfer/list':
          return _ok([
            {'id': 'global'},
          ]);
        case '/partner/list':
          expect(req.url.queryParameters, {
            'branch_id': _branch,
            'no_paginate': '1',
          });
          return _ok([
            {'id': 'name', 'branchName': 'CENTECH'},
            {'id': 'conflict', 'branch_id': 'B', 'branch_name': 'Centech'},
            {
              'id': 'other',
              'branch': {'name': 'Oyudent'},
            },
            {
              'id': 'nested',
              'warehouse': {'branch_id': 'B'},
            },
            {'id': 'shared'},
          ]);
        default:
          fail(path);
      }
    });
    expect(await api.branches(), hasLength(2));
    expect(await api.branchList(), hasLength(2));
    expect((await api.partners(_branch)).map((row) => row['id']), [
      'name',
      'shared',
    ]);
    expect((await api.companies()).single['id'], 'global');
    expect(
      (await api.internalTransfers(
        centech: 'Centech',
        oyudent: 'Oyudent',
      )).single['id'],
      'global',
    );
  });

  test(
    'registry check omits the admin bearer and reads result.data.name',
    () async {
      final client = MockClient((req) async {
        expect(req.method, 'POST');
        expect(
          req.url.toString(),
          'https://admin.oyudent.com/api/company/check-info',
        );
        expect(req.headers.containsKey('Authorization'), isFalse);
        expect(req.followRedirects, isFalse);
        expect(_body(req), {'regNo': '01234'});
        return _json({
          'result': {
            'data': {'found': true, 'name': 'Компани'},
          },
        });
      });
      addTearDown(client.close);
      expect(
        await WarehouseApi(
          'fixture',
          client: client,
        ).companyNameByRegister(' 01234 '),
        'Компани',
      );
    },
  );

  test(
    'nested pagination follows page numbers and never follows a supplied URL',
    () async {
      var calls = 0;
      final api = _api((req, path) {
        calls++;
        expect(path, '/product/list');
        expect(req.url.queryParameters, {
          'no_paginate': '1',
          'branch_id': _branch,
          'sort': '-created_at,-id',
          if (calls > 1) 'page': '2',
        });
        return _ok({
          'items': [
            {'id': calls},
          ],
          'meta': {
            'pagination': {
              'current_page': calls,
              'total': 2,
              'last_page': 2,
              if (calls == 1)
                'next_page_url': 'https://example.invalid/?page=2',
            },
          },
        });
      });
      expect((await api.products(_branch)).map((r) => r['id']), [1, 2]);
      expect(calls, 2);
    },
  );

  test('a capped no_paginate reply restarts at page one without appending duplicates', () async {
    final pages = <String?>[];
    final api = _api((req, path) {
      final query = req.url.queryParameters;
      final page = query['page'];
      pages.add(page);
      if (query.containsKey('no_paginate')) {
        return _ok({
          'rows': [
            {'id': 'repeat'},
          ],
          'total_count': 2,
        });
      }
      return _ok({
        'rows': [
          {'id': page},
        ],
        'currentPage': page,
        'total_count': 2,
      });
    });
    expect((await api.partners(_branch)).map((row) => row['id']), ['1', '2']);
    expect(pages, [null, '2', '1', '2']);
  });

  test('partial, repeated or foreign pages fail closed', () async {
    final repeated = _api(
      (req, path) => _ok({
        'items': [
          {'id': 1},
        ],
        'total_items': 2,
      }),
    );
    await expectLater(repeated.partners(_branch), _fails);
    final foreign = _api(
      (req, path) => _ok({
        'branch_id': req.url.queryParameters['page'] == null ? _branch : 'B',
        'items': [
          {'id': 1},
        ],
        'total_items': 2,
      }),
    );
    await expectLater(foreign.partners(_branch), _fails);
  });

  test(
    'fallback product reference, scoped details and variant aliases',
    () async {
      final api = _api((req, path) {
        expect(req.url.queryParameters['branch_id'], _branch);
        switch (path) {
          case '/product/list':
            return http.Response('', 404);
          case '/product/ref':
            return _ok([
              {'id': 'p'},
            ]);
          case '/product/p':
            return _ok({
              'id': 'p',
              'variants': [
                {'variantId': 9},
                {'id': 4, 'product_id': 'other'},
                {'id': 6, 'branch_id': 'B'},
              ],
            });
          case '/product/variant/list':
            expect(req.url.queryParameters['product_id'], 'p');
            return _ok({
              'variants': [
                {'productVariantId': 1, 'productId': 'p'},
                {'id': 1},
                {'id': 2, 'product_id': 'other'},
                {'id': 3, 'branchId': 'B'},
              ],
            });
          default:
            fail(path);
        }
      });
      expect((await api.products(_branch)).single['id'], 'p');
      final product = await api.product(_branch, 'p');
      expect(product['variants'], [
        {'variantId': 9, 'id': '9', 'product_id': 'p'},
      ]);
      final rows = await api.variants(_branch, productId: 'p');
      expect(rows.single['id'], '1');
      expect(rows.single['product_id'], 'p');
    },
  );

  test(
    'product and variant edits preserve metadata without replaying inventory',
    () async {
      final api = _api((req, path) {
        expect(req.method, 'POST');
        expect(req.url.queryParameters, {'branch_id': _branch});
        final data = _body(req) as Map;
        for (final key in [
          'variants',
          'stocks',
          'warehouseStocks',
          'stock_quantity',
        ]) {
          expect(data.containsKey(key), isFalse);
        }
        switch (path) {
          case '/product/':
            if (data['id'] == '') {
              expect(data, {
                ..._product,
                'id': '',
                'mnName': '',
                'code': '',
                'description': '',
                'countryCode': '',
                'isShowLanding': false,
                'isPopular': false,
                'onSale': false,
                'orderMinimum': 0,
                'quantityMinimum': 0,
                'stockQuantity': 0,
                'endDate': null,
              });
              return _ok({'id': 'p'});
            }
            expect(data['countryCode'], 'MN');
            expect(data.containsKey('stockQuantity'), isFalse);
            return _ok(true);
          case '/product/variant/':
            expect(data, {
              ..._variant,
              'id': data['id'],
              'weight': '',
              'colorCode': '',
              'sizeCode': '',
              'unitCode': '',
              if (data['id'] == '') 'warehouseStock': [],
            });
            return _ok('v');
          case '/product/variant/barcode/generate':
            expect(data, {'supplierCode': 'S', 'categoryCode': 'C'});
            return _ok({'barcode': '0012'});
          default:
            fail(path);
        }
      });
      expect(await api.saveProduct(_branch, _product), 'p');
      expect(
        await api.saveProduct(_branch, {
          ..._product,
          'id': 'p',
          'countryCode': 'MN',
          'stockQuantity': 7,
          'variants': [{}],
        }),
        'p',
      );
      expect(
        await api.generateBarcode(
          _branch,
          supplierCode: 'S',
          categoryCode: 'C',
        ),
        '0012',
      );
      expect(await api.saveVariant(_branch, _variant), 'v');
      expect(
        await api.saveVariant(_branch, {
          ..._variant,
          'id': 'v',
          'warehouseStock': [1],
          'stock_quantity': 5,
        }),
        'v',
      );
    },
  );

  test('multipart images and Excel imports use legacy fields and dry run by default', () async {
    final api = _api((req, path) {
      expect(req.url.queryParameters, {'branch_id': _branch});
      expect(req.headers['Content-Type'], startsWith('multipart/form-data;'));
      final parts = utf8.decode(req.bodyBytes);
      if (path == '/product/excel') {
        expect(parts, contains('name="branch_id"\r\n\r\nA 1'));
        expect(parts, contains('name="dry_run"\r\n\r\ntrue'));
        expect(parts, contains('name="upsert"\r\n\r\nfalse'));
        expect(parts, contains('name="file"; filename="import.xlsx"'));
        expect(parts, contains('name="images_zip"; filename="images.zip"'));
      } else {
        expect(path, isIn(['/product/image', '/product/variant/image']));
        expect(parts, contains('name="productId"\r\n\r\np'));
        expect(
          parts.contains('name="productVariantId"\r\n\r\nv'),
          path == '/product/variant/image',
        );
        expect(parts, contains('name="image"; filename="item.png"'));
        expect(parts.toLowerCase(), contains('content-type: image/png'));
      }
      return _ok(true);
    });
    for (final id in [null, 'v']) {
      await api.uploadImage(
        _branch,
        productId: 'p',
        variantId: id,
        filename: 'folder/item.png',
        bytes: [1, 2, 3],
      );
    }
    await api.importExcel(
      _branch,
      filename: 'import.xlsx',
      bytes: [1],
      images: [2],
    );
  });

  test('all seven reference groups, parent code, update and delete', () async {
    final api = _api((req, path) {
      final query = req.url.queryParameters;
      expect(query['branch_id'], _branch);
      if (req.method == 'GET') {
        if (path == '/ref-data/ref/list') {
          expect(query['no_paginate'], '1');
          expect(WarehouseApi.referenceGroups, contains(query['parent_code']));
        } else {
          expect(WarehouseApi.referenceGroups, contains(path.split('/').last));
        }
        return _ok([
          {'code': 'X'},
        ]);
      }
      if (req.method == 'DELETE') {
        expect(path, '/ref-data/delete/R');
        return http.Response('', 204);
      }
      expect(path, '/ref-data/save/ref');
      expect(_body(req), {
        'id': 'R',
        'parentCode': 'PRODUCT_CATEGORY',
        'name': 'X',
        'additional': 'P',
      });
      return _ok(true);
    });
    expect(WarehouseApi.referenceGroups, hasLength(7));
    for (final group in WarehouseApi.referenceGroups) {
      expect((await api.refs(_branch, group)).single['code'], 'X');
      expect((await api.referenceList(_branch, group)).single['code'], 'X');
    }
    await api.saveReference(_branch, {
      'id': 'R',
      'parentCode': 'PRODUCT_CATEGORY',
      'name': ' X ',
      'additional': 'P',
    });
    await api.deleteReference(_branch, 'R');
  });

  test('shelf ownership is inferred only from compatible warehouse and location rows', () async {
    final api = _api((req, path) {
      expect(req.url.queryParameters, {'branch_id': _branch});
      if (path == '/warehouse/ref/list') {
        return _ok([
          {'id': 'w'},
          {'id': 'foreign', 'branch_id': 'B'},
        ]);
      }
      expect(path, '/warehouse/locations');
      return _ok({
        'warehouses': [
          {'id': 'w'},
          {'id': 'foreign'},
        ],
        'locations': [
          {'warehouse_id': 'w', 'id': 'C-1-1'},
          {'warehouse_id': 'w', 'id': 'O-1-1'},
        ],
        'rows': [
          {
            'warehouseId': 'w',
            'locationId': 'C-1-1',
            'branchId': _branch,
            'stockId': 's',
            'quantity': 3,
          },
          {'warehouse_id': 'w', 'location_id': 'O-1-1', 'branchId': 'B'},
          {'warehouse_id': 'foreign', 'branchId': 'B'},
          {'warehouse_id': 'w', 'stock_id': 'anonymous'},
        ],
        'history': [
          {'id': 5, 'warehouse_id': 'w', 'location_id': 'C-1-1'},
        ],
      });
    });
    expect((await api.warehouses(_branch)).single['id'], 'w');
    final data = await api.locationData(_branch);
    expect(data['warehouses'], hasLength(1));
    expect(data['rows'].single['qty'], 3);
    expect(data['rows'].single['stock_id'], 's');
    expect(data['history'].single['movement_id'], 5);
    expect((await api.locations(_branch)).single['id'], 'C-1-1');
  });

  test(
    'warehouse, shelf and move writes preserve endpoint-specific shapes',
    () async {
      const shelf = {'kind': 'save', 'warehouse_id': 'w', 'code': 'C-1-1'};
      const move = {
        'kind': 'move',
        'stock_id': 's',
        'from_id': 'l',
        'to_id': null,
        'quantity': '1.5',
        'expected': 4,
      };
      final api = _api((req, path) {
        expect(req.method, 'POST');
        expect(req.url.queryParameters, {'branch_id': _branch});
        if (path == '/warehouse/') {
          expect(_body(req), {
            'id': '',
            'code': '',
            'name': 'Warehouse',
            'address': 'Address',
          });
        } else {
          expect(path, '/warehouse/locations');
          expect(_body(req), _body(req)['kind'] == 'move' ? move : shelf);
        }
        return _ok(true);
      });
      await api.saveWarehouse(_branch, name: 'Warehouse', address: 'Address');
      await api.saveLocation(_branch, shelf);
      await api.saveLocation(_branch, move);
    },
  );

  test(
    'anonymous stock is accepted only on an entirely unscoped ledger',
    () async {
      var mixed = false;
      final api = _api((req, path) {
        expect(path, '/order/get-available-stocks');
        return _ok([
          {'stockId': 's', 'qty': 2, 'productId': 'p', 'barCode': '123'},
          {'qty': 0},
          if (mixed) ...[
            {'stock_id': 'foreign', 'branch_id': 'B'},
            {'stock_id': 'own', 'branch_id': _branch, 'qty': 0},
          ],
        ]);
      });
      final row = (await api.stocks(_branch)).single;
      expect(row['quantity'], 2);
      expect(row['product_id'], 'p');
      expect(row['barcode'], '123');
      expect(row['branch_id'], _branch);
      mixed = true;
      expect((await api.stocks(_branch)).single['stock_id'], 'own');
    },
  );

  test('POS order statuses and details, linked sending order on a receipt, stock details', () async {
    final api = _api((req, path) {
      final query = req.url.queryParameters;
      expect(query['branch_id'], _branch);
      switch (path) {
        case '/order/list':
          expect(query['sort'], '-created_at,-id');
          expect(
            query['status_code'],
            isIn(['ORDER_STATUS_PENDING', 'ORDER_STATUS_DELIVERED']),
          );
          return _ok([
            {'id': 'x', 'branch_id': _branch},
            {'id': 'anonymous'},
            {'id': 'other', 'branch_id': 'B'},
          ]);
        case '/order/detail/x':
          return _ok({
            'id': 'x',
            'products': [
              {'id': 'p'},
            ],
          });
        case '/in-invoice/list':
          return _ok([
            {
              'id': 'inv',
              'branch_id': _branch,
              'order': {'id': 'x', 'branch_id': 'B', 'private': 'excluded'},
            },
            {'id': 'other', 'branch_id': 'B'},
            {
              'id': 'conflict',
              'branch_id': _branch,
              'source_order_id': 'wrong',
              'order': {'id': 'x'},
            },
          ]);
        case '/in-invoice/stock-detail/list':
          expect(query['in_invoice_id'], 'inv');
          return _ok([
            {'in_invoice_id': 'inv'},
            {'in_invoice_id': 'other'},
          ]);
        default:
          fail(path);
      }
    });
    for (final status in ['ORDER_STATUS_PENDING', 'ORDER_STATUS_DELIVERED']) {
      expect((await api.orders(_branch, status: status)).single['id'], 'x');
    }
    expect((await api.orderDetails(_branch, 'x'))['items'].single['id'], 'p');
    final receipt = (await api.receipts(_branch)).single;
    expect(receipt['source_order_id'], 'x');
    expect(receipt['source_branch_id'], 'B');
    expect(receipt.containsKey('order'), isFalse);
    expect(
      (await api.stockDetails(
        _branch,
        invoiceId: 'inv',
      )).single['in_invoice_id'],
      'inv',
    );
  });

  test(
    'receiving uses the invoice body branch, plus the branch on each product',
    () async {
      final api = _api((req, path) {
        expect(path, '/in-invoice/');
        expect(req.url.hasQuery, isFalse);
        expect(_body(req), {
          ..._receipt,
          'branchId': _branch,
          'list': [
            {
              ..._item,
              'branch_id': _branch,
              'expiration_date': '2027-09-15 00:00',
            },
          ],
        });
        return _ok({'in_invoice_id': 'invoice'});
      });
      expect(
        (await api.saveReceipt(_branch, _receipt))['data']['in_invoice_id'],
        'invoice',
      );
    },
  );

  test('Receipt acknowledgements retain scalar IDs and reject conflicting or incorrect IDs without replay', () async {
    final attempts = <Object>[
      'invoice',
      {'inInvoiceId': 'invoice'},
      true,
      'another',
      {'in_invoice_id': 'invoice', 'id': 'another'},
      false,
    ];
    final api = _api((_, path) {
      expect(path, '/in-invoice/');
      return _ok(attempts.removeAt(0));
    });
    for (final id in ['invoice', 'invoice', '']) {
      expect((await api.saveReceipt(_branch, _receipt))['id'], id);
    }
    for (var i = 0; i < 3; i++) {
      await expectLater(api.saveReceipt(_branch, _receipt), _unconfirmed);
    }
    expect(attempts, isEmpty);
  });

  test('count history, submitted rows, review ownership and decisions use separate endpoints', () async {
    final decisions = <String>[];
    final api = _api((req, path) {
      final query = req.url.queryParameters;
      expect(query['branch_id'], _branch);
      if (req.method == 'GET') {
        if (query['id'] != null) {
          return _ok([
            {'report_id': query['id']},
          ]);
        }
        if (path == '/warehouse/counts/review') {
          return _ok([
            {'id': 'r', 'branch_id': _branch},
            {'id': 'other', 'branch_id': 'B'},
            {'id': 'unowned'},
          ]);
        }
        return _ok([
          {'id': 'r'},
        ]);
      }
      if (path == '/warehouse/counts') {
        final row = _body(req).single;
        expect(row['stock_id'], 's');
        expect(row['counted'], 0);
        expect(row['expiration_date'], '2027-01-01');
        expect(DateTime.parse(row['at']).isUtc, isTrue);
        return _ok({'id': 'r'});
      }
      expect(path, '/warehouse/counts/decision');
      final decision = _body(req);
      expect(decision['id'], 'r');
      decisions.add(decision['action']);
      expect(
        decision['reason'],
        decision['action'] == 'approved' ? '' : 'reason',
      );
      return _ok(true);
    });
    expect((await api.counts(_branch)).single['id'], 'r');
    expect((await api.reviewCounts(_branch)).single['id'], 'r');
    expect((await api.reviewCounts(_branch, id: 'r')).single['report_id'], 'r');
    expect((await api.counts(_branch, id: 'r')).single['report_id'], 'r');
    await api.submitCount(_branch, [
      {
        'stock_id': 's',
        'location_id': 'l',
        'expected': 3,
        'counted': 0,
        'expiration_date': '2027-01-01',
      },
    ]);
    await api.decideCount(_branch, 'r', approve: true);
    await api.decideCount(_branch, 'r', approve: false, reason: 'reason');
    expect(decisions, ['approved', 'rejected']);
  });

  test('invalid paths, foreign writes and local inbox on a direct client send no requests', () async {
    final api = _api((req, path) => fail('Unexpected request to $path'));
    expect(
      () => WarehouseApi('one\ntwo'),
      throwsA(isA<InvoiceSignInExpired>()),
    );
    await expectLater(api.product(_branch, '..'), _fails);
    await expectLater(api.deleteReference(_branch, '../bad'), _fails);
    await expectLater(api.stocks(''), _fails);
    await expectLater(
      api.saveProduct(_branch, {..._product, 'branch_id': 'other'}),
      _fails,
    );
    await expectLater(
      api.saveReceipt(_branch, {..._receipt, 'in_invoice_date': '2026-02-31'}),
      _fails,
    );
    await expectLater(
      api.saveReceipt(_branch, {
        ..._receipt,
        'list': [
          {..._item, 'branch_id': 'B'},
        ],
      }),
      _fails,
    );
    await expectLater(
      api.saveReceipt(_branch, {
        ..._receipt,
        'list': [_item, _item],
      }),
      _fails,
    );
    await expectLater(
      api.submitCount(_branch, [
        {'stock_id': 's', 'counted': -1, 'expected': 3},
      ]),
      _fails,
    );
    await expectLater(api.archivedCounts(_branch), _fails);
    await expectLater(
      api.archiveCount(_branch, [
        {'product': 'p'},
      ]),
      _fails,
    );
    await expectLater(
      api.boxRequests(_branch, payload: {'action': 'submit'}),
      _fails,
    );
  });

  test('expired sessions, unsafe responses and malformed envelopes never leak response text', () async {
    final expired = _api((req, path) => http.Response('secret', 401));
    await expectLater(
      expired.products(_branch),
      throwsA(isA<InvoiceSignInExpired>()),
    );
    for (final response in [
      http.Response('secret', 403),
      http.Response('secret', 200),
      _json({'status': 'failed', 'message': 'secret'}),
      _ok({'id': 'wrong'}),
    ]) {
      final api = _api((req, path) => response);
      await expectLater(
        api.product(_branch, 'correct'),
        throwsA(
          isA<WarehouseApiException>()
              .having(
                (e) => e.message(false),
                'English',
                isNot(contains('secret')),
              )
              .having(
                (e) => e.message(true),
                'Mongolian',
                isNot(contains('secret')),
              ),
        ),
      );
    }
  });

  test(
    'unconfirmed mutations are not replayed even after a network error',
    () async {
      for (final response in [
        null,
        http.Response('bad', 502),
        http.Response('bad', 200),
        _ok({}),
        _json({'status': 'success'}),
      ]) {
        var calls = 0;
        final api = _api((req, path) {
          calls++;
          if (response == null) throw http.ClientException('fixture');
          return response;
        });
        await expectLater(api.saveProduct(_branch, _product), _unconfirmed);
        expect(calls, 1);
      }
    },
  );
}
