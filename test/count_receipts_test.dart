import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

import 'connected_home_test.dart' show fixture, success, user;

Finder _key(String key) => find.byKey(ValueKey(key));

Future<void> _tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
}

Future<Workspace> _open(WidgetTester t, {bool mismatch = false}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1360, 960);
  addTearDown(t.view.resetPhysicalSize);
  addTearDown(t.view.resetDevicePixelRatio);
  final writes = <String>[];
  addTearDown(() => expect(writes, isEmpty));
  final client = MockClient((req) async {
    if (req.method != 'GET') writes.add(req.url.path);
    final site = req.url.queryParameters['branch_id'];
    final path = req.url.path;
    if (path.endsWith('/order/get-available-stocks')) {
      return success([
        {
          'in_invoice_id': 'R1',
          'stock_id': 101,
          'variant_id': 5002,
          'product_id': 702,
          'warehouse_id': 2,
          'branch_id': site,
          'quantity': 4,
          'batch_number': 'LOT-101',
          'unit_cost': 250,
        },
      ]);
    }
    if (path.endsWith('/in-invoice/list')) {
      return success([
        {
          'id': 'R1',
          'invoice_number': 'IN-1',
          'in_invoice_date': '2026-03-03',
          'branch_id': site,
        },
      ]);
    }
    if (path.endsWith('/in-invoice/stock-detail/list')) {
      if (req.url.queryParameters['in_invoice_id'] == null) return success([]);
      expectSync(site, '12');
      expectSync(req.url.queryParameters['in_invoice_id'], 'R1');
      return success([
        for (int n = 75; n <= 101; n++)
          {
            'in_invoice_id': 'R1',
            'id': mismatch && n == 101 ? 102 : n,
            'product_id': 702,
            'variant_id': 5002,
            'warehouse_id': 2,
            'branch_id': site,
            'product_name': 'Medical',
            'quantity': 4,
            'first_quantity': 8,
            'unit_cost': 250,
            'net_unit_price': 500,
            'gross_unit_price': 550,
            'batch_number': 'LOT-$n',
            'expiration_date': '2030-10-20',
          },
      ]);
    }
    return fixture(req);
  });
  addTearDown(client.close);
  final w = Workspace(StockBook.empty(), apiClient: client)
    ..enter(account: user('counter'));
  await t.pumpWidget(WarehouseApp(model: w));
  await t.pumpAndSettle();
  expect(w.onlineError, isEmpty);
  await _tap(t, find.text('Stock count'));
  return w;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      fonts.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await fonts.load();
  });

  testWidgets('Open the exact original receipt line even past page one', (
    t,
  ) async {
    final w = await _open(t);
    final item = w.items.single;
    await _tap(t, _key('count-edit-receipt-${item.id}'));
    String value(String name) =>
        t.widget<TextFormField>(_key('edit-receipt-$name-26')).initialValue!;
    expect(value('lot'), 'LOT-101');
    expect(value('quantity'), '8');
    expect(_key('edit-receipt-cost-26'), findsNothing);
    expect(find.textContaining('Unit cost'), findsNothing);
    expect(value('net'), '500');
    expect(value('gross'), '550');
    expect(value('expiry'), '2030-10-20');
    expect(find.textContaining('editing the original receipt'), findsOneWidget);
    expect(w.counts.draft(w.branch), isEmpty);
    expect(item.qty, 4);
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'A matching lot label cannot substitute for a different stock ID',
    (t) async {
      final w = await _open(t, mismatch: true);
      await _tap(t, _key('count-edit-receipt-${w.items.single.id}'));
      expect(_key('save-edited-receipt'), findsNothing);
      expect(find.text('Receipt unavailable'), findsOneWidget);
      expect(
        find.textContaining('Could not verify an editable receipt'),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Receiving a lot opens a separate preselected invoice without posting',
    (t) async {
      final w = await _open(t);
      final item = w.items.single;
      await _tap(t, _key('count-receive-${item.spec.id}'));
      expect(_key('post-invoice'), findsOneWidget);
      expect(_key('receipt-cost-0'), findsNothing);
      expect(_key('receipt-gross-0'), findsNothing);
      expect(find.textContaining('Cost excl. VAT'), findsNothing);
      expect(find.textContaining('Cost incl. VAT'), findsNothing);
      for (final title in [
        'Lot number',
        'Expiry',
        'Sale excl. VAT',
      ]) {
        expect(
          find.byWidgetPredicate(
            (field) =>
                field is TextField && field.decoration?.labelText == title,
          ),
          findsOneWidget,
        );
      }
      expect(w.counts.draft(w.branch), isEmpty);
      expect(item.qty, 4);
      expect(t.takeException(), isNull);
    },
  );
}
