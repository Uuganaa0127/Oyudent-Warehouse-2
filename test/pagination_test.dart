import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

import 'catalog_performance_test.dart' show largeBook;

Finder key(String name) => find.byKey(ValueKey(name));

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
    'Receipt drafts retain original line indexes across pages and scans',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1320, 920);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final w = Workspace(largeBook(65));
      const draftKey = 'receipt:oyudent:new';
      w.drafts[draftKey] = {
        'number': 'DRAFT-27',
        'rows': [
          for (var i = 0; i < 27; i++)
            {
              'source': '',
              'printedRef': '',
              'description': '',
              'ambiguous': false,
              'conflict': '',
              'confirmed': false,
              'qty': '1',
              'minimum': '0',
              'lot': 'LOT-$i',
              'price': '',
              'expiry': '',
              'shelf': '',
            },
        ],
      };
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      final expiry = find.byWidgetPredicate(
        (v) => v is TextField && v.decoration?.labelText == 'Expiry',
      );
      await tap(find.text('Receipts'));
      await tap(find.text('New receipt'));
      await tap(key('page-receipt-draft-last'));
      expect(key('match-parent-25'), findsOneWidget);
      await t.enterText(expiry.first, '2032-02-29');
      await t.pumpAndSettle();
      await tap(key('match-parent-25'));
      await tap(key('scan-parent'));
      await t.enterText(key('product-scan-input'), '99129');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      await tap(key('option-parent-P64'));
      await tap(key('page-receipt-draft-first'));
      expect(t.widget<TextField>(expiry.first).controller!.text, isEmpty);
      await tap(key('page-receipt-draft-last'));
      expect(t.widget<TextField>(expiry.first).controller!.text, '2032-02-29');
      expect(w.drafts[draftKey]['rows'][25]['parent'], 'P64');
      expect(w.drafts[draftKey]['rows'][0]['parent'], isNull);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Page size, jump, stale-page clamping, filter and branch reset on a phone',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final w = Workspace(StockBook.empty());
      Future<void> render(int n, String query) async {
        await t.pumpWidget(
          MaterialApp(
            theme: appTheme(),
            home: Scaffold(
              body: WarehousePages<int>(
                w: w,
                id: 'phone',
                rows: List.generate(n, (i) => i + 1),
                resetKey: query,
                bounded: true,
                builder: (page) => Text('${page.first} to ${page.last}'),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      Future<void> press(String action) async {
        await t.tap(key('page-phone-$action'));
        await t.pumpAndSettle();
      }

      await render(109, '');
      expect(find.text('1 to 25'), findsOneWidget);
      await press('next');
      expect(find.text('26 to 50'), findsOneWidget);
      await press('last');
      expect(find.text('101 to 109'), findsOneWidget);
      await press('prev');
      await press('size');
      await t.tap(find.text('10 per page'));
      await t.pumpAndSettle();
      expect(find.text('71 to 80'), findsOneWidget);
      await press('jump');
      await t.enterText(key('page-phone-input'), '4');
      await t.pump();
      await t.tap(find.text('Go'));
      await t.pumpAndSettle();
      expect(find.text('31 to 40'), findsOneWidget);
      await render(24, '');
      expect(find.text('21 to 24'), findsOneWidget);
      await render(40, 'lot42');
      expect(find.text('1 to 10'), findsOneWidget);
      await press('next');
      w.branch = Branch.centech;
      await render(40, 'lot42');
      expect(find.text('1 to 10'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Inventory and All products scan across pages and recover the first page',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1360, 900);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final w = Workspace(largeBook(115));
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      for (final (title, id) in [
        ('Inventory', 'inventory'),
        ('All products', 'products'),
      ]) {
        await t.tap(find.text(title));
        await t.pumpAndSettle();
        await t.tap(key('page-$id-next'));
        await t.pumpAndSettle();
        expect(find.text('26–50 / 115'), findsOneWidget);
        await t.tap(key('catalog-scan'));
        await t.pumpAndSettle();
        await t.enterText(key('product-scan-input'), '99229');
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        expect(find.text('Tray 114'), findsOneWidget);
        expect(key('page-$id-next'), findsNothing);
        await t.enterText(find.byType(TextField).first, '');
        await t.pumpAndSettle();
        expect(find.text('1–25 / 115'), findsOneWidget);
        expect(t.takeException(), isNull);
      }
    },
  );
}
