import 'package:flutter/foundation.dart' show compute, kIsWeb;

import 'catalog_options.dart' show CatalogOption, choiceKey;
import 'main.dart' show Locations, References;
import 'stock.dart';
import 'warehouse_api.dart';
import 'warehouse_api_branches.dart';

export 'warehouse_api_branches.dart' show ConnectedBranch;

typedef _Row = WarehouseApiRow;

// Only the fixed field lists below are cached. No product, lot or branch
// values live in this cache.
final _fieldAliases = <String, List<String>>{};
String _field(Object? value) {
  if (value is! String && value is! num) return '';
  final s = value.toString().trim();
  return s == 'null' ? '' : s;
}

String _read(Map? row, String keys) {
  if (row == null) return '';
  if (!keys.contains(' ')) return _field(row[keys]);
  final aliases = _fieldAliases[keys] ??= keys.split(' ');
  for (final key in aliases) {
    final s = _field(row[key]);
    if (s.isNotEmpty) return s;
  }
  return '';
}

Map? _map(Object? raw) => raw is Map ? raw : null;
Iterable<_Row> _rows(Object? raw) =>
    raw is List ? raw.whereType<_Row>() : const [];
String _normalized(String s) => s.trim().toLowerCase();
const _costFields = 'unit_cost unitCost cost';
const _invoiceFields = 'in_invoice_id inInvoiceId invoice_id';
const _balanceIdFields = 'stock_id stockId stockID id';
// GetAvailableStocks stores the price from the original lot in base_unit_price.
// The POS unit_price and price can include a temporary discount.
const _netFields =
    'net_unit_price netUnitPrice base_unit_price baseUnitPrice sale_price salePrice';
bool _missingCost(_Row row) =>
    _read(row, _costFields).isEmpty && _read(row, _invoiceFields).isNotEmpty;

/// Resolve branch identity before reading any catalog, balances or references.
/// Never use directory position or a fallback demo branch.
class ConnectedWarehouse {
  ConnectedWarehouse(this.api);
  final WarehouseApi api;
  final _ids = <String, Branch>{};

  Future<List<ConnectedBranch>> branchChoices() async {
    _ids.clear();
    final choices = connectedBranches(await api.branches());
    if (choices.isEmpty) {
      throw const WarehouseApiException(
        'No authorized Oyudent or Centech branch could be identified.',
        'Оюудент эсвэл Сентех салбарын эрх олдсонгүй.',
      );
    }
    for (final choice in choices) {
      _ids[choice.id] = choice.branch;
    }
    return choices;
  }

  /// Only use the convenience map when each company has one directory ID.
  /// A caller with multiple sites must present [branchChoices] for selection.
  Future<Map<Branch, String>> branches() async {
    final choices = await branchChoices();
    final result = <Branch, String>{};
    for (final choice in choices) {
      if (result.containsKey(choice.branch)) {
        throw const WarehouseApiException(
          'Select a warehouse branch to continue.',
          'Үргэлжлүүлэхийн тулд агуулахын салбараа сонгоно уу.',
        );
      }
      result[choice.branch] = choice.id;
    }
    return Map.unmodifiable(result);
  }

  Future<ConnectedStock> load(Branch branch, String branchId) async {
    if (_ids.isEmpty) await branchChoices();
    if (_ids[branchId] != branch) {
      throw const WarehouseApiException(
        'This branch is unavailable.',
        'Салбарын эрхээ шалгана уу.',
      );
    }
    final scope = branchId;
    final warnings = <String>[];
    final failures = <String, WarehouseApiException>{};
    Future<List<_Row>> optional(
      String title,
      Future<List<_Row>> Function() request,
    ) async {
      try {
        return await request();
      } on WarehouseApiException catch (e) {
        failures[title] = e;
        warnings.add('$title unavailable · ${e.message(false)}');
        return [];
      }
    }

    Future<_Row> places() async {
      try {
        return await api.locationData(scope);
      } on WarehouseApiException catch (e) {
        warnings.add('Shelves · ${e.message(false)}');
        return {
          'warehouses': await optional(
            'Warehouses',
            () => api.warehouses(scope),
          ),
        };
      }
    }

    // Registration and the reference editor in 1.7.3 use different routes.
    // Ask for the full directory only when the small dropdown has no data.
    Future<List<_Row>> categories(String group) async {
      try {
        final rows = await api.refs(scope, group);
        if (rows.isNotEmpty) return rows;
      } on WarehouseApiException catch (error) {
        if (!const {404, 405}.contains(error.statusCode)) rethrow;
      }
      return api.referenceList(scope, group);
    }

    final references = <String, Future<List<_Row>> Function()>{
      'manufacturer': () => api.partners(scope),
      'manufacturerRecords': () =>
          api.referenceList(scope, 'PRODUCT_MANUFACTURER'),
      'country': () => api.referenceList(scope, 'COUNTRY'),
      'parent': () => categories('PRODUCT_PARENT_CATEGORY'),
      'category': () => categories('PRODUCT_CATEGORY'),
      'color': () => api.refs(scope, 'PRODUCT_COLOR'),
      'size': () => api.refs(scope, 'PRODUCT_SIZE'),
      'unit': () => api.refs(scope, 'PRODUCT_UNIT'),
    };
    // Older servers omit unit costs. Begin the fallback as soon as stock is
    // available instead of waiting for the entire directory and catalog.
    List<_Row>? receiptCosts;
    Future<List<_Row>> balances() async {
      final stock = await optional('Stock balances', () => api.stocks(scope));
      if (stock.any(_missingCost)) {
        receiptCosts = await optional(
          'Receipt costs',
          () => api.stockDetails(scope),
        );
      }
      return stock;
    }

    final response = await Future.wait<Object>([
      optional('Catalog', () => api.products(scope)),
      optional('Variants', () => api.variants(scope)),
      balances(),
      places(),
      for (final entry in references.entries) optional(entry.key, entry.value),
    ]);
    final catalogError = failures['Catalog'],
        stockError = failures['Stock balances'];
    if (catalogError != null && stockError != null) {
      throw WarehouseApiException(
        'Catalog and stock unavailable. ${stockError.message(false)}',
        'Каталог, үлдэгдэл ачаалагдсангүй. ${stockError.message(true)}',
      );
    }
    final input = (
      branch: branch,
      id: branchId,
      warnings: warnings,
      groups: references.keys.toList(),
      response: response,
      receiptCosts: receiptCosts,
    );
    // Build the large stock/variant indexes away from the UI thread. Only
    // response data crosses the isolate boundary, never the HTTP client.
    // A few lots can still span thousands of shelf placements.
    final count = [
      ...response,
      ...(response[3] as _Row).values,
      receiptCosts,
    ].whereType<List>().fold<int>(0, (n, rows) => n + rows.length);
    final result = !kIsWeb && count >= 1500
        ? await compute(_buildCatalog, input, debugLabel: 'Warehouse catalog')
        : _buildCatalog(input);
    return result
      ..api = api
      ..catalogAvailable = catalogError == null
      ..stockAvailable = stockError == null;
  }
}

ConnectedStock _buildCatalog(
  ({
    Branch branch,
    String id,
    List<String> warnings,
    List<String> groups,
    List<Object> response,
    List<_Row>? receiptCosts,
  })
  input,
) {
  final response = input.response;
  final result = ConnectedStock._(input.branch, input.id, input.warnings);
  final balances = response[2] as List<_Row>;
  if (input.receiptCosts case final details?) {
    // Keep this join in the catalog worker. A stock ID alone is insufficient
    // when a server changes the associated receipt or returns mixed branches.
    final costs = <(String, String), _Row>{};
    for (final d in details) {
      if (_read(d, 'branch_id branchId') != input.id) continue;
      final stock = _read(d, 'id stock_id'), invoice = _read(d, _invoiceFields);
      if (stock.isNotEmpty && invoice.isNotEmpty) costs[(stock, invoice)] = d;
    }
    bool incomplete = false;
    for (final row in balances.where(_missingCost)) {
      final detail =
          costs[(_read(row, _balanceIdFields), _read(row, _invoiceFields))];
      if (detail != null) {
        row['unit_cost'] = detail['unit_cost'] ?? detail['unitCost'];
        final net = _read(detail, 'net_unit_price netUnitPrice');
        if (_read(row, _netFields).isEmpty && net.isNotEmpty) {
          row['net_unit_price'] = net;
        }
      }
      if (_read(row, _costFields).isEmpty) incomplete = true;
    }
    if (incomplete) {
      input.warnings.add(
        'Зарим лотын өртөг дутуу. Нийт өртөг бүрэн бус байна.',
      );
    }
  }
  var index = 4;
  for (final key in input.groups) {
    result._loadGroup(key, response[index++] as List<_Row>);
  }
  void supplement(String group, List<_Row> rows, String keys) {
    final list = result._supplements[group] ??= [];
    final seen = <String>{};
    for (final row in rows) {
      final name = _read(row, keys);
      if (name.isNotEmpty && seen.add(name)) {
        list.add({'name': name, 'origin': 'product'});
      }
    }
  }

  supplement(
    'manufacturer',
    response[0] as List<_Row>,
    'supplier_name supplierName manufacturer_name manufacturerName brand',
  );
  supplement('unit', response[1] as List<_Row>, 'unit_name unitName');
  final locations = response[3] as _Row;
  result._loadPlaces(locations);
  result._loadBook(
    response[0] as List<_Row>,
    response[1] as List<_Row>,
    balances,
    _rows(locations['rows']),
  );
  return result;
}

// Only expose references that can be resolved back to this server's codes.
class _ConnectedReferences extends References {
  final labels = <(String, String), CatalogOption>{};

  @override
  List<CatalogOption> options(String group, Branch branch, StockBook stock) {
    final field = key(group, branch);
    final values = {
      ...?added[field]?.keys,
      if (group == 'weight')
        for (final v in stock.variants)
          if (v.weight.isNotEmpty) v.weight,
    };
    return [
      for (final value in values)
        if (!(hidden[field]?.contains(value) ?? false))
          labels[(group, value)] ?? CatalogOption(value),
    ];
  }
}

// The offline constructor always installs a main warehouse. A live account
// should see that name only if it really appears in the authorized directory.
class _ConnectedLocations extends Locations {
  final realMain = <Branch>{};
  @override
  List<String> warehouses(Branch b) => super
      .warehouses(b)
      .where((name) => name != Locations.main || realMain.contains(b))
      .toList();
}

/// A historical shelf record can outlive its stock row. It describes the
/// operation, not necessarily a change to the whole branch's balance.
class ShelfMovement {
  ShelfMovement._(_Row row, this.warehouse)
    : id = _read(row, 'movement_id'),
      stockId = _read(row, 'stock_id'),
      warehouseId = _read(row, 'warehouse_id'),
      kind = _read(row, 'kind').toLowerCase(),
      product = _read(row, 'product product_name productName'),
      ref = _read(row, 'sku ref_number refNumber'),
      barcode = _read(row, 'barcode bar_code barCode'),
      lot = _read(row, 'batch_number batchNumber lot'),
      source = _read(row, 'source'),
      destination = _read(row, 'destination'),
      time = DateTime.tryParse(_read(row, 'created_at createdAt'))?.toLocal(),
      quantity = _value(row['quantity'] ?? row['qty']),
      expected = _value(row['expected']);

  final String id,
      stockId,
      warehouseId,
      warehouse,
      kind,
      product,
      ref,
      barcode,
      lot,
      source,
      destination;
  final DateTime? time;
  final num? quantity, expected;

  static num? _value(Object? raw) {
    final number = num.tryParse('$raw');
    return number != null && number.isFinite ? number : null;
  }

  late final search = [
    id,
    stockId,
    warehouse,
    kind,
    product,
    ref,
    barcode,
    lot,
    source,
    destination,
  ].join(' ').toLowerCase();
}

class ConnectedStock {
  ConnectedStock._(this.branch, this.branchId, this.warnings);
  static final _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$',
  );
  static final _bilingual = RegExp(
    r'^MN:\s*(.*?)\s*\n+EN:\s*(.*)$',
    dotAll: true,
  );
  static final _timeSeparator = RegExp('[ T]');
  late final WarehouseApi api;
  final Branch branch;
  final String branchId;
  String get scope => branchId;
  final List<String> warnings;
  late final bool catalogAvailable;
  late final bool stockAvailable;
  bool hasStockMinimums = false;
  int skippedBalances = 0;
  late final bool shelvesAvailable;
  late final bool historyAvailable;
  final shelfHistory = <ShelfMovement>[];
  final _refs = _ConnectedReferences();
  References get refs => _refs;
  final _sites = _ConnectedLocations();
  Locations get locations => _sites;
  late final StockBook book;

  final _codes = <String, Map<String, String>>{},
      _labels = <String, Map<String, String>>{};
  final _referenceRows = <String, List<_Row>>{};
  final _manufacturerNames = <String, String>{};
  final _warehouses = <String, String>{}, _shelves = <String, String>{};
  final _warehouseNames = <String, String>{},
      _shelfNames = <String, String>{},
      _shelfCodes = <String, String>{},
      _shelfWarehouses = <String, String>{};
  final _products = <String, _Row>{},
      _variants = <String, _Row>{},
      _stocks = <String, _Row>{};
  final _variantIds = <String, String>{};
  final _displayProducts = <String>{}, _displayVariants = <String>{};
  final _byPair = <(String, String), String>{};
  final _parents = <String, Set<String>>{};
  // A stock row only tells us that one variant has been received. It says
  // nothing about the other variants registered for this product.
  final _listedProducts = <String>{};
  final _pendingVariants = <String, Future<void>>{};

  bool needsVariantsFor(Product product) =>
      productId(product).isNotEmpty && !_listedProducts.contains(product.id);

  /// Warehouse 1.7.3 resolves missing catalog variants when a product is
  /// selected. Avoid sending a separate HTTP request for every catalog row.
  Future<void> loadVariantsFor(Product product) {
    if (!needsVariantsFor(product) || !book.products.contains(product)) {
      return Future.value();
    }
    return _pendingVariants.putIfAbsent(
      product.id,
      () => _loadProductVariants(product).whenComplete(() {
        _pendingVariants.remove(product.id);
      }),
    );
  }

  Future<void> _loadProductVariants(Product product) async {
    final rows = await api.variants(scope, productId: product.id);
    final added = <String>[];
    final barcodes = <String, String>{};
    for (final row in rows) {
      final pair = (product.id, row['id'] as String);
      final exists = _byPair.containsKey(pair);
      _variant(product.id, row);
      final key = _byPair[pair];
      if (!exists && key != null) added.add(key);
      if (exists && key != null) {
        final code = _read(row, 'barCode barcode bar_code');
        if (code.isNotEmpty) barcodes[key] = code;
      }
    }
    // Receipt lines and lots retain their original objects and references.
    if (added.isNotEmpty) {
      final variants = _selectableVariants(
        keys: added,
        existing: book.variants,
      );
      book.variants.addAll(variants.map((v) => Variant.fromJson(v, product)));
    }
    if (barcodes.isNotEmpty) book.fillMissingBarcodes(barcodes);
    _listedProducts.add(product.id);
  }

  String code(String group, String label) =>
      _codes[group]?[choiceKey(group, label)] ?? '';
  String warehouseLabel(String id) => _warehouseNames[id] ?? id;
  String warehouseId(String warehouseName) =>
      _warehouses[_normalized(warehouseName)] ?? '';
  String locationId(String shelf) => _shelves[_normalized(shelf)] ?? '';
  String locationCode(String id) => _shelfCodes[id] ?? '';
  String warehouseIdForShelf(String shelf) =>
      _shelfWarehouses[_normalized(shelf)] ?? '';

  // Warehouse locations are shared. A second warehouse can use the same
  // code, so the display suffix can change with the server's sort order.
  // Resolve the recorded ID first. Never choose a target by label alone.
  String? countShelfLabel(String id, String warehouse, String recorded) {
    final current = _shelfNames[id];
    final owner = _warehouseNames[warehouse];
    final code = locationCode(id);
    if (current == null ||
        owner == null ||
        code.isEmpty ||
        locationId(current) != id ||
        warehouseIdForShelf(current) != warehouse) {
      return null;
    }
    return recorded == code ||
            recorded == '$code · $owner' ||
            recorded == '$code · $owner · $id'
        ? current
        : null;
  }

  // The stock book is a branch snapshot. Index its placements on first
  // use so a large report never scans the full catalog for each move.
  late final _countPlacements = _indexCountPlacements();
  ({Set<String> stocks, Map<(String, String), Item?> places})
  _indexCountPlacements() {
    final stocks = <String>{};
    final places = <(String, String), Item?>{};
    for (final item in book.items) {
      if (item.branch != branch) continue;
      final stock = stockId(item);
      if (stock.isEmpty) continue;
      stocks.add(stock);
      // Reject an ambiguous source instead of silently selecting the last.
      places.update(
        (stock, locationIdForItem(item)),
        (_) => null,
        ifAbsent: () => item,
      );
    }
    return (stocks: stocks, places: places);
  }

  ({Item? item, bool stocked, bool duplicate, bool occupied}) countPlacement(
    String stock,
    String from,
    String to,
  ) {
    final places = _countPlacements.places;
    final key = (stock, from);
    return (
      item: places[key],
      stocked: _countPlacements.stocks.contains(stock),
      duplicate: places.containsKey(key) && places[key] == null,
      occupied: places.containsKey((stock, to)),
    );
  }

  String productId(Product product) =>
      _products.containsKey(product.id) &&
          !_displayProducts.contains(product.id)
      ? product.id
      : '';
  String variantId(Variant variant) => _displayVariants.contains(variant.id)
      ? ''
      : _variantIds[variant.id] ?? '';
  String stockId(Item item) => _displayVariants.contains(item.spec.id)
      ? ''
      : _read(_stocks[item.id], _balanceIdFields);
  String warehouseIdForItem(Item item) =>
      _read(_stocks[item.id], 'warehouse_id warehouseId');

  Map<String, String> moveTargets(Item item) {
    final owner = warehouseIdForItem(item);
    if (owner.isEmpty || stockId(item).isEmpty || item.qty <= 0) return {};
    return {
      for (final e in _shelfNames.entries)
        if (warehouseIdForShelf(e.value) == owner &&
            e.key != locationIdForItem(item))
          e.key: e.value,
    };
  }

  String locationIdForItem(Item item) {
    final location = _read(_stocks[item.id], 'location_id locationId');
    return location.isEmpty ? locationId(item.shelf) : location;
  }

  // Initial lookup metadata is kept separate from the registration dropdowns.
  // Never infer a manufacturer reference ID from a partner or stock label.
  List<CatalogOption> editorChoices(String group) => [
    for (final row in _referenceRows[group] ?? const <_Row>[])
      _option(
        _referenceName(row),
        row,
        _read(row, 'additional_name additionalName'),
      ),
  ];

  WarehouseApiRow? referenceData(String group, String label) {
    final value = choiceKey(group, label);
    if (value.isEmpty) return null;
    final row = _referenceRows[group]
        ?.where(
          (r) =>
              choiceKey(group, _referenceName(r)) == value ||
              choiceKey(group, _read(r, 'code')) == value,
        )
        .singleOrNull;
    return row == null ? null : Map.of(row);
  }

  WarehouseApiRow productData(Product product) =>
      Map.of(_products[product.id] ?? {});

  // A scoped variant request can supply the name after the immutable product
  // was built from a lightweight /product/ref row.
  String catalogMongolianName(Product product) =>
      product.mongolianName.isNotEmpty
      ? product.mongolianName
      : _read(_products[product.id], 'product_mn_name productMnName');
  WarehouseApiRow variantData(Variant variant) =>
      Map.of(_variants[variant.id] ?? {});
  WarehouseApiRow stockData(Item item) => Map.of(_stocks[item.id] ?? {});

  // Received lots can have different selling prices for the same variant.
  // Preserve an explicit zero and fractional MNT. Missing is not a free item.
  num? netSalePrice(Variant variant, [Item? item]) {
    final lot = item == null ? '' : _read(_stocks[item.id], _netFields);
    final raw = lot.isEmpty ? _read(_variants[variant.id], _netFields) : lot;
    if (raw.isEmpty) return null;
    final value = num.tryParse(raw);
    return value != null && value.isFinite && value >= 0 ? value : null;
  }

  String _referenceName(_Row row) => _read(
    row,
    'name mn_name mnName title english_name en_name englishName partner_name partnerName supplier_name supplierName manufacturer_name manufacturerName',
  );

  CatalogOption _option(String name, _Row row, [String parent = '']) {
    final mn = _read(row, 'mn_name mnName');
    final en = _read(row, 'english_name en_name englishName');
    final code = _read(row, 'code id');
    return CatalogOption(
      name,
      en: en.isEmpty || name.endsWith(' · $code') ? name : en,
      mn: mn.isEmpty || name.endsWith(' · $code') ? name : mn,
      aliases: '$code $parent ${_referenceName(row)} $mn $en',
    );
  }

  // Supplier IDs are not reference IDs. Derived entries are display-only.
  final _supplements = <String, List<_Row>>{};
  List<WarehouseApiRow> directoryRows(
    String group,
    List<WarehouseApiRow> records,
  ) {
    final result = [...records];
    final seen = {for (final row in records) _referenceName(row).toLowerCase()};
    for (final row in _supplements[group] ?? const <_Row>[]) {
      final name = _referenceName(row);
      if (name.isEmpty || !seen.add(name.toLowerCase())) continue;
      result.add({
        'name': name,
        'origin': row['origin'],
        'created_at': row['created_at'],
      });
    }
    return result;
  }

  void _loadGroup(String group, List<_Row> rows) {
    if (group == 'manufacturer') {
      _supplements[group] = [
        for (final row in rows) {...row, 'origin': 'supplier'},
      ];
    }
    if (group == 'manufacturerRecords') {
      _referenceRows['manufacturer'] = rows;
      for (final row in rows) {
        final code = _read(row, 'code');
        final name = _referenceName(row);
        if (code.isNotEmpty && name.isNotEmpty) _manufacturerNames[code] = name;
      }
      return;
    }
    if (group != 'manufacturer') _referenceRows[group] = rows;
    final codes = _codes[group] = {}, labels = _labels[group] = {};
    final entries = refs.added[refs.key(group, branch)] = {};
    for (final row in rows) {
      final value = _read(row, 'code id');
      if (value.isEmpty || labels.containsKey(value)) continue;
      var name = _referenceName(row);
      if (name.isEmpty) name = value;
      if (codes.containsKey(choiceKey(group, name))) name = '$name · $value';
      labels[value] = name;
      codes[choiceKey(group, name)] = value;
      final parent = _read(
        row,
        'additional parent_category_code parentCategoryCode',
      );
      entries[name] = group == 'category'
          ? (_labels['parent']?[parent] ?? parent)
          : '';
      _refs.labels[(group, name)] = _option(name, row, entries[name]!);
    }
    for (final value in labels.keys) {
      codes.putIfAbsent(choiceKey(group, value), () => value);
    }
  }

  String _label(String group, String code, String name) {
    final known = _labels[group]?[code];
    if (known != null) return known;
    if (code.isNotEmpty) {
      var display = name.isEmpty
          ? (group == 'manufacturer' ? _manufacturerNames[code] ?? code : code)
          : name;
      final codes = _codes[group] ??= {};
      final conflict = codes[choiceKey(group, display)];
      if (conflict != null && conflict != code) display = '$display · $code';
      codes[choiceKey(group, display)] = code;
      (_labels[group] ??= {})[code] = display;
      (refs.added[refs.key(group, branch)] ??= {}).putIfAbsent(
        display,
        () => '',
      );
      return display;
    }
    return name;
  }

  final layoutVersions = <String, int>{};
  final layouts = <String, _Row>{};

  void _loadPlaces(_Row data) {
    // The warehouse directory fallback has no shelf list. An empty list
    // from the locations endpoint is a successful read of an empty site.
    shelvesAvailable = data['locations'] is List;
    historyAvailable = data['history'] is List;
    final empty = StockBook.empty();
    for (final row in _rows(data['warehouses'])) {
      final id = _read(row, 'id warehouse_id warehouseId');
      if (id.isEmpty || _warehouseNames.containsKey(id)) continue;
      var name = _read(row, 'name warehouse_name warehouseName code');
      if (name.isEmpty) name = id;
      if (Locations.same(name, 'Үндсэн агуулах') ||
          Locations.same(name, Locations.main)) {
        name = Locations.main;
      }
      if (_warehouses.containsKey(_normalized(name))) name = '$name · $id';
      if (name == Locations.main) {
        _sites.realMain.add(branch);
      } else {
        locations.addWarehouse(branch, name, address: _read(row, 'address'));
      }
      if (row['layout_version'] is int) {
        layoutVersions[id] = row['layout_version'];
      }
      if (row['layout'] is Map<String, dynamic>) layouts[id] = row['layout'];
      _warehouseNames[id] = name;
      _warehouses[_normalized(name)] = id;
    }
    for (final row in _rows(data['locations'])) {
      final id = _read(row, 'id location_id locationId');
      final owner = _read(row, 'warehouse_id warehouseId');
      final warehouse = _warehouseNames[owner];
      if (warehouse == null || id.isEmpty || _shelfNames.containsKey(id)) {
        continue;
      }
      var code = _read(row, 'code location_code locationCode name');
      // Display labels may include the warehouse when shelf codes repeat.
      // Keep the original code to verify the same location on the server.
      _shelfCodes[id] = code;
      if (code.isEmpty) code = id;
      if (_shelves.containsKey(_normalized(code))) code = '$code · $warehouse';
      if (_shelves.containsKey(_normalized(code))) code = '$code · $id';
      locations.addShelf(branch, empty, warehouse, code);
      _shelfNames[id] = code;
      _shelves[_normalized(code)] = id;
      _shelfWarehouses[_normalized(code)] = owner;
    }
    final seen = <(String, String)>{};
    for (final row in _rows(data['history'])) {
      final owner = _read(row, 'warehouse_id');
      final site = _warehouseNames[owner];
      if (site == null) continue;
      final name = _read(row, 'warehouse');
      final movement = ShelfMovement._(row, name.isEmpty ? site : name);
      if (movement.id.isNotEmpty && !seen.add((owner, movement.id))) continue;
      shelfHistory.add(movement);
    }
    shelfHistory.sort(
      (a, b) => (b.time?.millisecondsSinceEpoch ?? -1).compareTo(
        a.time?.millisecondsSinceEpoch ?? -1,
      ),
    );
  }

  void _variant(String parent, _Row row, {bool catalog = false}) {
    final id = _read(
      row,
      'product_variant_id variant_id variantId productVariantId id',
    );
    if (parent.isEmpty || id.isEmpty || !_products.containsKey(parent)) return;
    final owner = _read(row, 'product_id productId');
    if (owner.isNotEmpty && owner != parent) return;
    // /product/variant/list also supplies product_mn_name. Keep the product
    // record authoritative when it already has a name.
    final localized = _read(row, 'product_mn_name productMnName');
    if (localized.isNotEmpty) {
      final product = _products[parent]!;
      if (_read(
        product,
        'mn_name mnName product_mn_name productMnName mongolianName',
      ).isEmpty) {
        product['product_mn_name'] = localized;
      }
    }
    if (catalog) _listedProducts.add(parent);
    final key = _byPair.putIfAbsent((parent, id), () {
      var name = id;
      if (_variantIds.containsKey(name)) name = '$parent/$id';
      while (_variantIds.containsKey(name)) {
        name = '@$name';
      }
      return name;
    });
    (_parents[id] ??= {}).add(parent);
    _variantIds[key] = id;
    final result = _variants[key] ??= {};
    for (final field in row.entries) {
      if (field.value != null && field.value != '') {
        result[field.key] = field.value;
      }
    }
    result['id'] = id;
    result['product_id'] = parent;
  }

  // Product details can include the linked object instead of flat fields.
  String _productReference(
    _Row product,
    String group,
    String codes,
    String names,
    Map? nested,
  ) {
    final value = _read(product, codes);
    final name = _read(product, names);
    return _label(
      group,
      value.isNotEmpty ? value : _read(nested, 'code'),
      name.isNotEmpty
          ? name
          : _read(nested, 'name mn_name mnName title english_name en_name'),
    );
  }

  _Row _productJson(String id, _Row row) {
    final name = _read(
      row,
      'name product_name productName title product_display_name mnName mn_name product_mn_name english_name en_name name_en',
    );
    final description = _read(row, 'description');
    final split = _bilingual.firstMatch(description);
    final en = _read(
      row,
      'descriptionEn description_en en_description englishDescription',
    );
    final mn = _read(
      row,
      'descriptionMn description_mn mn_description mongolianDescription',
    );
    return {
      'id': id,
      'name': name.isEmpty ? id : name,
      'code': _read(
        row,
        'code product_code productCode refNumber ref_number reference ref sku',
      ),
      'mongolianName': _read(
        row,
        'mn_name mnName product_mn_name productMnName mongolianName',
      ),
      'category': _productReference(
        row,
        'category',
        'categoryCode category_code',
        'category_name categoryName category',
        _map(row['category']),
      ),
      'manufacturer': _productReference(
        row,
        'manufacturer',
        'supplierCode supplier_code manufacturer_code manufacturerCode',
        'supplier_name supplierName manufacturer_name manufacturerName partner_name partnerName brand manufacturer supplier',
        _map(row['supplier']) ??
            _map(row['manufacturer']) ??
            _map(row['partner']),
      ),
      'country': _productReference(
        row,
        'country',
        'countryCode country_code',
        'country countryName country_name',
        _map(row['country']),
      ),
      'descriptionEn': en.isNotEmpty ? en : split?[2] ?? '',
      'descriptionMn': mn.isNotEmpty ? mn : split?[1] ?? description,
    };
  }

  int _money(_Row row, String keys) {
    final amount = _read(row, keys);
    if (amount.isEmpty) return 0;
    final val = num.tryParse(amount);
    if (val == null || !val.isFinite || val < 0) return 0;
    if (val != val.round()) {
      _warn('Fractional MNT amounts are rounded for display.');
    }
    return val.round();
  }

  void _warn(String value) {
    if (!warnings.contains(value)) warnings.add(value);
  }

  _Row _variantJson(String key, _Row row) {
    final size = _label(
      'size',
      _read(row, 'sizeCode size_code'),
      _read(row, 'size_name sizeName size'),
    );
    final color = _label(
      'color',
      _read(row, 'colorCode color_code'),
      _read(row, 'color_name colorName color'),
    );
    final unit = _label(
      'unit',
      _read(row, 'unitCode unit_code'),
      _read(row, 'unit_name unitName unit'),
    );
    final weight = _read(row, 'weight');
    final label = _read(row, 'variant_name variantName label name');
    final ref = _read(
      row,
      'ref ref_number refNumber reference sku product_variant_code variant_code variantCode code',
    );
    final report =
        row['include_in_stock_report'] ??
        row['includeInStockReport'] ??
        row['includeHealth'];
    return {
      'id': key,
      'productId': row['product_id'],
      'label': VariantInput(
        label: label,
        size: size,
        color: color,
        weight: weight,
      ).displayLabel,
      'ref': ref,
      'barcode': _read(row, 'barCode barcode bar_code'),
      'size': size,
      'color': color,
      'weight': weight,
      'unit': unit,
      'salePrice': _money(
        row,
        'net_unit_price netUnitPrice sale_price salePrice',
      ),
      'includeHealth': const {true, 1, '1', 'true'}.contains(report),
    };
  }

  // The receipt picker stores one reference per line. Reuse a server code
  // only when it identifies one variant, then fall back to its stable ID.
  List<_Row> _selectableVariants({
    Iterable<String>? keys,
    Iterable<Variant> existing = const [],
  }) {
    final rows = [
      for (final key in keys ?? _variants.keys)
        _variantJson(key, _variants[key]!),
    ];
    final owners = <String, String?>{};
    void reserve(String code, String owner) {
      final key = _normalized(code);
      if (key.isEmpty) return;
      owners.update(
        key,
        (id) => owner == id ? id : null,
        ifAbsent: () => owner,
      );
    }

    for (final v in existing) {
      reserve(v.ref, v.id);
      reserve(v.barcode, v.id);
    }
    for (final row in rows) {
      reserve(row['ref'], row['id']);
      reserve(row['barcode'], row['id']);
    }
    for (final row in rows) {
      final id = row['id'] as String;
      bool unique(String value) => owners[_normalized(value)] == id;
      if (unique(row['ref'])) continue;
      if (unique(row['barcode'])) {
        row['ref'] = row['barcode'];
        continue;
      }
      var label = id;
      while (owners.containsKey(_normalized(label))) {
        label = '#$label';
      }
      owners[_normalized(label)] = id;
      row['ref'] = label;
    }
    return rows;
  }

  int? _quantity(_Row row, {bool shelf = false}) {
    final n = num.tryParse(
      _read(
        row,
        shelf
            ? 'location_quantity qty quantity'
            : 'quantity qty available_quantity availableQuantity',
      ),
    );
    if (n == null || !n.isFinite || n != n.truncate()) return null;
    return n.toInt();
  }

  void _loadBook(
    List<_Row> products,
    List<_Row> variants,
    List<_Row> stocks,
    Iterable<_Row> placements,
  ) {
    for (final row in products) {
      var id = _read(row, 'product_id productId id');
      if (id.isEmpty) {
        // The Go /product/ref fallback aliases the product UUID as code.
        // Never use a normal printed SKU as a writable server ID.
        id = _read(row, 'code');
        if (!_uuid.hasMatch(id)) continue;
        _products[id] = {...row, 'id': id}..remove('code');
      } else {
        _products[id] = {...row, 'id': id};
      }
      for (final variant in catalogVariantRows(row)) {
        _variant(id, variant, catalog: true);
      }
    }
    for (final row in variants) {
      final parent = row['product_id'] as String;
      // A receiving account may see a registered variant in the selected
      // branch before its parent appears in the lightweight product list.
      // Keep that link even when the product has never had a stock balance.
      _products.putIfAbsent(
        parent,
        () => {
          if (row['product'] is _Row) ...row['product'] as _Row,
          'id': parent,
          for (final key in const [
            'product_name',
            'productName',
            'product_display_name',
            'product_mn_name',
            'product_code',
            'productCode',
            'supplier_name',
            'supplierName',
            'supplier_code',
            'supplierCode',
            'manufacturer_name',
            'manufacturer_code',
            'country_name',
            'country_code',
            'category_name',
            'category_code',
          ])
            if (row[key] != null && row[key] != '') key: row[key],
        },
      );
      _variant(parent, row, catalog: true);
    }

    // A shelf balance is an allocation of an available stock row. It must
    // never be added to the stock total a second time.
    final split = <String, List<_Row>>{};
    for (final place in placements) {
      final id = _read(place, 'stock_id stockId stockID');
      if (id.isNotEmpty) (split[id] ??= []).add(place);
    }
    final counts = <String, int>{};
    for (final row in stocks) {
      final id = _read(row, _balanceIdFields);
      counts[id] = (counts[id] ?? 0) + 1;
    }
    final items = <_Row>[];
    var unsupported = 0, unlinked = 0;
    for (final row in stocks) {
      final qty = _quantity(row);
      if (qty == null) {
        unsupported++;
        continue;
      }
      final sid = _read(row, _balanceIdFields);
      final nestedProduct = _map(row['product']);
      var nested = _map(
        row['variant'] ?? row['product_variant'] ?? row['productVariant'],
      );
      var variant = _read(
        row,
        'variant_id variantId product_variant_id productVariantId',
      );
      var product = _read(row, 'product_id productId');
      final owner = _read(nested, 'product_id productId');
      final nestedVariant = _read(
        nested,
        'product_variant_id productVariantId variant_id variantId id',
      );
      final productOwner = _read(nestedProduct, 'product_id productId id');
      if (product.isEmpty) product = productOwner;
      // A mismatching embedded variant cannot override the flat stock IDs.
      if (product.isNotEmpty && owner.isNotEmpty && owner != product ||
          variant.isNotEmpty &&
              nestedVariant.isNotEmpty &&
              nestedVariant != variant) {
        nested = null;
      }
      if (nested != null) {
        if (variant.isEmpty) variant = nestedVariant;
        if (product.isEmpty) product = owner;
      }
      if (product.isEmpty) product = _parents[variant]?.singleOrNull ?? '';
      final linked = product.isNotEmpty && variant.isNotEmpty;
      // Preserve real balances even when the server omits catalog links.
      // The local display keys below are never exposed as submission IDs.
      if (!linked) unlinked++;
      if (product.isEmpty) {
        product = '@stock/${items.length}';
        while (_products.containsKey(product)) {
          product = '@$product';
        }
        _displayProducts.add(product);
      }
      if (variant.isEmpty) {
        variant = '@balance/${items.length}';
        while (_parents.containsKey(variant)) {
          variant = '@$variant';
        }
      }
      final productFields = {
        if (nestedProduct != null &&
            (productOwner.isEmpty || productOwner == product))
          ...Map<String, dynamic>.from(nestedProduct),
        'id': product,
        'product_name': _read(
          row,
          'product_name productName product_display_name product name',
        ),
        'product_code': _read(row, 'product_code productCode'),
        'product_mn_name': _read(
          row,
          'product_mn_name productMnName mnName mn_name',
        ),
        'supplier_name': _read(
          row,
          'supplier_name supplierName manufacturer_name manufacturerName partner_name brand',
        ),
        'supplier_code': _read(row, 'supplier_code supplierCode'),
        'category_name': _read(row, 'category_name categoryName category'),
        'category_code': _read(row, 'category_code categoryCode'),
      };
      final meta = _products.putIfAbsent(product, () => {'id': product});
      for (final entry in productFields.entries) {
        if (entry.value != null &&
            entry.value != '' &&
            _field(meta[entry.key]).isEmpty) {
          meta[entry.key] = entry.value;
        }
      }
      final fallback = {
        'variant_name': _read(row, 'variant_name variantName'),
        'barcode': _read(row, 'barcode barCode'),
        for (final k in [
          'color',
          'size',
          'unit',
          'weight',
          'unit_name',
          'unit_code',
          'size_name',
          'size_code',
          'color_name',
          'color_code',
          'ref_number',
          'refNumber',
          'sku',
          'include_in_stock_report',
        ])
          if (row[k] != null) k: row[k],
        if (nested != null) ...Map<String, dynamic>.from(nested),
        'id': variant,
        'product_id': product,
      };
      if (!_byPair.containsKey((product, variant))) _variant(product, fallback);
      final variantKey = _byPair[(product, variant)];
      if (variantKey == null) {
        _warn('An invalid variant link was excluded.');
        continue;
      }
      if (!linked) _displayVariants.add(variantKey);
      final spec = _variants[variantKey]!;
      for (final field in fallback.entries) {
        if (field.value != null && field.value != '') {
          spec.putIfAbsent(field.key, () => field.value);
        }
      }
      final warehouse = _read(row, 'warehouse_id warehouseId');
      final minimum = _read(
        row,
        'quantity_minimum quantityMinimum minimum min_quantity minimum_quantity',
      );
      final minText = minimum.isEmpty
          ? _read(_products[product], 'quantity_minimum quantityMinimum')
          : minimum;
      final suppliedMinimum = minText.isEmpty ? null : int.tryParse(minText);
      if (suppliedMinimum != null) hasStockMinimums = true;
      final minQuantity = suppliedMinimum ?? 0;
      final cost = _money(row, _costFields);
      void add(int amount, _Row? place) {
        final location = _read(place ?? row, 'location_id locationId');
        var shelf =
            _shelfNames[location] ??
            _read(place ?? row, 'location_code locationCode shelf shelf_code');
        final shelfOwner = warehouseIdForShelf(shelf);
        if (warehouse.isNotEmpty &&
            shelfOwner.isNotEmpty &&
            shelfOwner != warehouse) {
          shelf = '';
        }
        final merged = <String, dynamic>{
          ...row,
          ...?place,
          if (sid.isNotEmpty) 'stock_id': sid,
          'quantity': amount,
        };
        final rawDate = _read(
          merged,
          'expiration_date expirationDate expiry_date expiryDate expire_date expireDate expiry end_date',
        );
        final date = rawDate.isEmpty || rawDate.startsWith('0001-01-01')
            ? null
            : DateTime.tryParse(rawDate.split(_timeSeparator).first);
        if (rawDate.isNotEmpty &&
            !rawDate.startsWith('0001-01-01') &&
            date == null) {
          _warn('Some stock expiry dates could not be read.');
        }
        String id = sid;
        if (id.isEmpty || _stocks.containsKey(id)) {
          id = '$sid/$warehouse/$location/${items.length}';
        }
        while (_stocks.containsKey(id)) {
          id = '@$id';
        }
        _stocks[id] = merged;
        items.add({
          'id': id,
          'branch': branch.name,
          'variantId': variantKey,
          'qty': amount,
          'lot': _read(
            merged,
            'batch_number batchNumber lot_number lotNumber lot_no lot',
          ),
          'shelf': shelf,
          'price': cost,
          'expiry': date,
          'minimum': minQuantity,
        });
      }

      final parts = split[sid] ?? const <_Row>[];
      if (parts.isEmpty ||
          counts[sid] != 1 ||
          _read(row, 'location_id locationId').isNotEmpty) {
        add(qty, null);
        continue;
      }
      final allocations = <(_Row, int)>[];
      var allocated = 0;
      for (final part in parts) {
        final owner = _read(part, 'warehouse_id warehouseId');
        final location = _read(part, 'location_id locationId');
        final n = _quantity(part, shelf: true);
        if (owner.isNotEmpty && warehouse.isNotEmpty && warehouse != owner) {
          continue;
        }
        if (location.isEmpty ||
            !_shelfNames.containsKey(location) ||
            n == null ||
            n <= 0) {
          continue;
        }
        allocations.add((part, n));
        allocated += n;
      }
      if (allocated > qty) {
        _warn(
          'Shelf quantities exceed a stock balance. The balance is shown without a shelf.',
        );
        add(qty, null);
        continue;
      }
      for (final (part, n) in allocations) {
        add(n, part);
      }
      if (allocated < qty || allocations.isEmpty) add(qty - allocated, null);
    }
    skippedBalances = unsupported;
    if (unsupported > 0) {
      warnings.add(
        '$unsupported balances with fractional or missing quantities were excluded. This view supports whole units.',
      );
    }
    if (unlinked > 0) {
      warnings.add(
        '$unlinked balances are read-only because product or variant IDs are missing.',
      );
    }
    book = StockBook.fromJson({
      'products': [
        for (final row in _products.entries) _productJson(row.key, row.value),
      ],
      'variants': _selectableVariants(),
      'items': items,
      'movements': [],
    }, generateMissingBarcodes: false);
  }
}
