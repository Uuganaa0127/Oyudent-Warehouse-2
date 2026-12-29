import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oyudent_warehouse/stock.dart';
import 'package:oyudent_warehouse/invoices.dart';

void main() {
  final now = DateTime(2026, 12, 23, 18, 30);
  late StockBook book;

  setUp(() => book = StockBook.demo(now: now));

  Item add({
    Branch branch = Branch.oyudent,
    String name = 'Example composite',
    String ref = 'TEST-A1',
    String shelf = 'B-01',
    String lot = 'L-01',
    int price = 50000,
    int minimum = 2,
    DateTime? expiry,
  }) => book.add(
    branch: branch,
    name: name,
    variant: 'A1',
    ref: ref,
    shelf: shelf,
    lot: lot,
    category: 'Consumables',
    price: price,
    minimum: minimum,
    expiry: expiry,
  );

  void move(Item item, ActionType type, int qty) {
    book.apply(
      itemId: item.id,
      type: type,
      quantity: qty,
      now: now,
      note: ' Test ',
    );
  }

  Item register({
    Branch branch = Branch.oyudent,
    String name = 'New composite',
    String category = 'Consumables',
    VariantInput first = const VariantInput(),
  }) => book.register(
    branch: branch,
    name: name,
    category: category,
    manufacturer: ' Example Dental ',
    code: 'CMP',
    country: 'Mongolia',
    mongolianName: 'Шинэ материал',
    descriptionEn: 'Demonstration stock',
    descriptionMn: 'Жишээ бараа',
    first: first,
  );

  Matcher validation(String message) => throwsA(
    isA<ArgumentError>().having((e) => e.message, 'message', message),
  );

  test('Stock lookups follow new lots and reject stale rows after reload', () {
    final first = book.items.first;
    expect(book.item(first.id), same(first));
    final added = book.addLot(
      branch: first.branch,
      spec: first.spec,
      shelf: 'STOCK-NEW',
      lot: 'LOT-INDEX',
      price: 10,
      minimum: 0,
    );
    expect(book.item(added.id), same(added));
    final restored = StockBook.fromJson(book.toJson());
    final current = restored.item(added.id);
    restored.setShelf(current, 'STOCK-OTHER');
    restored.setMinimum(current, 3);
    expect(restored.item(added.id), same(current));
    expect(() => restored.setMinimum(added, 2), throwsArgumentError);
    expect(() => restored.item('unlisted'), throwsArgumentError);
    expect(() => restored.items.clear(), throwsUnsupportedError);
  });

  test(
    'Catalog variants start without any lots or stock, and survive a restart',
    () {
      final items = book.items.length;
      final movements = book.movements.length;
      final reserved = book.nextBarcode();
      final blank = book.registerCatalog(
        name: 'New unreceived',
        category: 'Consumables',
        first: const VariantInput(salePrice: 10000, includeHealth: true),
      );
      expect(blank.barcode, reserved);
      expect(blank.ref, 'OYD-000001');
      expect(blank.includeHealth, isTrue);
      final extra = book.addCatalogVariant(
        product: blank.product,
        input: const VariantInput(barcode: ' 0001000 ', label: 'White'),
      );
      expect(extra.barcode, '0001000');
      expect(extra.includeHealth, isFalse);
      book.setHealth(extra, true);
      expect(book.items, hasLength(items));
      expect(book.movements, hasLength(movements));
      final restored = StockBook.fromJson(jsonDecode(jsonEncode(book)));
      final specs = restored.variants.where(
        (v) => v.product.id == blank.product.id,
      );
      expect(specs.map((v) => v.barcode), [reserved, '0001000']);
      expect(specs.map((v) => v.salePrice), [10000, 0]);
      expect(specs.every((v) => v.includeHealth), isTrue);
      final row = restored.addLot(
        branch: Branch.centech,
        spec: specs.first,
        shelf: 'C-01',
        lot: restored.nextLot(),
        price: 8000,
        minimum: 0,
      );
      restored.setMinimum(row, 3);
      expect(() => restored.setMinimum(row, -1), throwsArgumentError);
      expect(row.minimum, 3);
      expect(restored.nextLot(), isNot(row.lot));
      expect(restored.nextLot([restored.nextLot()]), isNot(restored.nextLot()));
      expect(restored.item(row.id).spec.salePrice, 10000);
    },
  );

  test(
    'Manual barcodes, references and generated identifiers cannot collide',
    () {
      final variant = book.registerCatalog(
        name: 'Test variant',
        category: 'Equipment',
        first: const VariantInput(barcode: 'oyd-000001', ref: 'A-A'),
      );
      expect(book.nextRef(), 'OYD-000002');
      final snapshot = jsonEncode(book);
      for (final code in [' OYD-000001 ', 'A-a']) {
        expect(
          () => book.addCatalogVariant(
            product: variant.product,
            input: VariantInput(barcode: code),
          ),
          validation(StockBook.duplicateBarcode),
        );
      }
      expect(
        () => book.addCatalogVariant(
          product: variant.product,
          input: const VariantInput(barcode: 'абв'),
        ),
        validation(StockBook.invalidBarcode),
      );
      expect(
        () => book.addCatalogVariant(
          product: variant.product,
          input: const VariantInput(salePrice: -1),
        ),
        throwsArgumentError,
      );
      expect(jsonEncode(book), snapshot);
    },
  );

  test('Edit variant preserves lot links, transfers and historical invoice snapshots', () {
    final row = register(
      first: const VariantInput(
        label: 'Original',
        lot: 'AA1',
        price: 1250,
        minimum: 1,
        photos: ['YQ=='],
      ),
    );
    final spec = row.spec;
    final priorRef = spec.ref, priorBarcode = spec.barcode;
    move(row, ActionType.receive, 12);
    move(row, ActionType.transfer, 4);
    final target = book.items.last;
    final invoices = InvoiceBook.demo(book);
    final historical = invoices
        .incoming(Branch.oyudent, query: priorRef)
        .single
        .lines
        .single;
    final ids = book.variants.map((v) => v.id).toList();
    final before = book.toJson();
    final invoiceSnapshot = jsonEncode(invoices.toJson());
    book.updateCatalogVariant(
      spec: spec,
      input: const VariantInput(
        label: 'Revised',
        ref: 'REV-01',
        barcode: '012345678',
        weight: '3 g',
        color: 'A1',
        size: '18 mm',
        unit: 'box',
        salePrice: 28000,
        includeHealth: true,
        photos: ['Yg=='],
      ),
    );
    invoices.sync(book);
    expect(book.variants.map((v) => v.id), ids);
    expect(book.toJson()['items'], before['items']);
    expect(book.toJson()['movements'], before['movements']);
    expect(jsonEncode(invoices.toJson()), invoiceSnapshot);
    expect(historical.ref, priorRef);
    expect(historical.barcode, priorBarcode);
    expect(historical.variant, 'Original');
    expect(book.item(historical.itemId).spec, same(spec));
    expect(target.spec, same(spec));
    expect(target.ref, 'REV-01');
    expect(target.spec.photos, ['Yg==']);
    final restored = StockBook.fromJson(jsonDecode(jsonEncode(book)));
    final copy = restored.item(row.id).spec;
    expect(copy.toJson(), spec.toJson());
    expect(restored.item(target.id).spec, same(copy));
    expect(restored.nextRef(), isNot(priorRef));
    expect(restored.nextBarcode(), isNot(priorBarcode));
    expect(
      () => restored.addCatalogVariant(
        product: copy.product,
        input: VariantInput(ref: priorRef),
      ),
      validation(StockBook.duplicateRef),
    );
    expect(
      () => restored.addCatalogVariant(
        product: copy.product,
        input: VariantInput(barcode: priorBarcode),
      ),
      validation(StockBook.duplicateBarcode),
    );
    final count = restored.items.length;
    restored.apply(itemId: row.id, type: ActionType.transfer, quantity: 1);
    expect(restored.items, hasLength(count));
    expect(restored.item(target.id).qty, 5);
  });

  test('Edit validation excludes self and rejects duplicates without partial changes', () {
    final spec = book.variants.first;
    final other = book.variants.last;
    final before = jsonEncode(book);
    book.updateCatalogVariant(spec: spec, input: spec.catalogInput);
    expect(jsonEncode(book), before);
    for (final input in [
      VariantInput(ref: other.ref),
      VariantInput(barcode: other.ref),
      VariantInput(ref: other.barcode),
      VariantInput(barcode: other.barcode),
      VariantInput(label: 'Invalid', photos: List.filled(5, 'YQ==')),
      const VariantInput(label: 'Invalid', salePrice: -1),
    ]) {
      expect(
        () => book.updateCatalogVariant(spec: spec, input: input),
        throwsArgumentError,
      );
      expect(jsonEncode(book), before);
    }
    final oldRef = spec.ref, oldBarcode = spec.barcode;
    book.updateCatalogVariant(
      spec: spec,
      input: const VariantInput(color: 'A2', size: '18 mm'),
    );
    expect(spec.barcode, isNot(oldBarcode));
    expect(spec.ref, isNot(oldRef));
    expect(spec.label, '18 mm · A2');
    expect(spec.catalogInput.label, isEmpty);
  });

  test('Migrate blank barcodes after reserving existing printed values', () {
    final data = jsonDecode(jsonEncode(book)) as Map<String, dynamic>;
    for (final v in data['variants']) {
      v.remove('barcode');
      v.remove('salePrice');
      v.remove('includeHealth');
    }
    data['variants'].last['barcode'] = 'OYB-000001';
    final copy = StockBook.fromJson(data);
    expect(copy.variants.first.barcode, 'OYB-000002');
    expect(copy.variants.last.barcode, 'OYB-000001');
    expect(
      copy.variants.map((v) => v.barcode).toSet(),
      hasLength(copy.variants.length),
    );
    expect(
      copy.variants.every((v) => !v.includeHealth && v.salePrice == 0),
      isTrue,
    );
    expect(StockBook.fromJson(copy.toJson()).toJson(), copy.toJson());
  });

  test('Combined legacy registration supports explicit stock locations', () {
    final nProducts = book.products.length;
    final nVariants = book.variants.length;
    final nItems = book.items.length;
    final row = register();
    expect(book.products.length, nProducts + 1);
    expect(book.variants.length, nVariants + 1);
    expect(book.items.length, nItems + 1);
    expect(row.product, same(book.products.last));
    expect(row.spec, same(book.variants.last));
    expect(row.spec.product, same(row.product));
    expect(row.qty, 0);
    expect(row.shelf, 'R-01');
    expect(row.variant, 'Standard');
    expect(row.ref, 'OYD-000001');
    final differentCategory = register(category: 'Ceramics');
    expect(differentCategory.product, isNot(same(row.product)));
    final second = book.addVariant(
      branch: Branch.oyudent,
      product: row.product,
      input: const VariantInput(
        size: ' 10 ml ',
        color: ' A2 ',
        weight: ' 15 g ',
        unit: ' bottle ',
        barcode: ' 000144 ',
        lot: 'A-15',
        price: 42000,
      ),
    );
    expect(second.variant, '10 ml · A2 · 15 g');
    expect(second.spec.barcode, '000144');
    expect(second.spec.unit, 'bottle');
    expect(second.product, same(row.product));
    expect(second.ref, isNot(row.ref));
    expect(second.spec, isNot(same(row.spec)));
    final restored = StockBook.fromJson(jsonDecode(jsonEncode(book)));
    final copy = restored.item(second.id);
    expect(copy.product, same(restored.item(row.id).product));
    expect(copy.product.manufacturer, 'Example Dental');
    expect(copy.product.toJson(), row.product.toJson());
    expect(copy.spec.toJson(), second.spec.toJson());
    expect(copy.lot, 'A-15');
    expect(copy.price, 42000);
  });

  test('Automatic references skip manual codes in either branch without reserving previews', () {
    expect(book.nextRef(), 'OYD-000001');
    expect(book.nextRef(), 'OYD-000001');
    register(
      branch: Branch.centech,
      first: const VariantInput(ref: ' oyd-000002 '),
    );
    final row = register(name: 'Automatic 1');
    expect(row.ref, 'OYD-000001');
    expect(book.nextRef(), 'OYD-000003');
    final next = book.addVariant(
      branch: Branch.centech,
      product: row.product,
      input: const VariantInput(ref: ' ', label: ' Blue ', color: 'A1'),
    );
    expect(next.ref, 'OYD-000003');
    expect(next.variant, 'Blue');
    expect(StockBook.fromJson(book.toJson()).nextRef(), 'OYD-000004');
  });

  test(
    'Duplicate and invalid registrations leave the entire book untouched',
    () {
      final row = register();
      final snapshot = jsonEncode(book);
      expect(
        () => register(
          name: ' NEW COMPOSITE  ',
          category: ' consumables ',
          branch: Branch.centech,
        ),
        validation(StockBook.duplicateProduct),
      );
      expect(
        () => register(
          name: 'Different product',
          first: const VariantInput(ref: ' oyd-000001 '),
        ),
        validation(StockBook.duplicateRef),
      );
      expect(
        () => book.addVariant(
          branch: Branch.centech,
          product: row.product,
          input: const VariantInput(ref: 'yz-st-a2-18'),
        ),
        validation(StockBook.duplicateRef),
      );
      expect(
        () => book.addLot(
          branch: row.branch,
          spec: row.spec,
          shelf: 'r-01',
          lot: ' ',
          price: 0,
          minimum: 0,
        ),
        validation(StockBook.duplicateLot),
      );
      expect(
        () => register(
          name: 'Invalid shelf',
          first: const VariantInput(shelf: ' '),
        ),
        throwsArgumentError,
      );
      expect(
        () => book.addVariant(
          branch: row.branch,
          product: row.product,
          input: const VariantInput(minimum: -1),
        ),
        throwsArgumentError,
      );
      expect(
        () => register(
          name: 'Too many photos',
          first: VariantInput(photos: List.filled(5, 'YQ==')),
        ),
        validation(StockBook.tooManyPhotos),
      );
      expect(jsonEncode(book), snapshot);
    },
  );

  test('Lots and transferred rows share photos and metadata by variant', () {
    final photos = ['YQ=='];
    final row = register(
      first: VariantInput(photos: photos, lot: 'LOT-1'),
    );
    photos.clear();
    expect(row.spec.photos, ['YQ==']);
    final other = book.addLot(
      branch: row.branch,
      spec: row.spec,
      shelf: 'R-01',
      lot: 'LOT-2',
      price: 34000,
      minimum: 2,
    );
    move(row, ActionType.receive, 8);
    final next = book.nextRef();
    move(row, ActionType.transfer, 3);
    final target = book.items.last;
    expect(target.spec, same(row.spec));
    expect(target.product, same(row.product));
    expect(target.ref, row.ref);
    expect(target.qty, 3);
    expect(other.qty, 0);
    expect(book.nextRef(), next);
    const four = ['YQ==', 'Yg==', 'Yw==', 'ZA=='];
    book.setPhotos(other.spec, four);
    expect(target.spec.photos, four);
    expect(() => row.spec.photos.add('ZQ=='), throwsUnsupportedError);
    expect(
      () => book.setPhotos(target.spec, [...four, 'ZQ==']),
      validation(StockBook.tooManyPhotos),
    );
    expect(row.spec.photos, four);
    final copy = StockBook.fromJson(book.toJson());
    expect(copy.item(row.id).spec, same(copy.item(target.id).spec));
    expect(copy.item(other.id).spec.photos, four);
    copy.setPhotos(copy.item(target.id).spec, []);
    expect(copy.item(row.id).spec.photos, isEmpty);
    expect(row.spec.photos, four);
    expect(() => copy.setPhotos(row.spec, []), throwsArgumentError);
  });

  test('Version 0.1.0 flat snapshots migrate without losing IDs, balances or history', () {
    final legacy = <String, dynamic>{
      'items': [
        for (final row in book.items)
          {
            'id': row.id,
            'branch': row.branch.name,
            'name': row.name,
            'variant': row.variant,
            'ref': row.ref,
            'shelf': row.shelf,
            'lot': row.lot,
            'category': row.category,
            'price': row.price,
            'qty': row.qty,
            'minimum': row.minimum,
            'expiry': row.expiry?.toIso8601String(),
          },
      ],
      'movements': book.movements.map((m) => m.toJson()).toList(),
    };
    final migrated = StockBook.fromJson(jsonDecode(jsonEncode(legacy)));
    expect(migrated.items.length, book.items.length);
    expect(
      migrated.movements.map((m) => m.toJson()).toList(),
      legacy['movements'],
    );
    for (final original in book.items) {
      final row = migrated.item(original.id);
      expect(row.qty, original.qty);
      expect(row.branch, original.branch);
      expect(row.ref, original.ref);
      expect(row.expiry, original.expiry);
      expect(row.shelf, original.shelf);
      expect(row.lot, original.lot);
    }
    final vita = migrated.products.singleWhere(
      (p) => p.name == 'VITA YZ ST Multicolor',
    );
    final variants = migrated.variants.where((v) => v.product == vita);
    expect(variants.length, 2);
    for (final spec in variants) {
      expect(
        migrated.items.where((i) => i.spec == spec).map((i) => i.branch),
        unorderedEquals(Branch.values),
      );
    }
    final saved = jsonEncode(migrated);
    final restored = StockBook.fromJson(jsonDecode(saved));
    expect(jsonEncode(restored), saved);
    final first = restored.items.first;
    final original = first.qty;
    restored.apply(
      itemId: first.id,
      type: ActionType.transfer,
      quantity: 1,
      now: now,
    );
    expect(first.qty, original - 1);
    expect(restored.items.length, book.items.length);
  });

  test(
    'Demo balances reconcile from the oldest receipt to the latest action',
    () {
      for (final branch in Branch.values) {
        final stock = book.items.where((i) => i.branch == branch);
        expect(stock.length, inInclusiveRange(14, 20));
        expect(
          stock.map((i) => i.category).toSet(),
          StockBook.categories.toSet(),
        );
        expect(stock.any((i) => i.low), isTrue);
        expect(stock.any((i) => i.expiring(now)), isTrue);
      }
      final totals = <String, int>{};
      final ids = <String>{};
      DateTime? previous;
      for (final m in book.movements.reversed) {
        expect(ids.add(m.id), isTrue);
        if (previous != null) expect(m.time.isBefore(previous), isFalse);
        previous = m.time;
        expect(book.item(m.itemId).branch, m.branch);
        totals[m.itemId] = (totals[m.itemId] ?? 0) + m.delta;
        expect(m.after, totals[m.itemId]);
        expect(m.after, isNonNegative);
      }
      for (final row in book.items) {
        expect(row.qty, totals[row.id] ?? 0);
      }
    },
  );

  test('Receive, issue and physical count update one lot and record the difference', () {
    final row = add();
    final secondShelf = add(shelf: 'B-02');
    expect(row.qty, 0);
    move(row, ActionType.receive, 10);
    expect(row.low, isFalse);
    move(row, ActionType.issue, 3);
    expect(row.qty, 7);
    move(row, ActionType.count, 2);
    expect(row.low, isTrue);
    expect(book.movements.first.delta, -5);
    expect(book.movements.first.after, 2);
    expect(book.movements.first.note, 'Test');
    move(row, ActionType.count, 0);
    expect(row.qty, 0);
    expect(secondShelf.qty, 0);
  });

  test('Invalid actions cannot change inventory or history', () {
    final row = add();
    move(row, ActionType.receive, 3);
    final snapshot = jsonEncode(book);
    for (final action in ActionType.values) {
      expect(() => move(row, action, -1), throwsArgumentError);
      expect(
        () => move(row, action, StockBook.maxQuantity + 1),
        throwsArgumentError,
      );
      if (action != ActionType.count) {
        expect(() => move(row, action, 0), throwsArgumentError);
      }
    }
    expect(() => move(row, ActionType.transfer, 4), throwsArgumentError);
    expect(() => move(row, ActionType.issue, 4), throwsArgumentError);
    expect(
      () => move(row, ActionType.receive, StockBook.maxQuantity),
      throwsArgumentError,
    );
    expect(jsonEncode(book), snapshot);
  });

  test(
    'Duplicate checks honor branch, lot and shelf, ignoring case and spaces',
    () {
      final row = add();
      expect(
        () => add(ref: ' test-A1 ', shelf: ' b-01', lot: 'l-01 '),
        throwsArgumentError,
      );
      expect(add(branch: Branch.centech).id, isNot(row.id));
      expect(add(lot: 'L-02').id, isNot(row.id));
      expect(add(shelf: 'B-02').id, isNot(row.id));
      expect(() => add(ref: ' '), throwsArgumentError);
      expect(() => add(name: '', ref: 'NEW'), throwsArgumentError);
      expect(() => add(shelf: ''), throwsArgumentError);
      expect(() => add(ref: 'NEW', price: -1), throwsArgumentError);
      expect(() => add(ref: 'NEW', minimum: -1), throwsArgumentError);
    },
  );

  test(
    'Transfer creates a receiving lot, preserves expiry and reuses it later',
    () {
      final row = add(expiry: DateTime(2027, 2, 22));
      final unrelated = add(branch: Branch.centech, lot: 'L-02');
      move(row, ActionType.receive, 10);
      final rows = book.items.length;
      move(row, ActionType.transfer, 4);
      final target = book.items.last;
      expect(target.branch, Branch.centech);
      expect(target.lot, row.lot);
      expect(target.expiry, row.expiry);
      expect(target.shelf, 'R-01');
      expect(target.qty, 4);
      expect(row.qty, 6);
      final pair = book.movements.take(2);
      expect(pair.map((m) => m.delta), unorderedEquals([-4, 4]));
      expect(pair.every((m) => m.type == ActionType.transfer), isTrue);
      move(row, ActionType.transfer, 6);
      expect(row.qty, 0);
      expect(target.qty, 10);
      expect(book.items.length, rows + 1);
      move(target, ActionType.transfer, 3);
      expect(row.qty, 3);
      expect(target.qty, 7);
      expect(unrelated.qty, 0);
    },
  );

  test('Transfer rejects a full destination without reducing the source', () {
    final source = add();
    final target = add(branch: Branch.centech);
    move(source, ActionType.receive, 5);
    move(target, ActionType.count, StockBook.maxQuantity);
    final snapshot = jsonEncode(book);
    expect(() => move(source, ActionType.transfer, 1), throwsArgumentError);
    expect(jsonEncode(book), snapshot);
  });

  test(
    'Expiry includes past dates and all of day 30 across a year boundary',
    () {
      expect(add().expiring(now), isFalse);
      expect(
        add(lot: 'PAST', expiry: DateTime(2026, 12, 22)).expiring(now),
        isTrue,
      );
      expect(
        add(lot: 'D30', expiry: DateTime(2027, 1, 22, 23)).expiring(now),
        isTrue,
      );
      expect(
        add(lot: 'D31', expiry: DateTime(2027, 1, 23)).expiring(now),
        isFalse,
      );
    },
  );

  test('JSON round trip preserves stock, history and subsequent actions', () {
    final row = add(name: 'Шүдний материал');
    move(row, ActionType.receive, 7);
    final saved = jsonEncode(book);
    book = StockBook.fromJson(jsonDecode(saved) as Map<String, dynamic>);
    expect(jsonEncode(book), saved);
    move(book.item(row.id), ActionType.issue, 2);
    expect(book.item(row.id).qty, 5);
    expect(book.movements.first.after, 5);
  });
}
