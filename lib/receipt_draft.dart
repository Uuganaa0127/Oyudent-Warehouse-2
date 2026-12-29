import 'stock.dart';
import 'money.dart';
import 'invoices.dart';
import 'invoice_pricing.dart';

String _key(String text) =>
    text.toUpperCase().replaceAll(RegExp(r'[\s\-_./]'), '');
DateTime? expiryDay(String text) {
  final parts = RegExp(r'^(\d{4})[-./](\d{1,2})[-./](\d{1,2})$')
      .firstMatch(text.trim());
  if (parts == null) return null;
  final y = int.parse(parts[1]!),
      m = int.parse(parts[2]!),
      d = int.parse(parts[3]!);
  final result = DateTime(y, m, d);
  return result.year == y && result.month == m && result.day == d
      ? result
      : null;
}

// Some Windows OCR engines return a table as one space-delimited line.
// Only split it when the final four fields and leading code are unambiguous.
List<String>? _ocrFields(String input) {
  final m = RegExp(
    r'^([A-Za-z0-9][A-Za-z0-9._/-]*)\s+(.+?)\s+(\d+)\s+([A-Za-z0-9._/-]+)\s+(\d{4}[-./]\d{1,2}[-./]\d{1,2})\s+((?:[A-Z]{3}\s*|[€₮£₩¥$])?[\d,]+(?:\.\d+)?(?:\s*(?:[A-Z]{3}|₮))?)$',
    caseSensitive: false,
  ).firstMatch(input.trim());
  if (m == null || !RegExp(r'\d').hasMatch(m[1]!)) return null;
  return [for (var i = 1; i <= 6; i++) m[i]!];
}

List<String> _columns(String line) {
  if (!line.contains('|') && !line.contains('\t')) {
    return _ocrFields(line) ?? [line];
  }
  final cells = line.split(RegExp(r'[|\t]')).map((s) => s.trim()).toList();
  if (cells.length >= 8 && cells.first.isEmpty && cells.last.isEmpty) {
    return cells.sublist(1, cells.length - 1);
  }
  return cells;
}

String _wordKey(String input) => input
    .trim()
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9а-яёөү]+', caseSensitive: false), ' ')
    .trim();

/// Code-based matches are conclusive only when a single variant owns the
/// complete identifier. Name matches suggest a parent, never infer a shade.
void _suggest(
  ReceiptRow row,
  StockBook book,
  Branch branch, {
  bool table = true,
}) {
  final code = _key(row.printedRef);
  final tokens = row.description
      .split(RegExp(r'\s+'))
      .map(_key)
      .where((s) => s.isNotEmpty)
      .toSet();
  final candidates = book.variants
      .where(
        (v) => [v.ref, v.barcode]
            .map(_key)
            .any(
              (id) =>
                  id.isNotEmpty &&
                  (table ? code.isNotEmpty && id == code : tokens.contains(id)),
            ),
      )
      .toList();
  final name = _wordKey(row.description);
  if (code.isEmpty && candidates.isEmpty && name.isNotEmpty) {
    for (final v in book.variants) {
      final suffix = _wordKey(v.label);
      if ([
        v.product.name,
        v.product.mongolianName,
      ].where((n) => n.isNotEmpty).any((n) {
        final key = _wordKey(n);
        return key.isNotEmpty &&
            (name == '$key $suffix' || (suffix == 'standard' && name == key));
      })) {
        candidates.add(v);
      }
    }
  }
  row.ambiguous = candidates.length > 1;
  final suggested = <Product>{};
  for (final p in book.products) {
    for (final text in [p.name, p.mongolianName]) {
      final key = _wordKey(text);
      if (key.isNotEmpty &&
          (name == key || (key.length >= 3 && ' $name '.contains(' $key ')))) {
        suggested.add(p);
      }
    }
  }
  row.parent = suggested.length == 1 ? suggested.first : null;
  if (candidates.isEmpty && suggested.length > 1) row.ambiguous = true;
  if (candidates.length == 1) {
    final match = candidates.single;
    if (suggested.isNotEmpty && !suggested.contains(match.product)) {
      row.ambiguous = true;
      return;
    }
    final price = row.price;
    row.select(match, book, branch);
    row.price = price;
    row.parent = match.product;
  }
}

class ReceiptRow {
  // Frozen at import so later manual corrections can be scored honestly.
  String? suggestedRef;
  String printedRef = '', description = '', conflict = '';
  Product? parent;
  bool ambiguous = false, confirmed = false;
  bool get needsReview => conflict.isNotEmpty && !confirmed;
  int revision = 0;
  String get variantSuggestion {
    final p = parent;
    if (p == null) return '';
    var text = description;
    for (final name in [p.name, p.mongolianName]) {
      if (name.isEmpty || !text.toLowerCase().contains(name.toLowerCase())) {
        continue;
      }
      text = text
          .replaceFirst(RegExp(RegExp.escape(name), caseSensitive: false), '')
          .trim();
      if (p.manufacturer.isNotEmpty) {
        text = text
            .replaceFirst(
              RegExp('^${RegExp.escape(p.manufacturer)}', caseSensitive: false),
              '',
            )
            .trim();
      }
      return text.replaceFirst(RegExp(r'^[,·\s/-]+'), '');
    }
    return '';
  }

  String source = '',
      invoicePrice = '',
      ref = '',
      quantity = '',
      price = '',
      minimum = '',
      lot = '',
      expiry = '',
      shelf = 'R-01';

  // Whole-MNT VAT conversion is not reversible. A typed gross is valid
  // only for the matching net and must not survive a later net edit.
  String _salePrice = '';
  int? _saleGross;
  String get salePrice => _salePrice;
  set salePrice(String value) {
    _salePrice = value;
    _saleGross = null;
  }

  int? get saleGross => _saleGross;
  set saleGross(int? value) {
    _saleGross =
        value != null &&
            value >= 0 &&
            value <= withVat(StockBook.maxPrice) &&
            withoutVat(value) == int.tryParse(_salePrice)
        ? value
        : null;
  }

  int get amount => (int.tryParse(quantity) ?? 0) * (int.tryParse(price) ?? 0);
  void select(
    Variant v,
    StockBook book,
    Branch branch, {
    bool replace = false,
  }) {
    final matches = book.items.where(
      (i) => i.branch == branch && i.spec.id == v.id,
    );
    final previous = matches.firstOrNull;
    if (ref != v.ref) salePrice = '';
    ref = v.ref;
    parent = v.product;
    if (price.isEmpty || replace) price = previous?.price.toString() ?? '';
    if (previous != null) {
      shelf = previous.shelf;
      minimum = previous.minimum.toString();
    } else if (replace) {
      minimum = '';
      shelf = 'R-01';
    }
  }
}

class ReceiptDraft {
  InvoicePricing pricing = InvoicePricing();
  InvoiceQuote? quote() => pricing.enabled
      ? pricing.calculate([
          for (final row in rows)
            (quantity: row.quantity, price: row.invoicePrice),
        ])
      : null;
  String number = '', supplier = '', manufacturer = '';
  final List<ReceiptRow> rows = [];
  int get total => rows.fold<int>(0, (sum, row) => sum + row.amount);

  /// The picker only filters manual entry. Invoice identity comes from the
  /// selected variants, with a printed supplier retained for mixed deliveries.
  String supplierFor(StockBook book) {
    final selected = {
      for (final row in rows)
        if (row.ref.isNotEmpty) row.ref,
    };
    final brands = <String, String>{};
    for (final variant in book.variants) {
      if (!selected.contains(variant.ref)) continue;
      final name = variant.product.manufacturer.trim();
      brands[brandKey(name)] = name.isEmpty ? 'Unbranded' : name;
    }
    if (brands.length == 1) return brands.values.single;
    if (brands.length > 1 &&
        (supplier.trim().isEmpty || manufacturer.isNotEmpty)) {
      return 'Multiple brands';
    }
    return supplier.trim();
  }

  /// Unknown or ambiguous product rows remain visible and block posting.
  /// A price, LOT or date should never be interpreted as a quantity.
  ReceiptDraft.parse(
    String text,
    StockBook book,
    Branch branch, {
    String raw = '',
  }) {
    final currency = RegExp(
      r'^(?:currency|валют)\s*[:#]\s*(\S+)',
      caseSensitive: false,
      multiLine: true,
    );
    final currencies = {
      for (final match in currency.allMatches('$text\n$raw'))
        invoiceCurrency(match[1]!),
    };
    for (final input in text.split('\n')) {
      final line = input.trim();
      if (line.isEmpty || currency.hasMatch(line)) continue;
      final no = RegExp(
        r'^(?:invoice|падаан|нэхэмжлэх)(?:\s+(?:no\.?|number|дугаар))?[\s:#-]+(.+)',
        caseSensitive: false,
      ).firstMatch(line);
      if (no != null) {
        if (number.isEmpty) number = no[1]!.trim();
        continue;
      }
      final seller = RegExp(
        r'^(?:brand|брэнд|manufacturer|үйлдвэрлэгч|supplier|vendor|нийлүүлэгч)\s*[:#]+\s*(.+)',
        caseSensitive: false,
      ).firstMatch(line);
      if (seller != null) {
        if (RegExp(
          r'^(?:brand|брэнд|manufacturer|үйлдвэрлэгч)',
          caseSensitive: false,
        ).hasMatch(line)) {
          manufacturer = seller[1]!.trim();
          supplier = manufacturer;
        } else if (supplier.isEmpty) {
          supplier = seller[1]!.trim();
        }
        continue;
      }
      final cells = _columns(line);
      if (cells.length >= 3 &&
          [
            'REF',
            'REFERENCE',
            'SKU',
            'CODE',
          ].contains(cells.first.toUpperCase()) &&
          line.toUpperCase().contains('QTY')) {
        continue;
      }
      final row = ReceiptRow()..source = line;
      final table = cells.length >= 3;
      row.description = table ? cells[1] : line;
      row.printedRef =
          table && !{'REF', 'SKU', 'CODE', '-'}.contains(cells[0].toUpperCase())
          ? cells[0]
          : '';
      if (table) {
        row.quantity = cells[2];
        if (cells.length > 3) row.lot = cells[3];
        if (cells.length > 4) row.expiry = cells[4];
        if (cells.length > 5) {
          row.price = mntInput(cells[5]);
          final declared = priceCurrency(cells[5]);
          if (declared.isNotEmpty) currencies.add(declared);
          row.invoicePrice = invoiceAmount(cells[5]);
        }
      } else {
        row.quantity =
            RegExp(
              r'(?:qty|quantity|тоо)\s*[:=]?\s*(\d+)\b',
              caseSensitive: false,
            ).firstMatch(line)?[1] ??
            '';
        row.lot =
            RegExp(
              r'(?:lot|batch|цуврал)\s*[:#=]?\s*([a-z0-9_/-]+)',
              caseSensitive: false,
            ).firstMatch(line)?[1] ??
            '';
        row.expiry =
            RegExp(r'\d{4}[-./]\d{1,2}[-./]\d{1,2}').firstMatch(line)?[0] ?? '';
      }
      _suggest(row, book, branch, table: table);
      rows.add(row);
    }
    if (raw.trim().isNotEmpty && raw.trim() != text.trim()) {
      _compareOcr(raw, book, branch, currencies);
    }
    if (currencies.isNotEmpty) {
      pricing.currency = currencies.singleOrNull ?? '';
    }
    if (pricing.currency != 'MNT') {
      for (final row in rows) {
        row.price = '';
        if (currencies.length > 1) {
          row.conflict = 'Currency · ${currencies.join(' / ')}';
        }
      }
    }
  }
  ReceiptDraft();

  // Compare independently transcribed lines by unique printed identity. Never
  // add a second stock line for a disagreement between two readings.
  void _compareOcr(
    String raw,
    StockBook book,
    Branch branch,
    Set<String> currencies,
  ) {
    final printed = raw
        .split('\n')
        .map(_ocrFields)
        .whereType<List<String>>()
        .toList();
    if (printed.isEmpty) return;
    final used = <ReceiptRow>{};
    for (final cells in printed) {
      final declared = priceCurrency(cells[5]);
      if (declared.isNotEmpty) currencies.add(declared);
      final ref = _key(cells.first);
      final found = rows
          .where((r) => !used.contains(r) && _key(r.printedRef) == ref)
          .toList();
      final anchored = rows
          .where(
            (r) =>
                !used.contains(r) &&
                r.lot == cells[3] &&
                r.expiry == cells[4] &&
                r.invoicePrice == invoiceAmount(cells[5]),
          )
          .toList();
      final model = found.length == 1
          ? found.single
          : anchored.length == 1
          ? anchored.single
          : null;
      final literal = ReceiptDraft.parse(
        cells.join(' | '),
        book,
        branch,
      ).rows.single;
      if (model == null) {
        if (printed.length == rows.length) {
          // No reliable link. Keep the model rows intact and require review.
          for (final row in rows) {
            if (!used.contains(row)) row.conflict += '\n${literal.source}';
          }
        } else if (printed.length > rows.length) {
          literal.conflict = 'OCR';
          rows.add(literal);
          used.add(literal);
        } else {
          for (final row in rows) {
            row.conflict += '\n${literal.source}';
          }
        }
        continue;
      }
      used.add(model);
      if (_key(model.printedRef) != ref ||
          model.quantity != literal.quantity ||
          model.invoicePrice != literal.invoicePrice ||
          model.lot != literal.lot ||
          model.expiry != literal.expiry) {
        final index = rows.indexOf(model);
        literal.conflict = model.source;
        rows[index] = literal;
        used.add(literal);
      }
    }
    for (final row in rows) {
      if (!used.contains(row) && row.conflict.isEmpty) {
        row.conflict = 'AI';
      }
    }
  }

  /// Reserve every printed lot before filling blanks, including later rows.
  /// This preview is also used by the transaction to keep the numbers stable.
  List<String> lotsFor(StockBook book, {Iterable<String> reserved = const []}) {
    final used = {
      ...reserved,
      for (final row in rows)
        if (row.lot.trim().isNotEmpty) row.lot.trim().toUpperCase(),
    };
    return rows.map((row) {
      if (row.lot.trim().isNotEmpty) return row.lot.trim();
      final lot = book.nextLot(used);
      used.add(lot);
      return lot;
    }).toList();
  }

  /// Keyboard-mode scanners send one complete code followed by Enter.
  /// Only an unambiguous full code can affect a draft.
  ReceiptRow scan(
    String input,
    StockBook book,
    Branch branch, {
    ReceiptRow? target,
    String? brand,
    String? productId,
  }) {
    final code = input.trim().toUpperCase();
    if (code.isEmpty) throw ArgumentError('empty');
    bool allowed(Variant v) =>
        (brand == null || sameBrand(brand, v.product.manufacturer)) &&
        (productId == null || v.product.id == productId);
    final matching = book.variants.where(
      (v) =>
          allowed(v) &&
          (v.barcode.toUpperCase() == code || v.ref.toUpperCase() == code),
    );
    final batch = book.items.where(
      (i) =>
          i.branch == branch && allowed(i.spec) && i.lot.toUpperCase() == code,
    );
    final specs = {...matching, for (final item in batch) item.spec};
    if (specs.isEmpty) throw ArgumentError('missing');
    if (specs.length != 1) throw ArgumentError('ambiguous');
    final spec = specs.single;
    // A printed lot can also be this variant's barcode. A matching REF
    // alone could still mean either the whole variant or a specific lot.
    if (batch.isNotEmpty &&
        spec.ref.toUpperCase() == code &&
        spec.barcode.toUpperCase() != code) {
      throw ArgumentError('ambiguous');
    }
    final lot = batch.firstOrNull?.lot ?? '';
    if (target != null) {
      if (!rows.contains(target)) throw ArgumentError('missing');
      final filled = target.ref.isNotEmpty;
      if ((filled && target.ref != spec.ref) ||
          (target.lot.isNotEmpty &&
              lot.isNotEmpty &&
              target.lot.toUpperCase() != lot.toUpperCase())) {
        throw ArgumentError('different');
      }
      final previous = int.tryParse(
        target.quantity.isEmpty ? '0' : target.quantity,
      );
      if (previous == null ||
          previous < 0 ||
          (filled && previous >= StockBook.maxQuantity) ||
          previous > StockBook.maxQuantity) {
        throw ArgumentError('quantity');
      }
      final initialPrice = target.price;
      if (!filled) {
        final keepPrice = target.price,
            keepShelf = target.shelf,
            keepMinimum = target.minimum;
        target.select(spec, book, branch);
        if (target.source.isNotEmpty || keepPrice.isNotEmpty) {
          target.price = keepPrice;
        }
        if (keepShelf != 'R-01') target.shelf = keepShelf;
        if (keepMinimum.isNotEmpty) target.minimum = keepMinimum;
      }
      if (batch.isNotEmpty && target.lot.isEmpty) {
        final item = batch.first;
        target.lot = item.lot;
        if (target.expiry.isEmpty) {
          target.expiry = item.expiry?.toIso8601String().split('T').first ?? '';
        }
        target.shelf = batch.length == 1 ? item.shelf : '';
        if (initialPrice.isEmpty && target.source.isEmpty) {
          target.price = batch.map((i) => i.price).toSet().length == 1
              ? item.price.toString()
              : '';
        }
        target.minimum = item.minimum.toString();
      }
      target.quantity = filled
          ? (previous + 1).toString()
          : previous == 0
          ? '1'
          : previous.toString();
      target.revision++;
      return target;
    }
    final selected = rows.where(
      (r) => r.ref == spec.ref && r.lot.toUpperCase() == lot.toUpperCase(),
    );
    if (selected.length > 1) throw ArgumentError('ambiguous');
    if (selected.isNotEmpty) {
      final row = selected.first;
      final qty = int.tryParse(row.quantity.isEmpty ? '0' : row.quantity);
      if (qty == null || qty < 0 || qty >= StockBook.maxQuantity) {
        throw ArgumentError('quantity');
      }
      row.quantity = (qty + 1).toString();
      return row;
    }
    final blank = rows
        .where(
          (r) =>
              r.ref.isEmpty &&
              r.source.isEmpty &&
              r.quantity.isEmpty &&
              r.lot.isEmpty &&
              r.price.isEmpty &&
              r.minimum.isEmpty &&
              r.expiry.isEmpty,
        )
        .firstOrNull;
    final row = blank ?? ReceiptRow();
    row.select(spec, book, branch);
    row.quantity = '1';
    if (batch.isNotEmpty) {
      final item = batch.first;
      row.lot = item.lot;
      row.expiry = item.expiry?.toIso8601String().split('T').first ?? '';
      row.shelf = batch.length == 1 ? item.shelf : '';
      row.price = item.price.toString();
      row.minimum = item.minimum.toString();
    }
    if (blank == null) rows.add(row);
    return row;
  }

  /// Validate against a copy before linking the new movements. Failure leaves
  /// all balances and receipt history exactly as they were.
  (StockBook, WarehouseInvoice) post(
    StockBook stock,
    InvoiceBook invoices,
    Branch branch, {
    Iterable<String> reserved = const [],
    DateTime? invoiceDate,
    bool requireSalePrice = false,
  }) {
    final party = supplierFor(stock);
    if (number.trim().isEmpty || party.isEmpty || rows.isEmpty) {
      throw ArgumentError('header');
    }
    final draft = StockBook.fromJson(stock.toJson());
    final ids = <String>[];
    final prices = <String, int>{};
    final totals = <String, int>{};
    final keepVariantPrice = <String>{};
    final sales = <(String, String), ({int net, int gross})>{};
    final movementLots = <String, (String, String)>{};
    final needsPrice = <(String, String), int>{};
    final calculated = quote();
    final lotCodes = lotsFor(stock, reserved: reserved);
    for (final (n, r) in rows.indexed) {
      final variant = draft.variants.where((v) => v.ref == r.ref).singleOrNull;
      final qty = int.tryParse(r.quantity);
      final cost =
          calculated?.lines[n].unit ??
          (r.price.isEmpty && r.source.isEmpty ? 0 : int.tryParse(r.price));
      final expiry = expiryDay(r.expiry);
      final min = int.tryParse(
        r.minimum.trim().isEmpty ? '0' : r.minimum.trim(),
      );
      final code = lotCodes[n];
      if (r.needsReview ||
          variant == null ||
          min == null ||
          min < 0 ||
          min > StockBook.maxQuantity ||
          qty == null ||
          qty < 1 ||
          qty > StockBook.maxQuantity ||
          cost == null ||
          cost < 0 ||
          cost > StockBook.maxPrice ||
          r.shelf.trim().isEmpty ||
          (r.expiry.trim().isNotEmpty && expiry == null)) {
        throw ArgumentError('row-${n + 1}');
      }
      final saleKey = (variant.id, code.toUpperCase());
      if (calculated != null || r.salePrice.trim().isNotEmpty) {
        final sale = int.tryParse(r.salePrice);
        if (sale == null || sale < 0 || sale > StockBook.maxPrice) {
          throw ArgumentError('sale-${n + 1}');
        }
        final salePair = (net: sale, gross: r.saleGross ?? withVat(sale));
        if (sales.putIfAbsent(saleKey, () => salePair) != salePair) {
          throw ArgumentError('sale-${n + 1}');
        }
      } else {
        keepVariantPrice.add(variant.id);
      }
      final lots = draft.items.where(
        (i) =>
            i.branch == branch &&
            i.spec == variant &&
            i.lot.toUpperCase() == code.toUpperCase(),
      );
      if (expiry != null && lots.any((i) => i.expiry != expiry)) {
        throw ArgumentError('expiry-${n + 1}');
      }
      final existing = lots
          .where((i) => i.shelf.toUpperCase() == r.shelf.trim().toUpperCase())
          .firstOrNull;
      final row =
          existing ??
          draft.addLot(
            branch: branch,
            spec: variant,
            shelf: r.shelf,
            lot: code,
            price: cost,
            lotSaleNet: sales[saleKey]?.net,
            minimum: min,
            expiry: expiry ?? lots.firstOrNull?.expiry,
          );
      if (existing != null && r.minimum.isNotEmpty) draft.setMinimum(row, min);
      if (existing != null && sales[saleKey] != null) {
        draft.correctCountDetails(
          row,
          lot: row.lot,
          expiry: row.expiry,
          saleNet: sales[saleKey]!.net,
        );
      }
      if (requireSalePrice && (row.lotSaleNet ?? variant.salePrice) <= 0) {
        needsPrice.putIfAbsent(saleKey, () => n + 1);
      }
      if (row.qty + qty > StockBook.maxQuantity) {
        throw ArgumentError('row-${n + 1}');
      }
      draft.apply(
        itemId: row.id,
        type: ActionType.receive,
        quantity: qty,
        note: number.trim(),
      );
      final id = draft.movements.first.id;
      ids.add(id);
      movementLots[id] = saleKey;
      prices[id] = cost;
      if (calculated != null) totals[id] = calculated.lines[n].total;
    }
    final byVariant = <String, Set<int>>{};
    for (final e in sales.entries) {
      (byVariant[e.key.$1] ??= {}).add(e.value.net);
    }
    for (final e in needsPrice.entries) {
      if (!sales.containsKey(e.key)) throw ArgumentError('sale-${e.value}');
    }
    for (final variant in draft.variants) {
      final single = byVariant[variant.id]?.singleOrNull;
      if (single != null &&
          calculated == null &&
          !keepVariantPrice.contains(variant.id)) {
        draft.setSalePrice(variant, single);
      }
    }
    final invoice = invoices.recordReceipt(
      stock: draft,
      branch: branch,
      number: number,
      supplier: party,
      movementIds: ids,
      unitPrices: prices,
      salePrices: {for (final id in ids) id: ?sales[movementLots[id]]},
      lineTotals: totals,
      // Preserve the posting time of the stock movements when backdating.
      time: invoiceDate == null
          ? null
          : draft.movements.first.time.copyWith(
              year: invoiceDate.year,
              month: invoiceDate.month,
              day: invoiceDate.day,
            ),
    );
    return (draft, invoice);
  }
}
