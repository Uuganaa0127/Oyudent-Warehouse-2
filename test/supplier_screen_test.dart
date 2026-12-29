import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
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
  testWidgets(
    'Reordered invoice columns, supplier feedback and price alerts never post stock',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 940);
      addTearDown(t.view.reset);
      final w = Workspace(
        StockBook.demo(),
        hardware: (reader: true, trainer: false, gpu: 'RTX 3060'),
      )..localAI = true;
      w.learning.enabled = true;
      final prior = ReceiptDraft.parse(
        '''Invoice: SUP-PREV
Supplier: Example
ASA-0601 | Dental tray | 2 | OLD-123 | 2030-01-01 | 10000''',
        w.book,
        w.branch,
      );
      w.book = prior.post(w.book, w.invoices, w.branch).$1;
      final before = jsonEncode(w.book);
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      Finder key(String k) => find.byKey(ValueKey(k));
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }

      await tap(find.text('Incoming invoices'));
      await tap(key('new-incoming'));
      await tap(key('paste-data'));
      await t.enterText(key('import-text'), '''Invoice: SUP-CURRENT
Supplier: Example
Quantity | Product | REF | Lot | Unit Price | Expiry
8 | Dental tray | ASA-0601 | NEW-123 | 15000 | 2030-01-01''');
      await tap(key('match-lines'));
      expect(key('supplier-apply'), findsOneWidget);
      expect(w.learning.suppliers.isNotEmpty, isFalse);
      await tap(key('supplier-apply'));
      expect(key('purchase-comparison-0'), findsOneWidget);
      expect(find.textContaining('SUP-PREV'), findsOneWidget);
      expect(find.textContaining('Unit cost +50%'), findsOneWidget);
      expect(find.textContaining('Quantity differs threefold'), findsOneWidget);
      await tap(key('save-reviewed-matches'));
      expect(find.textContaining('100% matched before review'), findsOneWidget);
      final stats = w.learning.suppliers.summaries('demo/oyudent').single;
      expect(stats.hasLayout, isTrue);
      expect(stats.reviewed, 1);
      await tap(key('paste-data'));
      await tap(key('match-lines'));
      await tap(find.text('Replace'));
      expect(find.textContaining('Check the saved columns'), findsOneWidget);
      t.view.physicalSize = const Size(360, 800);
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      await tap(key('supplier-apply'));
      expect(key('purchase-comparison-0'), findsOneWidget);
      expect(jsonEncode(w.book), before);
    },
  );
}
