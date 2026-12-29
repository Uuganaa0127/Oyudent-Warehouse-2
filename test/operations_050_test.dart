import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/stock_forecast.dart';

import 'connected_home_test.dart' show fixture, success;

Finder key(String name) => find.byKey(ValueKey(name));
Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<void> show(WidgetTester t, Workspace w) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1360, 960);
  addTearDown(t.view.reset);
  await t.pumpWidget(WarehouseApp(model: w));
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final now = DateTime(2026, 12, 29);
  Map<String, dynamic> header(
    String id,
    String status, {
    String company = 'Buyer',
  }) => {
    'id': id,
    'branch_id': '12',
    'status_code': 'ORDER_STATUS_$status',
    'invoice_date': '2026-12-27',
    'company_name': company,
  };
  Map<String, dynamic> row(String id) => {
    'id': 'row-$id',
    'order_id': id,
    'branch_id': '12',
    'product_variant_id': '5002',
    'quantity': '30',
  };
  test('Only shipped customer orders in scope contribute to forecast', () {
    final forecast = SalesWindow.server(
      '12',
      now,
      30,
      [
        header('1', 'SHIPPING'),
        header('2', 'DELIVERED'),
        header('3', 'PENDING'),
        header('4', 'RETURNED'),
        header('5', 'DELIVERED', company: 'Centech LLC'),
        {...header('6', 'DELIVERED'), 'invoice_date': '2026-10-01'},
        {...header('7', 'DELIVERED'), 'invoice_date': '2026-12-29'},
        header('8', 'PROCESSING'),
      ],
      [for (var i = 1; i <= 8; i++) row('$i')],
    );
    expect(forecast.units, {'5002': 60});
    for (final invalid in <List<Map<String, dynamic>>>[
      [],
      [row('1'), row('1')],
      [
        {...row('1'), 'branch_id': '38'},
      ],
      [
        {...row('1'), 'quantity': -1},
      ],
      [row('other')],
    ]) {
      expect(
        () => SalesWindow.server('12', now, 30, [
          header('1', 'SHIPPING'),
        ], invalid),
        throwsFormatException,
      );
    }
  });
  test(
    'FEFO counts demand once and deducts confirmed inbound from reorder',
    () {
      final b = StockBook.empty();
      final first = b.register(
        name: 'Test resin',
        category: 'Ceramics',
        branch: Branch.oyudent,
        first: VariantInput(
          ref: 'v',
          lot: 'A',
          expiry: now.add(const Duration(days: 4)),
        ),
      );
      final second = b.addLot(
        branch: first.branch,
        spec: first.spec,
        shelf: 'B',
        lot: 'B',
        price: 10,
        minimum: 1,
        expiry: first.expiry,
      );
      for (final item in [first, second]) {
        b.apply(
          itemId: item.id,
          type: ActionType.receive,
          quantity: 4,
          now: now.subtract(const Duration(days: 2)),
        );
      }
      final sales = SalesWindow.server(
        '12',
        now,
        30,
        [header('1', 'DELIVERED')],
        [row('1')],
      );
      final result = StockOutlook.project(
        items: b.items,
        sales: sales,
        targetDays: 30,
        inbound: {first.spec.id: 4},
        variantId: (_) => '5002',
      ).single;
      expect(result.onHand, 8);
      expect(result.expiryRisk, 3);
      expect(result.cover, 5);
      expect(result.reorder, 21);
      expect(result.slow, isFalse);
    },
  );
  testWidgets(
    'C-1 is a reusable section, including with separate physical warehouses',
    (t) async {
      final w = Workspace(StockBook.empty())..branch = Branch.centech;
      final b = w.branch;
      w.locations.addWarehouse(b, 'Annex');
      w.locations.addShelf(b, w.book, 'Annex', 'C-1');
      w.locations.addShelf(b, w.book, 'Annex', 'C-1-1-1');
      w.locations.addShelf(b, w.book, 'Annex', 'C-2-1-1');
      await show(t, w);
      await tap(t, find.text('Warehouses'));
      await tap(t, find.text('Add shelf'));
      expect(find.text('C-1-2-1'), findsOneWidget);
      await tap(t, key('section-picker'));
      await tap(t, key('pick-section-C-2'));
      expect(find.text('C-2-2-1'), findsOneWidget);
      await t.enterText(key('warehouse-number'), 'c-1');
      await t.pumpAndSettle();
      expect(find.text('C-1-2-3'), findsOneWidget);
      await tap(t, key('location-save'));
      expect(w.locations.warehouseFor(b, 'C-1-2-1'), Locations.main);
      expect(w.shelves, containsAll(['C-1-1-1', 'C-1-2-1', 'C-1-2-3']));
      await tap(t, find.text('Add shelf'));
      await tap(t, key('section-picker'));
      await tap(t, key('pick-section-C-1'));
      expect(find.text('C-1-3-1'), findsOneWidget);
      await t.enterText(key('warehouse-number'), 'O-1');
      await tap(t, key('location-save'));
      expect(find.textContaining('Enter a section'), findsOneWidget);
      await t.enterText(key('warehouse-number'), '1');
      await t.enterText(key('location-name'), '1');
      await tap(t, key('location-save'));
      expect(
        find.text('Shelf code already used in this branch'),
        findsOneWidget,
      );
      await t.enterText(key('location-name'), 'C-1');
      await tap(t, key('location-save'));
      expect(find.text('C-1-3-1'), findsOneWidget);
      await tap(t, key('location-save'));
      expect(w.shelves, contains('C-1-3-3'));
    },
  );
  testWidgets('Silver, dark, attention and forecast on desktop and phone', (
    t,
  ) async {
    final w = Workspace(StockBook.demo());
    await show(t, w);
    await tap(t, key('theme-toggle'));
    expect(
      Theme.of(t.element(key('theme-toggle'))).brightness,
      Brightness.dark,
    );
    await tap(t, key('attention-missing'));
    expect(find.textContaining('matching product'), findsWidgets);
    await tap(t, find.text('Stock forecast'));
    await tap(t, key('compare-branches'));
    expect(find.text('Centech'), findsOneWidget);
    await tap(t, key('forecast-filter-1'));
    for (final width in [320.0, 390.0, 930.0, 1280.0]) {
      w.mn = width != 390;
      w.commit();
      t.view.physicalSize = Size(width, 820);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    }
    await tap(t, key('theme-toggle'));
    expect(w.dark, isFalse);
  });
  for (final admin in [false, true]) {
    testWidgets('Server forecast and authorized comparison · admin=$admin', (
      t,
    ) async {
      final queries = <String>[];
      final methods = <String>{};
      final w =
          Workspace(
            StockBook.empty(),
            apiClient: MockClient((req) async {
              methods.add(req.method);
              final path = req.url.path;
              queries.add('$path-${req.url.queryParameters["branch_id"]}');
              if (path.endsWith('/order/list')) {
                return success([
                  {
                    ...header('sale', 'DELIVERED'),
                    'invoice_date': DateTime.now()
                        .subtract(const Duration(days: 2))
                        .toIso8601String(),
                  },
                ]);
              }
              if (path.endsWith('/order/item/list')) {
                return success([row('sale')]);
              }
              return fixture(req);
            }),
          )..enter(
            account: LoginSession(
              token: 'mock',
              accountId: 'test',
              displayName: 'Example',
              access: admin ? {'roleCode': 'SUPER_ADMIN'} : {},
            ),
          );
      await show(t, w);
      expect(w.remote, isNotNull, reason: '${w.onlineError} $queries');
      expect(w.branchId, '12', reason: queries.toString());
      expect(queries.where((q) => q.contains('/order/item/list')), isEmpty);
      expect(key('compare-branches'), admin ? findsOneWidget : findsNothing);
      if (admin) {
        await tap(t, key('compare-branches'));
        expect(
          queries.any((q) => q.endsWith('/order/get-available-stocks-38')),
          isTrue,
        );
        expect(w.branchId, '12');
        w.recordCountCheck('55', needed: true);
        await t.pumpAndSettle();
        expect(key('attention-sync-55'), findsOneWidget);
      }
      await tap(t, find.text('Stock forecast'));
      expect(
        queries.any((q) => q.endsWith('/order/item/list-12')),
        isTrue,
        reason: queries.toString(),
      );
      expect(find.text('Order · 26'), findsOneWidget);
      for (final issue in [null, 'duplicate']) {
        w.arrivals.add({
          'id': 'in-${issue ?? "valid"}',
          'branch': w.branch.name,
          'version': 1,
          'supplier': 'Test',
          'issue': ?issue,
          'rows': [
            {'variant': w.items.first.spec.id, 'qty': 4},
          ],
        });
      }
      w.commit();
      await t.pumpAndSettle();
      expect(find.text('Order · 22'), findsOneWidget);
      expect(find.textContaining('1 unconfirmed or unmatched'), findsOneWidget);
      expect(
        queries.where((q) => q.endsWith('/order/item/list-12')),
        hasLength(1),
      );
      expect(methods, {'GET'});
      if (admin) {
        w.chooseBranch(Branch.centech);
        await t.pumpAndSettle();
        expect(w.syncChecks, isEmpty);
        w.chooseBranch(Branch.oyudent);
        await t.pumpAndSettle();
        expect(w.syncChecks, contains('55'));
      }
    });
  }
}
