import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oyudent_warehouse/login_api.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

StockBook largeBook(int count) => StockBook.fromJson({
  'products': [
    for (var p = 0; p < count; p++)
      {
        'id': 'P$p',
        'name': 'Tray $p',
        'manufacturer': 'Example',
        'category': 'Instruments',
      },
  ],
  'variants': [
    for (var v = 0; v < count * 2; v++)
      {
        'id': 'V$v',
        'productId': 'P${v ~/ 2}',
        'ref': 'REF-$v',
        'barcode': '99$v',
        'label': 'Size ${v % 2 + 1}',
      },
  ],
  'items': [
    for (var i = 0; i < count * 2; i++)
      {
        'id': 'I$i',
        'variantId': 'V$i',
        'shelf': 'O-1-1',
        'lot': 'BATCH-$i',
        'branch': 'oyudent',
        'price': 1000,
        'qty': 4,
        'minimum': 0,
      },
  ],
  'movements': [],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      font.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await font.load();
  });
  testWidgets(
    'Inventory and All products render only visible groups and search the full catalog',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1360, 900);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      const count = 5000;
      final w = Workspace(largeBook(count));
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      for (final page in ['Inventory', 'All products']) {
        final clock = Stopwatch()..start();
        await t.tap(find.text(page));
        await t.pumpAndSettle();
        clock.stop();
        final rendered = find.textContaining('Tray ').evaluate().length;
        debugPrint(
          '$page $count products, $rendered mounted in ${clock.elapsedMilliseconds} ms',
        );
        expect(rendered, inInclusiveRange(1, 30));
        final search = find.byType(TextField).first;
        await t.enterText(search, 'BATCH-${count * 2 - 1}');
        await t.pumpAndSettle();
        expect(find.text('Tray ${count - 1}'), findsOneWidget);
        expect(find.text('Tray 0'), findsNothing);
        expect(t.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'Expanding a product loads missing variants on demand and can retry safely',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1360, 900);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      int loads = 0;
      final requests = <http.Request>[];
      http.Response data(Object rows) => http.Response.bytes(
        utf8.encode(jsonEncode({'status': 'success', 'data': rows})),
        200,
      );
      final w = Workspace(
        StockBook.empty(),
        apiClient: MockClient((r) async {
          requests.add(r);
          if (r.url.path.endsWith('/branch/ref')) {
            return data([
              {'id': '101', 'name': 'Oyudent'},
            ]);
          }
          if (r.url.path.endsWith('/product/list')) {
            return data([
              {'id': '12', 'name': 'New tray'},
              {'id': '99', 'name': 'Other tray'},
            ]);
          }
          if (r.url.path.endsWith('/product/variant/list') &&
              r.url.queryParameters.containsKey('product_id')) {
            if (++loads == 1) return http.Response('Unavailable', 500);
            return data([
              {
                'id': '34',
                'product_id': '12',
                'refNumber': 'TRAY-2',
                'barCode': '23456789',
              },
            ]);
          }
          return data([]);
        }),
      );
      w.enter(
        account: LoginSession(
          token: 'test-only',
          displayName: 'Example',
          accountId: 'test-id',
        ),
      );
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      await t.tap(find.text('All products'));
      await t.pumpAndSettle();
      expect(w.onlineError, isEmpty);
      expect(w.book.products.map((p) => p.name), contains('Other tray'));
      expect(loads, 0);
      expect(find.text('Other tray'), findsOneWidget);
      await t.tap(find.text('New tray'));
      await t.pumpAndSettle();
      expect(loads, 1);
      await t.tap(find.text('Retry').last);
      await t.pumpAndSettle();
      expect(loads, 2);
      expect(w.book.variants.single.ref, 'TRAY-2');
      expect(find.byKey(const ValueKey('edit-variant-34')), findsOneWidget);
      for (final r in requests) {
        expect(r.method, 'GET');
        if (r.url.queryParameters.containsKey('product_id')) {
          expect(r.url.queryParameters['product_id'], '12');
          expect(r.url.queryParameters['branch_id'], '101');
        }
      }
      expect(w.items, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
