import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'invoices.dart';
import 'receipt_draft.dart';
import 'stock.dart';

String _normalize(String s) =>
    s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
String _digest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

/// Column positions in a tabular import. Only positions and the layout
/// fingerprint are saved, never invoice amounts, lots or document text.
class SupplierLayout {
  SupplierLayout(this.signature, this.heading, List<int> fields)
    : fields = List.unmodifiable(fields);
  final String signature;
  final bool heading;
  final List<int> fields;
  bool valid(int width) =>
      fields.length == 6 &&
      fields.take(3).every((n) => n >= 0) &&
      fields.every((n) => n >= -1 && n < width) &&
      fields.where((n) => n >= 0).toSet().length ==
          fields.where((n) => n >= 0).length;
  Map<String, dynamic> toJson() => {
    'signature': signature,
    'heading': heading,
    'fields': fields,
  };
  static SupplierLayout? read(Object? data) {
    if (data is! Map ||
        data['signature'] is! String ||
        data['fields'] is! List) {
      return null;
    }
    final fields = (data['fields'] as List).whereType<int>().toList();
    final value = SupplierLayout(
      data['signature'],
      data['heading'] == true,
      fields,
    );
    return value.valid(16) ? value : null;
  }
}

/// Detect a structured supplier table before invoking the normal parser.
/// Free text and mixed-width OCR stay on the existing review path.
class SupplierTable {
  final String supplier;
  final String delimiter;
  final List<String> metadata;
  final List<List<String>> rows;
  SupplierTable._(this.supplier, this.delimiter, this.metadata, this.rows);
  int get width => rows.first.length;
  static final _vendor = RegExp(
    r'^(supplier|vendor|нийлүүлэгч|brand|manufacturer|үйлдвэрлэгч|брэнд)\s*[:#]+\s*(.+)$',
    caseSensitive: false,
  );
  static final _heading = RegExp(
    r'^(?:(?:invoice|падаан|нэхэмжлэх)(?:\s+(?:no\.?|number|дугаар))?[\s:#-]+|(?:currency|валют)\s*[:#])',
    caseSensitive: false,
  );

  static String vendor(String text) {
    final names = <String, String>{}, brands = <String, String>{};
    for (final raw in const LineSplitter().convert(text)) {
      final match = _vendor.firstMatch(raw.trim());
      if (match == null) continue;
      final name = match[2]!.trim();
      final target =
          {'supplier', 'vendor', 'нийлүүлэгч'}.contains(match[1]!.toLowerCase())
          ? names
          : brands;
      target[_normalize(name)] = name;
    }
    // Never merge two suppliers, or key a supplier profile by a seller's
    // product brand when an explicit supplier field is available.
    final result = (names.isNotEmpty ? names : brands).values.singleOrNull;
    return result != null && result.length <= 100 ? result : '';
  }

  static SupplierTable? scan(String text) {
    final meta = <String>[];
    final rows = <List<String>>[];
    String delimiter = '';
    for (final raw in const LineSplitter().convert(text)) {
      if (raw.trim().isEmpty) continue;
      if (_vendor.hasMatch(raw.trim()) || _heading.hasMatch(raw.trim())) {
        meta.add(raw.trim());
        continue;
      }
      if (delimiter.isEmpty) {
        delimiter =
            [
              '\t',
              '|',
              ';',
            ].where((d) => raw.split(d).length >= 3).singleOrNull ??
            '';
      }
      if (delimiter.isEmpty) return null;
      var cells = raw.split(delimiter).map((s) => s.trim()).toList();
      if (delimiter == '|' &&
          cells.length >= 8 &&
          cells.first.isEmpty &&
          cells.last.isEmpty) {
        cells = cells.sublist(1, cells.length - 1);
      }
      if (cells.length < 3 ||
          cells.length > 16 ||
          rows.isNotEmpty && rows.first.length != cells.length ||
          cells.any((s) => s.contains('|') || s.contains('\t'))) {
        return null;
      }
      rows.add(cells);
    }
    if (rows.isEmpty) return null;
    return SupplierTable._(vendor(text), delimiter, meta, rows);
  }

  static const _heads = [
    {
      'ref',
      'reference',
      'sku',
      'code',
      'item code',
      'product code',
      'арт',
      'код',
    },
    {
      'product',
      'name',
      'description',
      'item',
      'product name',
      'бараа',
      'нэр',
      'барааны нэр',
    },
    {'qty', 'quantity', 'pcs', 'тоо', 'тоо хэмжээ'},
    {'batch', 'lot', 'lot no', 'lot number', 'цуврал'},
    {'expiry', 'expires', 'expiration', 'expiry date', 'exp', 'хугацаа'},
    {'price', 'unit price', 'unit cost', 'mnt', 'үнэ', 'нэгж үнэ'},
  ];
  late final _guess = [
    for (final names in _heads)
      rows.first.indexWhere(
        (s) => names.contains(_normalize(s).replaceAll('.', '')),
      ),
  ];
  bool get hasHeading =>
      rows.length > 1 && _guess.where((i) => i >= 0).length >= 2;
  bool get needsMapping =>
      delimiter == ';' ||
      hasHeading &&
          (!const {
                'ref',
                'reference',
                'sku',
                'code',
              }.contains(_normalize(rows.first.first)) ||
              _normalize(rows.first[2]) != 'qty' ||
              _guess.indexed.any((e) => e.$2 >= 0 && e.$1 != e.$2));
  List<int> get suggested => hasHeading
      ? [..._guess]
      : [for (var i = 0; i < 6; i++) i < width ? i : -1];

  String signature(bool heading) => _digest([
    delimiter,
    width,
    if (heading) rows.first.map(_normalize).toList(),
  ]);
  SupplierLayout layout(bool heading, List<int> fields) =>
      SupplierLayout(signature(heading), heading, fields);

  bool accepts(SupplierLayout value) =>
      value.valid(width) &&
      (!value.heading || rows.length > 1) &&
      signature(value.heading) == value.signature;
  String convert(SupplierLayout value) {
    if (!accepts(value)) throw ArgumentError('The supplier table changed.');
    return [
      ...metadata,
      for (final row in rows.skip(value.heading ? 1 : 0))
        [for (final n in value.fields) n < 0 ? '' : row[n]].join(' | '),
    ].join('\n');
  }
}

String? _identity(ReceiptRow row) {
  if (row.source.isEmpty ||
      row.source == row.description ||
      row.description.trim().isEmpty ||
      row.description.length > 320 ||
      row.printedRef.length > 128) {
    return null;
  }
  return _digest([_normalize(row.printedRef), _normalize(row.description)]);
}

String _target(Variant v) =>
    '${_digest([v.id, v.product.id, v.ref, brandKey(v.product.manufacturer)])}/${v.id}';

class SupplierStats {
  final String supplier;
  final int matched, reviewed;
  final bool hasLayout;
  const SupplierStats(
    this.supplier,
    this.matched,
    this.reviewed,
    this.hasLayout,
  );
  int get percent => reviewed == 0 ? 0 : (100 * matched / reviewed).round();
}

class _Profile {
  _Profile(this.scope, this.name);
  final String scope, name;
  SupplierLayout? layout;
  final aliases = <String, String>{};
  final reviews = <String, (int, int)>{};
  SupplierStats get stats => SupplierStats(
    name,
    reviews.values.fold(0, (n, r) => n + r.$1),
    reviews.values.fold(0, (n, r) => n + r.$2),
    layout != null,
  );
}

/// Bounded local memory. The enclosing workspace already isolates accounts.
/// Sites sharing a company, and companies sharing a vendor, remain distinct.
class SupplierReviews {
  final _profiles = <(String, String), _Profile>{};
  bool get isNotEmpty => _profiles.isNotEmpty;
  List<SupplierStats> summaries(String scope) => [
    for (final p in _profiles.values.toList().reversed)
      if (p.scope == scope) p.stats,
  ];
  void clear(String scope) => _profiles.removeWhere((k, _) => k.$1 == scope);
  SupplierStats? stats(String scope, String name) =>
      _profiles[(scope, _normalize(name))]?.stats;
  SupplierLayout? previousLayout(String scope, SupplierTable table) {
    final layout = _profiles[(scope, _normalize(table.supplier))]?.layout;
    if (table.hasHeading && layout?.heading == false) return null;
    return layout != null && table.accepts(layout) ? layout : null;
  }

  Variant? suggest(
    String scope,
    String name,
    ReceiptRow row,
    StockBook book, {
    String manufacturer = '',
  }) {
    // A correction for another variant can be shown next to the original
    // automatic match. Never challenge a subsequent manual selection.
    if ((row.ref.isNotEmpty && row.ref != row.suggestedRef) ||
        row.ambiguous ||
        row.needsReview) {
      return null;
    }
    final id = _profiles[(scope, _normalize(name))]?.aliases[_identity(row)];
    if (id == null) return null;
    final candidate = book.variants
        .where((v) => id.endsWith('/${v.id}') && _target(v) == id)
        .singleOrNull;
    if (candidate == null ||
        candidate.ref == row.ref ||
        row.parent != null && row.parent!.id != candidate.product.id ||
        manufacturer.isNotEmpty &&
            !sameBrand(manufacturer, candidate.product.manufacturer) ||
        book.variants.where((v) => v.ref == candidate.ref).length != 1) {
      return null;
    }
    return candidate;
  }

  void remember(
    String scope,
    String supplier,
    String number,
    Iterable<ReceiptRow> rows,
    StockBook book, {
    SupplierLayout? layout,
    String manufacturer = '',
  }) {
    if (scope.isEmpty || supplier.trim().isEmpty || supplier.length > 100) {
      return;
    }
    final selected = <String, Variant?>{};
    for (final v in book.variants) {
      selected[v.ref] = selected.containsKey(v.ref) ? null : v;
    }
    final aliases = <String, Set<String>>{};
    var reviewed = 0, matched = 0;
    for (final row in rows) {
      if (row.source.isEmpty || row.needsReview || row.ref.isEmpty) continue;
      final target = selected[row.ref];
      if (target == null) continue;
      if (row.suggestedRef != null) {
        reviewed++;
        if (row.suggestedRef == row.ref) matched++;
      }
      if (row.ambiguous ||
          row.parent != null && row.parent!.id != target.product.id ||
          manufacturer.isNotEmpty &&
              !sameBrand(manufacturer, target.product.manufacturer)) {
        continue;
      }
      final alias = _identity(row);
      if (alias != null) (aliases[alias] ??= {}).add(_target(target));
    }
    if (reviewed == 0 && aliases.isEmpty) return;
    final key = (scope, _normalize(supplier));
    final p = _profiles.remove(key) ?? _Profile(scope, supplier.trim());
    if (layout != null) p.layout = layout;
    for (final entry in aliases.entries) {
      p.aliases.remove(entry.key);
      if (entry.value.length == 1) p.aliases[entry.key] = entry.value.single;
    }
    if (reviewed > 0 && number.trim().isNotEmpty) {
      final doc = _digest(_normalize(number));
      p.reviews.remove(doc);
      p.reviews[doc] = (matched, reviewed);
    }
    while (p.aliases.length > 128) {
      p.aliases.remove(p.aliases.keys.first);
    }
    while (p.reviews.length > 50) {
      p.reviews.remove(p.reviews.keys.first);
    }
    _profiles[key] = p;
    if (_profiles.length > 48) _profiles.remove(_profiles.keys.first);
  }

  List<Map<String, dynamic>> toJson() => [
    for (final p in _profiles.values)
      {
        'scope': p.scope,
        'name': p.name,
        'layout': ?p.layout?.toJson(),
        'aliases': p.aliases,
        'reviews': {
          for (final e in p.reviews.entries) e.key: [e.value.$1, e.value.$2],
        },
      },
  ];
  void restore(Object? data) {
    _profiles.clear();
    if (data is! List) return;
    for (final d in data.take(48)) {
      if (d is! Map || d['scope'] is! String || d['name'] is! String) continue;
      final p = _Profile(d['scope'], d['name'])
        ..layout = SupplierLayout.read(d['layout']);
      final aliases = d['aliases'], reviews = d['reviews'];
      if (aliases is Map) {
        for (final e in aliases.entries.take(128)) {
          if (e.key is String && e.value is String) p.aliases[e.key] = e.value;
        }
      }
      if (reviews is Map) {
        for (final e in reviews.entries.take(50)) {
          if (e.value case [int hit, int total]
              when e.key is String && total > 0 && hit >= 0 && hit <= total) {
            p.reviews[e.key] = (hit, total);
          }
        }
      }
      _profiles[(p.scope, _normalize(p.name))] = p;
    }
  }
}

/// Only use loaded purchase amounts. A selling price or current balance
/// cannot be used as the original unit cost or received quantity.
class PriorPurchase {
  const PriorPurchase(this.date, this.number, this.quantity, this.unitCost);
  final DateTime date;
  final String number;
  final num quantity;
  final double unitCost;
  bool unusualQty(int qty) =>
      qty > 0 && (qty >= 3 * quantity || qty * 3 <= quantity);
  bool unusualPrice(double price) => (price - unitCost).abs() >= .25 * unitCost;
}

typedef PurchaseKey = (String, String);

class PurchaseHistory {
  PurchaseHistory(
    Iterable<WarehouseInvoice> invoices,
    StockBook book,
    Branch branch,
    String? site,
    DateTime day,
  ) {
    final items = site == null
        ? {
            for (final i in book.items)
              if (i.branch == branch) i.id: i.spec,
          }
        : null;
    final end = DateTime(day.year, day.month, day.day + 1);
    for (final doc in invoices) {
      if (!doc.isPurchaseReference ||
          doc.to != branch ||
          doc.remote != (site != null) ||
          site != null && (site.isEmpty || doc.branchId != site) ||
          !doc.time.isBefore(end)) {
        continue;
      }
      final totals = <PurchaseKey, (num, num)>{};
      final invalid = <PurchaseKey>{};
      for (final line in doc.lines) {
        final v = items?[line.itemId];
        final key = (v?.product.id ?? line.productId, v?.id ?? line.variantId);
        if (key.$1.isEmpty ||
            key.$2.isEmpty ||
            line.partial ||
            line.priceUnavailable) {
          continue;
        }
        final q = doc.remote ? line.originalQuantity : line.quantity;
        final cost = doc.remote ? line.unitCost : line.receiptUnitCost;
        if (q == null ||
            cost == null ||
            q <= 0 ||
            cost <= 0 ||
            !q.isFinite ||
            !cost.isFinite) {
          invalid.add(key);
          continue;
        }
        final (qty, amount) = totals[key] ?? (0, 0);
        totals[key] = (qty + q, amount + cost * q);
      }
      for (final entry in totals.entries) {
        if (invalid.contains(entry.key)) continue;
        final (q, amount) = entry.value;
        if (!amount.isFinite || !q.isFinite || !(amount / q).isFinite) continue;
        final previous = _recent[entry.key];
        if (previous == null || previous.date.isBefore(doc.time)) {
          _recent[entry.key] = PriorPurchase(
            doc.time,
            doc.number,
            q,
            amount / q,
          );
        }
      }
    }
  }
  final _recent = <PurchaseKey, PriorPurchase>{};
  PriorPurchase? operator [](PurchaseKey key) => _recent[key];
}
