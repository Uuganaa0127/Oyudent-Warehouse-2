import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

import 'connected_home_test.dart' show fixture, success, user;

http.Response _reply(http.Request request) {
  final branch = request.url.queryParameters['branch_id'];
  final path = request.url.path;
  if (path.endsWith('/in-invoice/list')) {
    return success([
      {
        'id': 'regular',
        'branch_id': branch,
        'invoice_number': 'INV-NEG-STOCK-$branch',
        'invoice_date': '2026-12-12',
      },
      {
        'id': 'opening',
        'branch_id': branch,
        'invoice_number': '  neG-STOCK-$branch  ',
        'invoice_date': '0001-01-01',
        'created_at': '2026-12-24T12:00:00Z',
        'product_line_count': 1,
      },
    ]);
  }
  if (path.endsWith('/in-invoice/stock-detail/list')) {
    final requested = request.url.queryParameters['in_invoice_id'];
    return success([
      for (final id in ['regular', 'opening'])
        if (requested == null || requested == id)
          {
            'branch_id': branch,
            'in_invoice_id': id,
            'id': 'stock-$id',
            'warehouse_id': 2,
            'product_id': 702,
            'variant_id': 5002,
            'product_name': 'Composite $branch',
            'first_quantity': id == 'opening' ? '0' : '5',
            'quantity': id == 'opening' ? (branch == '12' ? '-3' : '0') : '4',
            'unit_cost': 1000,
            'batch_number': 'Lot-$id',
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
  });
  test('Only prefixed incoming records belong to negative stock', () {
    WarehouseInvoice sample(String number, {bool transfer = false}) =>
        WarehouseInvoice(
          id: 'x',
          number: number,
          lines: const [],
          supplier: '',
          time: DateTime(2026),
          to: Branch.oyudent,
          from: transfer ? Branch.centech : null,
        );
    expect(sample('  nEg-Stock-abcd ').isNegativeStock, isTrue);
    expect(sample('INV-NEG-STOCK-1').isNegativeStock, isFalse);
    expect(sample('NEG-STOCK').isNegativeStock, isFalse);
    expect(sample('NEG-STOCK-1', transfer: true).isNegativeStock, isFalse);
  });

  for (final width in [370.0, 1280.0]) {
    testWidgets(
      'Receipts isolate internal balances, details and branches at $width',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width, 900);
        addTearDown(t.view.reset);
        final requests = <http.Request>[];
        final w = Workspace(
          StockBook.empty(),
          apiClient: MockClient((r) async {
            requests.add(r);
            return _reply(r);
          }),
        )..enter(account: user('neg'));
        await t.pumpWidget(WarehouseApp(model: w));
        await t.pumpAndSettle();
        Finder key(String value) => find.byKey(ValueKey(value));
        Future<void> tap(Finder f) async {
          await t.ensureVisible(f.first);
          await t.pumpAndSettle();
          await t.tap(f.first);
          await t.pumpAndSettle();
        }

        final source = w.invoices.incoming(Branch.oyudent);
        final opening = source.singleWhere((doc) => doc.isNegativeStock);
        expect(opening.quantity, 0);
        expect(opening.stockBalance, -3);
        expect(opening.missingDate, isFalse);
        expect(opening.canEditReceipt, isFalse);
        expect(source.singleWhere((doc) => !doc.isNegativeStock).quantity, 5);
        expect(find.text('neG-STOCK-12'), findsNothing);
        await tap(find.text('Receipts'));
        expect(find.text('INV-NEG-STOCK-12'), findsOneWidget);
        expect(find.text('neG-STOCK-12'), findsNothing);
        await t.enterText(key('invoice-search'), 'regular');
        await t.pumpAndSettle();
        final reads = requests.length;
        await tap(key('receipts-negative'));
        expect(requests, hasLength(reads));
        expect(find.text('INV-NEG-STOCK-12'), findsNothing);
        expect(find.text('neG-STOCK-12'), findsOneWidget);
        expect(find.text('Balance -3'), findsOneWidget);
        expect(find.text('New receipt'), findsNothing);
        await tap(find.text('neG-STOCK-12'));
        expect(key('invoice-line-0'), findsOneWidget);
        expect(key('retry-invoice-details'), findsNothing);
        expect(key('edit-receipt'), findsNothing);
        expect(find.textContaining('Balance  -3'), findsOneWidget);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(w.items.single.qty, 4);
        w.chooseBranch(Branch.centech);
        await t.pumpAndSettle();
        expect(find.text('neG-STOCK-12'), findsNothing);
        await tap(key('receipts-negative'));
        expect(find.text('neG-STOCK-38'), findsOneWidget);
        expect(find.text('Balance 0'), findsOneWidget);
        await tap(key('receipts-normal'));
        expect(find.text('INV-NEG-STOCK-38'), findsOneWidget);
        expect(find.text('neG-STOCK-38'), findsNothing);
        expect(requests.map((r) => r.method), everyElement('GET'));
      },
    );
  }
}
