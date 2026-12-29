import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' show SelectableText, TextField;
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

import 'connected_home_test.dart' show fixture, success, user;
import 'count_page_test.dart' show enter, key, start, tap;

Finder _choice(Item i) => key('choose-count-lot-${i.id}');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      fonts.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await fonts.load();
  });
  testWidgets(
    'Choose one split shelf, scan another lot and count only that balance',
    (t) async {
      final w = Workspace(StockBook.demo());
      final first = w.items.first;
      final spec = first.spec;
      w.book.setSalePrice(spec, 3700);
      Item add(String shelf, String lot, DateTime? expiry) => w.book.addLot(
        branch: w.branch,
        spec: spec,
        shelf: shelf,
        lot: lot,
        expiry: expiry,
        price: 500,
        minimum: 0,
      );
      final split = add('C-055', first.lot, first.expiry);
      final second = add('C-056', 'L-2031-A', DateTime(2031, 12, 11));
      w.book.apply(itemId: split.id, type: ActionType.receive, quantity: 6);
      w.book.apply(itemId: second.id, type: ActionType.receive, quantity: 9);
      final otherBranch = w.book.items.firstWhere(
        (i) => i.spec == spec && i.branch != w.branch,
      );
      final otherVariant = w.items.firstWhere((i) => i.spec != spec);
      await start(t, w, 1280);
      await tap(t, key('count-choose-${spec.id}'));
      expect(_choice(first), findsOneWidget);
      expect(_choice(split), findsOneWidget);
      expect(_choice(otherBranch), findsNothing);
      expect(_choice(otherVariant), findsNothing);
      expect(
        find.descendant(
          of: _choice(split),
          matching: find.textContaining('C-055'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: _choice(split), matching: find.text('On hand 6')),
        findsOneWidget,
      );
      await tap(t, _choice(split));
      await enter(t, 'amount', '5');
      await tap(t, key('count-switch-lot'));
      await tap(t, key('count-lot-picker-scan'));
      await t.enterText(key('product-scan-input'), 'L-2031-A');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(_choice(split), findsNothing);
      expect(_choice(second), findsOneWidget);
      expect(
        find.descendant(
          of: _choice(second),
          matching: find.text('Expiry 2031-12-11'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: _choice(second),
          matching: find.text('Sale excl. VAT  3,700 MNT'),
        ),
        findsOneWidget,
      );
      await tap(t, _choice(second));
      expect(t.widget<TextField>(key('amount')).controller!.text, isEmpty);
      await tap(t, key('count-switch-lot'));
      await tap(t, _choice(split));
      expect(t.widget<TextField>(key('amount')).controller!.text, '5');
      await tap(t, key('count-switch-lot'));
      await tap(t, _choice(second));
      await enter(t, 'amount', '8');
      await tap(t, key('confirm-operation'));
      final entry = w.counts.draft(w.branch).single;
      expect(entry.itemId, second.id);
      expect(entry.before, 9);
      expect(entry.delta, -1);
      expect(split.qty, 6);
      expect(second.qty, 9);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'Narrow picker searches across pages, then rejects a stale branch selection',
    (t) async {
      final w = Workspace(StockBook.demo())..mn = true;
      final spec = w.items.first.spec;
      for (var n = 1; n <= 30; n++) {
        w.book.addLot(
          branch: w.branch,
          spec: spec,
          shelf: 'T-1-1',
          lot: 'SAMPLE-$n',
          expiry: DateTime(2030, 1, n),
          price: 850,
          minimum: 0,
        );
      }
      final selected = w.items.firstWhere((i) => i.lot == 'SAMPLE-11');
      await start(t, w, 320);
      await tap(t, key('count-choose-${spec.id}'));
      await tap(t, key('page-count-lot-picker-next'));
      await enter(t, 'count-lot-search', '2030-01-11');
      expect(_choice(selected), findsOneWidget);
      expect(key('page-count-lot-picker-next'), findsNothing);
      w.branchIds[w.branch] = 'changed';
      await tap(t, _choice(selected));
      expect(key('amount'), findsNothing);
      expect(w.counts.draft(w.branch), isEmpty);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'A scan matching both the variant barcode and a single received lot opens that lot',
    (t) async {
      final w = Workspace(StockBook.demo());
      final spec = w.items.first.spec;
      final printed = w.book.addLot(
        branch: w.branch,
        spec: spec,
        shelf: 'C-020',
        lot: spec.barcode,
        expiry: null,
        price: 740,
        minimum: 0,
      );
      w.book.apply(itemId: printed.id, type: ActionType.receive, quantity: 9);
      await start(t, w, 1280);
      await tap(t, key('count-scan'));
      await t.enterText(key('product-scan-input'), spec.barcode);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(
        t.widget<TextField>(key('count-lot')).controller!.text,
        spec.barcode,
      );
      expect(_choice(printed), findsNothing);
      expect(w.counts.draft(w.branch), isEmpty);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'Online multi-lot scan and All products both choose the received balance without posting',
    (t) async {
      final writes = <String>[];
      final client = MockClient((r) async {
        if (r.method != 'GET') writes.add(r.url.path);
        if (r.url.path.endsWith('/product/list')) {
          return success([
            {
              'id': 702,
              'name': 'Test product',
              'variants': [
                {'id': 5002, 'barCode': '123456', 'netUnitPrice': 2500},
              ],
            },
          ]);
        }
        if (r.url.path.endsWith('/product/variant/list')) return success([]);
        if (r.url.path.endsWith('/order/get-available-stocks')) {
          return success([
            for (final n in [1, 2])
              {
                'stock_id': 100 + n,
                'variant_id': 5002,
                'product_id': 702,
                'quantity': n + 1,
                'batch_number': 'R-$n',
                'warehouse_id': 2,
                'branch_id': r.url.queryParameters['branch_id'],
                'expiration_date': '2031-06-1$n',
                'unit_cost': 600,
                'net_unit_price': 3500 * n,
                'gross_unit_price': 3850 * n,
              },
          ]);
        }
        return fixture(r);
      });
      addTearDown(client.close);
      final w = Workspace(StockBook.empty(), apiClient: client)
        ..enter(account: user('count'));
      await start(t, w, 1280);
      expect(w.items, hasLength(2));
      final target = w.items.firstWhere((i) => w.remote!.stockId(i) == '102');
      await tap(t, key('count-scan'));
      await t.enterText(key('product-scan-input'), '123456');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(_choice(target), findsOneWidget);
      expect(key('amount'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap(t, find.text('All products'));
      await tap(t, find.text('Test product'));
      final identifiers = t.widget<SelectableText>(find.byType(SelectableText));
      expect(identifiers.data, contains('Lot number  R-1, R-2'));
      await tap(t, key('count-${target.spec.id}'));
      expect(_choice(target), findsOneWidget);
      expect(key('amount'), findsNothing);
      expect(
        find.descendant(
          of: _choice(target),
          matching: find.text('Sale excl. VAT  7,000 MNT'),
        ),
        findsOneWidget,
      );
      await tap(t, _choice(target));
      expect(key('amount'), findsOneWidget);
      expect(find.textContaining('R-2'), findsWidgets);
      expect(writes, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
