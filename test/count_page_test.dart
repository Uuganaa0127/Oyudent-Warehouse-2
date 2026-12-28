import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

Finder key(String name) => find.byKey(ValueKey(name));

Future<void> tap(WidgetTester t, Finder f) async {
  await t.ensureVisible(f.first);
  await t.pumpAndSettle();
  await t.tap(f.first);
  await t.pumpAndSettle();
}

Future<void> enter(WidgetTester t, String id, String value) async {
  await t.ensureVisible(key(id));
  await t.pumpAndSettle();
  await t.enterText(key(id), value);
  await t.pumpAndSettle();
}

Future<void> start(WidgetTester t, Workspace w, double width) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 850);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
  await t.pumpWidget(WarehouseApp(model: w));
  await t.pumpAndSettle();
  if (width < 930) await tap(t, find.byTooltip(w.mn ? 'Цэс' : 'Menu'));
  await tap(t, find.text(w.mn ? 'Тооллого' : 'Stock count'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final f = FontLoader('Warehouse');
    for (final file in ['Regular', 'Medium', 'Bold', 'Black']) {
      f.addFont(rootBundle.load('assets/fonts/Roboto-$file.ttf'));
    }
    await f.load();
  });
  for (final width in [320.0, 1280.0]) {
    testWidgets(
      'Count by brand, then variant, keeping missing item requests at $width',
      (t) async {
        final w = Workspace(StockBook.demo())..mn = width < 700;
        final a = w.items.firstWhere((i) => i.ref == 'YZ-ST-A2-18');
        final b = w.items.firstWhere((i) => i.ref == 'YZ-ST-A3-16');
        final other = w.items.firstWhere((i) => i.ref == 'MED-4904');
        final newVariant = w.book.registerCatalog(
          name: 'Count sample',
          category: 'Equipment',
          manufacturer: 'vita',
          first: const VariantInput(label: 'XL', ref: 'COUNT-XL'),
        );
        await start(t, w, width);
        await tap(t, key('count-brand'));
        await enter(t, 'search-count-brand', 'vita');
        await tap(t, key('option-count-brand-VITA'));
        expect(key('count-item-${a.id}'), findsOneWidget);
        expect(key('count-item-${b.id}'), findsOneWidget);
        expect(key('count-item-${other.id}'), findsNothing);
        expect(key('count-new-${newVariant.id}'), findsOneWidget);
        await enter(t, 'count-search', other.ref);
        await t.testTextInput.receiveAction(TextInputAction.done);
        await t.pumpAndSettle();
        expect(key('amount'), findsNothing);
        expect(key('count-item-${other.id}'), findsNothing);
        await enter(t, 'count-search', 'Missing product');
        await tap(t, key('product-request'));
        expect(
          t.widget<TextFormField>(key('request-name')).initialValue,
          'Missing product',
        );
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        await tap(t, find.text(w.mn ? 'Шүүлтүүр арилгах' : 'Clear filters'));
        expect(key('count-item-${other.id}'), findsOneWidget);
        expect(w.requests, isEmpty);
        expect(w.counts.draft(w.branch), isEmpty);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'A count compares against the selected shelf and never the other shelf or branch',
    (t) async {
      final w = Workspace(StockBook.demo());
      final first = w.items.first;
      final before = first.qty;
      final sibling = w.book.addLot(
        branch: w.branch,
        spec: first.spec,
        shelf: 'N-008',
        lot: first.lot,
        expiry: first.expiry,
        price: first.price,
        minimum: 0,
      );
      w.book.apply(itemId: sibling.id, type: ActionType.receive, quantity: 7);
      final centech = w.book.items.firstWhere(
        (i) => i.branch == Branch.centech && i.spec == first.spec,
      );
      final other = centech.qty;
      await start(t, w, 1280);
      await enter(t, 'count-search', '${first.lot} N-008');
      expect(key('count-item-${first.id}'), findsNothing);
      await tap(t, key('count-item-${sibling.id}'));
      await enter(t, 'amount', '4');
      await enter(t, 'count-minimum', '3');
      expect(t.widget<Text>(key('count-difference')).data, '-3');
      expect(sibling.qty, 7);
      await tap(t, key('confirm-operation'));
      expect(sibling.qty, 7);
      expect(sibling.minimum, 0);
      expect(w.counts.draft(w.branch).single.delta, -3);
      await tap(t, key('submit-count'));
      expect(sibling.qty, 7);
      expect(w.counts.pending(w.branch), isNotNull);
      await tap(t, key('approve-count'));
      expect(sibling.qty, 4);
      expect(sibling.minimum, 3);
      expect(first.qty, before);
      expect(centech.qty, other);
      expect(w.log.first.delta, -3);
      expect(w.log.first.type, ActionType.count);
      await tap(t, find.text('Differences'));
      expect(key('count-item-${sibling.id}'), findsOneWidget);
      expect(key('count-item-${first.id}'), findsNothing);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'A shelf correction survives review and applies once on approval',
    (t) async {
      final w = Workspace(StockBook.demo());
      final row = w.items.first;
      final originalShelf = row.shelf;
      final count = row.qty, rowCount = w.items.length;
      final other = w.book.items.firstWhere(
        (i) => i.branch == Branch.centech && i.spec == row.spec,
      );
      await start(t, w, 1280);
      await tap(t, key('count-item-${row.id}'));
      await tap(t, key('count-shelf'));
      await enter(t, 'search-count-shelf', 'B-01');
      await tap(t, key('option-count-shelf-B-01'));
      expect(find.textContaining('After approval'), findsOneWidget);
      await enter(t, 'amount', '$count');
      await tap(t, key('confirm-operation'));
      final draft = w.counts.draft(w.branch).single;
      expect(draft.previousShelf, originalShelf);
      expect(draft.shelf, 'B-01');
      expect(draft.delta, 0);
      expect(row.shelf, originalShelf);
      await tap(t, key('submit-count'));
      await tap(t, key('reject-count'));
      expect(row.shelf, originalShelf);
      expect(w.counts.draft(w.branch).single.shelf, 'B-01');
      await tap(t, key('submit-count'));
      expect(row.shelf, originalShelf);
      await tap(t, key('approve-count'));
      expect(row.shelf, 'B-01');
      expect(row.qty, count);
      expect(w.items, hasLength(rowCount));
      expect(other.shelf, originalShelf);
      expect(w.log.first.note, contains('$originalShelf → B-01'));
      expect(w.log.first.delta, 0);
      final restored = CountBatches.fromJson(w.counts.toJson());
      final line = restored.history(w.branch).first.entries.single;
      expect(line.previousShelf, originalShelf);
      expect(line.shelf, 'B-01');
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'Count a new catalog variant by barcode with one generated lot on a searched shelf',
    (t) async {
      final w = Workspace(StockBook.demo())..mn = true;
      final v = w.book.registerCatalog(
        name: 'Sample',
        category: 'Equipment',
        first: const VariantInput(label: 'M', barcode: '998800451'),
      );
      final lot = w.book.nextLot();
      await start(t, w, 320);
      await enter(t, 'count-search', '998800451');
      final draftKey = 'count:${w.branch.name}:new-${v.id}';
      w.drafts[draftKey] = {'net': '1000', 'gross': '1100'};
      await tap(t, key('count-new-${v.id}'));
      await tap(t, key('count-shelf'));
      await enter(t, 'search-count-shelf', 'A-01');
      await tap(t, key('option-count-shelf-A-01'));
      expect(key('count-gross'), findsNothing);
      expect(key('count-net'), findsNothing);
      expect(t.widget<TextField>(key('count-cost')).controller!.text, '1000');
      await enter(t, 'count-cost', '2000');
      await enter(t, 'count-sale-net', '3200');
      expect(
        t.widget<TextField>(key('count-sale-gross')).controller!.text,
        '3520',
      );
      expect(w.drafts[draftKey]['cost'], '2000');
      expect(w.drafts[draftKey], isNot(contains('gross')));
      await enter(t, 'amount', '5');
      await enter(t, 'count-expiry', '2029-02-31');
      await tap(t, key('confirm-operation'));
      expect(w.items.where((i) => i.spec == v), isEmpty);
      await enter(t, 'count-expiry', '2029-02-28');
      await tap(t, key('confirm-operation'));
      expect(w.items.where((i) => i.spec == v), isEmpty);
      await tap(t, key('submit-count'));
      expect(w.items.where((i) => i.spec == v), isEmpty);
      await tap(t, key('reject-count'));
      expect(w.items.where((i) => i.spec == v), isEmpty);
      await tap(t, key('submit-count'));
      await tap(t, key('approve-count'));
      final saved = w.items.singleWhere((i) => i.spec == v);
      expect(saved.lot, lot);
      expect(saved.shelf, 'A-01');
      expect(saved.expiry, DateTime(2029, 2, 28));
      expect(saved.qty, 5);
      expect(saved.price, 2000);
      expect(saved.lotSaleNet, 3200);
      expect(
        StockBook.fromJson(w.book.toJson()).item(saved.id).lotSaleNet,
        3200,
      );
      expect(w.counts.history(w.branch).map((r) => r.approved), [true, false]);
      await tap(t, key('count-history'));
      expect(find.textContaining('SC-0001'), findsOneWidget);
      expect(find.textContaining('SC-0002'), findsOneWidget);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'A partial form, batch and decision survive restart without early stock changes',
    (t) async {
      String? saved;
      final w = Workspace(StockBook.demo(), save: (s) async => saved = s);
      final item = w.items.first, before = item.qty;
      await start(t, w, 1280);
      await tap(t, key('count-item-${item.id}'));
      await enter(t, 'amount', '89');
      await enter(t, 'count-note', 'Opened box');
      await w.flushDrafts();
      final restored = Workspace(StockBook.demo(), save: (s) async => saved = s)
        ..restore(saved!);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await start(t, restored, 1280);
      await tap(t, key('resume-count:${w.branch.name}:${item.id}'));
      expect(t.widget<TextField>(key('amount')).controller!.text, '89');
      expect(find.text('Opened box'), findsOneWidget);
      await tap(t, key('confirm-operation'));
      expect(restored.drafts, isEmpty);
      await restored.pending;
      final draft = Workspace(StockBook.demo())..restore(saved!);
      expect(draft.counts.draft(w.branch).single.quantity, 89);
      expect(draft.book.item(item.id).qty, before);
      await tap(t, key('submit-count'));
      await restored.pending;
      final request = Workspace(StockBook.demo(), save: (s) async => saved = s)
        ..restore(saved!);
      expect(
        request.counts.pending(w.branch)!.entries.single.note,
        'Opened box',
      );
      expect(request.book.item(item.id).qty, before);
      request.branch = Branch.centech;
      expect(() => request.counts.approve(request), throwsStateError);
      request.branch = w.branch;
      request.counts.approve(request);
      expect(() => request.counts.approve(request), throwsStateError);
      request.commit();
      await request.pending;
      final approved = Workspace(StockBook.demo())..restore(saved!);
      expect(approved.book.item(item.id).qty, 89);
      expect(approved.counts.history(w.branch).single.approved, true);
      expect(approved.counts.history(Branch.centech), isEmpty);
      expect(approved.counts.pending(w.branch), isNull);
      expect(t.takeException(), isNull);
    },
  );

  test('A stale row blocks the entire batch including a new shelf lot', () {
    final w = Workspace(StockBook.demo()), b = w.branch;
    final first = w.items.first, second = w.items[1];
    CountEntry line(Item row, {bool fresh = false}) => CountEntry(
      id: fresh ? 'fresh' : row.id,
      itemId: fresh ? null : row.id,
      variantId: row.spec.id,
      name: row.name,
      ref: row.ref,
      shelf: row.shelf,
      lot: fresh ? 'NEW-32' : row.lot,
      expiry: row.expiry,
      price: row.price,
      minimum: 11,
      before: fresh ? 0 : row.qty,
      previousMinimum: row.minimum,
      movements: w.log.where((m) => m.itemId == row.id).length,
      quantity: 42,
      note: '',
      time: DateTime.now(),
    );
    w.counts.stage(w, line(first));
    w.counts.stage(w, line(second));
    w.counts.stage(w, line(second, fresh: true));
    w.counts.submit(w);
    expect(w.counts.pending(b)!.entries, hasLength(3));
    w.book.apply(itemId: first.id, type: ActionType.receive, quantity: 2);
    final before = jsonEncode(w.book.toJson());
    expect(() => w.counts.approve(w), throwsStateError);
    expect(jsonEncode(w.book.toJson()), before);
    expect(w.counts.history(b), isEmpty);
    w.counts.reject(w);
    expect(() => w.counts.submit(w), throwsStateError);
    w.counts.stage(w, line(first));
    w.counts.submit(w);
    w.counts.approve(w);
    expect(first.qty, 42);
    expect(second.qty, 42);
    expect(second.minimum, 11);
    expect(w.items.last.lot, 'NEW-32');
    expect(w.items.last.qty, 42);
    expect(w.counts.history(b).map((r) => r.approved), [true, false]);
    expect(
      w.counts.history(b).last.entries.last.before,
      isNot(w.counts.history(b).first.entries.last.before),
    );
  });

  testWidgets(
    'Photographed product request survives a restart in its own branch',
    (t) async {
      String? saved;
      final bytes = raster.encodePng(raster.Image(width: 12, height: 8));
      final w = Workspace(
        StockBook.demo(),
        save: (s) async {
          saved = s;
        },
        pick: () async => [bytes],
      );
      final count = w.book.products.length;
      await start(t, w, 390);
      await enter(t, 'count-search', 'Unknown part');
      await tap(t, key('product-request'));
      await enter(t, 'request-note', 'Lot A845');
      await t.ensureVisible(key('choose-photos'));
      await t.pumpAndSettle();
      await t.runAsync(() async {
        await t.tap(key('choose-photos'));
        for (int n = 0; n < 150; n++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await t.pump();
          if (key('remove-photo-0').evaluate().isNotEmpty) break;
        }
      });
      await t.pumpAndSettle();
      expect(key('remove-photo-0'), findsOneWidget);
      await tap(t, find.byTooltip('Close'));
      await w.flushDrafts();
      expect(w.pendingProducts, isEmpty);
      expect(find.text('Resume request'), findsOneWidget);
      final resumed = Workspace(StockBook.demo(), save: (s) async => saved = s)
        ..restore(saved!);
      await t.pumpWidget(const SizedBox.shrink());
      await t.pumpAndSettle();
      await start(t, resumed, 390);
      await tap(t, key('product-request'));
      expect(find.text('Unknown part'), findsOneWidget);
      expect(find.text('Lot A845'), findsOneWidget);
      expect(key('remove-photo-0'), findsOneWidget);
      await tap(t, key('send-request'));
      await resumed.pending;
      expect(resumed.book.products, hasLength(count));
      expect(resumed.drafts, isEmpty);
      final restored = Workspace(StockBook.demo())..restore(saved!);
      final request = restored.pendingProducts.single;
      expect(request.name, 'Unknown part');
      expect(request.note, 'Lot A845');
      expect(raster.decodeJpg(base64Decode(request.photos.single))!.width, 12);
      restored.branch = Branch.centech;
      expect(restored.pendingProducts, isEmpty);
      await tap(t, key('product-request'));
      await enter(t, 'request-name', 'Delete me');
      expect(resumed.drafts, contains('productrequest:oyudent'));
      await tap(t, key('discard-product-request'));
      await resumed.pending;
      expect(resumed.drafts, isEmpty);
      expect(resumed.pendingProducts, hasLength(1));
      expect(t.takeException(), isNull);
    },
  );
}
