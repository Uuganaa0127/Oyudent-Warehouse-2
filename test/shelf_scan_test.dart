import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/barcode128.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

import 'connected_home_test.dart' show fixture, success, user;

Finder k(String id) => find.byKey(ValueKey(id));
Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Future<void> scan(WidgetTester t, String code) async {
  await t.enterText(k('shelf-scan-input'), code);
  await t.testTextInput.receiveAction(TextInputAction.done);
  await t.pumpAndSettle();
  expect(t.takeException(), isNull);
}

Workspace sample() {
  final book = StockBook.empty();
  for (final (n, shelf) in [(1, 'O-1-1-1'), (2, 'O-1-1-1'), (3, 'O-1-1-2')]) {
    final i = book.register(
      branch: Branch.oyudent,
      name: 'Tray $n',
      category: 'Instruments',
      first: VariantInput(
        shelf: shelf,
        ref: 'REF$n',
        lot: 'LOT$n',
        barcode: 'B$n',
      ),
    );
    book.apply(itemId: i.id, type: ActionType.receive, quantity: 5);
  }
  return Workspace(book);
}

Future<void> open(WidgetTester t, Workspace w, double width) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 870);
  addTearDown(t.view.reset);
  await t.pumpWidget(WarehouseApp(model: w));
  await t.pumpAndSettle();
  if (width < 930) await tap(t, find.byTooltip(w.mn ? 'Цэс' : 'Menu'));
  await tap(t, find.text(w.mn ? 'Тавиур уншуулах' : 'Shelf scan').first);
  expect(k('shelf-scan-input'), findsOneWidget);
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
  test(
    'Offline sheet uses one scoped, printable QR per level and escapes text',
    () {
      final w = sample();
      w.locations.addWarehouse(w.branch, 'East <script>');
      w.locations.addShelf(w.branch, w.book, 'East <script>', '<new>');
      final labels = ShelfLabel.forBranch(w);
      final doc = shelfLabelDocument((labels, false));
      expect(labels, hasLength(3));
      expect(labels.map((e) => e.qr).toSet(), hasLength(3));
      expect(doc.split('<article>'), hasLength(4));
      expect(doc, contains('East &lt;script&gt;'));
      expect(doc, isNot(contains('<script>')));
      for (final e in labels) {
        expect(doc, contains(QrLabel(e.qr).svg));
      }
    },
  );
  testWidgets(
    'Choose levels manually and reject another scan in the quantity field',
    (t) async {
      final w = sample();
      w.locations.addShelf(w.branch, w.book, Locations.main, 'O-10-1-1');
      await open(t, w, 320);
      await tap(t, k('shelf-labels-open'));
      await t.enterText(k('shelf-label-search'), 'O-1');
      await t.pumpAndSettle();
      expect(k('shelf-label-O-10-1-1'), findsNothing);
      await tap(t, k('shelf-label-all'));
      expect(k('shelf-qr-preview'), findsOneWidget);
      if (k('shelf-label-print').evaluate().isNotEmpty) {
        expect(find.text('Print / PDF · 2'), findsOneWidget);
      }
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap(t, k('shelf-manual'));
      await tap(t, k('option-shelf-manual-O-1-1-1'));
      final row = w.items.firstWhere((i) => i.ref == 'REF1');
      await tap(t, k('shelf-item-${row.id}'));
      await t.enterText(k('amount'), '1234567890');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      expect(w.counts.draft(w.branch), isEmpty);
      expect(find.textContaining('Enter the quantity'), findsOneWidget);
      await t.enterText(k('amount'), '4');
      await tap(t, k('confirm-operation'));
      expect(w.counts.draft(w.branch).single.quantity, 4);
      await tap(t, k('shelf-unseen'));
      expect(k('shelf-item-${row.id}'), findsNothing);
      expect(find.textContaining('Tray 2'), findsWidgets);
      await tap(t, k('shelf-camera'));
      await t.enterText(k('product-scan-input'), 'LOT2');
      await tap(t, k('product-scan-apply'));
      expect(k('amount'), findsOneWidget);
    },
  );
  for (final width in [320.0, 1360.0]) {
    testWidgets(
      'Scan a shelf, count on two levels, leave missed balances untouched at $width',
      (t) async {
        final w = sample()..mn = width == 320;
        final labels = ShelfLabel.forBranch(w);
        await open(t, w, width);
        await scan(t, 'C-1-1-1');
        expect(k('shelf-scan-error'), findsOneWidget);
        await scan(t, labels.first.qr);
        expect(k('shelf-progress'), findsOneWidget);
        await scan(t, 'LOT3');
        expect(k('shelf-scan-error'), findsOneWidget);
        expect(find.textContaining('O-1-1-2'), findsOneWidget);
        expect(k('amount'), findsNothing);
        expect(w.counts.draft(w.branch), isEmpty);
        await tap(t, k('shelf-fullscreen'));
        await scan(t, 'LOT1');
        expect(k('count-switch-lot'), findsNothing);
        expect(k('count-shelf'), findsNothing);
        await tap(t, k('scan-increment'));
        await tap(t, k('scan-increment'));
        await tap(t, k('confirm-operation'));
        expect(w.counts.draft(w.branch).single.quantity, 2);
        await scan(t, 'LOT1');
        await tap(t, k('scan-decrement'));
        await tap(t, k('confirm-operation'));
        expect(w.counts.draft(w.branch).single.quantity, 1);
        await tap(t, k('shelf-fullscreen'));
        expect(k('shelf-progress'), findsOneWidget);
        await tap(t, k('shelf-unlock'));
        await scan(t, 'o-1-1-2');
        await scan(t, 'REF3');
        await t.enterText(k('amount'), '0');
        await tap(t, k('confirm-operation'));
        expect(w.counts.draft(w.branch), hasLength(2));
        await tap(t, k('finish-count'));
        await tap(t, k('submit-count'));
        expect(w.counts.pending(w.branch)!.entries, hasLength(2));
        expect(w.items.every((i) => i.qty == 5), isTrue);
        await tap(t, k('approve-count'));
        expect(w.items.singleWhere((i) => i.ref == 'REF1').qty, 1);
        expect(w.items.singleWhere((i) => i.ref == 'REF2').qty, 5);
        expect(w.items.singleWhere((i) => i.ref == 'REF3').qty, 0);
        expect(w.counts.history(w.branch), hasLength(1));
      },
    );
  }
  testWidgets(
    'Split stock uses exact location IDs even when warehouses share a code',
    (t) async {
      final requests = <http.Request>[];
      List? submitted;
      final w = Workspace(
        StockBook.empty(),
        apiClient: MockClient((r) async {
          if (r.method != 'GET') {
            requests.add(r);
            if (!r.url.path.endsWith('/warehouse/counts')) {
              return http.Response('', 500);
            }
            submitted = jsonDecode(utf8.decode(r.bodyBytes));
            return success({'id': 89});
          }
          if (r.url.path.endsWith('/warehouse/counts') &&
              r.url.queryParameters['id'] == '89') {
            return success([
              for (final row in submitted!)
                {
                  ...row as Map,
                  'report_id': 89,
                  'branch_id': '12',
                  'status': 'pending',
                },
            ]);
          }
          if (r.url.path.endsWith('/warehouse/locations')) {
            return success({
              'warehouses': [
                {'id': 2, 'name': 'Main'},
                {'id': 3, 'name': 'Annex'},
              ],
              'locations': [
                {'id': 31, 'warehouse_id': 2, 'code': 'O-1-1-1'},
                {'id': 32, 'warehouse_id': 2, 'code': 'O-1-1-2'},
                {'id': 33, 'warehouse_id': 3, 'code': 'O-1-1-1'},
              ],
              'rows': [
                for (final id in [31, 32])
                  {
                    'stock_id': 101,
                    'warehouse_id': 2,
                    'location_id': id,
                    'qty': 2,
                  },
              ],
            });
          }
          return fixture(r);
        }),
      )..enter(account: user('shelf-reader'));
      await open(t, w, 1320);
      final labels = ShelfLabel.forBranch(w);
      expect(labels, hasLength(3));
      expect(labels.map((e) => e.qr).toSet(), hasLength(3));
      await scan(t, 'O-1-1-1');
      expect(find.textContaining('several warehouses'), findsOneWidget);
      await scan(t, labels.singleWhere((e) => e.site == 'Annex').qr);
      await scan(t, 'B-12');
      expect(k('shelf-scan-error'), findsOneWidget);
      expect(w.counts.draft(w.branch), isEmpty);
      for (var level = 1; level <= 2; level++) {
        await tap(t, k('shelf-unlock'));
        await scan(
          t,
          labels
              .singleWhere((e) => e.site == 'Main' && e.code == 'O-1-1-$level')
              .qr,
        );
        await scan(t, 'B-12');
        await t.enterText(k('amount'), '$level');
        await tap(t, k('confirm-operation'));
        await tap(t, k('finish-count'));
        await tap(t, k('submit-count'));
        if (level == 1) expect(requests, isEmpty);
      }
      expect(requests, hasLength(1));
      expect(requests.single.url.queryParameters['branch_id'], '12');
      final row = submitted!.single;
      expect(row['stock_id'], '101');
      expect(row['counted'], 3);
      expect(
        {for (final p in row['placements']) p['location_id']: p['counted']},
        {'31': 1, '32': 2},
      );
      expect(w.counts.draft(w.branch), isEmpty);
    },
  );
}
