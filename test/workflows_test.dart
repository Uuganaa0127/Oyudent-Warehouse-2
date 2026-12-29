import 'dart:convert';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

Future<void> size(
  WidgetTester tester,
  double width, {
  double height = 850,
}) async {
  tester.view.physicalSize = Size(width, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final font = FontLoader('Warehouse');
    for (final file in ['Regular', 'Medium', 'Bold', 'Black']) {
      font.addFont(rootBundle.load('assets/fonts/Roboto-$file.ttf'));
    }
    await font.load();
  });
  for (final width in [320, 390, 720, 930, 1024, 1280, 1540]) {
    testWidgets('Dashboard and inventory fit $width in both languages', (
      tester,
    ) async {
      await size(tester, width.toDouble(), height: 800);
      final model = Workspace(StockBook.demo());
      await tester.pumpWidget(WarehouseApp(model: model));
      await tester.pumpAndSettle();
      expect(find.text('Warehouse overview'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('EN'));
      await tester.pumpAndSettle();
      expect(find.text('Агуулахын тойм'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Нөөц бага').first);
      await tester.pumpAndSettle();
      expect(find.text('Бараа нэмэх'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('MN'));
      await tester.pumpAndSettle();
      expect(find.text('Add product'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets(
    'Receive, prevent over-transfer, switch branches and restore snapshot',
    (tester) async {
      await size(tester, 1320);
      String? stored;
      final w = Workspace(
        StockBook.demo(),
        save: (data) async {
          stored = data;
        },
      );
      final item = w.items.first;
      final target = w.book.items.firstWhere(
        (i) => i.branch == Branch.centech && i.ref == item.ref,
      );
      final before = item.qty, dest = target.qty;
      await tester.pumpWidget(WarehouseApp(model: w));
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f.first);
        await tester.tap(f.first);
        await tester.pumpAndSettle();
      }

      Future<void> select(String action, int n) async {
        await tap(find.byKey(ValueKey('item-${item.id}')));
        expect(find.textContaining('Cost excl. VAT'), findsNothing);
        expect(find.textContaining('Cost incl. VAT'), findsNothing);
        await tap(find.text(action));
        await tester.enterText(
          action == 'Transfer'
              ? find.byKey(ValueKey('transfer-qty-${item.id}'))
              : find.byKey(const ValueKey('amount')),
          n.toString(),
        );
        await tester.pumpAndSettle();
      }

      final submit = find.byKey(const ValueKey('confirm-operation'));
      expect(find.text('Issue stock'), findsNothing);
      await tap(find.text('Inventory'));
      await tap(find.byKey(ValueKey('product-${item.product.id}')));
      expect(find.text('Unit cost'), findsNothing);
      await select('Receive stock', 4);
      await tap(submit);
      expect(item.qty, before + 4);
      await select('Transfer', 99999);
      final review = find.byKey(const ValueKey('transfer-review'));
      expect(tester.widget<FilledButton>(review).onPressed, isNull);
      expect(item.qty, before + 4);
      await tester.enterText(
        find.byKey(ValueKey('transfer-qty-${item.id}')),
        '3',
      );
      await tester.pumpAndSettle();
      await tap(review);
      expect(w.book.item(item.id).qty, before + 4);
      await tap(find.byKey(const ValueKey('transfer-post')));
      expect(w.book.item(item.id).qty, before + 1);
      expect(w.book.item(target.id).qty, dest + 3);
      await tap(find.byTooltip('Switch branch'));
      await tap(find.text('Centech'));
      expect(w.branch, Branch.centech);
      await w.pending;
      final read = Workspace(StockBook.demo())..restore(stored!);
      expect(read.branch, Branch.centech);
      expect(read.items.first.qty, dest + 3);
      expect(jsonDecode(stored!)['book'], read.book.toJson());
      await tap(find.text('Activity'));
      await tap(find.byKey(ValueKey(w.log.first.id)));
      expect(find.text('Oyudent → Centech'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'Phone can create a new product, count, search by lot and reset',
    (tester) async {
      await size(tester, 390);
      final w = Workspace(StockBook.demo());
      await tester.pumpWidget(WarehouseApp(model: w));
      await tester.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f.first);
        await tester.pumpAndSettle();
        await tester.tap(f.first);
        await tester.pumpAndSettle();
      }

      await tap(find.text('Inventory'));
      await tap(find.text('Add product'));
      for (final pair in {'name': 'Test tool', 'ref': 'A999'}.entries) {
        await tester.enterText(
          find.byKey(ValueKey('add-${pair.key}')),
          pair.value,
        );
      }
      await tap(find.byKey(const ValueKey('save-product')));
      final v = w.book.variants.last;
      expect(w.items.where((i) => i.spec == v), isEmpty);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tap(find.byKey(ValueKey('count-${v.id}')));
      await tap(find.byKey(const ValueKey('count-shelf')));
      await tap(find.byKey(const ValueKey('option-count-shelf-A-01')));
      expect(find.byKey(const ValueKey('count-cost')), findsNothing);
      for (final f in {
        'count-lot': 'LOT880',
        'count-sale-net': '4000',
        'amount': '32',
      }.entries) {
        await tester.enterText(find.byKey(ValueKey(f.key)), f.value);
      }
      await tap(find.byKey(const ValueKey('confirm-operation')));
      expect(w.items.where((i) => i.lot == 'LOT880'), isEmpty);
      await tap(find.byKey(const ValueKey('finish-count')));
      await tap(find.byKey(const ValueKey('submit-count')));
      expect(w.items.where((i) => i.lot == 'LOT880'), isEmpty);
      await tap(find.byKey(const ValueKey('approve-count')));
      expect(w.items.last.qty, 32);
      expect(w.items.last.price, 0);
      expect(w.items.last.lotSaleNet, 4000);
      await tap(find.text('Inventory'));
      await tester.enterText(find.byType(TextField).first, 'lot880');
      await tester.pumpAndSettle();
      await tap(find.byKey(ValueKey('item-${w.items.last.id}')));
      await tap(find.text('Stock count'));
      await tester.enterText(find.byKey(const ValueKey('amount')), '0');
      await tester.pumpAndSettle();
      await tap(find.byKey(const ValueKey('confirm-operation')));
      expect(w.items.last.qty, 32);
      await tap(find.byKey(const ValueKey('finish-count')));
      await tap(find.byKey(const ValueKey('submit-count')));
      await tap(find.byKey(const ValueKey('approve-count')));
      expect(w.items.last.qty, 0);
      await tap(find.byTooltip('Menu'));
      await tap(find.byTooltip('Reset demo'));
      await tap(find.text('Reset'));
      expect(w.items.any((i) => i.ref == 'A999'), isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
