import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/warehouse_art.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('3D column projection preserves the physical shelf addresses and stored plan', () {
    final original = WarehousePlan.arranged([
      'C-1-3',
      'C-1-1',
      'C-1-2',
      'C-2-2',
      'C-2-10',
      'O-1-1',
      'BOX',
    ]);
    final before = jsonEncode(original.toJson());
    final scene = original.columnView();
    expect(scene.positions, hasLength(4));
    expect(scene.levelCodes('C-1-1'), ['C-1-1', 'C-1-2', 'C-1-3']);
    expect(scene.rackFor('C-1-3'), 'C-1-1');
    expect(scene.rackTitle('C-1-1'), 'C-1');
    expect(scene.levelCodes('C-2-2'), ['C-2-2', 'C-2-10']);
    expect(scene.codes, unorderedEquals(original.codes));
    expect(jsonEncode(original.toJson()), before);
  });
  const o = Branch.oyudent, c = Branch.centech;
  test(
    'Large shelf directories preserve branch ownership and code uniqueness',
    () {
      final sites = Locations();
      final book = StockBook.empty();
      for (var i = 0; i < 2500; i++) {
        sites.addShelf(o, book, Locations.main, 'Rack-$i');
      }
      expect(sites.shelves(o, book), hasLength(2500));
      expect(
        () => sites.addShelf(o, book, Locations.main, ' rack-2432 '),
        throwsArgumentError,
      );
      sites.addShelf(c, book, Locations.main, 'Rack-2432');
      expect(sites.shelves(c, book), ['Rack-2432']);
    },
  );
  setUpAll(() async {
    final font = FontLoader('Warehouse');
    for (final file in ['Regular', 'Medium', 'Bold', 'Black']) {
      font.addFont(rootBundle.load('assets/fonts/Roboto-$file.ttf'));
    }
    await font.load();
  });
  test('Old stock, new sites, duplicate codes, additional lots and branch isolation', () {
    final book = StockBook.demo();
    final sites = Locations.fromJson({});
    expect(sites.shelves(o, book).where((s) => s == 'A-01'), hasLength(1));
    expect(sites.warehouseFor(o, 'A-01'), Locations.main);
    sites.addWarehouse(o, '  Annex  ', address: 'Office 1');
    expect(() => sites.addWarehouse(o, 'annex'), throwsArgumentError);
    expect(
      () => sites.addShelf(o, book, 'Annex', 'a-01 '),
      throwsArgumentError,
    );
    sites.addShelf(o, book, 'Annex', 'Z-12');
    expect(
      () => sites.addShelf(o, book, Locations.main, 'z-12'),
      throwsArgumentError,
    );
    expect(sites.shelves(c, book), isNot(contains('Z-12')));
    expect(sites.warehouses(c), [Locations.main]);
    sites.addShelf(c, book, Locations.main, 'Z-12');
    book.addLot(
      branch: o,
      spec: book.items.first.spec,
      shelf: 'z-12',
      lot: 'Extra',
      price: 200,
      minimum: 1,
    );
    final restored = Locations.fromJson(jsonDecode(jsonEncode(sites.toJson())));
    expect(restored.shelves(o, book, warehouse: 'Annex'), ['Z-12']);
    expect(restored.warehouseFor(o, 'z-12'), 'Annex');
    expect(restored.warehouseFor(c, 'Z-12'), Locations.main);
    expect(restored.address(o, 'Annex'), 'Office 1');
    expect(restored.toJson(), sites.toJson());
  });

  test('Edited warehouse positions survive new shelf codes and remain branch scoped', () {
    final sites = Locations(), stock = StockBook.demo();
    sites.addWarehouse(o, 'Spare');
    sites.addShelf(o, stock, 'Spare', 'Z-01');
    sites.addShelf(o, stock, 'Spare', 'Z-02');
    final plan = sites.layout(o, stock, 'Spare');
    final full = plan.copy()..sync(['Z-01', 'Z-02', 'Z-03']);
    expect(full.rows, plan.rows + 1);
    expect(
      () => sites.saveLayout(
        o,
        stock,
        'Spare',
        full,
        additions: ['Z-03', ' z-01 '],
      ),
      throwsArgumentError,
    );
    expect(sites.shelves(o, stock, warehouse: 'Spare'), ['Z-01', 'Z-02']);
    expect(plan.move('Z-01', (1, 0)), isTrue);
    expect(plan.at((0, 0)), 'Z-02');
    expect(plan.resize(1, 1), isFalse);
    expect(plan.resize(4, 3), isTrue);
    plan.walls.add((2, 3, true));
    expect(plan.resize(4, 2), isFalse);
    plan.levels['Z-01'] = 6;
    expect(plan.dimensions(1200, 780, 'Z-01', 168, 70), isTrue);
    sites.saveLayout(o, stock, 'Spare', plan);
    sites.addShelf(o, stock, 'Spare', 'X-00');
    final saved = Locations.fromJson(jsonDecode(jsonEncode(sites.toJson())));
    final restored = saved.layout(o, stock, 'Spare');
    expect(restored.tiers('Z-01'), 6);
    expect(restored.widthCm, 1200);
    expect(restored.depthCm, 780);
    expect(restored.rackWidth('Z-01'), 168);
    expect(restored.rackDepth('Z-01'), 70);
    expect(restored.at((0, 0)), 'Z-02');
    expect(restored.at((1, 0)), 'Z-01');
    expect(restored.positions.values.toSet(), hasLength(3));
    expect(restored.walls, contains((2, 3, true)));
    expect(saved.layout(c, stock, Locations.main).walls, isEmpty);
    expect(saved.layout(o, stock, Locations.main).walls, isEmpty);
  });

  test(
    'Deleting a rack protects all levels and preserves other bays and walls',
    () {
      final sites = Locations(), book = StockBook.demo();
      sites.addWarehouse(o, 'Annex');
      sites.addShelf(o, book, 'Annex', 'Spare');
      sites.addShelf(c, book, Locations.main, 'O-7-1');
      final plan = sites.layout(o, book, 'Annex')
        ..addRack('O-7-1', numberedLevels: 3)
        ..addRack('O-8-1', numberedLevels: 2);
      plan.sizes['O-7-1'] = (130, 66);
      plan.walls.add((0, 0, true));
      sites.saveLayout(
        o,
        book,
        'Annex',
        plan,
        additions: [...plan.levelCodes('O-7-1'), ...plan.levelCodes('O-8-1')],
      );
      final before = jsonEncode(sites.toJson());
      final edited = plan.copy()..removeRack(' o-7-2 ');
      expect(edited.sizes, isNot(contains('O-7-1')));
      expect(edited.levels, isNot(contains('O-7-1')));
      expect(edited.numbered, isNot(contains('O-7-1')));
      expect(
        () => sites.saveLayout(
          o,
          book,
          'Annex',
          edited,
          additions: ['New'],
          removeRacks: ['O-7-1'],
          reserved: [' o-7-3 '],
        ),
        throwsStateError,
      );
      expect(jsonEncode(sites.toJson()), before);
      expect(
        () => sites.saveLayout(
          o,
          book,
          Locations.main,
          edited,
          removeRacks: ['O-7-1'],
        ),
        throwsArgumentError,
      );
      expect(jsonEncode(sites.toJson()), before);
      sites.saveLayout(o, book, 'Annex', edited, removeRacks: ['O-7-1']);
      final copy = Locations.fromJson(jsonDecode(jsonEncode(sites.toJson())));
      expect(copy.shelves(o, book, warehouse: 'Annex'), [
        'O-8-1',
        'O-8-2',
        'Spare',
      ]);
      final saved = copy.layout(o, book, 'Annex');
      expect(saved.positions, edited.positions);
      expect(saved.walls, plan.walls);
      expect(copy.shelves(c, book), contains('O-7-1'));
      copy.addShelf(o, book, Locations.main, 'O-7-2');
      expect(copy.warehouseFor(o, 'O-7-2'), Locations.main);
    },
  );

  for (final (branch, prefix, width) in [(o, 'O', 320.0), (c, 'C', 1280.0)]) {
    testWidgets(
      '$prefix numbered levels share one bay and are individually searchable',
      (tester) async {
        tester.view.physicalSize = Size(width, 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        String? snapshot;
        final model = Workspace(
          StockBook.demo(),
          save: (s) async => snapshot = s,
        )..branch = branch;
        final sites = model.locations;
        sites.addShelf(branch, model.book, Locations.main, '$prefix-8-1');
        sites.addShelf(branch, model.book, Locations.main, '$prefix-8-2');
        final old = sites.layout(branch, model.book, Locations.main);
        await tester.pumpWidget(WarehouseApp(model: model));
        await tester.pumpAndSettle();
        Finder k(String key) => find.byKey(ValueKey(key));
        Future<void> tap(Finder f) async {
          await tester.ensureVisible(f);
          await tester.pumpAndSettle();
          await tester.tap(f);
          await tester.pumpAndSettle();
        }

        if (width < 930) await tap(find.byTooltip('Menu'));
        await tap(find.text('Warehouses'));
        expect(find.text('Demo · This device'), findsOneWidget);
        await tap(find.text('Add shelf'));
        expect(find.text('$prefix-1-1-1'), findsOneWidget);
        expect(find.text('$prefix-1-1-3'), findsOneWidget);
        await tap(k('shelf-levels'));
        await tap(find.text('2').last);
        expect(find.text('$prefix-1-1-3'), findsNothing);
        await tap(k('location-save'));
        final plan = sites.layout(branch, model.book, Locations.main);
        expect(plan.positions.length, old.positions.length + 1);
        expect(plan.rackFor('$prefix-1-1-2'), '$prefix-1-1-1');
        expect(plan.rackFor('$prefix-8-2'), '$prefix-8-2');
        expect(plan.rackFor('$prefix-1-1-3'), isNull);
        expect(plan.tiers('$prefix-1-1-1'), 2);
        expect(model.shelves, containsAll(['$prefix-1-1-1', '$prefix-1-1-2']));
        final lot = model.book.addLot(
          branch: branch,
          spec: model.book.items.first.spec,
          shelf: '$prefix-1-1-2',
          lot: 'FIND-LEVEL-TWO',
          price: 5,
          minimum: 1,
        );
        model.commit();
        await tester.pumpAndSettle();
        await tap(k('delete-shelf'));
        expect(find.text('Shelf in use'), findsOneWidget);
        expect(
          find.textContaining('Inventory records still use $prefix-1-1-2'),
          findsOneWidget,
        );
        expect(k('confirm-delete-shelf'), findsNothing);
        await tap(k('cancel-delete-shelf'));
        expect(k('locate-${lot.id}'), findsNothing);
        await tap(k('level-$prefix-1-1-2'));
        expect(k('locate-${lot.id}'), findsOneWidget);
        await tester.enterText(k('location-search'), 'FIND-LEVEL-TWO');
        await tester.pumpAndSettle();
        expect(find.textContaining('$prefix-1-1-2   ·'), findsOneWidget);
        await tap(k('edit-walls'));
        expect(find.text('Add wall'), findsOneWidget);
        expect(find.text('Remove wall'), findsOneWidget);
        await tap(k('layers-more'));
        await tap(k('plan-add-shelf'));
        expect(find.text('$prefix-1-2-1'), findsOneWidget);
        await tap(k('draft-shelf-apply'));
        await tap(k('save-layout'));
        await model.pending;
        final read = Workspace(StockBook.demo())..restore(snapshot!);
        final saved = read.locations.layout(branch, read.book, Locations.main);
        expect(saved.positions.length, old.positions.length + 2);
        expect(saved.tiers('$prefix-1-1-1'), 3);
        expect(saved.rackFor('$prefix-1-2-3'), '$prefix-1-2-1');
        expect(
          read.locations.shelves(branch, read.book),
          containsAll(['$prefix-1-1-3', '$prefix-1-2-3']),
        );
        expect(
          read.book.items.singleWhere((i) => i.id == lot.id).shelf,
          '$prefix-1-1-2',
        );
        await tester.enterText(k('location-search'), '$prefix-1-2-2');
        await tester.pumpAndSettle();
        await tap(k('edit-layout'));
        await tap(k('plan-delete-shelf'));
        expect(
          find.textContaining('$prefix-1-2-1 · $prefix-1-2-2 · $prefix-1-2-3'),
          findsOneWidget,
        );
        await tap(k('confirm-delete-shelf'));
        expect(find.textContaining('Shelves to delete'), findsOneWidget);
        await tap(k('plan-undo'));
        expect(find.textContaining('Shelves to delete'), findsNothing);
        await tap(k('plan-delete-shelf'));
        await tap(k('confirm-delete-shelf'));
        await tap(k('plan-cancel'));
        expect(model.shelves, contains('$prefix-1-2-3'));
        await tap(k('edit-layout'));
        await tap(k('plan-delete-shelf'));
        await tap(k('confirm-delete-shelf'));
        await tap(k('plan-close'));
        expect(model.shelves, contains('$prefix-1-2-3'));
        await tap(k('delete-shelf'));
        expect(find.text('Unsaved layout'), findsOneWidget);
        await tap(find.text('Edit layout').last);
        expect(find.text('Draft restored'), findsOneWidget);
        expect(find.textContaining('Shelves to delete'), findsOneWidget);
        await tap(k('save-layout'));
        await model.pending;
        final restored = Workspace(StockBook.demo())..restore(snapshot!);
        expect(
          restored.shelves.any((s) => s.startsWith('$prefix-1-2-')),
          isFalse,
        );
        expect(restored.shelves, contains('$prefix-1-1-2'));
        expect(k('level-$prefix-1-2-2'), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  for (final width in [320, 1280]) {
    testWidgets('Draw walls, move shelves and save 3D levels at $width', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width.toDouble(), 860);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      String? saved;
      final model = Workspace(StockBook.demo(), save: (s) async => saved = s)
        ..mn = width < 600;
      model.locations.addWarehouse(o, 'Spare');
      model.locations.addShelf(o, model.book, 'Spare', 'Taken');
      final old = model.locations.layout(o, model.book, Locations.main);
      final first = old.at((0, 0))!;
      final stock = jsonEncode(model.book.toJson());
      await tester.pumpWidget(WarehouseApp(model: model));
      await tester.pumpAndSettle();
      Finder k(String key) => find.byKey(ValueKey(key));
      Future<void> tap(Finder f) async {
        await tester.ensureVisible(f.first);
        await tester.pumpAndSettle();
        await tester.tap(f.first);
        await tester.pumpAndSettle();
      }

      if (width < 930) await tap(find.byTooltip('Цэс'));
      await tap(find.text(model.mn ? 'Агуулах' : 'Warehouses'));
      await tap(k('edit-layout'));
      Future<void> addDraft(String code) async {
        await tap(k('plan-add-shelf'));
        await tester.enterText(k('draft-shelf-name'), code);
        await tap(k('draft-shelf-apply'));
      }

      if (width == 1280) {
        await addDraft(' taken ');
        expect(
          find.text('Shelf code already used in this branch'),
          findsOneWidget,
        );
        await tester.enterText(k('draft-shelf-name'), 'New');
        await tap(k('draft-shelf-apply'));
        await tap(k('plan-undo'));
        expect(tester.widget<IconButton>(k('plan-undo')).onPressed, isNull);
        await addDraft('New');
        await tap(k('plan-close'));
        expect(model.locations.shelves(o, model.book), isNot(contains('New')));
        await model.pending;
        final copy = Workspace(StockBook.demo())..restore(saved!);
        expect(
          copy.drafts['layout:oyudent:Main warehouse']['layout']['racks'],
          contains('New'),
        );
        expect(copy.shelves, isNot(contains('New')));
        expect(jsonEncode(copy.book.toJson()), stock);
        await tap(k('edit-layout'));
        expect(find.text('Draft restored'), findsOneWidget);
        await tap(k('plan-cancel'));
        expect(
          model.drafts.containsKey('layout:oyudent:Main warehouse'),
          isFalse,
        );
        await tap(k('edit-layout'));
        expect(find.text('Draft restored'), findsNothing);
      }
      await tap(k('columns-more'));
      await tap(k('layers-more'));
      expect(tester.widget<Text>(k('layers-value')).data, '4');
      await tap(k('dimensions'));
      await tester.enterText(k('dimension-2'), '155');
      await tester.enterText(k('dimension-3'), '78');
      await tap(k('apply-dimensions'));
      Future<void> stroke(double x, double y, double dx) async {
        final board = k('floor-plan');
        await tester.ensureVisible(board);
        await tester.pumpAndSettle();
        final rect = tester.getRect(board);
        final step = rect.width / (old.columns + 1);
        await tester.dragFrom(
          rect.topLeft + Offset(x * step, y * step),
          Offset(dx * step, 0),
        );
        await tester.pumpAndSettle();
      }

      await stroke(.5, .5, old.columns.toDouble());
      await tap(k('tool-wall'));
      await stroke(.08, 1, 2.9);
      await tap(k('tool-erase'));
      await stroke(.08, 1, 2.9);
      expect(tester.widget<IconButton>(k('plan-undo')).onPressed, isNotNull);
      await tap(k('plan-undo'));
      await tap(k('clear-walls'));
      expect(tester.widget<TextButton>(k('clear-walls')).onPressed, isNull);
      await tap(k('plan-undo'));
      expect(tester.widget<TextButton>(k('clear-walls')).onPressed, isNotNull);
      expect(
        model.locations.layout(o, model.book, Locations.main).walls,
        isEmpty,
      );
      await addDraft(' New ');
      expect(model.locations.shelves(o, model.book), isNot(contains('New')));
      await tap(k('layers-more'));
      await tap(k('save-layout'));
      await model.pending;
      final read = Workspace(StockBook.demo())..restore(saved!);
      expect(read.drafts.containsKey('layout:oyudent:Main warehouse'), isFalse);
      final plan = read.locations.layout(o, read.book, Locations.main);
      expect(plan.columns, old.columns + 1);
      expect(
        read.locations.shelves(o, read.book, warehouse: Locations.main),
        contains('New'),
      );
      expect(plan.tiers('New'), 4);
      expect(plan.tiers(first), 4, reason: plan.toJson().toString());
      expect(plan.rackWidth(first), 155, reason: plan.toJson().toString());
      expect(plan.rackDepth(first), 78);
      expect(plan.positions[first], (old.columns, 0));
      expect(
        plan.walls,
        containsAll([(0, 1, true), (1, 1, true), (2, 1, true)]),
      );
      expect(jsonEncode(read.book.toJson()), stock);
      expect(tester.takeException(), isNull);
    });
  }

  for (final width in [320, 960, 1280]) {
    testWidgets(
      '3D shelf map fits, rotates, zooms and locates products at $width',
      (tester) async {
        tester.view.physicalSize = Size(width.toDouble(), 850);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        String? saved;
        final model = Workspace(StockBook.demo(), save: (s) async => saved = s);
        await tester.pumpWidget(WarehouseApp(model: model));
        await tester.pumpAndSettle();
        Future<void> tap(Finder f) async {
          await tester.ensureVisible(f.first);
          await tester.pumpAndSettle();
          await tester.tap(f.first);
          await tester.pumpAndSettle();
        }

        if (width < 930) await tap(find.byTooltip('Menu'));
        await tap(find.text('Warehouses'));
        final map = find.byKey(const ValueKey('warehouse-scene'));
        expect(map, findsOneWidget);
        await tester.drag(map, const Offset(60, 0));
        await tester.pumpAndSettle();
        await tap(find.byTooltip('Rotate left'));
        await tap(find.byTooltip('Zoom in'));
        expect(find.text('125%'), findsOneWidget);
        await tap(find.byTooltip('Reset view'));
        expect(find.text('100%'), findsOneWidget);
        await tester.enterText(
          find.byKey(const ValueKey('location-search')),
          'YZ-ST-A2-18',
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('Main warehouse  /  A-01'), findsOneWidget);
        expect(find.textContaining('A-01   ·'), findsOneWidget);
        await tap(find.text('EN'));
        expect(find.text('Агуулахын зураглал'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tap(find.text('MN'));
        await tap(find.text('Add warehouse'));
        final name = find.byKey(const ValueKey('location-name'));
        await tester.enterText(name, 'Annex');
        await tester.enterText(
          find.byKey(const ValueKey('location-address')),
          'Office 1',
        );
        await tap(find.byKey(const ValueKey('location-save')));
        expect(find.text('No shelves yet'), findsOneWidget);
        await tap(find.text('Add shelf'));
        await tester.enterText(name, 'A-01');
        await tap(find.byKey(const ValueKey('location-save')));
        expect(
          find.text('Shelf code already used in this branch'),
          findsOneWidget,
        );
        await tester.enterText(name, 'Z-12');
        await tap(find.byKey(const ValueKey('location-save')));
        expect(find.text('Shelf Z-12'), findsOneWidget);
        await tap(map);
        expect(find.text('Shelf Z-12'), findsNothing);
        await tap(map);
        expect(find.text('Shelf Z-12'), findsOneWidget);
        await model.pending;
        final restored = Workspace(StockBook.demo())..restore(saved!);
        expect(restored.locations.warehouseFor(o, 'Z-12'), 'Annex');
        expect(restored.locations.address(o, 'Annex'), 'Office 1');
        expect(
          restored.locations.shelves(c, restored.book),
          isNot(contains('Z-12')),
        );
        Finder key(String value) => find.byKey(ValueKey(value));
        Future<void> blocked() async {
          await tap(key('delete-shelf'));
          expect(find.text('Shelf in use'), findsOneWidget);
          expect(key('confirm-delete-shelf'), findsNothing);
          await tap(key('cancel-delete-shelf'));
          expect(model.shelves, contains('Z-12'));
        }

        final invoice = {
          'branch': o.name,
          'rows': [
            {'shelf': ' z-12 '},
          ],
        };
        model.arrivals.add(invoice);
        await blocked();
        model.arrivals.clear();
        model.drafts['receipt:oyudent:new'] = invoice;
        await blocked();
        model.drafts.clear();
        final row = model.items.first;
        final entry = CountEntry(
          id: 'draft-lot',
          itemId: null,
          variantId: row.spec.id,
          name: row.name,
          ref: row.ref,
          shelf: 'Z-12',
          lot: 'new-lot-443',
          expiry: null,
          price: row.price,
          minimum: 0,
          before: 0,
          previousMinimum: 0,
          movements: 0,
          quantity: 2,
          note: '',
          time: DateTime.now(),
        );
        model.counts.stage(model, entry);
        await blocked();
        model.counts.submit(model);
        await blocked();
        model.counts.reject(model);
        model.counts.remove(o, entry.id);
        if (width == 320) {
          await tap(find.text('EN'));
          await tap(key('edit-layout'));
          await tap(key('plan-delete-shelf'));
          expect(find.text('Z-12 тавиурыг устгах уу?'), findsOneWidget);
          await tap(key('confirm-delete-shelf'));
          expect(key('plan-delete-shelf'), findsNothing);
          expect(key('plan-add-shelf'), findsOneWidget);
          await tap(key('plan-undo'));
          expect(key('plan-delete-shelf'), findsOneWidget);
          await tap(key('plan-cancel'));
          await tap(find.text('MN'));
        }
        await tap(key('delete-shelf'));
        await tap(key('cancel-delete-shelf'));
        expect(model.shelves, contains('Z-12'));
        await tap(key('delete-shelf'));
        await tap(key('confirm-delete-shelf'));
        expect(find.text('No shelves yet'), findsOneWidget);
        await model.pending;
        final deleted = Workspace(StockBook.demo())..restore(saved!);
        expect(deleted.shelves, isNot(contains('Z-12')));
        expect(deleted.counts.history(o).single.entries.single.shelf, 'Z-12');
        expect(tester.takeException(), isNull);
      },
    );
  }
}
