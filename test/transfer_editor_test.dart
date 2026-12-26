import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

Finder key(String id) => find.byKey(ValueKey(id));
Future<void> tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder.first);
  await t.pumpAndSettle();
  await t.tap(finder.first);
  await t.pumpAndSettle();
}

class TransferServer {
  String status = 'ORDER_STATUS_RETURNED';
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
      return ok({'id': 'order-42'});
    }
    switch (path) {
      case '/branch/ref':
        return ok([
          {'id': 'b1', 'name': 'Oyudent'},
          {'id': 'b2', 'name': 'Centech'},
        ]);
      case '/order/list':
        return ok([if (branch == 'b1') order]);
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
}
