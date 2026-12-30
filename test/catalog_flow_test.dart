import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as raster;
import 'package:material_ui/material_ui.dart';
import 'package:oyudent_warehouse/main.dart';
import 'package:oyudent_warehouse/stock.dart';

Finder key(String k) => find.byKey(ValueKey(k));

Future<void> tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f.first);
  await tester.pumpAndSettle();
  await tester.tap(f.first);
  await tester.pumpAndSettle();
}

Future<void> search(WidgetTester t, String id, String query) async {
  await tap(t, key('add-$id'));
  await t.enterText(key('search-$id'), query);
  await t.pumpAndSettle();
}

Future<void> enter(WidgetTester t, String id, String value) async {
  final f = key('add-$id');
  if (const {
    'manufacturer',
    'country',
    'size',
    'color',
    'weight',
    'unit',
  }.contains(id)) {
    await search(t, id, value);
    final option = key('option-$id-$value');
    await tap(t, option.evaluate().isNotEmpty ? option : key('custom-$id'));
    return;
  }
  await t.ensureVisible(f);
  await t.enterText(f, value);
  await t.pumpAndSettle();
}

Future<void> start(WidgetTester t, Workspace w, {double width = 1280}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 830);
  addTearDown(t.view.resetDevicePixelRatio);
  addTearDown(t.view.resetPhysicalSize);
  await t.pumpWidget(WarehouseApp(model: w));
  await t.pumpAndSettle();
  await tap(t, find.text('Inventory'));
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

  test('Same-name products belong to their selected brand after restart', () {
    final book = StockBook.demo();
    for (final brand in ['VITA', 'ASA Dental']) {
      book.registerCatalog(
        name: 'Shared product name',
        category: 'Consumables',
        manufacturer: brand,
        first: const VariantInput(),
      );
    }
    final reloaded = StockBook.fromJson(jsonDecode(jsonEncode(book)));
    expect(
      reloaded
          .catalogProduct('Shared product name', 'Consumables', ' viTa ')
          ?.manufacturer,
      'VITA',
    );
    expect(
      reloaded
          .catalogProduct('Shared product name', 'Consumables', 'asa   dental')
          ?.manufacturer,
      'ASA Dental',
    );
    expect(
      reloaded.catalogProduct('Shared product name', 'Consumables', 'Renfert'),
      isNull,
    );
    expect(
      () => reloaded.registerCatalog(
        name: ' SHARED PRODUCT NAME ',
        category: 'consumables',
        manufacturer: 'asaDental',
        first: const VariantInput(),
      ),
      throwsArgumentError,
    );
    expect(
      reloaded.products.where((p) => p.name == 'Shared product name'),
      hasLength(2),
    );
  });

  testWidgets(
    'Switching the brand only offers an existing product of that brand',
    (t) async {
      final w = Workspace(StockBook.demo());
      w.book.registerCatalog(
        name: 'Shared product name',
        category: 'Consumables',
        manufacturer: 'VITA',
        first: const VariantInput(),
      );
      final count = w.book.products.length;
      await start(t, w);
      await tap(t, find.text('Add product'));
      await enter(t, 'name', 'Shared product name');
      await enter(t, 'manufacturer', 'VITA');
      expect(find.text('Use existing product'), findsOneWidget);
      await tap(t, find.text('Use existing product'));
      expect(find.textContaining('VITA  ·  Consumables'), findsOneWidget);
      await tap(t, find.text('Back to new product'));
      await enter(t, 'manufacturer', 'Renfert');
      expect(
        find.descendant(
          of: key('add-manufacturer'),
          matching: find.text('Renfert'),
        ),
        findsOneWidget,
      );
      expect(find.text('Use existing product'), findsNothing);
      await tap(t, key('new-variant-tab'));
      await enter(t, 'variant', 'Second');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap(t, find.text('Add product'));
      expect(
        find.descendant(
          of: key('add-manufacturer'),
          matching: find.text('Renfert'),
        ),
        findsOneWidget,
      );
      expect(find.text('Use existing product'), findsNothing);
      await tap(t, key('save-product'));
      expect(w.book.products, hasLength(count + 1));
      expect(w.book.products.last.manufacturer, 'Renfert');
      expect(
        w.book.variants.where((v) => v.product == w.book.products.last),
        hasLength(2),
      );
      expect(t.takeException(), isNull);
    },
  );

  for (final width in [390, 1280]) {
    testWidgets(
      'Brand-locked product picker resumes and returns to the same receipt at $width',
      (t) async {
        final w = Workspace(StockBook.demo());
        const name = 'Demo polishing brush';
        final other = w.book.registerCatalog(
          name: name,
          manufacturer: 'Renfert',
          category: 'Consumables',
          first: const VariantInput(ref: 'RF-1123'),
        );
        final priorMovements = w.book.movements.length;
        await start(t, w, width: width.toDouble());
        await tap(t, find.text('Receipts'));
        await tap(t, find.text('New receipt'));
        await t.enterText(key('invoice-number'), 'TEST-123');
        await tap(t, key('invoice-manufacturer'));
        await tap(t, key('option-manufacturer-VITA'));
        Future<void> addFromPicker() async {
          await tap(t, key('match-parent-0'));
          if (width > 400) {
            await t.enterText(key('search-parent'), '   $name   ');
            await t.pumpAndSettle();
          }
          expect(key('option-parent-${other.product.id}'), findsNothing);
          await tap(t, key('add-option-parent'));
          expect(key('search-parent'), findsNothing);
          expect(
            find.descendant(
              of: key('add-manufacturer'),
              matching: find.text('VITA'),
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: key('add-manufacturer'),
              matching: find.byIcon(Icons.lock_outline_rounded),
            ),
            findsOneWidget,
          );
        }

        await addFromPicker();
        expect(
          t.widget<TextField>(key('add-name')).controller!.text,
          width > 400 ? name : '',
        );
        if (width <= 400) {
          await enter(t, 'name', name);
        }
        expect(find.text('Use existing product'), findsNothing);
        await enter(t, 'variant', 'Fine');
        await enter(t, 'ref', 'V-1123');
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(
          t.widget<TextField>(key('invoice-number')).controller!.text,
          'TEST-123',
        );
        await addFromPicker();
        expect(t.widget<TextField>(key('add-ref')).controller!.text, 'V-1123');
        expect(t.widget<TextField>(key('add-name')).controller!.text, name);
        await tap(t, key('save-product'));
        expect(w.book.products.last.manufacturer, 'VITA');
        expect(
          find.descendant(of: key('match-parent-0'), matching: find.text(name)),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: key('match-0'),
            matching: find.textContaining('V-1123'),
          ),
          findsOneWidget,
        );
        await tap(t, key('match-0'));
        await t.enterText(key('search-variant'), '  Extra fine  ');
        await t.pumpAndSettle();
        await tap(t, key('add-option-variant'));
        expect(
          t.widget<TextField>(key('add-variant')).controller!.text,
          'Extra fine',
        );
        await enter(t, 'ref', 'V-1124');
        await tap(t, key('save-product'));
        expect(
          find.descendant(
            of: key('match-0'),
            matching: find.textContaining('V-1124'),
          ),
          findsOneWidget,
        );
        expect(w.book.variants.last.product, w.book.products.last);
        expect(
          t.widget<TextField>(key('invoice-number')).controller!.text,
          'TEST-123',
        );
        expect(w.book.movements, hasLength(priorMovements));
        expect(
          w.drafts.keys.where((key) => key.startsWith('catalog:')),
          isEmpty,
        );
        expect(t.takeException(), isNull);
      },
    );
  }
  for (final width in [390, 1280]) {
    testWidgets('Search all six lists and keep their stored values at $width', (
      t,
    ) async {
      final w = Workspace(StockBook.demo());
      await start(t, w, width: width.toDouble());
      await tap(t, find.text('Add product'));
      await enter(t, 'name', 'Zirconia test');
      for (final (id, query, value) in const [
        ('manufacturer', 'rENf', 'Renfert'),
        ('country', 'Герман', 'Germany'),
        ('size', '18mm', '18 mm'),
        ('color', 'a2', 'A2'),
        ('weight', '4 г', '4 g'),
        ('unit', 'хайрц', 'box'),
      ]) {
        await search(t, id, query);
        await tap(t, key('option-$id-$value'));
      }
      await search(t, 'country', 'Ja');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(
        find.descendant(of: key('add-country'), matching: find.text('Germany')),
        findsOneWidget,
      );
      await tap(t, key('add-color'));
      await tap(t, key('clear-color'));
      expect(
        find.descendant(of: key('add-color'), matching: find.text('A2')),
        findsNothing,
      );
      await enter(t, 'color', 'A3');
      await tap(t, key('save-product'));
      final restored = StockBook.fromJson(w.book.toJson());
      expect(restored.products.last.manufacturer, 'Renfert');
      expect(restored.products.last.country, 'Germany');
      final spec = restored.variants.last;
      expect(
        [spec.size, spec.color, spec.weight, spec.unit],
        ['18 mm', 'A3', '4 g', 'box'],
      );
      expect(t.takeException(), isNull);
    });

    testWidgets(
      'Edit variant prefilled fields, cancel, conflicts and save at $width',
      (t) async {
        final w = Workspace(StockBook.demo());
        await start(t, w, width: width.toDouble());
        await tap(t, find.text('Add product'));
        await enter(t, 'name', 'High gloss');
        await enter(t, 'variant', 'Single kit');
        await enter(t, 'ref', 'HG-100');
        await enter(t, 'barcode', '001000');
        expect(key('add-salePrice'), findsNothing);
        await enter(t, 'color', 'A1');
        await tap(t, key('save-product'));
        final spec = w.book.variants.last;
        w.book.setSalePrice(spec, 20000);
        final edit = key('edit-variant-${spec.id}');
        final count = w.book.variants.length;
        await tap(t, edit);
        expect(key('new-variant-tab'), findsNothing);
        expect(key('add-name'), findsNothing);
        for (final entry in {
          'variant': 'Single kit',
          'ref': 'HG-100',
          'barcode': '001000',
        }.entries) {
          expect(
            t.widget<TextField>(key('add-${entry.key}')).controller!.text,
            entry.value,
          );
        }
        await enter(t, 'variant', 'Discard me');
        await tap(t, find.text('Cancel'));
        expect(spec.label, 'Single kit');
        await tap(t, edit);
        expect(
          t.widget<TextField>(key('add-variant')).controller!.text,
          'Discard me',
        );
        await tap(t, key('discard-catalog-draft'));
        expect(
          t.widget<TextField>(key('add-variant')).controller!.text,
          'Single kit',
        );
        expect(w.drafts, isEmpty);
        await enter(t, 'ref', w.book.variants.first.ref);
        await tap(t, key('save-product'));
        expect(find.textContaining('already used'), findsOneWidget);
        expect(spec.ref, 'HG-100');
        await enter(t, 'ref', 'HG-200');
        await enter(t, 'barcode', '002000');
        await enter(t, 'variant', 'Double kit');
        expect(key('add-saleGross'), findsNothing);
        await enter(t, 'color', 'B2');
        await tap(t, key('include-health'));
        await tap(t, key('save-product'));
        expect(w.book.variants, hasLength(count));
        expect(w.book.variants.last, same(spec));
        expect(spec.ref, 'HG-200');
        expect(spec.barcode, '002000');
        expect(spec.label, 'Double kit');
        expect(spec.salePrice, 20000);
        expect(spec.color, 'B2');
        expect(spec.includeHealth, isTrue);
        expect(w.drafts, isEmpty);
        expect(edit, findsOneWidget);
        expect(t.takeException(), isNull);
      },
    );

    testWidgets(
      'Register three unshelved variants and resolve conflicts at $width',
      (t) async {
        final w = Workspace(StockBook.demo());
        await start(t, w, width: width.toDouble());
        final before = w.book.products.length;
        final itemCount = w.book.items.length;
        final movements = w.book.movements.length;
        await tap(t, find.text('Add product'));
        for (final old in [
          'toggle-opening',
          'add-shelf',
          'add-lot',
          'add-price',
          'add-minimum',
          'add-balance',
        ]) {
          expect(key(old), findsNothing);
        }
        expect(find.text('Set expiry date'), findsNothing);
        await tap(t, key('save-product'));
        expect(find.text('Enter the product name.'), findsOneWidget);
        expect(w.book.products, hasLength(before));
        await enter(t, 'name', 'Demo composite');
        await enter(t, 'manufacturer', 'Oyudent');
        await enter(t, 'size', '4 g');
        await enter(t, 'color', 'A2');
        await enter(t, 'barcode', '000019283');
        expect(key('add-salePrice'), findsNothing);
        expect(key('add-saleGross'), findsNothing);
        await tap(t, key('include-health'));
        await tap(t, key('new-variant-tab'));
        await enter(t, 'color', 'A3');
        await enter(t, 'ref', '  yz-st-a2-18 ');
        await tap(t, key('save-product'));
        expect(find.textContaining('already used'), findsOneWidget);
        expect(w.book.products, hasLength(before));
        await enter(t, 'ref', 'OYD-000001');
        await enter(t, 'barcode', '000019283');
        await tap(t, key('save-product'));
        expect(find.textContaining('already used'), findsOneWidget);
        expect(w.book.products, hasLength(before));
        await tap(t, key('auto-barcode'));
        await tap(t, key('tab-0'));
        expect(
          find.descendant(of: key('add-color'), matching: find.text('A2')),
          findsOneWidget,
        );
        expect(find.text('OYD-000002'), findsOneWidget);
        await tap(t, key('save-product'));
        final p = w.book.products.last;
        expect(p.name, 'Demo composite');
        expect(w.book.products, hasLength(before + 1));
        final rows = w.book.variants.where((v) => v.product == p).toList();
        expect(rows, hasLength(2));
        expect(rows.first.ref, 'OYD-000002');
        expect(rows.first.barcode, '000019283');
        expect(rows.first.salePrice, 0);
        expect(rows.first.includeHealth, isTrue);
        expect(rows.last.ref, 'OYD-000001');
        expect(rows.last.includeHealth, isFalse);
        expect(rows.last.color, 'A3');
        expect(rows.last.barcode, startsWith('OYB-'));
        await tap(t, key('variant-ADD-${p.id}'));
        await enter(t, 'variant', 'Translucent');
        await enter(t, 'ref', 'MANUAL-030');
        await tap(t, find.text('Cancel'));
        await tap(t, key('variant-ADD-${p.id}'));
        expect(
          t.widget<TextField>(key('add-ref')).controller!.text,
          'MANUAL-030',
        );
        expect(
          t.widget<TextField>(key('add-variant')).controller!.text,
          'Translucent',
        );
        await tap(t, key('save-product'));
        expect(w.drafts, isEmpty);
        expect(w.book.products, hasLength(before + 1));
        expect(w.book.variants.last.ref, 'MANUAL-030');
        expect(w.book.variants.last.product.id, p.id);
        expect(w.book.items, hasLength(itemCount));
        expect(w.book.movements, hasLength(movements));
        expect(w.items.where((i) => i.product.id == p.id), isEmpty);
        expect(t.takeException(), isNull);
      },
    );
  }

  testWidgets('Reuse new values in another tab and in a later registration', (
    t,
  ) async {
    final w = Workspace(StockBook.demo());
    await start(t, w);
    await tap(t, find.text('Add product'));
    await enter(t, 'name', 'Custom resin');
    await enter(t, 'manufacturer', 'Example Supply');
    await enter(t, 'unit', 'Twin jar');
    await tap(t, key('new-variant-tab'));
    await search(t, 'unit', 'twin');
    await tap(t, key('option-unit-Twin jar'));
    await tap(t, key('save-product'));
    expect(w.book.variants.last.unit, 'Twin jar');
    await tap(t, find.text('Add product'));
    await search(t, 'manufacturer', 'EXAMPLE SUPPLY');
    expect(key('custom-manufacturer'), findsNothing);
    await tap(t, key('option-manufacturer-Example Supply'));
    await search(t, 'unit', 'twin');
    expect(key('option-unit-Twin jar'), findsOneWidget);
  });

  testWidgets(
    'Auto fills both fields immediately and persists generated codes',
    (t) async {
      final w = Workspace(StockBook.demo());
      await start(t, w);
      await tap(t, find.text('Add product'));
      await tap(t, find.text('Descriptions'));
      expect(key('add-code'), findsNothing);
      expect(key('add-en'), findsOneWidget);
      await enter(t, 'name', 'Demo Tips');
      expect(
        t.widget<TextField>(key('add-barcode')).decoration!.labelText,
        'Lot number',
      );
      String read(String id) =>
          t.widget<TextField>(key('add-$id')).controller!.text;
      await tap(t, key('auto-ref'));
      await tap(t, key('auto-barcode'));
      final firstRef = read('ref'), firstBarcode = read('barcode');
      expect(firstRef, w.book.nextRef());
      expect(firstBarcode, w.book.nextBarcode());
      await tap(t, key('auto-ref'));
      await tap(t, key('auto-barcode'));
      final ref = read('ref'), barcode = read('barcode');
      expect(ref, w.book.nextRef([firstRef]));
      expect(barcode, w.book.nextBarcode([firstBarcode]));
      await tap(t, find.text('Cancel'));
      await tap(t, find.text('Add product'));
      expect(read('ref'), ref);
      expect(read('barcode'), barcode);
      await tap(t, key('save-product'));
      expect(w.book.variants.last.ref, ref);
      expect(w.book.variants.last.barcode, barcode);
      expect(w.book.variants.last.product.code, isEmpty);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets('Scan REF and lot when registering and editing a product', (
    t,
  ) async {
    final w = Workspace(StockBook.demo());
    await start(t, w, width: 360);
    Future<void> scan(String id, String code) async {
      await tap(t, key('scan-$id'));
      await t.enterText(key('product-scan-input'), code);
      await t.sendKeyEvent(
        id == 'ref' ? LogicalKeyboardKey.enter : LogicalKeyboardKey.numpadEnter,
      );
      await t.pumpAndSettle();
      expect(key('product-scan-input'), findsNothing);
    }

    String read(String id) =>
        t.widget<TextField>(key('add-$id')).controller!.text;
    await tap(t, find.text('Add product'));
    await enter(t, 'name', 'Scanned tips');
    await scan('ref', 'TIP-02');
    await tap(t, key('auto-barcode'));
    expect(w.drafts.values.single['variants'].single['generatedLot'], isTrue);
    await scan('barcode', '0000449');
    expect(w.drafts.values.single['variants'].single['generatedLot'], isNull);
    await scan('barcode', '9' * 101);
    expect(find.textContaining('cannot exceed 100'), findsOneWidget);
    expect(read('barcode'), '0000449');
    await tap(t, find.text('Cancel'));
    await tap(t, find.text('Add product'));
    expect(read('ref'), 'TIP-02');
    expect(read('barcode'), '0000449');
    await tap(t, key('save-product'));
    final spec = w.book.variants.last;
    await tap(t, key('edit-variant-${spec.id}'));
    await scan('ref', w.book.variants.first.ref);
    await tap(t, key('save-product'));
    expect(find.textContaining('already used'), findsOneWidget);
    await scan('ref', 'TIP-03');
    await scan('barcode', '0000450');
    await tap(t, key('save-product'));
    expect(spec.ref, 'TIP-03');
    expect(spec.barcode, '0000450');
    expect(t.takeException(), isNull);
  });

  testWidgets('Reserve typed barcodes before assigning earlier blank codes', (
    t,
  ) async {
    final w = Workspace(StockBook.demo());
    final first = w.book.nextBarcode();
    final second = w.book.nextBarcode([first]);
    await start(t, w);
    await tap(t, find.text('Add product'));
    await enter(t, 'name', 'Polishing block');
    await tap(t, key('new-variant-tab'));
    await enter(t, 'barcode', first);
    await tap(t, key('tab-0'));
    expect(find.text(second), findsOneWidget);
    await tap(t, key('save-product'));
    final product = w.book.products.last;
    expect(
      w.book.variants.where((v) => v.product == product).map((v) => v.barcode),
      [second, first],
    );
  });

  testWidgets(
    'Local registration resumes after restart only in its original branch',
    (t) async {
      String? snapshot;
      final w = Workspace(
        StockBook.demo(),
        save: (value) async {
          snapshot = value;
        },
      );
      await start(t, w, width: 390);
      await tap(t, find.text('Add product'));
      await enter(t, 'name', 'Local tabs');
      await enter(t, 'manufacturer', 'Renfert');
      await enter(t, 'variant', 'A');
      await tap(t, key('include-health'));
      await tap(t, key('new-variant-tab'));
      await enter(t, 'variant', 'B');
      expect(key('add-saleGross'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await w.pending;
      expect(w.drafts, hasLength(1));
      final restored = Workspace(StockBook.demo())..restore(snapshot!);
      expect(
        restored.book.products.any((p) => p.name == 'Local tabs'),
        isFalse,
      );
      await t.pumpWidget(const SizedBox());
      restored.branch = Branch.centech;
      await start(t, restored, width: 390);
      await tap(t, find.text('Add product'));
      expect(t.widget<TextField>(key('add-name')).controller!.text, isEmpty);
      await tap(t, find.text('Cancel'));
      restored.branch = Branch.oyudent;
      restored.notifyListeners();
      await t.pumpAndSettle();
      await tap(t, find.text('Add product'));
      expect(find.text('Local draft restored'), findsOneWidget);
      expect(
        t.widget<TextField>(key('add-name')).controller!.text,
        'Local tabs',
      );
      expect(t.widget<TextField>(key('add-variant')).controller!.text, 'B');
      expect(key('add-salePrice'), findsNothing);
      await tap(t, key('save-product'));
      expect(restored.drafts, isEmpty);
      final p = restored.book.products.last;
      expect(p.manufacturer, 'Renfert');
      final variants = restored.book.variants.where((v) => v.product == p);
      expect(variants.map((v) => v.label), ['A', 'B']);
      expect(variants.first.includeHealth, isTrue);
      expect(variants.last.salePrice, 0);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'A pending request has its own button, photo and registration draft',
    (t) async {
      final w = Workspace(StockBook.demo());
      final picture = base64Encode(
        raster.encodeJpg(raster.Image(width: 10, height: 8)),
      );
      w.requests.add(
        ProductRequest(
          id: 'demo',
          name: 'Blue resin',
          note: 'Found in B-02',
          branch: w.branch,
          photos: [picture],
          time: DateTime(2026, 12, 23),
        ),
      );
      await start(t, w);
      final requests = key('product-requests');
      expect(
        find.descendant(of: requests, matching: find.text('1')),
        findsOneWidget,
      );
      await tap(t, find.text('Add product'));
      expect(t.widget<TextField>(key('add-name')).controller!.text, isEmpty);
      expect(key('request-demo'), findsNothing);
      await tap(t, find.text('Cancel'));
      await tap(t, requests);
      await tap(t, key('request-demo'));
      expect(
        t.widget<TextField>(key('add-name')).controller!.text,
        'Blue resin',
      );
      expect(key('remove-photo-0'), findsOneWidget);
      await enter(t, 'ref', 'BLUE-03');
      await tap(t, find.text('Cancel'));
      expect(w.requests, hasLength(1));
      await tap(t, find.text('Add product'));
      expect(t.widget<TextField>(key('add-ref')).controller!.text, isEmpty);
      await tap(t, find.text('Cancel'));
      await tap(t, find.textContaining('All products'));
      await tap(t, requests);
      await tap(t, key('request-demo'));
      expect(t.widget<TextField>(key('add-ref')).controller!.text, 'BLUE-03');
      expect(key('remove-photo-0'), findsOneWidget);
      await tap(t, key('remove-photo-0'));
      await tap(t, find.text('Cancel'));
      expect(w.requests.single.photos, [picture]);
      await tap(t, requests);
      await tap(t, key('request-demo'));
      expect(key('remove-photo-0'), findsNothing);
      await tap(t, key('discard-catalog-draft'));
      expect(key('remove-photo-0'), findsOneWidget);
      expect(t.widget<TextField>(key('add-ref')).controller!.text, isEmpty);
      await tap(t, key('save-product'));
      expect(w.requests, isEmpty);
      expect(w.drafts, isEmpty);
      expect(
        find.descendant(of: requests, matching: find.text('0')),
        findsOneWidget,
      );
      await tap(t, requests);
      expect(find.text('No pending registration requests.'), findsOneWidget);
      expect(w.book.variants.last.photos, [picture]);
      expect(w.book.products.last.name, 'Blue resin');
    },
  );

  testWidgets('Country code, Mongolian display, keyboard and phone insets', (
    t,
  ) async {
    final w = Workspace(StockBook.demo());
    await start(t, w, width: 390);
    w.mn = true;
    w.notifyListeners();
    await t.pumpAndSettle();
    await tap(t, find.text('Бараа нэмэх'));
    expect(
      t.widget<TextField>(key('add-barcode')).decoration!.labelText,
      'Цувралын дугаар',
    );
    await search(t, 'country', 'US');
    t.view.viewInsets = const FakeViewPadding(bottom: 330);
    addTearDown(t.view.resetViewInsets);
    await t.pumpAndSettle();
    expect(key('option-country-United States'), findsOneWidget);
    await t.testTextInput.receiveAction(TextInputAction.done);
    t.view.resetViewInsets();
    await t.pumpAndSettle();
    await tap(t, key('add-country'));
    expect(
      find.descendant(
        of: key('option-country-United States'),
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsOneWidget,
    );
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await search(t, 'color', 'a');
    await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await t.pumpAndSettle();
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pumpAndSettle();
    expect(
      find.descendant(of: key('add-color'), matching: find.text('A2')),
      findsOneWidget,
    );
    expect(t.takeException(), isNull);
  });

  testWidgets(
    'Add and remove photos for one variant without changing a sibling',
    (t) async {
      final src = raster.Image(width: 16, height: 9);
      raster.fill(src, color: raster.ColorRgb8(20, 80, 210));
      final bytes = raster.encodePng(src);
      String? snapshot;
      final w = Workspace(
        StockBook.demo(),
        save: (value) async {
          snapshot = value;
        },
        pick: () async => [bytes, bytes],
      );
      await start(t, w);
      final item = w.items.first;
      final sibling = w.items.firstWhere(
        (i) => i.product == item.product && i.spec != item.spec,
      );
      await tap(t, key('product-${item.product.id}'));
      await tap(t, key('photos-${item.spec.id}'));
      await t.runAsync(() async {
        await t.tap(key('choose-photos'));
        for (int i = 0; i < 150; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await t.pump();
          if (key('remove-photo-1').evaluate().isNotEmpty) break;
        }
      });
      await t.pumpAndSettle();
      expect(key('remove-photo-1'), findsOneWidget);
      await tap(t, key('remove-photo-0'));
      await tap(t, key('save-photos'));
      await w.pending;
      expect(item.spec.photos, hasLength(1));
      expect(sibling.spec.photos, isEmpty);
      final restored = Workspace(StockBook.demo())..restore(snapshot!);
      final spec = restored.book.item(item.id).spec;
      final jpeg = raster.decodeJpg(base64Decode(spec.photos.single))!;
      expect(jpeg.width, 16);
      expect(jpeg.height, 9);
      expect(restored.book.item(sibling.id).spec.photos, isEmpty);
      await tap(t, key('photos-${item.spec.id}'));
      await tap(t, key('remove-photo-0'));
      await tap(t, key('save-photos'));
      expect(item.spec.photos, isEmpty);
      expect(t.takeException(), isNull);
    },
  );
}
