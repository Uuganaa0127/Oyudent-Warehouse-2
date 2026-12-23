import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart'
    show Workspace, appTheme, openTransfer;
import 'package:oyudent_warehouse/stock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('Warehouse');
    loader.addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
    await loader.load();
  });

  for (final width in [320, 1280]) {
    testWidgets(
      'Brand and product restrict both transfers and scans at $width',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width.toDouble(), 760);
        addTearDown(t.view.reset);
        final compact = width < 780;
        final w = Workspace(StockBook.demo())..mn = compact;
        final a = w.items.firstWhere((i) => i.ref == 'YZ-ST-A2-18');
        final sibling = w.items.firstWhere((i) => i.ref == 'YZ-ST-A3-16');
        final b = w.items.firstWhere((i) => i.ref == 'VM9-A2-12');
        final c = w.items.firstWhere((i) => i.ref == 'MED-4904');
        final unavailable = w.book.registerCatalog(
          name: 'Empty',
          category: 'Instruments',
          manufacturer: 'No stock',
          first: const VariantInput(ref: 'EMPTY-STOCK'),
        );
        expect(w.items.where((i) => i.spec == unavailable), isEmpty);
        await t.pumpWidget(
          MaterialApp(
            theme: appTheme(),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => openTransfer(context, w),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        Finder key(String id) => find.byKey(ValueKey(id));
        Future<void> tap(Finder f) async {
          await t.ensureVisible(f.first);
          await t.pumpAndSettle();
          await t.tap(f.first);
          await t.pumpAndSettle();
        }

        Future<void> selectBrand(String name) async {
          await tap(key('transfer-brand'));
          await t.enterText(key('search-transfer-brand'), name.toLowerCase());
          await t.pumpAndSettle();
          await tap(key('option-transfer-brand-$name'));
        }

        Future<void> scan(String text) async {
          await t.enterText(key('transfer-search'), text);
          await t.testTextInput.receiveAction(TextInputAction.search);
          await t.pumpAndSettle();
        }

        await tap(find.text('Open'));
        await tap(key('transfer-brand'));
        await t.enterText(key('search-transfer-brand'), 'No stock');
        await t.pumpAndSettle();
        expect(key('option-transfer-brand-No stock'), findsNothing);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        await selectBrand('VITA');
        expect(key('transfer-add-${c.id}'), findsNothing);
        await tap(key('transfer-product'));
        await t.enterText(key('search-transfer-product'), 'YZ-ST-A2-18');
        await t.pumpAndSettle();
        await tap(key('option-transfer-product-${a.product.id}'));
        expect(key('transfer-add-${a.id}'), findsOneWidget);
        expect(key('transfer-add-${sibling.id}'), findsOneWidget);
        expect(key('transfer-add-${b.id}'), findsNothing);
        await scan(c.ref);
        expect(w.drafts, isEmpty);
        await scan(b.ref);
        expect(w.drafts, isEmpty);
        await scan(a.ref);
        final draftKey = 'transfer:${w.branch.name}';
        expect(w.drafts[draftKey]['cart'], {a.id: '1'});
        expect(w.drafts[draftKey]['product'], a.product.id);
        expect(w.drafts[draftKey]['brand'], 'VITA');
        await tap(find.byTooltip(compact ? 'Болих' : 'Cancel'));
        await tap(find.text('Open'));
        if (compact) await tap(key('transfer-products-tab'));
        expect(key('transfer-add-${b.id}'), findsNothing);
        expect(key('transfer-add-${a.id}'), findsOneWidget);
        await selectBrand('Medesy');
        expect(key('transfer-add-${a.id}'), findsNothing);
        expect(key('transfer-add-${c.id}'), findsOneWidget);
        await tap(key('transfer-add-${c.id}'));
        expect(w.drafts[draftKey]['cart'], {a.id: '1', c.id: '1'});
        expect(w.drafts[draftKey].containsKey('product'), isFalse);
        await tap(key('transfer-brand'));
        await tap(key('clear-transfer-brand'));
        expect(key('transfer-add-${a.id}'), findsOneWidget);
        if (compact) await tap(key('transfer-cart-tab'));
        final price = key('transfer-price-${a.id}');
        await t.ensureVisible(price);
        final field = t.widget<TextField>(price);
        expect(field.decoration!.suffixText, 'MNT');
        expect(w.drafts[draftKey]['cart'], {a.id: '1', c.id: '1'});
        expect(t.takeException(), isNull);
      },
    );
  }
}
