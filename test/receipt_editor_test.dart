import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

Finder key(String name) => find.byKey(ValueKey(name));
Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
}

class Server {
  int detailGets = 0;
  bool missingOriginal = false, failOnce = false, changeOnSave = false;
  final posts = <Map<String, dynamic>>[];
  Future<http.Response> call(http.Request r) async {
    final path = r.url.path.replaceFirst('/admin/api/v1', '');
    final params = r.url.queryParameters;
    http.Response data(Object value) => http.Response.bytes(
      utf8.encode(jsonEncode({'status': 'success', 'data': value})),
      200,
    );
    if (r.method != 'GET') {
      expectSync(path, '/in-invoice/');
      expectSync(r.method, 'POST');
      posts.add(jsonDecode(utf8.decode(r.bodyBytes)));
      return data({'id': 'R-10'});
    }
    switch (path) {
      case '/branch/ref':
        return data([
          {'id': '0012', 'name': 'Oyudent'},
        ]);
      case '/in-invoice/list':
        return data([
          {
            'id': 'R-10',
            'branch_id': '0012',
            'invoice_number': posts.isEmpty
                ? 'INV-10'
                : posts.single['invoice_number'],
            'in_invoice_date': '2026-12-21',
            'manufacturer_name': 'Acme',
          },
        ]);
      case '/in-invoice/stock-detail/list':
        if (params['in_invoice_id'] == null) return data([]);
        expectSync(params['in_invoice_id'], 'R-10');
        expectSync(params['branch_id'], '0012');
        if (++detailGets == 1 && failOnce) return http.Response('', 503);
        return data([
          for (int n = 0; n < 2; n++)
            {
              'id': 'stock-$n',
              'in_invoice_id': 'R-10',
              'branch_id': '0012',
              'product_name': n == 0 ? 'Glass tray' : 'Porcelain',
              'variant_name': n == 0 ? 'Green 12' : 'A2 50 g',
              'product_id': 'P$n',
              'variant_id': 'V$n',
              'warehouse_id': 'W1',
              'batch_number': 'LOT-$n',
              'unit_cost': 1200.5,
              'net_unit_price': 2000,
              'gross_unit_price': 2200,
              'expiration_date': '2028-04-03 00:00',
              'include_in_stock_report': n == 0,
              'quantity': 1,
              if (!missingOriginal)
                'first_quantity': changeOnSave && detailGets > 1 ? 9 : 4,
            },
        ]);
      default:
        return data([]);
    }
  }

  Future<Workspace> open(WidgetTester t, {double width = 1280}) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 870);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final w = Workspace(StockBook.empty(), apiClient: MockClient(call));
    w.enter(
      account: LoginSession(
        token: 'test-session',
        displayName: 'Reader',
        accountId: 'local',
      ),
    );
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    expect(w.onlineError, isEmpty);
    expect(w.invoiceError, isEmpty);
    await tap(t, find.text('Receipts'));
    final doc = w.invoices.incoming(w.branch).single;
    expect(detailGets, 0);
    await tap(t, key('invoice-${doc.id}'));
    return w;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final f = FontLoader('Warehouse');
    for (final name in ['Regular', 'Medium', 'Bold', 'Black']) {
      f.addFont(rootBundle.load('assets/fonts/Roboto-$name.ttf'));
    }
    await f.load();
  });
  testWidgets(
    'Open loads all receipt lines, searches details and updates existing IDs once',
    (t) async {
      final api = Server();
      final w = await api.open(t);
      expect(find.text('Glass tray'), findsWidgets);
      expect(find.text('A2 50 g'), findsOneWidget);
      expect(find.textContaining('1,200.5 MNT'), findsNothing);
      expect(find.textContaining('9,604 MNT'), findsNothing);
      expect(find.textContaining('Sale excl. VAT  2,000 MNT'), findsWidgets);
      expect(find.textContaining('Sale incl. VAT  2,200 MNT'), findsWidgets);
      final search = key('search-invoice-products');
      await t.enterText(search, 'LOT-1');
      await t.pumpAndSettle();
      expect(key('invoice-line-0'), findsNothing);
      expect(key('invoice-line-1'), findsOneWidget);
      await tap(t, key('edit-receipt'));
      expect(key('edit-receipt-cost-0'), findsNothing);
      expect(key('edit-receipt-cost-1'), findsNothing);
      final first = key('edit-receipt-quantity-0');
      expect(t.widget<TextFormField>(first).initialValue, '4');
      await t.enterText(first, '6');
      await t.enterText(key('edit-receipt-number'), 'NEW-12');
      await t.enterText(key('edit-receipt-lot-0'), 'REVISED-LOT');
      await t.enterText(key('edit-receipt-expiry-0'), '2029-06-20');
      await t.enterText(key('edit-receipt-net-0'), '3000');
      await t.enterText(key('edit-receipt-gross-0'), '3300');
      await tap(t, key('save-edited-receipt'));
      expect(api.posts, isEmpty);
      await tap(t, key('confirm-edit-receipt'));
      expect(api.detailGets, 2);
      final post = api.posts.single;
      expect(post['id'], 'R-10');
      expect(post['branchId'], '0012');
      expect(post['invoice_number'], 'NEW-12');
      expect(post['in_invoice_date'], '2026-12-21');
      expect(post['list'], hasLength(2));
      final a = post['list'][0];
      expect(a['product_variant_id'], 'V0');
      expect(a['product_id'], 'P0');
      expect(a['unit_cost'], 1200.5);
      expect(a['expiration_date'], '2029-06-20 00:00');
      expect(a['net_unit_price'], 3000);
      expect(a['gross_unit_price'], 3300);
      expect(post['list'][1]['expiration_date'], '2028-04-03 00:00');
      expect(post['list'][1]['net_unit_price'], 2000);
      expect(a['lines'].single, {
        'stock_id': 'stock-0',
        'warehouse_id': 'W1',
        'quantity': 6,
        'batch_number': 'REVISED-LOT',
        'include_in_stock_report': true,
      });
      expect(post['list'][1]['lines'].single['quantity'], 4);
      expect(w.invoices.incoming(w.branch).single.number, 'NEW-12');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Restoring a receipt ignores obsolete cost edits and keeps selling prices',
    (t) async {
      final api = Server();
      final w = await api.open(t, width: 360);
      await tap(t, key('edit-receipt'));
      await t.enterText(key('edit-receipt-net-0'), '2500');
      await t.enterText(key('edit-receipt-gross-0'), '2750');
      await tap(t, find.byTooltip('Close').last);
      final fields = w.drafts.values.single['fields'] as Map;
      fields['cost-0'] = '123';
      fields['cost-1'] = '999';
      final doc = w.invoices.incoming(w.branch).single;
      await tap(t, key('invoice-${doc.id}'));
      await tap(t, key('edit-receipt'));
      expect(key('edit-receipt-cost-0'), findsNothing);
      expect(w.drafts.values.single['fields'], {
        'net-0': '2500',
        'gross-0': '2750',
      });
      await tap(t, key('save-edited-receipt'));
      await tap(t, key('confirm-edit-receipt'));
      final rows = api.posts.single['list'] as List;
      expect(rows.map((r) => r['unit_cost']), [1200.5, 1200.5]);
      expect(rows.first['net_unit_price'], 2500);
      expect(rows.first['gross_unit_price'], 2750);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Retry a failed load and block an edit without the original quantity',
    (t) async {
      final api = Server()
        ..failOnce = true
        ..missingOriginal = true;
      await api.open(t, width: 360);
      expect(key('edit-receipt'), findsNothing);
      await tap(t, key('retry-invoice-details'));
      expect(key('invoice-line-0'), findsOneWidget);
      expect(key('edit-receipt'), findsNothing);
      expect(api.posts, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A changed detail record blocks submission, including subsequent taps',
    (t) async {
      final api = Server()..changeOnSave = true;
      await api.open(t);
      await tap(t, key('edit-receipt'));
      await t.enterText(key('edit-receipt-quantity-0'), '2');
      await tap(t, key('save-edited-receipt'));
      await tap(t, key('confirm-edit-receipt'));
      expect(find.textContaining('invoice changed'), findsOneWidget);
      expect(
        t.widget<FilledButton>(key('save-edited-receipt')).onPressed,
        isNull,
      );
      expect(api.posts, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Close preserves a local edit draft. Invalid dates do not reach the API.',
    (t) async {
      final api = Server();
      final w = await api.open(t, width: 360);
      await tap(t, key('edit-receipt'));
      await t.enterText(key('edit-receipt-date'), '2026-02-30');
      await tap(t, key('save-edited-receipt'));
      expect(find.textContaining('valid date'), findsOneWidget);
      await tap(t, find.byTooltip('Close').last);
      expect(w.drafts.values.single['fields']['date'], '2026-02-30');
      final doc = w.invoices.incoming(w.branch).single;
      await tap(t, key('invoice-${doc.id}'));
      await tap(t, key('edit-receipt'));
      expect(
        t.widget<TextFormField>(key('edit-receipt-date')).initialValue,
        '2026-02-30',
      );
      await tap(t, key('discard-receipt-edits'));
      expect(w.drafts, isEmpty);
      expect(api.posts, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
