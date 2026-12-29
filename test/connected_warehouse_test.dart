import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

const _directory = [
  {'id': 50, 'name': 'Unrelated'},
  {'id': '71', 'name': 'Сентех ХХК'},
  {'branch_id': 24, 'branch_name': 'Oyudent LLC'},
];
const _product = {
  'id': 'p',
  'name': 'Product',
  'mn_name': 'Бараа',
  'supplier_code': 'S',
  'category_code': 'D',
  'country_code': 'MN',
  'description': 'MN: Монгол\n\nEN: English',
  'quantity_minimum': 3,
  'variants': [
    {'id': 4, 'color_code': 'red', 'size_code': 'large', 'weight': '5g'},
  ],
};
const _variant = {
  'productId': 'p',
  'product_variant_id': 4,
  'barCode': '01234',
  'refNumber': 'ref',
  'unit_code': 'pcs',
  'netUnitPrice': 100,
  'includeInStockReport': true,
};
const _line = {
  'stockId': 125,
  'productId': 'p',
  'variantId': 4,
  'quantity': '5.0',
  'warehouseId': 'w',
  'unit_cost': 2000,
  'batch_number': 'LOT-1',
  'expirationDate': '2027-07-31 00:00',
  'branch_id': '71',
};
const _places = {
  'warehouses': [
    {'id': 'w', 'name': 'Store', 'address': 'Street'},
    {'id': 'other', 'name': 'Oyudent', 'branch_id': '24'},
  ],
  'locations': [
    {'id': 9, 'warehouse_id': 'w', 'code': 'C-1-1'},
    {'id': 'l', 'warehouseId': 'w', 'code': 'C-1-2'},
  ],
  'rows': [
    {
      'stock_id': 125,
      'warehouse_id': 'w',
      'location_id': 9,
      'quantity': 5,
      'qty': '2.000',
    },
    {
      'stock_id': 125,
      'warehouse_id': 'w',
      'location_id': 'l',
      'quantity': 5,
      'qty': '3.000',
    },
  ],
};

ConnectedWarehouse _source({
  String expectedBranch = '71',
  Object? Function(String path, Map<String, String> query)? override,
}) {
  final client = MockClient((request) async {
    final uri = request.url;
    expect(request.method, 'GET');
    expect(request.headers['Authorization'], 'Bearer fixture');
    final path = uri.path.replaceFirst(
      Uri.parse(InvoiceBook.defaultBaseUrl).path,
      '',
    );
    final query = uri.queryParameters;
    if (path != '/branch/ref') expect(query['branch_id'], expectedBranch);
    final replacement = override?.call(path, query);
    if (replacement is http.Response) return replacement;
    final value =
        replacement ??
        switch (path) {
          '/branch/ref' => _directory,
          '/product/list' => [
            _product,
            {'id': 'wrong', 'branch_id': '24', 'name': 'Other'},
          ],
          '/product/variant/list' => [_variant],
          '/order/get-available-stocks' => [
            _line,
            {..._line, 'stockId': 'foreign', 'branch_id': 24},
          ],
          '/warehouse/locations' => _places,
          '/partner/list' => [
            {'id': 10, 'code': 'S', 'name': 'Real Brand'},
          ],
          '/ref-data/ref/list' =>
            query['parent_code'] == 'COUNTRY'
                ? [
                    {'id': 12, 'code': 'MN', 'name': 'Mongolia'},
                  ]
                : [
                    {'id': 41, 'code': 'manufacturer', 'name': 'Real Brand'},
                  ],
          '/ref-data/PRODUCT_PARENT_CATEGORY' => [
            {'code': 'CL', 'name': 'Clinical supplies'},
          ],
          '/ref-data/PRODUCT_CATEGORY' => [
            {'id': 13, 'code': 'D', 'name': 'Dental', 'additional': 'CL'},
          ],
          '/ref-data/PRODUCT_COLOR' => [
            {'code': 'red', 'name': 'Red'},
          ],
          '/ref-data/PRODUCT_SIZE' => [
            {'code': 'large', 'name': 'L'},
          ],
          '/ref-data/PRODUCT_UNIT' => [
            {'code': 'pcs', 'name': 'Pieces'},
          ],
          _ => fail('Unexpected path $path'),
        };
    return http.Response.bytes(
      utf8.encode(jsonEncode({'status': 'success', 'data': value})),
      200,
    );
  });
  addTearDown(client.close);
  return ConnectedWarehouse(WarehouseApi('fixture', client: client));
}

void main() {
  test('Go stock uses original net price on every shelf and skips receipt details when costs are present', () async {
    var details = 0;
    final stock = await _source(
      override: (path, q) {
        if (path == '/in-invoice/stock-detail/list') {
          details++;
          return [];
        }
        if (path != '/order/get-available-stocks') return null;
        return [
          {
            ..._line,
            'base_unit_price': '1450.50',
            'base_price': '1595.55',
            'unit_price': '1000',
            'price': '1100',
            'in_invoice_id': 'invoice',
          },
          {
            ..._line,
            'stockId': 126,
            'batch_number': 'LOT-2',
            'base_unit_price': '0',
          },
        ];
      },
    ).load(Branch.centech, '71');
    final items = stock.book.items;
    expect(details, 0);
    expect(items.map((i) => i.price), [2000, 2000, 2000]);
    expect(items.map((i) => stock.netSalePrice(i.spec, i)), [
      1450.5,
      1450.5,
      0,
    ]);
    final saved = jsonDecode(jsonEncode(stock.book.toJson()));
    final restored = StockBook.fromJson(saved, generateMissingBarcodes: false);
    expect(
      restored.items.map((i) => i.expiry),
      everyElement(DateTime(2027, 7, 31)),
    );
  });

  test('admin stock uses receipt cost, filters virtual stock and resolves shelf targets', () async {
    final stock = await _source(
      override: (path, q) => switch (path) {
        '/order/get-available-stocks' => [
          {
            ..._line,
            'unit_cost': null,
            'price': 4000,
            'in_invoice_id': 'invoice',
            'expiration_date': '0001-01-01T00:00:00Z',
          },
          {
            ..._line,
            'stockId': null,
            'id': 'virtual',
            'quantity': '0',
            'in_invoice_id': '00000000-0000-0000-0000-000000000000',
          },
        ],
        '/in-invoice/stock-detail/list' => [
          {
            'branch_id': '71',
            'id': '125',
            'in_invoice_id': 'invoice',
            'unit_cost': '1200.0000',
          },
          {
            'branch_id': '71',
            'id': '125',
            'in_invoice_id': 'other',
            'unit_cost': 11,
          },
          {
            'branch_id': '24',
            'id': '125',
            'in_invoice_id': 'invoice',
            'unit_cost': 12,
          },
        ],
        _ => null,
      },
    ).load(Branch.centech, '71');
    expect(stock.book.items.map((i) => i.qty), [2, 3]);
    final first = stock.book.items.first;
    expect(first.price, 1200);
    expect(first.expiry, isNull);
    expect(stock.moveTargets(first), {'l': 'C-1-2'});
  });
  const selected = '7de55b75-1e38-4036-beb5-7f6c16efbf50';
  const multi = [
    {'id': '001', 'branch_name': 'Centech'},
    {'branchId': selected, 'name': 'Centech'},
    {'id': selected, 'mn_name': 'Сентех'},
    {'id': '1', 'name': 'Oyudent'},
    {'name': 'Oyudent'},
    {'id': 'other', 'name': 'Unrelated'},
  ];
  test('opaque IDs stay distinct and duplicate records are collapsed before the picker', () async {
    final source = _source(
      expectedBranch: selected,
      override: (path, q) => switch (path) {
        '/branch/ref' => multi,
        '/order/get-available-stocks' => [
          {..._line, 'branch_id': selected, 'branch_name': 'Centech'},
          {
            ..._line,
            'branch_id': '001',
            'branch_name': 'Centech',
            'quantity': 99,
          },
          {'branch_name': 'Centech', 'quantity': 42},
        ],
        _ => null,
      },
    );
    final choices = await source.branchChoices();
    expect(choices.map((c) => c.id), ['001', selected, '1']);
    expect(choices[0].label, contains('001'));
    expect(choices[1].label, contains(selected));
    expect(choices[2].branch, Branch.oyudent);
    await expectLater(
      source.load(Branch.centech, '1'),
      throwsA(isA<WarehouseApiException>()),
    );
    await expectLater(
      source.load(Branch.centech, 'missing'),
      throwsA(isA<WarehouseApiException>()),
    );
    final stock = await source.load(Branch.centech, selected);
    expect(stock.branchId, selected);
    expect(stock.scope, selected);
    expect(stock.book.items.map((i) => i.qty), [2, 3]);
  });

  test(
    'a duplicate ID claiming both companies cannot authorize either company',
    () async {
      final source = _source(
        override: (path, q) => path == '/branch/ref'
            ? [
                {'id': 'bad', 'name': 'Centech'},
                {'id': 'bad', 'name': 'Oyudent'},
                {
                  'id': '71',
                  'name': 'Main',
                  'company': {'name': 'Сэнтех'},
                },
              ]
            : null,
      );
      expect((await source.branchChoices()).single.id, '71');
      await expectLater(
        source.load(Branch.centech, 'bad'),
        throwsA(isA<WarehouseApiException>()),
      );
      await expectLater(
        source.load(Branch.oyudent, 'bad'),
        throwsA(isA<WarehouseApiException>()),
      );
    },
  );

  test(
    'legacy branch-scoped balances still load when the catalog is inaccessible',
    () async {
      final source = _source(
        override: (path, q) => switch (path) {
          '/product/list' ||
          '/product/ref' ||
          '/product/variant/list' => http.Response('', 403),
          '/order/get-available-stocks' => [
            {
              'productId': 'only',
              'productName': 'Stock only',
              'stockID': 'real',
              'qty': 6,
              'productVariant': {
                'productId': 'only',
                'variantId': 'variant',
                'barCode': '0012',
                'variantName': 'Blue',
              },
            },
            {'stock_id': 'legacy', 'product_name': 'Legacy balance', 'qty': 3},
          ],
          _ => null,
        },
      );
      final stock = await source.load(Branch.centech, '71');
      expect(stock.stockAvailable, isTrue);
      expect(stock.catalogAvailable, isFalse);
      expect(stock.book.items.map((i) => i.qty), [6, 3]);
      final first = stock.book.items.first, last = stock.book.items.last;
      expect(stock.stockId(first), 'real');
      expect(stock.variantId(first.spec), 'variant');
      expect(first.spec.barcode, '0012');
      expect(first.name, 'Stock only');
      expect(last.name, 'Legacy balance');
      expect(stock.variantId(last.spec), isEmpty);
      expect(stock.productId(last.product), isEmpty);
      expect(stock.stockId(last), isEmpty);
      expect(stock.warnings.join(' '), contains('Catalog unavailable'));
      expect(stock.warnings.join(' '), contains('read-only'));
    },
  );

  test('missing stock permissions preserve the catalog and surface the missing balances', () async {
    final source = _source(
      override: (path, q) =>
          path == '/order/get-available-stocks' ? http.Response('', 403) : null,
    );
    final stock = await source.load(Branch.centech, '71');
    expect(stock.stockAvailable, isFalse);
    expect(stock.catalogAvailable, isTrue);
    expect(stock.book.products.single.name, 'Product');
    expect(stock.book.items, isEmpty);
    expect(stock.warnings.join(' '), contains('Stock balances unavailable'));
    final blocked = _source(
      override: (path, q) =>
          path == '/branch/ref' ? _directory : http.Response('', 403),
    );
    await expectLater(
      blocked.load(Branch.centech, '71'),
      throwsA(isA<WarehouseApiException>()),
    );
  });

  test('invoice reads honor the chosen opaque ID and exclude ambiguous name-only documents', () async {
    final paths = <String>[];
    final client = MockClient((request) async {
      final uri = request.url;
      paths.add(uri.path);
      if (!uri.path.endsWith('/branch/ref')) {
        expect(uri.queryParameters['branch_id'], selected);
      }
      final data = switch (uri.path) {
        '/api/branch/ref' => multi,
        '/api/in-invoice/list' => [
          {
            'id': 'i',
            'invoice_number': 'Chosen',
            'branch_id': selected,
            'branch_name': 'Centech',
            'in_invoice_date': '2026-12-23',
          },
          {
            'id': 'j',
            'invoice_number': 'Other',
            'branch_id': '001',
            'branch_name': 'Centech',
          },
          {'id': 'k', 'invoice_number': 'Unclear', 'branch_name': 'Centech'},
        ],
        '/api/in-invoice/stock-detail/list' => [
          {
            'in_invoice_id': 'i',
            'branch_id': selected,
            'first_quantity': 2,
            'product_name': 'Stock only',
          },
        ],
        _ => [],
      };
      return http.Response.bytes(
        utf8.encode(jsonEncode({'status': 'success', 'data': data})),
        200,
      );
    });
    addTearDown(client.close);
    final invoices = InvoiceBook();
    await invoices.refresh(
      baseUrl: 'https://example.invalid/api',
      token: 'fixture',
      client: client,
      branchIds: {Branch.centech: selected},
    );
    expect(invoices.incoming(Branch.centech).single.number, 'Chosen');
    paths.clear();
    await expectLater(
      invoices.refresh(
        baseUrl: 'https://example.invalid/api',
        token: 'fixture',
        client: client,
        branchIds: {Branch.oyudent: selected},
      ),
      throwsFormatException,
    );
    expect(paths, ['/api/branch/ref']);
  });

  test('authenticated branch IDs come from exact directory names and never directory order', () async {
    final source = _source();
    expect(await source.branches(), {
      Branch.centech: '71',
      Branch.oyudent: '24',
    });
    await expectLater(
      source.load(Branch.oyudent, '71'),
      throwsA(isA<WarehouseApiException>()),
    );
    final duplicate = _source(
      override: (path, q) => path == '/branch/ref'
          ? [
              ..._directory,
              {'id': '42', 'name': 'Centech'},
            ]
          : null,
    );
    await expectLater(
      duplicate.branches(),
      throwsA(isA<WarehouseApiException>()),
    );
  });

  test('live products, lookup codes and shelf allocations round trip to server IDs', () async {
    final stock = await _source().load(Branch.centech, '71');
    expect(stock.warnings, isEmpty);
    expect(stock.scope, '71');
    final product = stock.book.products.single;
    expect(stock.productId(product), 'p');
    expect(product.name, 'Product');
    expect(product.mongolianName, 'Бараа');
    expect(product.descriptionMn, 'Монгол');
    expect(product.descriptionEn, 'English');
    expect(product.manufacturer, 'Real Brand');
    expect(product.category, 'Dental');
    expect(product.country, 'Mongolia');
    expect(stock.code('manufacturer', 'real brand'), 'S');
    expect(stock.referenceData('manufacturer', 'real brand')?['id'], 41);
    expect(stock.referenceData('category', 'Dental')?['id'], 13);
    expect(stock.refs.parent('Dental', Branch.centech), 'Clinical supplies');
    expect(
      stock.refs.options('category', Branch.centech, stock.book).single.value,
      'Dental',
    );
    expect(
      stock.refs.options('country', Branch.centech, stock.book).single.value,
      'Mongolia',
    );
    final variant = stock.book.variants.single;
    expect(variant.product, same(product));
    expect(stock.variantId(variant), '4');
    expect(variant.ref, 'ref');
    expect(variant.barcode, '01234');
    expect(variant.salePrice, 100);
    expect(variant.includeHealth, isTrue);
    expect(variant.color, 'Red');
    expect(variant.size, 'L');
    expect(variant.unit, 'Pieces');
    expect(stock.code('size', variant.size), 'large');
    expect(stock.locations.warehouses(Branch.centech), ['Store']);
    expect(stock.locations.address(Branch.centech, 'Store'), 'Street');
    expect(stock.warehouseId('Store'), 'w');
    expect(stock.locationId('C-1-1'), '9');
    expect(stock.warehouseIdForShelf('C-1-2'), 'w');
    final items = stock.book.items;
    expect(items.map((r) => r.qty), [2, 3]);
    expect(items.map((r) => r.shelf), ['C-1-1', 'C-1-2']);
    expect(items.map(stock.stockId), ['125', '125']);
    expect(items.map(stock.locationIdForItem), ['9', 'l']);
    expect(items.first.spec, same(variant));
    expect(items.first.price, 2000);
    expect(items.first.minimum, 3);
    expect(items.first.lot, 'LOT-1');
    expect(items.first.expiry, DateTime(2027, 7, 31));
    expect(stock.book.movements, isEmpty);
  });

  test('an empty account does not inherit a local demo warehouse, catalog or dropdown values', () async {
    final source = _source(
      override: (path, q) => switch (path) {
        '/branch/ref' => _directory,
        '/warehouse/locations' => {'warehouses': [], 'locations': []},
        _ => [],
      },
    );
    final stock = await source.load(Branch.centech, '71');
    expect(stock.locations.warehouses(Branch.centech), isEmpty);
    expect(stock.book.products, isEmpty);
    expect(stock.book.items, isEmpty);
    expect(
      stock.refs.options('manufacturer', Branch.centech, stock.book),
      isEmpty,
    );
    expect(stock.refs.options('category', Branch.centech, stock.book), isEmpty);
  });

  test('partial placements keep the unassigned remainder, unsupported quantities are visibly excluded', () async {
    final source = _source(
      override: (path, q) => switch (path) {
        '/order/get-available-stocks' => [
          {..._line, 'quantity': '7'},
          {..._line, 'stockId': 44, 'quantity': 1.25},
        ],
        '/product/variant/list' => [
          {..._variant, 'barCode': ''},
        ],
        '/ref-data/PRODUCT_COLOR' => http.Response('', 403),
        _ => null,
      },
    );
    final stock = await source.load(Branch.centech, '71');
    expect(stock.book.variants.single.barcode, isEmpty);
    expect(stock.book.items.map((r) => r.qty), [2, 3, 2]);
    expect(stock.book.items.last.shelf, isEmpty);
    expect(stock.warnings.join(' '), contains('fractional'));
    expect(stock.warnings.join(' '), contains('color'));
  });

  test(
    'a session expiry in optional reference data still ends the connected load',
    () async {
      final source = _source(
        override: (path, q) =>
            path == '/partner/list' ? http.Response('', 401) : null,
      );
      await expectLater(
        source.load(Branch.centech, '71'),
        throwsA(isA<InvoiceSignInExpired>()),
      );
    },
  );
}
