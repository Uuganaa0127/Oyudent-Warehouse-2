part of 'main.dart';

// The existing count API round-trips a note per placement. Keep one typed
// proposal on the first counted placement, separate from the operator's text.
// Only an explicit reviewer confirmation against the verified receipt can
// authorize a write. Never infer corrections from a legacy note or expiry.
class _CountChange {
  static const prefix = 'W2-LOT/1 ';
  static const reserved = 'W2-LOT/';
  final String stockId, branchId, productId, variantId, warehouseId, invoiceId;
  final String oldLot, oldExpiry, lot, expiry;
  final num? oldNet, oldGross, net, gross;
  bool get priceChanged => net != null;
  bool get lotChanged => oldLot != lot;
  bool get expiryChanged => oldExpiry != expiry;

  _CountChange._({
    required this.stockId,
    required this.branchId,
    required this.productId,
    required this.variantId,
    required this.warehouseId,
    required this.invoiceId,
    required this.oldLot,
    required this.oldExpiry,
    required this.lot,
    required this.expiry,
    required this.oldNet,
    required this.oldGross,
    required this.net,
    required this.gross,
  });

  factory _CountChange.propose(
    ConnectedStock source,
    Item item,
    CountEntry entry,
  ) {
    final data = source.stockData(item);
    final links = receiptLinks(data);
    if (links.length > 1) throw const FormatException();
    num? amount(String snake, String camel) =>
        num.tryParse((data[snake] ?? data[camel] ?? '').toString());
    final change = _CountChange._(
      stockId: source.stockId(item),
      branchId: source.scope,
      productId: source.productId(item.product),
      variantId: source.variantId(item.spec),
      warehouseId: source.warehouseIdForItem(item),
      invoiceId: links.singleOrNull ?? '',
      oldLot: item.lot,
      oldExpiry: receiptDay(item.expiry),
      lot: entry.reportLot,
      expiry: entry.reportExpiry,
      // The stock endpoint's unit_price and price can include a temporary
      // sales discount. Only compare the receipt against the base amounts.
      oldNet:
          amount('net_unit_price', 'netUnitPrice') ??
          amount('base_unit_price', 'baseUnitPrice') ??
          entry.originalNetPrice,
      oldGross:
          amount('gross_unit_price', 'grossUnitPrice') ??
          amount('base_price', 'basePrice'),
      net: entry.saleChanged ? entry.netPrice : null,
      gross: entry.saleChanged ? entry.reportGross : null,
    );
    change._validate();
    return change;
  }

  String get header =>
      prefix +
      jsonEncode({
        'stock': stockId,
        'branch': branchId,
        'product': productId,
        'variant': variantId,
        'warehouse': warehouseId,
        'invoice': invoiceId,
        'before': [oldLot, oldExpiry, oldNet, oldGross],
        'after': [lot, expiry, net, gross],
      });

  void _validate() {
    bool invalidText(String s) =>
        s.length > 512 ||
        s.trim() != s ||
        s.contains(RegExp(r'[\x00-\x1f\x7f]'));
    bool invalidDate(String day) =>
        day.isNotEmpty &&
        (_invoiceDay(day) == null || receiptDay(_invoiceDay(day)) != day);
    if ([
          stockId,
          branchId,
          productId,
          variantId,
          warehouseId,
        ].any((s) => s.isEmpty || s == 'null' || invalidText(s)) ||
        invalidText(invoiceId) ||
        invalidText(oldLot) ||
        invalidText(lot) ||
        (lotChanged && lot.isEmpty) ||
        invalidDate(oldExpiry) ||
        invalidDate(expiry) ||
        (!lotChanged && !expiryChanged && !priceChanged) ||
        (net == null) != (gross == null) ||
        [oldNet, oldGross, net, gross].whereType<num>().any(
          (v) => !v.isFinite || v < 0 || v > StockBook.maxPrice * 2,
        ) ||
        (priceChanged &&
            (net! > StockBook.maxPrice ||
                (gross! - net! * (100 + vatPercent) / 100).abs() > 0.00551))) {
      throw const FormatException('Invalid count correction');
    }
  }

  static String displayNote(Object? raw) {
    final note = raw?.toString() ?? '';
    if (!note.startsWith(reserved)) return note;
    final end = note.indexOf('\n');
    return end < 0 ? '' : note.substring(end + 1);
  }

  static _CountChange? read(WarehouseApiRow row, String branch) {
    final placements = row['placements'];
    if (placements is! List) return null;
    _CountChange? result;
    for (final place in placements.whereType<Map>()) {
      final note = place['note'];
      if (note is! String || !note.startsWith(reserved)) continue;
      if (result != null || !note.startsWith(prefix)) {
        throw const FormatException();
      }
      final header = note.split('\n').first.trimRight();
      if (header.length > 8192) throw const FormatException();
      final data = jsonDecode(header.substring(prefix.length));
      if (data is! Map<String, dynamic> ||
          data['before'] is! List ||
          data['before'].length != 4 ||
          data['after'] is! List ||
          data['after'].length != 4 ||
          data['branch'] != branch ||
          data['stock'] != row['stock_id']?.toString()) {
        throw const FormatException();
      }
      final before = data['before'], after = data['after'];
      try {
        result = _CountChange._(
          stockId: data['stock'],
          branchId: data['branch'],
          productId: data['product'],
          variantId: data['variant'],
          warehouseId: data['warehouse'],
          invoiceId: data['invoice'],
          oldLot: before[0],
          oldExpiry: before[1],
          oldNet: before[2],
          oldGross: before[3],
          lot: after[0],
          expiry: after[1],
          net: after[2],
          gross: after[3],
        );
        result._validate();
        if (row['variant_id'] != null &&
                row['variant_id'].toString() != result.variantId ||
            row['warehouse_id'] != null &&
                row['warehouse_id'].toString() != result.warehouseId ||
            row['batch'] != null && row['batch'] != result.oldLot) {
          throw const FormatException(
            'Count correction does not match its lot',
          );
        }
        if (result.header != header) throw const FormatException();
      } on TypeError {
        throw const FormatException('Invalid count correction fields');
      }
    }
    return result;
  }

  String describe(Workspace w) {
    String shown(String value) => value.isEmpty ? '—' : value;
    String amount(num? value) => value == null ? '—' : receiptDecimal(value);
    return [
      if (lotChanged) 'LOT ${shown(oldLot)} → ${shown(lot)}',
      if (expiryChanged)
        '${w.t("Expiry", "Дуусах хугацаа")} ${shown(oldExpiry)} → ${shown(expiry)}',
      if (priceChanged)
        '${w.t("Sale excl. VAT", "НӨАТ-гүй үнэ")} ${amount(oldNet)} → ${amount(net)} MNT',
      if (priceChanged)
        '${w.t("Sale incl. VAT", "НӨАТ-тай үнэ")} ${amount(oldGross)} → ${amount(gross)} MNT',
    ].join('\n');
  }
}
