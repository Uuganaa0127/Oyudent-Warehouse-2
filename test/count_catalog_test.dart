import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/connected_warehouse.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

import 'connected_home_test.dart' show fixture, success, user;

Finder _key(String name) => find.byKey(ValueKey(name));

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      font.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await font.load();
  });
  test('Collects capped balances and paged variants and fills a missing barcode without replacing the lot', () async {
    final stockPages = <String?>[];
    final client = MockClient((r) async {
      if (r.url.path.endsWith('/branch/ref')) return fixture(r);
      final query = r.url.queryParameters;
      final page = query['page'] ?? '1';
      if (r.url.path.endsWith('/product/list')) {
        return success([
          {'id': '702', 'name': 'Complete catalog'},
          {'id': '703', 'name': 'Partial catalog'},
        ]);
      }
      if (r.url.path.endsWith('/product/variant/list')) {
        if (query['product_id'] == '703') {
          return success([
            {
              'product_id': '703',
              'id': '2',
              'barCode': '000024',
              'netUnitPrice': 456,
            },
          ]);
        }
        return success({
          'current_page': page,
          'total_count': 2,
          'items': [
            {'product_id': '702', 'id': 'V$page', 'ref': 'REF$page'},
          ],
        });
      }
      if (r.url.path.endsWith('/order/get-available-stocks')) {
        stockPages.add(query['page']);
        expect(query['branch_id'], '12');
        expect(query['only_received'], '1');
        final index = query.containsKey('no_paginate') ? '1' : page;
        return success({
          'total_count': 2,
          'items': [
            {
              'stock_id': 'stock$index',
              'branch_id': '12',
              'quantity': 3,
              if (index == '1') 'in_invoice_id': 'R1',
              'variant_id': index == '1' ? 'V1' : '2',
              'product_id': index == '1' ? '702' : '703',
            },
          ],
        });
      }
      if (r.url.path.endsWith('/in-invoice/stock-detail/list')) {
        return success([
          {
            'id': 'stock1',
            'branch_id': '12',
            'in_invoice_id': 'R1',
            'unit_cost': 123,
            'net_unit_price': 345,
          },
        ]);
      }
      return success([]);
    });
    addTearDown(client.close);
    final source = await ConnectedWarehouse(
      WarehouseApi('test', client: client),
    ).load(Branch.oyudent, '12');
    expect(stockPages, [null, '2', '1', '2']);
    expect(source.book.variants.map((v) => v.id), ['V1', 'V2', '2']);
    expect(source.book.items.map(source.stockId), ['stock1', 'stock2']);
    final first = source.book.items.first;
    expect(first.price, 123);
    expect(source.netSalePrice(first.spec, first), 345);
    final lot = source.book.items.last;
    final original = lot.spec;
    final reference = original.ref;
    expect(original.barcode, isEmpty);
    await source.loadVariantsFor(lot.product);
    expect(lot.spec, same(original));
    expect(original.ref, reference);
    expect(original.barcode, '000024');
    expect(source.netSalePrice(original, lot), 456);
    expect(source.stockId(lot), 'stock2');
  });

  testWidgets(
    'Count includes unreceived products and loads missing variants on demand',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1320, 950);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requested = <String>[];
      final writes = <String>[];
      final client = MockClient((r) async {
        if (r.method != 'GET') writes.add(r.url.path);
        if (r.url.path.endsWith('/product/list')) {
          return success([
            {
              'id': 702,
              'name': 'Received product',
              'variants': [
                {'id': 5002, 'barCode': '005551', 'netUnitPrice': 4000},
                {'id': 5003, 'barCode': '005552', 'netUnitPrice': 0},
                {'id': 5004, 'barCode': '005553', 'gross_unit_price': 100},
              ],
            },
            for (var id = 703; id <= 730; id++)
              {'id': id, 'name': 'Catalog product $id'},
          ]);
        }
        if (r.url.path.endsWith('/product/variant/list')) {
          final id = r.url.queryParameters['product_id'];
          if (id == null) return success([]);
          requested.add(id);
          return success([
            {
              'id': 5050,
              'product_id': id,
              'refNumber': 'SCAN-5050',
              'netUnitPrice': '2200.50',
            },
          ]);
        }
        if (r.url.path.endsWith('/order/get-available-stocks')) {
          return success([
            {
              'stock_id': 101,
              'variant_id': 5002,
              'product_id': 702,
              'quantity': 4,
              'batch_number': 'BLUE-4',
              'warehouse_id': 2,
              'branch_id': r.url.queryParameters['branch_id'],
              'expiration_date': '2030-06-11',
              'unit_cost': 600,
              'net_unit_price': 3500,
              'gross_unit_price': 3850,
            },
          ]);
        }
        return fixture(r);
      });
      addTearDown(client.close);
      final w = Workspace(StockBook.empty(), apiClient: client)
        ..enter(account: user('count'));
      await tester.pumpWidget(WarehouseApp(model: w));
      await tester.pumpAndSettle();
      expect(w.onlineError, isEmpty);
      expect(w.items, hasLength(1), reason: w.remote?.warnings.join(', '));
      await _tap(tester, find.text('Stock count'));
      final item = w.items.single;
      expect(item.price, 600);
      expect(
        find.textContaining('LOT BLUE-4  ·  Exp. 2030-06-11'),
        findsOneWidget,
      );
      expect(find.text('Sale excl. VAT  3,500 MNT'), findsOneWidget);
      expect(find.text('Sale excl. VAT  0 MNT'), findsOneWidget);
      expect(find.text('Sale excl. VAT  —'), findsOneWidget);
      expect(_key('count-new-5003'), findsNothing);
      expect(requested, isEmpty);

      await _tap(tester, _key('page-count-next'));
      expect(_key('count-item-${item.id}'), findsNothing);
      await _tap(tester, _key('count-variants-730'));
      expect(requested, ['730']);
      expect(find.textContaining('SCAN-5050'), findsOneWidget);
      expect(find.text('Sale excl. VAT  2,200.5 MNT'), findsOneWidget);
      expect(w.items.single, same(item));

      await tester.enterText(_key('count-search'), 'not-yet-loaded');
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Some lot numbers load by product.'),
        findsOneWidget,
      );
      expect(requested, ['730']);

      await _tap(tester, _key('count-scan'));
      await tester.enterText(_key('product-scan-input'), '005551');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(_key('amount'), findsOneWidget);
      expect(find.textContaining('Expiry 2030-06-11'), findsOneWidget);
      expect(find.text('Sale excl. VAT  3,500 MNT'), findsWidgets);
      expect(w.remote!.stockId(item), '101');
      expect(item.qty, 4);
      expect(w.counts.draft(w.branch), isEmpty);
      expect(writes, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
}
