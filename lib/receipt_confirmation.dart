part of 'main.dart';

// Product, variant, warehouse and lot together identify a posted stock line.
typedef _LotKey = (String, String, String, String);

class _PostedLot {
  _PostedLot(this.net, this.gross, this.expiry, this.include);
  final num net, gross;
  final String expiry;
  final bool include;
  final placements = <String, int>{};
  int quantity = 0;
  num costTotal = 0;
  num get unitCost =>
      costTotal % quantity == 0 ? costTotal ~/ quantity : costTotal / quantity;

  bool matches(InvoiceLine line) {
    // Go defaults an omitted/zero unit cost to the net sale price and
    // stores money at four decimal places.
    final cost = line.unitCost;
    return !line.partial &&
        line.originalQuantity == quantity &&
        line.netUnitPrice == net &&
        line.grossUnitPrice == gross &&
        cost != null &&
        ((cost - unitCost).abs() <= .000051 ||
            (unitCost == 0 && cost == net)) &&
        receiptDay(line.expiry) == expiry &&
        (line.includeInStockReport == null ||
            line.includeInStockReport == include);
  }
}

class _PostedReceipt {
  _PostedReceipt(this.id, this.day, this.lots);
  final String id, day;
  final Map<_LotKey, _PostedLot> lots;

  bool matches(
    WarehouseInvoice doc,
    Map<(String, String), Map<String, num>> shelves,
  ) {
    if (doc.partial ||
        !doc.hasInvoiceDate ||
        receiptDay(doc.time) != day ||
        doc.lines.isEmpty ||
        doc.lines.length != lots.length) {
      return false;
    }
    final remaining = Map.of(lots);
    final seen = <String>{};
    for (final line in doc.lines) {
      final lot = remaining.remove((
        line.productId,
        line.variantId,
        line.warehouseId,
        line.lot,
      ));
      if (lot == null ||
          !lot.matches(line) ||
          line.stockId.isEmpty ||
          !seen.add(line.stockId)) {
        return false;
      }
      final balances = shelves[(line.warehouseId, line.stockId)];
      if (balances == null ||
          balances.length != lot.placements.length ||
          lot.placements.entries.any((e) => balances[e.key] != e.value)) {
        return false;
      }
    }
    return true;
  }
}

extension _ReceiptVerification on Workspace {
  Future<void> _verifyPostedReceipts(
    String site,
    int request,
    ConnectedStock? fresh,
  ) async {
    final pending = _awaitingReceipts.entries
        .where((e) => e.key.$1 == site)
        .toList();
    if (pending.isEmpty) return;
    final docs = invoices
        .incoming(branch)
        .where((d) => !d.transfer && d.branchId == site);
    final stockIds = {
      for (final d in docs)
        if (pending.any((e) => e.key.$2 == d.number.trim()))
          for (final line in d.lines) line.stockId,
    };
    if (stockIds.isEmpty) return;
    final shelves = <(String, String), Map<String, num>>{};
    void add(String warehouse, String stock, String location, num qty) {
      if (!stockIds.contains(stock) || qty == 0) return;
      final balances = shelves.putIfAbsent((warehouse, stock), () => {});
      balances.update(location, (n) => n + qty, ifAbsent: () => qty);
    }

    // A normal full refresh already fetched the stock and its placements.
    // A history-only refresh must not use a previous inventory snapshot.
    if (fresh != null && fresh.scope == site && fresh.stockAvailable) {
      for (final item in fresh.book.items) {
        add(
          fresh.warehouseIdForItem(item),
          fresh.stockId(item),
          fresh.locationIdForItem(item),
          item.qty,
        );
      }
    } else {
      try {
        final data = await api!.locationData(site);
        if (request != _invoiceRequest || branchIds[branch] != site) return;
        for (final row in data['rows'] as List) {
          final qty = num.tryParse('${row['location_quantity'] ?? row['qty']}');
          if (qty != null) {
            add(
              '${row['warehouse_id']}',
              '${row['stock_id']}',
              '${row['location_id']}',
              qty,
            );
          }
        }
      } on InvoiceSignInExpired {
        rethrow;
      } on Exception {
        return; // Leave the acknowledgement pending until a later refresh.
      }
    }
    for (final entry in pending) {
      final key = entry.key;
      final posted = entry.value;
      if (_awaitingReceipts[key] != posted) continue;
      final match = docs
          .where(
            (doc) =>
                doc.number.trim() == key.$2 &&
                (posted.id.isNotEmpty
                    ? doc.remoteId == posted.id
                    : sameBrand(doc.supplier, key.$3) ||
                          doc.lines.any((l) => sameBrand(l.brand, key.$3))),
          )
          .singleOrNull;
      if (match != null && posted.matches(match, shelves)) {
        _awaitingReceipts.remove(key);
      }
    }
  }
}
