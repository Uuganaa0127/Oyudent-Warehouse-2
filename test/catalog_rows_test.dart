import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

import 'connected_home_test.dart' show fixture, success, user;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      fonts.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await fonts.load();
  });
  Finder key(String value) => find.byKey(ValueKey(value));
  Future<void> start(WidgetTester t, Workspace w) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1360, 980);
    addTearDown(t.view.reset);
    w.enter(account: user('catalog'));
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    await t.tap(find.text('All products'));
    await t.pumpAndSettle();
    expect(w.onlineError, isEmpty);
  }

  testWidgets(
    'Collapsed products show bilingual names, scoped lots and an edit action on desktop and phone',
    (t) async {
      final w = Workspace(
        StockBook.empty(),
        apiClient: MockClient((r) async {
          expectSync(r.method, 'GET');
          final branch = r.url.queryParameters['branch_id'];
          if (r.url.path.endsWith('/product/list')) {
            return success([
              {'id': 'p', 'name': 'Crown', 'mn_name': 'Бүрээс'},
              {'id': 'q', 'name': 'Brush'},
            ]);
          }
          if (r.url.path.endsWith('/product/variant/list')) {
            return success([
              {
                'id': 'v1',
                'product_id': 'p',
                'product_mn_name': 'Old name',
                'barcode': 'OLD',
              },
              {'id': 'v2', 'product_id': 'p', 'barcode': 'NEW-01'},
              {
                'id': 'v3',
                'product_id': 'q',
                'product_mn_name': 'Сойз',
                'barcode': '000147',
              },
            ]);
          }
          if (r.url.path.endsWith('/order/get-available-stocks')) {
            return success([
              for (final i in [1, 2, 3])
                {
                  'id': 's$i',
                  'stock_id': 's$i',
                  'in_invoice_id': 'i$i',
                  'product_id': 'p',
                  'variant_id': 'v1',
                  'branch_id': branch,
                  'warehouse_id': '2',
                  'quantity': 1,
                  'unit_cost': 1000,
                  'batch_number': '$branch-B${i == 1 ? 1 : 2}',
                },
            ]);
          }
          return fixture(r);
        }),
      );
      await start(t, w);
      expect(find.text('Crown'), findsOneWidget);
      expect(find.text('Бүрээс'), findsOneWidget);
      expect(find.text('Old name'), findsNothing);
      expect(find.text('Сойз'), findsOneWidget);
      expect(find.text('12-B1, 12-B2, NEW-01'), findsOneWidget);
      expect(find.text('000147'), findsOneWidget);
      expect(key('edit-product-p').hitTestable(), findsOneWidget);
      expect(key('edit-variant-v1'), findsNothing);

      w.chooseBranch(Branch.centech);
      await t.pumpAndSettle();
      expect(find.text('38-B1, 38-B2, NEW-01'), findsOneWidget);
      expect(find.textContaining('12-B1'), findsNothing);
      w.mn = true;
      w.changedView();
      t.view.physicalSize = const Size(320, 920);
      await t.pumpAndSettle();
      expect(
        find.text('Цувралын дугаар  38-B1, 38-B2, NEW-01'),
        findsOneWidget,
      );
      expect(
        t.getTopLeft(find.text('Бүрээс')).dy,
        lessThan(t.getTopLeft(find.text('Crown')).dy),
      );
      expect(key('edit-product-p').hitTestable(), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'бүрээс 38-b2');
      await t.pumpAndSettle();
      expect(find.text('Crown'), findsOneWidget);
      expect(find.text('Brush'), findsNothing);
      expect(find.textContaining('38-B2'), findsWidgets);
      expect(find.textContaining('NEW-01'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A lazily fetched variant supplies the missing Mongolian name and unreceived lot',
    (t) async {
      var loads = 0;
      final w = Workspace(
        StockBook.empty(),
        apiClient: MockClient((r) async {
          expectSync(r.method, 'GET');
          if (r.url.path.endsWith('/product/list')) {
            return success([
              {'id': 'p', 'name': 'Glass'},
            ]);
          }
          if (r.url.path.endsWith('/product/variant/list') &&
              r.url.queryParameters['product_id'] == 'p') {
            loads++;
            return success([
              {
                'id': 'v',
                'product_id': 'p',
                'product_mn_name': 'Шил',
                'barcode': 'GLS-2',
              },
            ]);
          }
          return r.url.path.endsWith('/order/get-available-stocks')
              ? success([])
              : fixture(r);
        }),
      );
      await start(t, w);
      expect(loads, 0);
      await t.tap(find.text('Glass'));
      await t.pumpAndSettle();
      expect(loads, 1);
      expect(find.text('Шил'), findsOneWidget);
      expect(find.text('GLS-2'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'Шил GLS-2');
      await t.pumpAndSettle();
      expect(find.text('Glass'), findsOneWidget);
      expect(loads, 1);
      expect(t.takeException(), isNull);
    },
  );
}
