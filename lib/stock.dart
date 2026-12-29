import 'dart:collection';

enum Branch { oyudent, centech }

/// User-entered and imported spellings of a brand can differ in case or spacing.
/// Keep the original label on records and normalize only for comparisons.
String brandKey(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'\s+'), '');
bool sameBrand(String a, String b) => brandKey(a) == brandKey(b);

enum ActionType { receive, issue, count, transfer }

/// Catalog details shared by every variant, lot and branch.
class Product {
  Product._({
    required this.id,
    required this._name,
    required this._category,
    this.code = '',
    this._manufacturer = '',
    this._mongolianName = '',
    this._descriptionEn = '',
    this._descriptionMn = '',
    this._country = '',
  });

  final String id, code;
  String _name, _category, _manufacturer, _mongolianName;
  String _descriptionEn, _descriptionMn, _country;
  String get name => _name;
  String get category => _category;
  String get manufacturer => _manufacturer;
  String get mongolianName => _mongolianName;
  String get descriptionEn => _descriptionEn;
  String get descriptionMn => _descriptionMn;
  String get country => _country;

  Product._fromJson(Map<String, dynamic> json)
    : this._(
        id: json['id'] as String,
        name: json['name'] as String,
        category: json['category'] as String,
        code: json['code'] as String? ?? '',
        manufacturer: json['manufacturer'] as String? ?? '',
        mongolianName: json['mongolianName'] as String? ?? '',
        descriptionEn: json['descriptionEn'] as String? ?? '',
        descriptionMn: json['descriptionMn'] as String? ?? '',
        country: json['country'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'category': category,
    'code': code,
    'manufacturer': manufacturer,
    'mongolianName': mongolianName,
    'descriptionEn': descriptionEn,
    'descriptionMn': descriptionMn,
    'country': country,
  };
}

/// A catalog variant. The shelf and balance fields are only read by the
/// legacy stock registration entry points used to populate demo inventory.
class VariantInput {
  const VariantInput({
    this.label = '',
    this.ref = '',
    this.size = '',
    this.color = '',
    this.weight = '',
    this.barcode = '',
    this.salePrice = 0,
    this.includeHealth = false,
    this.unit = '',
    this.photos = const [],
    this.shelf = 'R-01',
    this.lot = '',
    this.price = 0,
    this.minimum = 0,
    this.expiry,
  });

  final String label, ref, size, color, weight, barcode, unit, shelf, lot;
  final List<String> photos;
  final int salePrice;
  final bool includeHealth;
  final int price, minimum;
  final DateTime? expiry;

  String get displayLabel {
    if (label.trim().isNotEmpty) return label.trim();
    final parts = [
      size.trim(),
      color.trim(),
      weight.trim(),
    ].where((v) => v.isNotEmpty);
    return parts.isEmpty ? 'Standard' : parts.join(' · ');
  }
}

class Variant {
  Variant._({
    required this.id,
    required this.product,
    required this._label,
    required this._ref,
    this._size = '',
    this._color = '',
    this._weight = '',
    this._barcode = '',
    this._salePrice = 0,
    this._includeHealth = false,
    this._unit = '',
    List<String> photos = const [],
    Iterable<String> formerCodes = const [],
  }) : _photos = _checkedPhotos(photos),
       _formerCodes = formerCodes.toSet();

  final Product product;
  final String id;
  // Every lot and branch holds the same Variant object. Catalog edits must
  // preserve that identity and the stable links from invoices to stock rows.
  final Set<String> _formerCodes;
  String _label, _ref, _size, _color, _weight, _unit;
  String get label => _label;
  String get ref => _ref;
  String get size => _size;
  String get color => _color;
  String get weight => _weight;
  String get unit => _unit;
  int _salePrice;
  int get salePrice => _salePrice;
  bool _includeHealth;
  bool get includeHealth => _includeHealth;
  String _barcode;
  String get barcode => _barcode;
  List<String> _photos;
  List<String> get photos => _photos;

  /// A detached input ensures that changing or removing draft photos cannot
  /// alter the saved variant until the entire edit has passed validation.
  VariantInput get catalogInput {
    final generated = VariantInput(
      size: size,
      color: color,
      weight: weight,
    ).displayLabel;
    return VariantInput(
      label: label == generated ? '' : label,
      ref: ref,
      size: size,
      color: color,
      weight: weight,
      unit: unit,
      barcode: barcode,
      salePrice: salePrice,
      includeHealth: includeHealth,
      photos: photos,
    );
  }

  static List<String> _checkedPhotos(List<String> photos) {
    if (photos.length > StockBook.maxPhotos) {
      throw ArgumentError(StockBook.tooManyPhotos);
    }
    return List<String>.unmodifiable(photos);
  }

  Variant.fromJson(Map<String, dynamic> json, Product product)
    : this._(
        id: json['id'] as String,
        product: product,
        ref: json['ref'] as String,
        label: json['label'] as String,
        size: json['size'] as String? ?? '',
        color: json['color'] as String? ?? '',
        weight: json['weight'] as String? ?? '',
        barcode: json['barcode'] as String? ?? '',
        salePrice: json['salePrice'] as int? ?? 0,
        includeHealth: json['includeHealth'] as bool? ?? false,
        unit: json['unit'] as String? ?? '',
        photos: (json['photos'] as List? ?? const []).cast<String>(),
        formerCodes: (json['formerCodes'] as List? ?? const []).cast<String>(),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'productId': product.id,
    'label': label,
    'ref': ref,
    'size': size,
    'color': color,
    'weight': weight,
    'barcode': barcode,
    'salePrice': salePrice,
    'includeHealth': includeHealth,
    'unit': unit,
    'photos': photos,
    if (_formerCodes.isNotEmpty) 'formerCodes': _formerCodes.toList(),
  };
}

/// A single branch, product variant, lot and shelf.
class Item {
  Item._({
    required this.id,
    required this.branch,
    required this.spec,
    required this._shelf,
    required this._lot,
    required this.price,
    required this._minimum,
    required this._expiry,
    this._lotSaleNet,
    this._qty = 0,
  });

  final String id;
  String _shelf, _lot;
  String get lot => _lot;
  String get shelf => _shelf;
  final Variant spec;
  final Branch branch;
  final int price;
  int _minimum;
  int get minimum => _minimum;
  DateTime? _expiry;
  DateTime? get expiry => _expiry;
  num? _lotSaleNet;
  num? get lotSaleNet => _lotSaleNet;
  int _qty;

  Product get product => spec.product;
  String get name => product.name;
  String get category => product.category;
  String get variant => spec.label;
  String get ref => spec.ref;
  int get qty => _qty;
  bool get low => qty <= minimum;

  // Expiry is a calendar date, independent of the time of day or DST.
  bool expiring(DateTime now) {
    final date = expiry;
    if (date == null) return false;
    final lastDay = DateTime.utc(now.year, now.month, now.day + 30);
    return !DateTime.utc(date.year, date.month, date.day).isAfter(lastDay);
  }

  Item._fromJson(Map<String, dynamic> json, Variant spec)
    : this._(
        id: json['id'] as String,
        branch: Branch.values.byName(json['branch'] as String),
        spec: spec,
        shelf: json['shelf'] as String,
        lot: json['lot'] as String,
        price: json['price'] as int,
        lotSaleNet: json['lotSaleNet'] as num?,
        qty: json['qty'] as int,
        minimum: json['minimum'] as int,
        // The live catalog already parsed and validated the calendar day.
        // Disk snapshots still store an ISO string.
        expiry: switch (json['expiry']) {
          null => null,
          DateTime day => day,
          final value => DateTime.parse(value as String),
        },
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'branch': branch.name,
    'variantId': spec.id,
    'shelf': shelf,
    'lot': lot,
    'price': price,
    if (lotSaleNet != null) 'lotSaleNet': lotSaleNet,
    'qty': qty,
    'minimum': minimum,
    'expiry': expiry?.toIso8601String(),
  };
}

class Movement {
  Movement._({
    required this.id,
    required this.itemId,
    required this.note,
    required this.time,
    required this.delta,
    required this.after,
    required this.branch,
    required this.type,
  });

  final String id, itemId, note;
  final DateTime time;
  final int delta, after;
  final Branch branch;
  final ActionType type;

  Movement._fromJson(Map<String, dynamic> json)
    : this._(
        id: json['id'] as String,
        itemId: json['itemId'] as String,
        note: json['note'] as String,
        time: DateTime.parse(json['time'] as String),
        delta: json['delta'] as int,
        after: json['after'] as int,
        branch: Branch.values.byName(json['branch'] as String),
        type: ActionType.values.byName(json['type'] as String),
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'itemId': itemId,
    'note': note,
    'time': time.toIso8601String(),
    'delta': delta,
    'after': after,
    'branch': branch.name,
    'type': type.name,
  };
}

class StockBook {
  static const categories = [
    'Consumables',
    'Instruments',
    'Ceramics',
    'Equipment',
  ];
  static const maxQuantity = 999999;
  static const maxPrice = 999999999;
  static const maxPhotos = 4;
  static const duplicateProduct =
      'This product already exists for this brand and category.';
  static const duplicateRef = 'This reference already belongs to a variant.';
  static const duplicateBarcode = 'This lot number is already in use.';
  static const invalidBarcode =
      'A lot number must use printable ASCII characters.';
  static const duplicateLot =
      'This reference and lot already exist on this shelf.';
  static const tooManyPhotos = 'A variant can have up to four photos.';

  final List<Product> products = [];
  final List<Variant> variants = [];
  final List<Item> _items = [];
  late final List<Item> items = UnmodifiableListView(_items);
  // Balances are appended only, and a shelf/lot correction retains its ID.
  // Delay indexing until a receipt, transfer or count resolves a balance.
  // Reverse iteration keeps the old first-match behavior for legacy IDs.
  late final Map<String, Item> _byItemId = {
    for (final row in _items.reversed) row.id: row,
  };
  final List<Movement> movements = [];

  StockBook.empty();

  /// Registration only appends products and variants. Duplicate the list
  /// containers, and clone just the variant that validation could mutate.
  /// Preserve server barcodes and original lot references during a preview.
  StockBook catalogPreview({Variant? editing}) {
    final copy = StockBook.empty();
    copy.products.addAll(products);
    copy._items.addAll(items);
    copy.movements.addAll(movements);
    for (final v in variants) {
      copy.variants.add(
        identical(v, editing) ? Variant.fromJson(v.toJson(), v.product) : v,
      );
    }
    return copy;
  }

  StockBook.fromJson(
    Map<String, dynamic> json, {
    bool generateMissingBarcodes = true,
  }) {
    if (!json.containsKey('products') && !json.containsKey('variants')) {
      _migrateFlatStock((json['items'] as List).cast<Map<String, dynamic>>());
    } else {
      final byProduct = <String, Product>{};
      final byVariant = <String, Variant>{};
      for (final row
          in (json['products'] as List).cast<Map<String, dynamic>>()) {
        final product = Product._fromJson(row);
        byProduct[product.id] = product;
        products.add(product);
      }
      for (final row
          in (json['variants'] as List).cast<Map<String, dynamic>>()) {
        final product = byProduct[row['productId']];
        if (product == null) throw const FormatException('Unknown product.');
        final spec = Variant.fromJson(row, product);
        byVariant[spec.id] = spec;
        variants.add(spec);
      }
      for (final row in (json['items'] as List).cast<Map<String, dynamic>>()) {
        final spec = byVariant[row['variantId']];
        if (spec == null) throw const FormatException('Unknown variant.');
        _items.add(Item._fromJson(row, spec));
      }
    }
    // Legacy snapshots contain empty barcodes. Preserve every printed code,
    // including ambiguous legacy codes, and reserve all before assigning new ones.
    if (generateMissingBarcodes &&
        variants.any((v) => v.barcode.trim().isEmpty)) {
      final generate = _generator('OYB', []);
      for (final v in variants) {
        if (v.barcode.trim().isEmpty) v._barcode = generate();
      }
    }
    for (final row in json['movements'] as List) {
      movements.add(Movement._fromJson(row as Map<String, dynamic>));
    }
  }

  // Version 0.1.0 kept the entire product on every shelf row. Reuse the
  // original row IDs: every movement already points at one of these IDs.
  void _migrateFlatStock(List<Map<String, dynamic>> rows) {
    final byName = <(String, String), Product>{};
    final byRef = <(Product, String, String), Variant>{};
    for (final row in rows) {
      final name = (row['name'] as String).trim();
      final category = (row['category'] as String).trim();
      final label = VariantInput(label: row['variant'] as String? ?? '')
          .displayLabel;
      final ref = (row['ref'] as String).trim();
      final product = byName.putIfAbsent((_key(name), _key(category)), () {
        final p = Product._(
          id: 'product-${products.length + 1}',
          name: name,
          category: category,
        );
        products.add(p);
        return p;
      });
      // Older installations allowed the same reference for unrelated items.
      // Preserve those labels and never collapse their stock into one variant.
      final spec = byRef.putIfAbsent((product, _key(ref), _key(label)), () {
        final v = Variant._(
          id: 'variant-${variants.length + 1}',
          product: product,
          label: label,
          ref: ref,
        );
        variants.add(v);
        return v;
      });
      _items.add(Item._fromJson(row, spec));
    }
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': 3,
    'products': products.map((p) => p.toJson()).toList(),
    'variants': variants.map((v) => v.toJson()).toList(),
    'items': items.map((i) => i.toJson()).toList(),
    'movements': movements.map((m) => m.toJson()).toList(),
  };

  Item item(String id) =>
      _byItemId[id] ??
      (throw ArgumentError.value(id, 'itemId', 'Unknown item'));

  static String _key(String value) => value.trim().toUpperCase();

  /// Never reuse a printed identifier as an auto-generated code of another type.
  String Function() _generator(
    String prefix,
    Iterable<String> reserved, {
    String? preferred,
  }) {
    final used = {
      for (final v in variants) ...[
        _key(v.ref),
        _key(v.barcode),
        ...v._formerCodes,
      ],
      for (final i in items) _key(i.lot),
      for (final s in reserved) _key(s),
    };
    var n = 1;
    return () {
      if (preferred != null && used.add(_key(preferred))) return preferred;
      while (n <= 999999) {
        final value = '$prefix-${(n++).toString().padLeft(6, '0')}';
        if (used.add(value)) return value;
      }
      throw ArgumentError('No free $prefix numbers remain.');
    };
  }

  String nextRef([Iterable<String> reserved = const []]) =>
      _generator('OYD', reserved)();
  String nextBarcode([Iterable<String> reserved = const []]) =>
      _generator('OYB', reserved)();
  String nextLot([Iterable<String> reserved = const []]) =>
      _generator('LOT', reserved)();

  /// Two counters may have different drafts for the same receipt. A pending
  /// count is not yet in the server's list of assigned lot numbers.
  String lotForStock(
    String branchId,
    String stockId,
    Iterable<String> reserved,
  ) {
    final code = 'LOT-$branchId-$stockId';
    return _generator(
      'LOT',
      reserved,
      preferred:
          RegExp(r'^LOT-[0-9A-Za-z]+-[0-9A-Za-z]+$').hasMatch(code) &&
              code.length <= 32
          ? code
          : null,
    )();
  }

  Product? catalogProduct(String name, String category, String manufacturer) {
    for (final product in products) {
      if (_key(product.name) == _key(name) &&
          _key(product.category) == _key(category) &&
          sameBrand(product.manufacturer, manufacturer)) {
        return product;
      }
    }
    return null;
  }

  static void _checkRange(int n, String field, int min, int max) {
    if (n < min || n > max) {
      throw ArgumentError.value(n, field, 'Must be between $min and $max');
    }
  }

  /// Registers only shared product and variant metadata. A location starts
  /// to exist when stock is physically counted or received.
  Variant registerCatalog({
    required String name,
    required String category,
    String code = '',
    String manufacturer = '',
    String mongolianName = '',
    String descriptionEn = '',
    String descriptionMn = '',
    String country = '',
    required VariantInput first,
  }) {
    final p = _newProduct(
      name: name,
      category: category,
      code: code,
      manufacturer: manufacturer,
      mongolianName: mongolianName,
      descriptionEn: descriptionEn,
      descriptionMn: descriptionMn,
      country: country,
    );
    final spec = _newVariant(p, first);
    products.add(p);
    variants.add(spec);
    return spec;
  }

  Variant addCatalogVariant({
    required Product product,
    required VariantInput input,
  }) {
    if (!products.contains(product)) throw ArgumentError('Unknown product.');
    final spec = _newVariant(product, input);
    variants.add(spec);
    return spec;
  }

  Product _newProduct({
    required String name,
    required String category,
    required String code,
    required String manufacturer,
    required String mongolianName,
    required String descriptionEn,
    required String descriptionMn,
    required String country,
  }) {
    if (name.trim().isEmpty || category.trim().isEmpty) {
      throw ArgumentError('Name and category are required.');
    }
    if (catalogProduct(name, category, manufacturer) != null) {
      throw ArgumentError(duplicateProduct);
    }
    return Product._(
      id: 'product-${products.length + 1}',
      name: name.trim(),
      category: category.trim(),
      code: code.trim(),
      manufacturer: manufacturer.trim(),
      mongolianName: mongolianName.trim(),
      descriptionEn: descriptionEn.trim(),
      descriptionMn: descriptionMn.trim(),
      country: country.trim(),
    );
  }

  /// The product object is shared by all its variants and branch balances.
  /// Validate before changing it so an invalid edit leaves every link intact.
  void updateCatalogProduct({
    required Product product,
    required String name,
    required String mongolianName,
    required String category,
    required String manufacturer,
    required String country,
    required String descriptionEn,
    required String descriptionMn,
  }) {
    if (!products.contains(product) ||
        name.trim().isEmpty ||
        category.trim().isEmpty) {
      throw ArgumentError('Select a product and enter a name and category.');
    }
    final other = catalogProduct(name, category, manufacturer);
    if (other != null && other != product) {
      throw ArgumentError(duplicateProduct);
    }
    product
      .._name = name.trim()
      .._mongolianName = mongolianName.trim()
      .._category = category.trim()
      .._manufacturer = manufacturer.trim()
      .._country = country.trim()
      .._descriptionEn = descriptionEn.trim()
      .._descriptionMn = descriptionMn.trim();
  }

  /// Legacy combined registration for fixtures and stock imports only.
  Item register({
    required Branch branch,
    required String name,
    required String category,
    String code = '',
    String manufacturer = '',
    String mongolianName = '',
    String descriptionEn = '',
    String descriptionMn = '',
    String country = '',
    required VariantInput first,
  }) {
    final product = _newProduct(
      name: name,
      category: category,
      code: code,
      manufacturer: manufacturer,
      mongolianName: mongolianName,
      descriptionEn: descriptionEn,
      descriptionMn: descriptionMn,
      country: country,
    );
    final row = _createVariant(branch, product, first);
    products.add(product);
    return row;
  }

  Item addVariant({
    required Branch branch,
    required Product product,
    required VariantInput input,
  }) {
    if (!products.contains(product)) throw ArgumentError('Unknown product.');
    return _createVariant(branch, product, input);
  }

  /// A balance can arrive before its catalog barcode. Keep existing references
  /// and object identity, and never assign a code owned by another variant.
  void fillMissingBarcodes(Map<String, String> byVariantId) {
    final owners = <String, String?>{};
    for (final v in variants) {
      for (final raw in [
        v.ref,
        v.barcode,
        ...v._formerCodes,
        if (v.barcode.isEmpty) byVariantId[v.id] ?? '',
      ]) {
        final code = _key(raw);
        if (code.isEmpty) continue;
        owners.update(
          code,
          (id) => id == v.id ? id : null,
          ifAbsent: () => v.id,
        );
      }
    }
    for (final v in variants) {
      final code = byVariantId[v.id]?.trim();
      if (v.barcode.isEmpty && code != null && owners[_key(code)] == v.id) {
        v._barcode = code;
      }
    }
  }

  /// Validate first so an invalid edit cannot partially rename an existing
  /// variant or alter stock. Prior labels are kept out of future allocations.
  Variant updateCatalogVariant({
    required Variant spec,
    required VariantInput input,
  }) {
    if (!variants.contains(spec)) throw ArgumentError('Unknown variant.');
    final next = _newVariant(spec.product, input, editing: spec);
    spec._formerCodes
      ..add(_key(spec.ref))
      ..add(_key(spec.barcode))
      ..remove(_key(next.ref))
      ..remove(_key(next.barcode))
      ..remove('');
    spec
      .._label = next.label
      .._ref = next.ref
      .._size = next.size
      .._weight = next.weight
      .._color = next.color
      .._unit = next.unit
      .._salePrice = next.salePrice
      .._barcode = next.barcode
      .._includeHealth = next.includeHealth
      .._photos = next.photos;
    return spec;
  }

  Variant _newVariant(Product product, VariantInput input, {Variant? editing}) {
    _checkRange(input.salePrice, 'salePrice', 0, maxPrice);
    final ref = input.ref.trim().isEmpty
        ? nextRef([input.barcode])
        : input.ref.trim();
    bool taken(String value) {
      final code = _key(value);
      return variants.any(
        (v) =>
            v != editing &&
            (_key(v.ref) == code ||
                _key(v.barcode) == code ||
                v._formerCodes.contains(code)),
      );
    }

    if (ref != editing?.ref && taken(ref)) {
      throw ArgumentError(duplicateRef);
    }
    final barcode = input.barcode.trim().isEmpty
        ? nextBarcode([ref])
        : input.barcode.trim();
    if (barcode != editing?.barcode &&
        (barcode.length > 100 ||
            barcode.codeUnits.any((c) => c < 32 || c > 126))) {
      throw ArgumentError(invalidBarcode);
    }
    if (barcode != editing?.barcode && taken(barcode)) {
      throw ArgumentError(duplicateBarcode);
    }
    return Variant._(
      id: editing?.id ?? 'variant-${variants.length + 1}',
      product: product,
      label: input.displayLabel,
      ref: ref,
      size: input.size.trim(),
      color: input.color.trim(),
      weight: input.weight.trim(),
      barcode: barcode,
      salePrice: input.salePrice,
      includeHealth: input.includeHealth,
      unit: input.unit.trim(),
      photos: input.photos,
    );
  }

  Item _createVariant(Branch branch, Product product, VariantInput input) {
    final spec = _newVariant(product, input);
    // The new product and variant remain detached until all lot checks pass.
    final row = _createLot(
      branch: branch,
      spec: spec,
      shelf: input.shelf,
      lot: input.lot,
      price: input.price,
      minimum: input.minimum,
      expiry: input.expiry,
    );
    variants.add(spec);
    return row;
  }

  void setHealth(Variant spec, bool value) {
    if (!variants.contains(spec)) throw ArgumentError('Unknown variant.');
    spec._includeHealth = value;
  }

  void setSalePrice(Variant variant, int net) {
    if (!variants.contains(variant)) throw ArgumentError('Unknown variant.');
    _checkRange(net, 'salePrice', 0, maxPrice);
    variant._salePrice = net;
  }

  void setMinimum(Item item, int minimum) {
    if (_byItemId[item.id] != item) throw ArgumentError('Unknown lot.');
    _checkRange(minimum, 'minimum', 0, maxQuantity);
    item._minimum = minimum;
  }

  void setPhotos(Variant spec, List<String> photos) {
    if (!variants.contains(spec)) throw ArgumentError('Unknown variant.');
    spec._photos = Variant._checkedPhotos(photos);
  }

  Item addLot({
    required Branch branch,
    required Variant spec,
    required String shelf,
    required String lot,
    required int price,
    required int minimum,
    DateTime? expiry,
    num? lotSaleNet,
  }) {
    if (!variants.contains(spec)) throw ArgumentError('Unknown variant.');
    return _createLot(
      branch: branch,
      spec: spec,
      shelf: shelf,
      lot: lot,
      price: price,
      minimum: minimum,
      expiry: expiry,
      lotSaleNet: lotSaleNet,
    );
  }

  /// Compatibility entry point for callers using the original shelf form.
  Item add({
    required Branch branch,
    required String name,
    required String variant,
    required String ref,
    required String shelf,
    required String lot,
    required String category,
    required int price,
    required int minimum,
    DateTime? expiry,
  }) {
    if (ref.trim().isEmpty) throw ArgumentError('Reference is required.');
    final product = catalogProduct(name, category, '');
    final input = VariantInput(
      label: variant,
      ref: ref,
      shelf: shelf,
      lot: lot,
      price: price,
      minimum: minimum,
      expiry: expiry,
    );
    if (product == null) {
      return register(
        branch: branch,
        name: name,
        category: category,
        first: input,
      );
    }
    for (final spec in variants) {
      if (spec.product == product &&
          _key(spec.ref) == _key(ref) &&
          _key(spec.label) == _key(input.displayLabel)) {
        return addLot(
          branch: branch,
          spec: spec,
          shelf: shelf,
          lot: lot,
          price: price,
          minimum: minimum,
          expiry: expiry,
        );
      }
    }
    return addVariant(branch: branch, product: product, input: input);
  }

  Item _createLot({
    required Branch branch,
    required Variant spec,
    required String shelf,
    required String lot,
    required int price,
    required int minimum,
    DateTime? expiry,
    num? lotSaleNet,
  }) {
    if (shelf.trim().isEmpty) throw ArgumentError('Shelf is required.');
    _checkRange(price, 'price', 0, maxPrice);
    _checkRange(minimum, 'minimum', 0, maxQuantity);
    if (items.any(
      (i) =>
          i.branch == branch &&
          _key(i.ref) == _key(spec.ref) &&
          _key(i.lot) == _key(lot) &&
          _key(i.shelf) == _key(shelf),
    )) {
      throw ArgumentError(duplicateLot);
    }
    int number = items.length + 1;
    while (_byItemId.containsKey('sku-$number')) {
      number++;
    }
    final row = Item._(
      id: 'sku-$number',
      branch: branch,
      spec: spec,
      shelf: shelf.trim(),
      lot: lot.trim(),
      price: price,
      lotSaleNet: lotSaleNet,
      minimum: minimum,
      expiry: expiry == null
          ? null
          : DateTime(expiry.year, expiry.month, expiry.day),
    );
    _items.add(row);
    _byItemId[row.id] = row;
    return row;
  }

  /// Update the counted balance in place, retaining its cost and movement IDs.
  /// A null sale price leaves the existing lot/variant price selection intact.
  void correctCountDetails(
    Item row, {
    required String lot,
    required DateTime? expiry,
    num? saleNet,
  }) {
    if (_byItemId[row.id] != row ||
        (lot.trim().isEmpty && row.lot.isNotEmpty) ||
        (saleNet != null &&
            (!saleNet.isFinite || saleNet < 0 || saleNet > maxPrice))) {
      throw ArgumentError('Invalid count details.');
    }
    row._lot = lot.trim();
    row._expiry = expiry;
    if (saleNet != null) row._lotSaleNet = saleNet;
  }

  /// An approved relocation keeps the lot and its movement history intact.
  void setShelf(Item row, String shelf) {
    if (_byItemId[row.id] != row || shelf.trim().isEmpty) {
      throw ArgumentError('Choose a valid stock row and shelf.');
    }
    if (items.any(
      (other) =>
          other != row &&
          other.branch == row.branch &&
          _key(other.ref) == _key(row.ref) &&
          _key(other.lot) == _key(row.lot) &&
          _key(other.shelf) == _key(shelf),
    )) {
      throw ArgumentError(duplicateLot);
    }
    row._shelf = shelf.trim();
  }

  /// A count sets the balance. All other actions take a positive number of units.
  void apply({
    required String itemId,
    required ActionType type,
    required int quantity,
    String note = '',
    DateTime? now,
  }) {
    final source = item(itemId);
    _checkRange(
      quantity,
      'quantity',
      type == ActionType.count ? 0 : 1,
      maxQuantity,
    );
    final delta = switch (type) {
      ActionType.receive => quantity,
      ActionType.issue || ActionType.transfer => -quantity,
      ActionType.count => quantity - source.qty,
    };
    _checkRange(source.qty + delta, 'stock', 0, maxQuantity);
    final time = now ?? DateTime.now();

    // Check both balances before recording either half of a transfer.
    Item? target;
    if (type == ActionType.transfer) {
      final other = source.branch == Branch.oyudent
          ? Branch.centech
          : Branch.oyudent;
      for (final row in items) {
        if (row.branch == other &&
            row.spec == source.spec &&
            _key(row.lot) == _key(source.lot)) {
          target = row;
          if (_key(row.shelf) == _key(source.shelf)) break;
        }
      }
      if (target != null) {
        if (target.expiry != source.expiry) {
          throw ArgumentError(
            'The receiving lot has a different variant or expiry.',
          );
        }
        _checkRange(target.qty + quantity, 'receiving stock', 0, maxQuantity);
      } else {
        target = addLot(
          branch: other,
          spec: source.spec,
          shelf: 'R-01',
          lot: source.lot,
          price: source.price,
          minimum: source.minimum,
          expiry: source.expiry,
        );
      }
    }

    final prefix = switch (type) {
      ActionType.receive => 'IN',
      ActionType.issue => 'OUT',
      ActionType.transfer => 'TR',
      ActionType.count => 'CNT',
    };
    final number = 1001 + movements.length;
    void record(Item row, int change, String suffix) {
      row._qty += change;
      final entry = Movement._(
        id: '$prefix-$number$suffix',
        itemId: row.id,
        note: note.trim(),
        time: time,
        delta: change,
        after: row.qty,
        branch: row.branch,
        type: type,
      );
      final position = movements.indexWhere((m) => !m.time.isAfter(time));
      movements.insert(position == -1 ? movements.length : position, entry);
    }

    record(source, delta, target == null ? '' : '-OUT');
    if (target != null) record(target, quantity, '-IN');
  }

  /// Fictional quantities, references, prices and movements for an offline demo.
  StockBook.demo({DateTime? now}) {
    final today = now ?? DateTime.now();
    void seed(
      String name,
      String variant,
      String ref,
      String shelf,
      String category,
      int price,
      int minimum,
      int? oyudent,
      int? centech, {
      String lot = '',
      String size = '',
      String color = '',
      String weight = '',
      String unit = 'pcs',
      int? days,
    }) {
      final input = VariantInput(
        label: variant,
        ref: ref,
        shelf: shelf,
        lot: lot,
        price: price,
        minimum: minimum,
        size: size,
        color: color,
        weight: weight,
        unit: unit,
        expiry: days == null
            ? null
            : DateTime(today.year, today.month, today.day + days),
      );
      final manufacturer = switch (name.split(' ').first) {
        'ASA' => 'ASA Dental',
        'Dentsply' => 'Dentsply Sirona',
        final brand => brand,
      };
      final product = catalogProduct(name, category, manufacturer);
      Variant? spec;
      for (final branch in Branch.values) {
        final opening = branch == Branch.oyudent ? oyudent : centech;
        if (opening == null) continue;
        final Item row;
        if (spec != null) {
          row = addLot(
            branch: branch,
            spec: spec,
            shelf: shelf,
            lot: lot,
            price: price,
            minimum: minimum,
            expiry: input.expiry,
          );
        } else if (product != null) {
          row = addVariant(branch: branch, product: product, input: input);
        } else {
          row = register(
            branch: branch,
            name: name,
            category: category,
            manufacturer: manufacturer,
            first: input,
          );
        }
        spec = row.spec;
        if (opening > 0) {
          apply(
            itemId: row.id,
            type: ActionType.receive,
            quantity: opening,
            now: today.subtract(Duration(days: 48 - items.length)),
            note: 'Opening stock',
          );
        }
      }
    }

    seed(
      'VITA YZ ST Multicolor',
      'A2 · 98.4 × 18 mm',
      'YZ-ST-A2-18',
      'A-01',
      'Ceramics',
      485000,
      6,
      18,
      9,
      lot: 'YZ-2418',
      color: 'A2',
      size: '98.4 x 18 mm',
      unit: 'disc',
      days: 450,
    );
    seed(
      'Tokuyama Estelite Sigma Quick',
      'A2 · 3.8 g',
      'ESQ-A2',
      'B-01',
      'Consumables',
      96000,
      8,
      12,
      11,
      lot: 'ES-820',
      color: 'A2',
      weight: '3.8 g',
      unit: 'syringe',
      days: 12,
    );
    seed(
      'Medesy Mouth Mirror',
      'No. 4 · 22 mm',
      'MED-4904',
      'C-01',
      'Instruments',
      19500,
      10,
      48,
      17,
    );
    seed(
      'Renfert Twister',
      '230 V · 500 ml',
      'REN-1826',
      'D-01',
      'Equipment',
      4450000,
      1,
      2,
      3,
    );
    seed(
      'VITA VM 9 Base Dentine',
      'A2 · 12 g',
      'VM9-A2-12',
      'A-02',
      'Ceramics',
      84000,
      5,
      8,
      7,
      lot: 'VD-8612',
      color: 'A2',
      weight: '12 g',
      days: 298,
    );
    seed(
      'Kerr OptiBond Solo Plus',
      '5 ml',
      'OB-SP-5',
      'B-02',
      'Consumables',
      159000,
      5,
      4,
      3,
      lot: 'OB-715',
      size: '5 ml',
      unit: 'bottle',
      days: 24,
    );
    seed(
      'ASA Dental Explorer',
      'No. 6 · Single end',
      'ASA-0601',
      'C-02',
      'Instruments',
      29500,
      8,
      28,
      16,
    );
    seed(
      'VITA YZ ST Multicolor',
      'A3 · 98.4 × 16 mm',
      'YZ-ST-A3-16',
      'A-01',
      'Ceramics',
      460000,
      6,
      14,
      16,
      lot: 'YZ-2616',
      color: 'A3',
      size: '98.4 x 16 mm',
      unit: 'disc',
      days: 394,
    );
    seed(
      'Ivoclar IPS e.max Press',
      'LT A1 · 5 ingots',
      'EMP-LT-A1',
      'A-03',
      'Ceramics',
      315000,
      4,
      7,
      5,
      lot: 'EM-128',
      color: 'LT A1',
      unit: 'box',
      days: 610,
    );
    seed(
      'Renfert GEO Classic',
      'Blue · 75 g',
      'GEO-75-B',
      'B-03',
      'Consumables',
      64500,
      6,
      23,
      11,
      lot: 'GW-317',
      color: 'Blue',
      weight: '75 g',
    );
    seed(
      'Morita Root ZX mini',
      'White',
      'ROOT-ZX-M',
      'D-02',
      'Equipment',
      1980000,
      1,
      2,
      1,
    );
    seed(
      'Dentsply Sirona AH Plus',
      '2 × 4 ml',
      'AH-PLUS-8',
      'B-04',
      'Consumables',
      312000,
      5,
      8,
      3,
      lot: 'AH-774',
      size: '2 x 4 ml',
      unit: 'kit',
      days: 64,
    );
    seed(
      'SDI Pola Office',
      '3 patient kit',
      'POL-OF-3',
      'B-05',
      'Consumables',
      183000,
      4,
      2,
      1,
      lot: 'PO-103',
      days: -2,
    );
    seed(
      'Medesy College Tweezers',
      '150 mm',
      'MED-1020',
      'C-03',
      'Instruments',
      46500,
      5,
      27,
      9,
    );
    seed(
      'ASA Dental Impression Tray',
      'Upper · M',
      'ASA-TR-M',
      'C-04',
      'Instruments',
      55500,
      4,
      2,
      10,
    );
    seed(
      'Ivoclar OptraGate',
      'Regular · 80 pcs',
      'OPG-R-80',
      'B-06',
      'Consumables',
      286000,
      10,
      12,
      null,
      lot: 'OG-425',
      days: 95,
    );
    seed(
      'VITA AKZENT Plus',
      'Glaze paste · 4 g',
      'AKZ-GP-4',
      'A-04',
      'Ceramics',
      108000,
      3,
      4,
      null,
      lot: 'AK-106',
      days: 154,
    );
    seed(
      'Renfert lay:art Style',
      'Size 6',
      'REN-LAS-6',
      'C-05',
      'Instruments',
      98000,
      4,
      null,
      13,
    );
    seed(
      'Renfert Easyclean',
      '230 V · 2.75 L',
      'REN-1850',
      'D-03',
      'Equipment',
      2360000,
      1,
      null,
      2,
    );

    void move(
      Branch branch,
      String ref,
      ActionType type,
      int qty,
      int minutes,
      String note,
    ) {
      final row = items.singleWhere((i) => i.ref == ref && i.branch == branch);
      apply(
        itemId: row.id,
        type: type,
        quantity: qty,
        now: today.subtract(Duration(minutes: minutes)),
        note: note,
      );
    }

    const o = Branch.oyudent, c = Branch.centech;
    const incoming = ActionType.receive, outgoing = ActionType.issue;
    const count = ActionType.count, transfer = ActionType.transfer;

    // Past orders arrived in batches and were issued the following afternoon.
    // Generate real ledger entries so every chart bar has supporting records.
    const refs = ['MED-4904', 'OB-SP-5', 'ESQ-A2', 'AH-PLUS-8'];
    const orders = {
      o: [8, 12, 7, 9, 15, 5, 13, 10, 18, 7, 14, 12, 6],
      c: [12, 5, 14, 8, 6, 11, 7, 16, 5, 14, 9, 6, 10],
    };
    for (final order in orders.entries) {
      for (int i = 0; i < order.value.length; i++) {
        final day = today.day - order.value.length - 1 + i;
        final ref = refs[(i + order.key.index) % refs.length];
        final row = items.singleWhere(
          (item) => item.branch == order.key && item.ref == ref,
        );
        apply(
          itemId: row.id,
          type: incoming,
          quantity: order.value[i],
          now: DateTime(today.year, today.month, day, 9, 15 + i),
          note: 'Supplier delivery',
        );
        apply(
          itemId: row.id,
          type: outgoing,
          quantity: order.value[i],
          now: DateTime(today.year, today.month, day + 1, 14, 20 + i),
          note: order.key == o ? 'Clinic order' : 'Training supplies',
        );
      }
    }

    move(o, 'MED-1020', outgoing, 5, 8530, 'Clinic order');
    move(c, 'REN-LAS-6', incoming, 8, 7210, 'Lab supplies');
    move(o, 'YZ-ST-A3-16', incoming, 12, 6710, 'Restock');
    move(c, 'ROOT-ZX-M', outgoing, 1, 6200, 'Training room');
    move(o, 'ASA-TR-M', outgoing, 2, 4550, 'Clinic order');
    move(c, 'EMP-LT-A1', count, 7, 3680, 'Shelf check');
    move(o, 'OPG-R-80', incoming, 18, 3170, 'Restock');
    move(c, 'GEO-75-B', outgoing, 3, 2680, 'Lab order');
    move(o, 'ASA-0601', transfer, 4, 1510, 'Training supplies');
    move(c, 'ESQ-A2', outgoing, 2, 925, 'Course supplies');
    move(o, 'VM9-A2-12', count, 7, 373, 'Shelf check');
    move(c, 'MED-4904', count, 16, 218, 'Shelf check');
    move(o, 'YZ-ST-A2-18', transfer, 3, 107, 'Lab stock');
    move(c, 'EMP-LT-A1', incoming, 8, 74, 'Restock');
    move(o, 'ESQ-A2', outgoing, 6, 39, 'Clinic order');
    move(c, 'YZ-ST-A3-16', outgoing, 2, 24, 'Lab order');
    move(o, 'MED-4904', incoming, 24, 8, 'Restock');
  }
}
