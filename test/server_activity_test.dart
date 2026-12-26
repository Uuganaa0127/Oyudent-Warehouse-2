import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

import 'connected_home_test.dart' show fixture, success, user;
import 'transfer_editor_test.dart' show TransferServer;

http.Response _activity(http.Request request) {
  final path = request.url.path;
  final branch = request.url.queryParameters['branch_id'];
  if (path.endsWith('/warehouse/locations')) {
    final data = jsonDecode(fixture(request).body)['data'];
    data['rows'].single['branch_id'] = branch;
    data['history'] = [
      // The old lot has no stock left. Its move still belongs in history.
      {
        'movement_id': 'move-12',
        'branch_id': '12',
        'warehouse_id': 2,
        'stock_id': 999,
        'created_at': '2026-12-22T10:15:00Z',
        'kind': 'move',
        'product': 'Blue composite',
        'barcode': 'BLUE123',
        'sku': 'BLUE-REF',
        'batch_number': 'EXHAUSTED-09',
        'source': 'O-3-1',
        'destination': 'O-4-2',
        'quantity': '3.500',
      },
      for (final id in ['12', '38'])
        {
          'movement_id': 'count-$id',
          'branch_id': id,
          'warehouse_id': 2,
          'stock_id': 101,
          'created_at': '2026-12-23T10:15:00Z',
          'kind': 'count',
          'product': 'Medical $id',
          'batch_number': 'B-$id',
          'expected': 6,
          'quantity': 4,
        },
    ];
    return success(data);
  }
  if (branch == '12' && path.endsWith('/in-invoice/list')) {
    return success([
      {
        'branch_id': '12',
        'id': 'r-12',
        'invoice_number': 'IN-227',
        'in_invoice_date': '2026-12-20',
      },
    ]);
  }
  if (branch == '12' && path.endsWith('/in-invoice/stock-detail/list')) {
    if (request.url.queryParameters['in_invoice_id'] == null) {
      return success([]);
    }
    return success([
      {
        'branch_id': '12',
        'in_invoice_id': 'r-12',
        'stock_id': 101,
        'warehouse_id': 2,
        'product_id': 702,
        'product_variant_id': 5002,
        'first_quantity': 6,
        'quantity': 4,
        'unit_cost': 1000,
        'batch_number': 'B-12',
      },
    ]);
  }
  return fixture(request);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      font.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await font.load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });

  Finder key(String id) => find.byKey(ValueKey(id));
  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  Future<Workspace> open(WidgetTester t, {double width = 1360}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 970);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final w = Workspace(
      StockBook.demo(),
      apiClient: MockClient((r) async {
        expectSync(r.method, 'GET');
        return _activity(r);
      }),
    )..enter(account: user('activity'));
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    expect(w.onlineError, isEmpty);
    if (width < 930) await tap(t, find.byTooltip('Menu'));
    await tap(t, find.text('Activity'));
    return w;
  }

  testWidgets('Activity searches depleted lots and isolates each branch', (
    t,
  ) async {
    final w = await open(t);
    final move = key('activity-movement-move-12');
    final count = key('activity-movement-count-12');
    final other = key('activity-movement-count-38');
    expect(move, findsOneWidget);
    expect(count, findsOneWidget);
    expect(other, findsNothing);
    expect(find.textContaining('Blue composite'), findsOneWidget);
    await t.enterText(key('activity-search'), 'blue123');
    await t.pumpAndSettle();
    expect(move, findsOneWidget);
    expect(count, findsNothing);
    await t.enterText(key('activity-search'), '');
    await t.pumpAndSettle();
    await tap(t, key('activity-filter-move'));
    expect(count, findsNothing);
    await tap(t, move);
    expect(find.text('From shelf'), findsOneWidget);
    expect(find.text('To shelf'), findsOneWidget);
    expect(find.text('3.5'), findsWidgets);
    expect(find.textContaining('O-3-1'), findsWidgets);
    expect(find.textContaining('O-4-2'), findsWidgets);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(t, key('activity-filter-count'));
    expect(move, findsNothing);
    await tap(t, count);
    expect(find.text('Expected'), findsOneWidget);
    expect(find.text('Counted'), findsWidgets);
    expect(find.text('6'), findsWidgets);
    expect(find.text('4'), findsWidgets);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(w.items.single.qty, 4);
    await tap(t, key('activity-filter-all'));
    await tap(t, find.byTooltip('Switch branch'));
    await tap(t, find.text('Centech').last);
    expect(other, findsOneWidget);
    expect(move, findsNothing);
    expect(count, findsNothing);
    expect(find.textContaining('IN-227'), findsNothing);
  });

  testWidgets('Phone Activity opens a receipt and loads the original lines', (
    t,
  ) async {
    final w = await open(t, width: 390);
    final receipt = w.invoices.incoming(w.branch).single;
    await tap(t, key('activity-filter-receipt'));
    expect(key('activity-movement-count-12'), findsNothing);
    expect(find.textContaining('IN-227'), findsWidgets);
    await tap(t, key('activity-document-${receipt.id}'));
    expect(key('invoice-line-0'), findsOneWidget);
    expect(w.invoices.incoming(w.branch).single.quantity, 6);
    expect(w.items.single.qty, 4);
  });

  testWidgets(
    'A missing history source does not hide returned transfer orders',
    (t) async {
      final server = TransferServer();
      final w = await server.start(t);
      final order = w.invoices.transfers(w.branch).single;
      expect(find.text('Documents by date'), findsOneWidget);
      expect(find.text('Stock movement'), findsNothing);
      await tap(t, find.text('Activity'));
      expect(find.textContaining('Shelf history unavailable'), findsOneWidget);
      await tap(t, key('activity-filter-transfer'));
      expect(find.textContaining('TR-42'), findsOneWidget);
      expect(find.textContaining('Returned'), findsWidgets);
      expect(find.textContaining('NEGStock-20'), findsNothing);
      await tap(t, key('activity-document-${order.id}'));
      expect(key('invoice-line-0'), findsOneWidget);
      expect(server.posts, isEmpty);
    },
  );

  testWidgets(
    'Missing dates, unknown operations and duplicated shelf rows stay safe',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1360, 970);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final w = Workspace(
        StockBook.empty(),
        apiClient: MockClient((r) async {
          expectSync(r.method, 'GET');
          if (!r.url.path.endsWith('/warehouse/locations')) return fixture(r);
          final data = jsonDecode(fixture(r).body)['data'];
          data['history'] = [
            for (final kind in ['out', 'other-operation', 'out'])
              {
                'id': kind,
                'stockId': '101',
                'warehouseId': 2,
                'kind': kind,
                'branchId': '12',
                'productName': 'Old lot',
                'quantity': '10.000',
                'createdAt': 'invalid',
              },
          ];
          return success(data);
        }),
      )..enter(account: user('older-server'));
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      await tap(t, find.text('Activity'));
      expect(find.text('Old lot'), findsNWidgets(2));
      expect(find.textContaining('Date unavailable'), findsNWidgets(2));
      expect(find.textContaining('1970'), findsNothing);
      await tap(t, key('activity-filter-out'));
      expect(key('activity-movement-out'), findsOneWidget);
      expect(key('activity-movement-other-operation'), findsNothing);
      expect(find.text('10'), findsOneWidget);
      expect(w.items.single.qty, 4);
    },
  );
}
