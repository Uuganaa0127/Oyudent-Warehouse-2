import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

typedef _Reply = FutureOr<Object> Function(
  String path,
  Map<String, String> query,
);

Future<ConnectedStock> _load(_Reply reply) async {
  final client = MockClient((request) async {
    expect(request.method, 'GET');
    final path = request.url.path.replaceFirst('/admin/api/v1', '');
    final query = request.url.queryParameters;
    if (path != '/branch/ref') expect(query['branch_id'], '0012');
    final data = path == '/branch/ref'
        ? [
            {'id': '0012', 'name': 'Oyudent'},
          ]
        : path == '/warehouse/locations'
        ? {'warehouses': [], 'locations': [], 'rows': []}
        : await reply(path, query);
    if (data is http.Response) return data;
    return http.Response.bytes(utf8.encode(jsonEncode({'data': data})), 200);
  });
  return ConnectedWarehouse(WarehouseApi('test', client: client))
      .load(Branch.oyudent, '0012');
}

void main() {
  test('A scoped variant can supply its missing parent without inventing a stock balance', () async {
    final source = await _load((path, q) {
      if (path != '/product/variant/list') return [];
      return [
        {
          'product': {'id': 'p1', 'name': 'Glass'},
          'variant_id': 'v1',
          'sku': 'S1',
        },
        {
          'product_id': 'p2',
          'product_name': 'Steel',
          'variant_id': 'v2',
          'sku': 'S2',
        },
        {
          'product_id': 'p3',
          'product': {'id': 'foreign'},
          'variant_id': 'v3',
        },
        {
          'product_id': 'p4',
          'product': {'id': 'p4', 'branch_id': 'other'},
          'variant_id': 'v4',
        },
        {'product_id': 'p5', 'branch_id': 'other', 'variant_id': 'v5'},
      ];
    });
    expect(source.book.products.map((p) => p.name), ['Glass', 'Steel']);
    expect(source.book.products.map(source.productId), ['p1', 'p2']);
    expect(source.book.variants.map(source.variantId), ['v1', 'v2']);
    expect(source.book.items, isEmpty);
  });

  test('Scoped variant fallback adds unreceived variants without replacing lots or repeating requests', () async {
    var single = 0, detail = 0;
    final pause = Completer<void>();
    final source = await _load((path, q) async {
      switch (path) {
        case '/product/list':
          return http.Response('', 422);
        case '/product/ref':
          return [
            {'id': 'p', 'name': 'Porcelain'},
          ];
        case '/product/variant/list':
          if (q['product_id'] == null) return [];
          expect(q['product_id'], 'p');
          single++;
          await pause.future;
          return [];
        case '/product/p':
          detail++;
          return {
            'id': 'p',
            'variants': {
              'items': [
                {'id': '11', 'ref': 'REC'},
                {'id': '12', 'ref': 'REC', 'barCode': '00123'},
                {'id': '13', 'branch_id': '12'},
                {'id': '14', 'product_id': 'other'},
              ],
            },
          };
        case '/order/get-available-stocks':
          return [
            {
              'stock_id': '1',
              'product_id': 'p',
              'variant_id': '11',
              'qty': 1,
              'sku': 'REC',
            },
          ];
        default:
          return [];
      }
    });
    final product = source.book.products.single;
    final lot = source.book.items.single;
    final first = source.book.variants.single;
    expect(source.needsVariantsFor(product), isTrue);
    final a = source.loadVariantsFor(product);
    final b = source.loadVariantsFor(product);
    pause.complete();
    await Future.wait([a, b]);
    await source.loadVariantsFor(product);
    expect(single, 1);
    expect(detail, 1);
    expect(source.needsVariantsFor(product), isFalse);
    expect(source.book.variants.map((v) => v.ref), ['REC', '00123']);
    expect(source.book.items.single, same(lot));
    expect(lot.spec, same(first));
    expect(source.book.variants.last.product, same(product));
    expect(source.variantId(source.book.variants.last), '12');
  });

  test('Nested catalog variants and alternate IDs are available without a stock row', () async {
    final source = await _load((path, q) {
      switch (path) {
        case '/product/list':
          return [
            {
              'id': 'a',
              'productVariants': {
                'rows': [
                  {'variant_id': 5, 'sku': 'A'},
                ],
              },
            },
            {'id': 'b'},
            {'id': 'c'},
          ];
        case '/product/variant/list':
          expect(q.containsKey('product_id'), isFalse);
          return [
            {
              'product_id': '',
              'productId': 'b',
              'product_variant_id': '',
              'variantId': 5,
              'sku': 'B',
            },
            {'product_id': 'c', 'variantId': 6, 'branch_id': 'foreign'},
          ];
        default:
          return [];
      }
    });
    expect(source.book.variants.map((v) => v.ref), ['A', 'B']);
    expect(source.book.variants.map(source.variantId), ['5', '5']);
    expect(source.book.products.map(source.needsVariantsFor), [
      false,
      false,
      true,
    ]);
    expect(source.book.items, isEmpty);
  });

  test(
    'Failed scoped requests can be retried on the same selected product',
    () async {
      var calls = 0;
      final source = await _load((path, q) {
        if (path == '/product/list') {
          return [
            {'id': '10'},
          ];
        }
        if (path == '/product/variant/list' && q['product_id'] == '10') {
          calls++;
          if (calls == 1) return http.Response('', 500);
          return [
            {'variantId': 5, 'ref': 'ANY'},
          ];
        }
        return [];
      });
      final product = source.book.products.single;
      await expectLater(
        source.loadVariantsFor(product),
        throwsA(isA<WarehouseApiException>()),
      );
      expect(source.needsVariantsFor(product), isTrue);
      await source.loadVariantsFor(product);
      expect(source.book.variants.single.ref, 'ANY');
      expect(calls, 2);
    },
  );

  test(
    'Large catalog is indexed off-thread with API and entity identity intact',
    () async {
      const count = 3500;
      var calls = 0;
      final source = await _load((path, q) {
        calls++;
        if (path == '/product/list') {
          return [
            for (var i = 0; i < count; i++)
              {
                'id': i,
                'name': 'Product $i',
                'variants': [
                  {'id': 'V$i', 'sku': 'SKU-$i', 'barcode': 'BARCODE-$i'},
                ],
              },
          ];
        }
        if (path == '/order/get-available-stocks') {
          return [
            for (var i = 0; i < count; i++)
              {
                'stock_id': 'S$i',
                'variant_id': 'V$i',
                'product_id': i,
                'qty': 2,
                'lot': 'Batch $i',
              },
          ];
        }
        return [];
      });
      expect(calls, lessThan(20));
      expect(source.book.products.length, count);
      expect(source.book.variants.length, count);
      expect(source.book.items.length, count);
      expect(source.book.items.last.spec, same(source.book.variants.last));
      expect(source.book.items.last.product, same(source.book.products.last));
      expect(source.stockId(source.book.items.last), 'S3499');
      expect(source.api, isA<WarehouseApi>());
    },
  );
}
