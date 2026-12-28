import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/invoices.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/receipt_revision.dart';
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

  test(
    'Invoice day is independent of the stock posting time and lot expiry',
    () {
      final stock = StockBook.demo();
      const branch = Branch.oyudent;
      final draft = ReceiptDraft.parse(
        '''Invoice: R-LEAP
Supplier: Oyudent Demo
REF | PRODUCT | QTY | LOT | EXPIRY | UNIT PRICE
ASA-0601 | Dental mirror | 6 | LEAP-1 | 2028-02-29 | 15000''',
        stock,
        branch,
      );
      final before = DateTime.now();
      final (next, invoice) = draft.post(
        stock,
        InvoiceBook(),
        branch,
        invoiceDate: DateTime(2024, 2, 29),
      );
      expect(receiptDay(invoice.time), '2024-02-29');
      expect(receiptDay(invoice.lines.single.expiry), '2028-02-29');
      expect(next.movements.first.time.isBefore(before), isFalse);
    },
  );

  testWidgets('Choose, cancel, restore and clear dates on a new receipt', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 900);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final w = Workspace(StockBook.demo());
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();

    Future<void> tap(Finder f) async {
      await t.ensureVisible(f.first);
      await t.pumpAndSettle();
      await t.tap(f.first);
      await t.pumpAndSettle();
    }

    Finder field(String label) => find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == label,
    );
    String value(Finder f) => t.widget<TextField>(f).controller!.text;
    Finder choose(Finder f) =>
        find.descendant(of: f, matching: find.byTooltip('Choose date'));
    final header = field('Invoice date');
    final expiry = field('Expiry');
    await tap(find.text('Receipts'));
    await tap(find.text('New receipt'));
    await t.enterText(header, '2024-02-28');
    await tap(choose(header));
    await tap(
      find.descendant(
        of: find.byType(CalendarDatePicker),
        matching: find.text('29'),
      ),
    );
    await tap(find.text('Select'));
    expect(value(header), '2024-02-29');
    await t.enterText(expiry, '2028-02-3');
    await tap(choose(expiry));
    await tap(find.text('Cancel'));
    expect(value(expiry), '2028-02-3');
    await t.enterText(expiry, '2028-02-28');
    await tap(choose(expiry));
    final labels = MaterialLocalizations.of(
      t.element(find.byType(CalendarDatePicker)),
    );
    await tap(find.byTooltip(labels.inputDateModeButtonLabel));
    final input = find.descendant(
      of: find.byType(DatePickerDialog),
      matching: find.byType(TextField),
    );
    expect(value(input), '2028-02-28');
    await t.enterText(input, '2028-02-30');
    await tap(find.text('Select'));
    expect(input, findsOneWidget);
    await t.enterText(input, '2028-02-29');
    await tap(find.text('Select'));
    expect(value(expiry), '2028-02-29');
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await tap(find.text('New receipt'));
    expect(value(header), '2024-02-29');
    expect(value(expiry), '2028-02-29');
    await tap(find.byTooltip('Clear date'));
    expect(value(expiry), isEmpty);
    expect(w.drafts.values.single['rows'].single['expiry'], isEmpty);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });
}
