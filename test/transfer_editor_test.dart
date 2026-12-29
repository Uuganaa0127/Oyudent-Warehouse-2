import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_api.dart';

Finder key(String id) => find.byKey(ValueKey(id));
Future<void> tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder.first);
  await t.pumpAndSettle();
  await t.tap(finder.first);
  await t.pumpAndSettle();
}

class TransferServer {
  String status = 'ORDER_STATUS_RETURNED';
  bool alsoShipping = false;
  bool stale = false;
  int reads = 0;
  final posts = <Map<String, dynamic>>[];
  Map<String, dynamic> get order => {
    'id': 'order-42',
    'branch_id': 'b1',
    'company_id': 'c2',
    'company_name': 'Centech',
    'invoice_number': 'TR-42',
    'invoice_date': '2026-12-17 10:00',
    'status_code': status,
    'tax': 200,
    'is_vat': true,
    'total_gross': 2200,
    'items': [
      {
        'product_id': 'p1',
        'variant_id': 'v1',
        'warehouse_id': 'w1',
        'in_invoice_id': 'in1',
        'quantity': 2,
        'unit_price': 1100,
        'tax': 200,
        'product_name': 'Zirconia',
        'note': 'Lot A',
      },
    ],
  };
  Future<http.Response> reply(http.Request r) async {
    final path = r.url.path.replaceFirst('/admin/api/v1', '');
    final branch = r.url.queryParameters['branch_id'];
    http.Response ok(Object value) => http.Response.bytes(
      utf8.encode(jsonEncode({'status': 'success', 'data': value})),
      200,
    );
    if (r.method != 'GET') {
      expectSync(r.method, 'POST');
      expectSync(path, '/order/');
      posts.add(jsonDecode(utf8.decode(r.bodyBytes)));
      return ok('order-42');
    }
    switch (path) {
      case '/branch/ref':
        return ok([
          {'id': 'b1', 'name': 'Oyudent'},
          {'id': 'b2', 'name': 'Centech'},
        ]);
      case '/order/list':
        return ok([
          if (branch == 'b1') ...[
            order,
            if (alsoShipping)
              {
                ...order,
                'id': 'order-43',
                'invoice_number': 'TR-43',
                'status_code': 'ORDER_STATUS_SHIPPING',
              },
          ],
        ]);
      case '/order/detail/order-42':
        expectSync(branch, 'b1');
        reads++;
        return ok({...order, if (stale && reads > 1) 'note': 'Changed by POS'});
      case '/in-invoice/list':
        return ok([
          if (branch == 'b1')
            {
              'id': 'inv-1',
              'branch_id': 'b1',
              'invoice_number': 'NEGStock-20',
              'in_invoice_date': '2026-11-29',
              'manufacturer_name': 'Hidden brand',
              'items': [
                {
                  'product_name': 'Material',
                  'first_quantity': 1,
                  'unit_cost': 10,
                  'manufacturer_name': 'Hidden brand',
                },
              ],
            },
        ]);
      default:
        return ok([]);
    }
  }

  Future<Workspace> start(WidgetTester t, {double width = 1280}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 950);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final w = Workspace(StockBook.empty(), apiClient: MockClient(reply));
    w.enter(
      account: LoginSession(
        token: 'test',
        displayName: 'Test',
        accountId: 'test',
      ),
    );
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    expect(w.onlineError, isEmpty);
    expect(w.invoiceError, isEmpty);
    return w;
  }

  Future<void> open(WidgetTester t) async {
    final w = await start(t);
    await tap(t, find.text('Transfers'));
    await tap(t, key('invoice-${w.invoices.transfers(w.branch).single.id}'));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final f = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      f.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await f.load();
  });

  test('Returned transfer confirms only the original POS order ID', () async {
    late Map<String, dynamic> response;
    var writes = 0;
    final client = MockClient((req) async {
      expect(req.method, 'POST');
      expect(req.url.path, endsWith('/order/'));
      writes++;
      return http.Response(jsonEncode({'status': 'success', ...response}), 200);
    });
    addTearDown(client.close);
    final api = WarehouseApi('fixture', client: client);
    const id = 'order-42';
    Future<void> edit() => api.updateReturnedTransfer('b1', id, {
      'id': id,
      'branchId': 'b1',
      'companyId': 'c2',
      'items': TransferServer().order['items'],
    });
    for (final reply in [
      {'data': id},
      {
        'data': {'id': id},
      },
      {
        'data': {'order_id': id},
      },
      {'id': id},
    ]) {
      response = reply;
      await edit();
    }
    final unconfirmed = throwsA(
      isA<WarehouseApiException>().having(
        (e) => e.uncertain,
        'uncertain',
        true,
      ),
    );
    for (final reply in [
      {'data': 'other'},
      {
        'data': {'id': 'other'},
      },
      {
        'data': {'order_id': 'other'},
      },
      {'data': id, 'id': 'other'},
      {'data': null},
    ]) {
      response = reply;
      await expectLater(edit(), unconfirmed);
    }
    expect(writes, 9, reason: 'Never retry an unconfirmed edit');
  });

  testWidgets('Receipt previews show the invoice and date without the brand', (
    t,
  ) async {
    final server = TransferServer();
    await server.start(t);
    expect(find.text('NEGStock-20'), findsOneWidget);
    expect(find.text('2026-11-29'), findsOneWidget);
    expect(find.textContaining('Hidden brand'), findsNothing);
    await tap(t, find.text('Receipts'));
    expect(find.text('NEGStock-20'), findsOneWidget);
    expect(find.text('2026-11-29'), findsOneWidget);
    expect(find.text('Hidden brand'), findsNothing);
  });

  for (final stale in [false, true]) {
    testWidgets(
      'Returned transfer rechecks the POS order before saving, stale=$stale',
      (t) async {
        final server = TransferServer()..stale = stale;
        await server.open(t);
        expect(server.reads, 1);
        await tap(t, key('edit-transfer'));
        expect(key('edit-receipt-lot-0'), findsNothing);
        await t.enterText(key('edit-receipt-quantity-0'), '3');
        await t.enterText(key('edit-receipt-cost-0'), '2200');
        await t.enterText(key('edit-receipt-number'), 'TR-43');
        await t.enterText(key('edit-receipt-date'), '2026-12-18');
        await tap(t, key('save-edited-receipt'));
        expect(server.posts, isEmpty);
        await tap(t, key('confirm-edit-receipt'));
        expect(server.reads, 2);
        if (stale) {
          expect(server.posts, isEmpty);
          expect(find.textContaining('POS order changed'), findsOneWidget);
          return;
        }
        final p = server.posts.single;
        expect(p['id'], 'order-42');
        expect(p['branchId'], 'b1');
        expect(p['companyId'], 'c2');
        expect(p['invoiceNumber'], 'TR-43');
        expect(p['invoiceDate'], '2026-12-18 10:00');
        expect(p['total'], 6600);
        expect(p['tax'], 600);
        final line = p['items'].single;
        expect(line['quantity'], 3);
        expect(line['grossUnitPrice'], 2200);
        expect(line['netUnitPrice'], 2000);
        expect(line['note'], 'Lot A');
        expect(line['inInvoiceId'], 'in1');
      },
    );
  }
  testWidgets('Delivered transfers are read-only', (t) async {
    final server = TransferServer()..status = 'ORDER_STATUS_DELIVERED';
    await server.open(t);
    expect(key('edit-transfer'), findsNothing);
    expect(find.textContaining('POS allows edits'), findsOneWidget);
    expect(server.posts, isEmpty);
  });

  testWidgets(
    'Only pending transfers enter the dispatch filter, with no stock writes',
    (t) async {
      final server = TransferServer()
        ..status = 'ORDER_STATUS_PENDING'
        ..alsoShipping = true;
      final w = await server.start(t);
      await tap(t, find.text('Transfers'));
      final docs = w.invoices.transfers(w.branch);
      final waiting = docs.singleWhere((doc) => doc.status == 'PENDING');
      final shipped = docs.singleWhere((doc) => doc.status == 'SHIPPING');
      expect(find.text('1 pending dispatch'), findsOneWidget);
      expect(find.text('Pending dispatch'), findsOneWidget);
      expect(find.text('In transit'), findsOneWidget);
      await tap(t, key('transfer-filter-pending'));
      expect(key('invoice-${shipped.id}'), findsNothing);
      expect(key('invoice-${waiting.id}'), findsOneWidget);
      await tap(t, key('transfer-filter-pending'));
      await tap(t, key('invoice-${shipped.id}'));
      expect(key('transfer-status-shipping'), findsOneWidget);
      expect(find.textContaining('automatic TR- invoice'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap(t, key('invoice-${waiting.id}'));
      expect(key('transfer-status-pending'), findsOneWidget);
      expect(
        find.textContaining('Dispatch it once from Warehouse, POS or Admin'),
        findsOneWidget,
      );
      expect(key('edit-transfer'), findsNothing);
      expect(server.posts, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Mongolian pending guidance is visible on a phone', (t) async {
    final server = TransferServer()..status = 'ORDER_STATUS_PENDING';
    final w = await server.start(t);
    await tap(t, find.text('Transfers'));
    w.mn = true;
    w.changedView();
    t.view.physicalSize = const Size(360, 950);
    await t.pumpAndSettle();
    expect(find.text('Илгээхийг хүлээж буй'), findsOneWidget);
    await tap(t, key('invoice-${w.invoices.transfers(w.branch).single.id}'));
    expect(key('transfer-status-pending'), findsOneWidget);
    expect(find.textContaining('Захиалга хадгалагдсан'), findsOneWidget);
    expect(server.posts, isEmpty);
    expect(t.takeException(), isNull);
  });

  for (final (code, stage, detail) in [
    ('', 'unavailable', 'no order status'),
    ('ORDER_STATUS_HELD', 'other', 'HELD'),
  ]) {
    testWidgets('A $stage status does not imply stock movement', (t) async {
      final server = TransferServer()..status = code;
      await server.open(t);
      expect(key('transfer-status-$stage'), findsOneWidget);
      expect(find.textContaining(detail), findsOneWidget);
      expect(key('transfer-filter-pending'), findsNothing);
      expect(key('edit-transfer'), findsNothing);
      expect(server.posts, isEmpty);
    });
  }
}
