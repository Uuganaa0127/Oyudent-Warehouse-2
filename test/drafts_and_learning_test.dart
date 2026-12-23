import 'dart:convert';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/learning.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final f = FontLoader('Warehouse');
    for (final file in ['Regular', 'Medium', 'Bold', 'Black']) {
      f.addFont(rootBundle.load('assets/fonts/Roboto-$file.ttf'));
    }
    await f.load();
  });
  test('Only confirmed data updates learning, previous model survives restore and rollback', () {
    final w = Workspace(StockBook.demo());
    final one = w.book.variants.first, two = w.book.variants.last;
    final row = ReceiptDraft.parse(
      'EXT-1 | Viscous resin A1 | 3',
      w.book,
      w.branch,
    ).rows.first;
    row.ref = one.ref;
    row.conflict = 'AI';
    final state = MatchLearning()..enabled = true;
    expect(state.collect([row], w.book), false);
    row.confirmed = true;
    expect(state.collect([row], w.book), true);
    expect(state.collect([row], w.book), false);
    Map<String, dynamic> model(String id) => {
      'rows': state.examples.keys.toList(),
      'classes': [id],
      'weights': [
        [.925],
      ],
    };
    state.active = model(one.id);
    row.ref = two.ref;
    expect(state.collect([row], w.book), true);
    expect(state.examples.length, 1);
    state.previous = state.active;
    state.active = model(two.id);
    row.ref = '';
    final saved = MatchLearning.fromJson(
      jsonDecode(jsonEncode(state.toJson())),
    );
    expect(saved.suggest(row, w.book), same(two));
    saved.rollback();
    expect(saved.suggest(row, w.book), same(one));
    saved.stop();
    expect(saved.suggest(row, w.book), isNull);
  });

  testWidgets(
    'Device without GPU keeps manual import and restores receipt and POS drafts after restart',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1280, 870);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      Finder k(String key) => find.byKey(ValueKey(key));
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.first);
        await t.pumpAndSettle();
        await t.tap(f.first);
        await t.pumpAndSettle();
      }

      String? data;
      Workspace make() => Workspace(
        StockBook.demo(),
        save: (s) async {
          data = s;
        },
      );
      var w = make();
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      final first = w.items.first;
      final before = first.qty;
      await tap(find.text('Receipts'));
      expect(t.widget<Switch>(k('ai-switch')).onChanged, isNull);
      await tap(find.text('New receipt'));
      await t.enterText(k('invoice-number'), 'HOLD-234');
      await tap(k('invoice-manufacturer'));
      await tap(k('option-manufacturer-VITA'));
      await t.enterText(k('receipt-scanner'), first.ref);
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(w.items.first.qty, before);
      await tap(find.text('Transfers'));
      await tap(find.text('New transfer'));
      await tap(k('transfer-add-${first.id}'));
      await t.enterText(k('transfer-qty-${first.id}'), '2');
      await t.pumpAndSettle();
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await w.flushDrafts();
      expect(w.drafts.length, 2);
      await t.pumpWidget(const SizedBox.shrink());
      w = make()..restore(data!);
      await t.pumpWidget(WarehouseApp(model: w));
      await t.pumpAndSettle();
      await tap(find.text('Receipts'));
      await tap(find.text('New receipt'));
      expect(find.text('Draft restored'), findsOneWidget);
      expect(
        t.widget<TextField>(k('invoice-number')).controller!.text,
        'HOLD-234',
      );
      await tap(k('post-invoice'));
      expect(w.drafts.length, 1);
      expect(
        w.invoices.incoming(w.branch, query: 'HOLD-234').single.quantity,
        1,
      );
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap(find.text('Transfers'));
      await tap(find.text('New transfer'));
      expect(find.text('Draft restored'), findsOneWidget);
      expect(
        t.widget<TextField>(k('transfer-qty-${first.id}')).controller!.text,
        '2',
      );
      await tap(k('transfer-review'));
      await tap(k('transfer-post'));
      expect(w.drafts, isEmpty);
      expect(w.book.item(first.id).qty, before - 2);
    },
  );
}
