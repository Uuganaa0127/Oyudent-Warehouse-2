import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final fonts = FontLoader('Warehouse');
    for (final weight in ['Regular', 'Medium', 'Bold', 'Black']) {
      fonts.addFont(rootBundle.load('assets/fonts/Roboto-$weight.ttf'));
    }
    await fonts.load();
  });

  for (final width in [360, 1280]) {
    testWidgets(
      'Incoming invoice is branch-specific and posts only the final delivery once at $width',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(width.toDouble(), 850);
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);

        String? saved;
        Workspace create() => Workspace(
          StockBook.demo(),
          save: (data) async {
            saved = data;
          },
        );
        var w = create();
        const invoice = 'ARR-420', lot = 'LOT-420', ref = 'VM9-A2-12';
        const origin = Branch.oyudent;
        final initial = jsonEncode(w.book);
        final movementCount = w.book.movements.length;
        final receiptCount = w.invoices.incoming(origin).length;

        Finder key(String name) => find.byKey(ValueKey(name));
        Finder field(String label) => find.byWidgetPredicate(
          (widget) =>
              widget is TextField && widget.decoration?.labelText == label,
          description: label,
        );
        String value(Finder f) => t.widget<TextField>(f).controller!.text;
        Future<void> tap(Finder target) async {
          await t.ensureVisible(target.first);
          await t.pumpAndSettle();
          await t.tap(target.first);
          await t.pumpAndSettle();
        }

        Future<void> type(Finder target, String text) async {
          await t.ensureVisible(target);
          await t.pumpAndSettle();
          await t.enterText(target, text);
          await t.pumpAndSettle();
        }

        Future<void> openIncoming() async {
          await t.pumpWidget(WarehouseApp(model: w));
          await t.pumpAndSettle();
          if (width < 930) {
            await tap(find.text('Receipts'));
            await tap(key('receipt-open-incoming'));
          } else {
            await tap(find.text('Incoming invoices'));
          }
        }

        Future<void> createDelivery(String number) async {
          await tap(key('new-incoming'));
          expect(key('post-invoice'), findsNothing);
          await type(key('invoice-number'), number);
          await tap(key('invoice-manufacturer'));
          await type(key('search-manufacturer'), 'vita');
          await tap(key('option-manufacturer-VITA'));
          await type(key('receipt-scanner'), ref);
          await t.testTextInput.receiveAction(TextInputAction.done);
          await t.pumpAndSettle();
          await type(field('Quantity'), '5');
          await type(field('Lot number'), lot);
          await type(key('receipt-cost-0'), '1000');
          await tap(key('save-incoming'));
        }

        await openIncoming();
        await createDelivery(invoice);
        expect(w.incomingPending.single['number'], invoice);
        expect(w.incomingPending.single['supplier'], 'VITA');
        expect(w.incomingPending.single['rows'].single['qty'], '5');
        expect(w.invoices.incoming(origin), hasLength(receiptCount));
        expect(jsonEncode(w.book), initial);

        await createDelivery(' arr-420 ');
        expect(
          find.textContaining('already in Incoming invoices'),
          findsOneWidget,
        );
        expect(w.incomingPending, hasLength(1));
        expect(jsonEncode(w.book), initial);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();

        await tap(find.byTooltip('Switch branch'));
        await tap(key('switch-branch-centech'));
        expect(w.branch, Branch.centech);
        expect(w.incomingPending, isEmpty);
        expect(key('open-$invoice'), findsNothing);
        await w.pending;
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        w = create()..restore(saved!);
        expect(w.branch, Branch.centech);
        expect(w.incomingPending, isEmpty);
        await openIncoming();
        await tap(find.byTooltip('Switch branch'));
        await tap(key('switch-branch-oyudent'));
        expect(w.incomingPending.single['number'], invoice);
        await type(key('pending-search'), 'unknown invoice');
        expect(key('open-$invoice'), findsNothing);
        await type(key('pending-search'), lot.toLowerCase());
        // A shared invoice can be refreshed in place while its form is open.
        w.incomingPending.single['version'] = 3;
        await tap(key('open-$invoice'));
        w.incomingPending.single['version'] = 4;
        expect(value(field('Quantity')), '5');
        await type(field('Invoice date'), '2024-02-29');
        await type(field('Quantity'), '4');
        await type(key('receipt-sale-cost-0'), '2000');
        expect(value(key('receipt-sale-gross-0')), '2200');
        await tap(key('save-incoming'));
        expect(w.incomingPending.single['invoiceDate'], '2024-02-29');
        expect(w.incomingPending.single['version'], 3);
        expect(w.incomingPending.single['changed'], isTrue);
        expect(w.incomingPending.single['rows'].single['qty'], '4');
        expect(w.incomingPending.single['rows'].single['salePrice'], '2000');
        expect(jsonEncode(w.book), initial);

        await tap(key('open-$invoice'));
        expect(value(field('Invoice date')), '2024-02-29');
        expect(value(key('receipt-sale-cost-0')), '2000');
        await type(field('Quantity'), '3');
        await type(key('receipt-sale-gross-0'), '3300');
        expect(value(key('receipt-sale-cost-0')), '3000');
        expect(value(key('receipt-gross-0')), '1100');
        expect(jsonEncode(w.book), initial);
        await tap(key('post-invoice'));
        expect(w.incomingPending, isEmpty);
        expect(w.book.movements, hasLength(movementCount + 1));
        expect(w.invoices.incoming(origin), hasLength(receiptCount + 1));
        final posted = w.invoices.incoming(origin, query: invoice).single;
        expect(posted.quantity, 3);
        expect(posted.total, 3000);
        final item = w.items.singleWhere((i) => i.lot == lot);
        expect(item.qty, 3);
        expect(item.price, 1000);
        expect(item.spec.salePrice, 3000);
        expect(w.invoices.incoming(Branch.centech, query: invoice), isEmpty);
        await w.pending;
        final afterRestart = create()..restore(saved!);
        expect(afterRestart.arrivals, isEmpty);
        expect(afterRestart.book.movements, hasLength(movementCount + 1));
        expect(afterRestart.items.singleWhere((i) => i.lot == lot).qty, 3);

        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        // Reopening the duplicate draft must also fail once the delivery is posted.
        await tap(key('new-incoming'));
        expect(value(key('invoice-number')).trim(), 'arr-420');
        await tap(key('save-incoming'));
        expect(
          find.text('This invoice has already been received.'),
          findsOneWidget,
        );
        expect(w.incomingPending, isEmpty);
        expect(w.invoices.incoming(origin), hasLength(receiptCount + 1));
        expect(w.book.movements, hasLength(movementCount + 1));
        expect(w.items.singleWhere((i) => i.lot == lot).qty, 3);
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      },
    );
  }
}
