import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/learning.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/receipt_draft.dart';
import 'package:oyudent_warehouse/stock.dart';

const _hardware = (reader: true, trainer: false, gpu: 'RTX 3060');
const _printed = 'EXT-71 | Smooth resin 4 g | 1 | LOT-100 | 2028-07-01 | 5200';
const _catalog = 'VM9-A2-12';
ReceiptRow _row(StockBook book, [String text = _printed]) =>
    ReceiptDraft.parse(text, book, Branch.oyudent).rows.single;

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
    'Exact recall is opt-in, local and independent of the GPU trainer',
    () async {
      String? saved;
      final w = Workspace(
        StockBook.demo(),
        hardware: _hardware,
        save: (value) async {
          saved = value;
        },
      )..localAI = true;
      final choice = _row(w.book)..ref = _catalog;
      w.learnReviewed([choice]);
      expect(w.learning.examples, isEmpty);
      w.learning.enabled = true;
      w.learnReviewed([choice], manufacturer: ' v i t a ');
      await w.pending;
      expect(w.trainingActive, isFalse);
      expect(w.learning.active, isNull);
      expect(w.learning.busy, isFalse);
      expect(w.learning.failed, isFalse);
      final data = jsonDecode(saved!)['learning'];
      expect(jsonEncode(data), isNot(contains('LOT-100')));
      expect(jsonEncode(data), isNot(contains('5200')));
      final restored = Workspace(StockBook.empty(), hardware: _hardware)
        ..restore(saved!);
      final memory = restored.learning;
      expect(restored.matchingActive, isTrue);
      final next = _row(
        restored.book,
        'ext-71 | Smooth   RESIN 4 g | 7 | LOT-200 | 2029-05-01 | 5100',
      );
      expect(
        memory.suggest(next, restored.book, manufacturer: 'VITA')?.ref,
        _catalog,
      );
      expect(next.ref, isEmpty);
      expect(next.quantity, '7');
      expect(next.lot, 'LOT-200');
      expect(next.price, '5100');
      expect(
        memory.suggest(next, restored.book, manufacturer: 'Other'),
        isNull,
      );
      next.parent = restored.book.variants
          .firstWhere((v) => v.ref == 'ASA-0601')
          .product;
      expect(memory.suggest(next, restored.book), isNull);
      next.parent = null;
      memory.stop();
      expect(memory.suggest(next, restored.book), isNull);
    },
  );

  test('Only reviewed structured fields qualify and the printed code is distinct from the name', () {
    final book = StockBook.demo();
    final memory = MatchLearning()..enabled = true;
    final choice = _row(book)..ref = _catalog;
    expect(memory.collect([choice], book, manufacturer: 'Other'), isFalse);
    expect(memory.collect([choice..ambiguous = true], book), isFalse);
    choice
      ..ambiguous = false
      ..conflict = 'OCR';
    expect(memory.collect([choice], book), isFalse);
    expect(memory.collect([choice..confirmed = true], book), isTrue);
    for (final other in [
      _row(book, 'EXT-72 | Smooth resin 4 g | 2'),
      _row(book, 'EXT-71 | Smooth resin 5 g | 2'),
      _row(book, 'EXT-71 Smooth | resin 4 g | 2'),
      _row(book, 'EXT-71 Smooth resin 4 g'),
      _row(book)..ref = 'ASA-0601',
      _row(book)..ambiguous = true,
      _row(book)..conflict = 'AI',
    ]) {
      expect(memory.suggest(other, book), isNull);
    }
    final legacy = MatchLearning.fromJson({
      'enabled': true,
      'examples': memory.examples,
    });
    expect(legacy.suggest(_row(book), book), isNull);
    expect(legacy.collect([choice], book), isTrue);
    expect(legacy.suggest(_row(book), book)?.ref, _catalog);
  });

  test('Changed catalog owners, duplicate variant codes and conflicting reviews suppress recall', () {
    final book = StockBook.demo();
    final memory = MatchLearning()..enabled = true;
    final approved = _row(book)..ref = _catalog;
    expect(memory.collect([approved], book), isTrue);
    final original = book.variants.singleWhere((v) => v.ref == _catalog);
    final changed = book.toJson();
    (changed['products'] as List).firstWhere(
      (r) => r['id'] == original.product.id,
    )['manufacturer'] = 'Other';
    final differentBrand = StockBook.fromJson(changed);
    expect(memory.suggest(_row(differentBrand), differentBrand), isNull);
    final duplicate = book.toJson();
    (duplicate['variants'] as List).add({
      ...original.toJson(),
      'id': 'new-duplicate',
    });
    final duplicateCode = StockBook.fromJson(duplicate);
    expect(memory.suggest(_row(duplicateCode), duplicateCode), isNull);
    expect(memory.collect([approved], duplicateCode), isFalse);
    final conflict = _row(book)..ref = 'ASA-0601';
    expect(memory.collect([approved, conflict], book), isTrue);
    expect(memory.suggest(_row(book), book), isNull);
    expect(memory.remembered, isEmpty);
  });

  testWidgets('An exact suggestion requires a tap and never posts an invoice', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1250, 900);
    addTearDown(t.view.reset);
    final w = Workspace(StockBook.demo(), hardware: _hardware)..localAI = true;
    await t.pumpWidget(WarehouseApp(model: w));
    await t.pumpAndSettle();
    Finder key(String value) => find.byKey(ValueKey(value));
    Future<void> tap(Finder f) async {
      await t.ensureVisible(f.first);
      await t.pumpAndSettle();
      await t.tap(f.first);
      await t.pumpAndSettle();
    }

    await tap(find.text('Receipts'));
    expect(find.text('Remember reviewed matches'), findsOneWidget);
    expect(w.matchingActive, isFalse);
    await tap(key('gpu-learning'));
    expect(w.matchingActive, isTrue);
    expect(w.trainingActive, isFalse);
    w.learnReviewed([_row(w.book)..ref = _catalog]);
    await t.pumpAndSettle();
    expect(find.text('1 saved · Exact matches only'), findsOneWidget);
    expect(find.text('Train now'), findsNothing);
    final initial = jsonEncode(w.book);
    await tap(find.text('New receipt'));
    await tap(key('paste-data'));
    await t.enterText(
      key('import-text'),
      'Invoice: L-88\nManufacturer: VITA\n$_printed',
    );
    await tap(key('match-lines'));
    expect(key('learned-0'), findsOneWidget);
    expect(find.textContaining('Use reviewed match'), findsOneWidget);
    expect(find.text('Registered variant'), findsNothing);
    await tap(key('learned-0'));
    expect(find.text('Registered variant'), findsOneWidget);
    expect(key('learned-0'), findsNothing);
    expect(jsonEncode(w.book), initial);
    expect(t.takeException(), isNull);
  });
}
