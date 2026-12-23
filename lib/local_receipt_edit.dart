import 'dart:convert';

import 'invoices.dart';
import 'stock.dart';

typedef _Row = Map<String, dynamic>;

String _key(String value) => value.trim().toUpperCase();
String? _day(DateTime? value) => value == null
    ? null
    : DateTime(value.year, value.month, value.day).toIso8601String();

const _stale = 'Receipt or stock history changed. Reopen the invoice.';
const _locked = 'This lot has later stock activity. Keep its lot and expiry.';
const _counted = 'This quantity was already reconciled by a stock count.';

/// Return replacement books only after every line is validated. ArgumentError
/// means that the caller must keep the original books and display the reason.
/// A changed invoice date does not backdate a physical stock movement.
({StockBook stock, InvoiceBook invoices, WarehouseInvoice invoice})
editLocalReceipt({
  required StockBook stock,
  required InvoiceBook invoices,
  required WarehouseInvoice invoice,
  required String number,
  required DateTime time,
  required List<({int quantity, int price, String lot, DateTime? expiry})>
  lines,
}) {
  if (invoices.hasRemote ||
      invoice.remote ||
      invoice.transfer ||
      invoice.partial ||
      !invoice.showIncoming ||
      lines.isEmpty ||
      lines.length != invoice.lines.length ||
      invoice.movementIds.toSet().length != lines.length ||
      invoice.movementIds.length != lines.length) {
    throw ArgumentError('Only a complete local receipt can be edited.');
  }
  number = number.trim();
  if (number.isEmpty || time.year < 1 || time.year > 9999) {
    throw ArgumentError('Check the invoice number and date.');
  }

  final documents = invoices.toJson();
  final history = (documents['invoices'] as List).cast<_Row>();
  final receipt = history.where((doc) => doc['id'] == invoice.id).singleOrNull;
  if (receipt == null || jsonEncode(receipt) != jsonEncode(invoice.toJson())) {
    throw ArgumentError(_stale);
  }
  final linked = invoice.movementIds.toSet();
  String normalize(String v) => _key(v).replaceAll(RegExp(r'\s+'), ' ');
  for (final other in history) {
    if (other == receipt) continue;
    if ((other['movementIds'] as List).any(linked.contains)) {
      throw ArgumentError(_stale);
    }
    if (other['from'] == null &&
        other['to'] == invoice.to.name &&
        sameBrand(other['supplier'], invoice.supplier) &&
        normalize(other['number']) == normalize(number)) {
      throw ArgumentError(InvoiceBook.duplicateReceipt);
    }
  }

  final data = stock.toJson();
  final items = (data['items'] as List).cast<_Row>();
  final movements = (data['movements'] as List).cast<_Row>();
  final itemById = {for (final item in items) item['id'] as String: item};
  final byId = {for (final m in movements) m['id'] as String: m};
  if (itemById.length != items.length || byId.length != movements.length) {
    throw ArgumentError(_stale);
  }
  final edits = <String, _Row>{};
  final affected = <String, List<_Row>>{};
  final changedLots = <(String, String)>{};
  for (final (i, edit) in lines.indexed) {
    final before = invoice.lines[i];
    final id = invoice.movementIds[i];
    final m = byId[id];
    final item = itemById[before.itemId];
    if (m == null ||
        item == null ||
        m['itemId'] != before.itemId ||
        m['branch'] != invoice.to.name ||
        m['type'] != ActionType.receive.name ||
        m['delta'] != before.quantity ||
        item['branch'] != invoice.to.name ||
        item['lot'] != before.lot ||
        item['shelf'] != before.shelf ||
        item['expiry'] != before.expiry?.toIso8601String()) {
      throw ArgumentError(_stale);
    }
    final lot = edit.lot.trim();
    if (edit.quantity < 1 ||
        edit.quantity > StockBook.maxQuantity ||
        edit.price < 0 ||
        edit.price > StockBook.maxPrice ||
        (lot.isEmpty && before.lot.isNotEmpty) ||
        (edit.expiry != null &&
            (edit.expiry!.year < 1 || edit.expiry!.year > 9999))) {
      throw ArgumentError(
        'Check quantity, price, lot and expiry on line ${i + 1}.',
      );
    }
    final line = receipt['lines'][i] as _Row;
    line.addAll({
      'quantity': edit.quantity,
      'price': edit.price,
      'lot': lot,
      'expiry': _day(edit.expiry),
    });
    if (line['lot'] != item['lot'] || line['expiry'] != item['expiry']) {
      changedLots.add((item['variantId'] as String, _key(lot)));
    }
    edits[id] = line;
    affected.putIfAbsent(before.itemId, () => []);
    if (m['note'] == invoice.number) m['note'] = number;
  }

  // Movements are displayed by date, but their serials follow posting order,
  // including backdated receipts and both legs of a transfer.
  for (final m in movements.reversed) {
    affected[m['itemId']]?.add(m);
  }
  int serial(_Row m) =>
      int.tryParse((m['id'] as String).split('-').elementAtOrNull(1) ?? '') ??
      -1;
  for (final entry in affected.entries) {
    final item = itemById[entry.key]!;
    final ledger = entry.value;
    if (ledger.every((m) => serial(m) >= 0)) {
      ledger.sort((a, b) => serial(a).compareTo(serial(b)));
    }
    final int opening = ledger.first['after'] - ledger.first['delta'];
    if (opening < 0 || opening > StockBook.maxQuantity) {
      throw ArgumentError(_stale);
    }
    var balance = opening;
    var previous = opening;
    for (final m in ledger) {
      final delta = m['delta'] as int;
      if (previous + delta != m['after']) throw ArgumentError(_stale);
      previous += delta;
      final change = edits[m['id']];
      if (change != null) {
        final metadata =
            change['lot'] != item['lot'] || change['expiry'] != item['expiry'];
        if (metadata && ledger.length > 1) {
          // A restock may share a shelf with an earlier delivery. Split
          // only the corrected receipt, never relabel existing units.
          if (m != ledger.last || _key(change['lot']) == _key(item['lot'])) {
            throw ArgumentError(_locked);
          }
          var next = items.length + 1;
          while (itemById.containsKey('sku-$next')) {
            next++;
          }
          final key = 'sku-$next';
          final split = <String, dynamic>{
            ...item,
            'id': key,
            'lot': change['lot'],
            'price': change['price'],
            'expiry': change['expiry'],
            'qty': change['quantity'],
          };
          items.add(split);
          itemById[key] = split;
          change['itemId'] = m['itemId'] = key;
          m['delta'] = m['after'] = change['quantity'];
          continue;
        }
        if (metadata) {
          if (opening != 0) throw ArgumentError(_locked);
          item['lot'] = change['lot'];
          item['expiry'] = change['expiry'];
        }
        if (opening == 0 && m == ledger.first) item['price'] = change['price'];
        m['delta'] = change['quantity'];
      }
      balance += m['delta'] as int;
      if (m['type'] == ActionType.count.name && balance != m['after']) {
        throw ArgumentError(_counted);
      }
      if (balance < 0 || balance > StockBook.maxQuantity) {
        throw ArgumentError('Quantity conflicts with later stock movements.');
      }
      m['after'] = balance;
    }
    if (previous != item['qty']) throw ArgumentError(_stale);
    item['qty'] = balance;
  }

  final shelves = <(String, String, String)>{};
  final expiryByLot = <(String, String), String?>{};
  for (final item in items) {
    if (item['branch'] != invoice.to.name) continue;
    final variant = item['variantId'] as String;
    final lot = _key(item['lot']);
    if (!changedLots.contains((variant, lot))) continue;
    if (!shelves.add((variant, lot, _key(item['shelf'])))) {
      throw ArgumentError(StockBook.duplicateLot);
    }
    if (lot.isNotEmpty &&
        expiryByLot.putIfAbsent((variant, lot), () => item['expiry']) !=
            item['expiry']) {
      throw ArgumentError(
        'The same lot must have one expiry date across shelves.',
      );
    }
  }

  receipt['number'] = number;
  receipt['time'] = time.toIso8601String();
  final updated = InvoiceBook.fromJson(documents);
  return (
    stock: StockBook.fromJson(data, generateMissingBarcodes: false),
    invoices: updated,
    invoice: updated
        .incoming(invoice.to)
        .singleWhere((i) => i.id == invoice.id),
  );
}
