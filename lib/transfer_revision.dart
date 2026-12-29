import 'dart:convert';

import 'invoices.dart';
import 'receipt_revision.dart';
import 'stock.dart';
import 'transfer_lot.dart';

typedef _Row = Map<String, dynamic>;

/// Adapt the existing POS returned-order contract. Keep the original order,
/// lot links, notes, discounts and VAT share, even for round-off differences.
Map<String, dynamic> returnedTransferPayload({
  required WarehouseInvoice invoice,
  required String branchId,
  required Map<String, dynamic> order,
  required ReceiptRevision revision,
}) {
  const invalid = ReceiptEditError(
    'Check the original POS order, branch, amounts and item links.',
    'POS захиалгын салбар, үнэ болон барааны холбоосыг шалгана уу.',
  );
  String id(Object? value) {
    if (value is! String && value is! num || value.toString().trim().isEmpty) {
      throw invalid;
    }
    return value.toString().trim();
  }

  num amount(Object? value) {
    final n = num.tryParse(value.toString());
    if (n == null || !n.isFinite || n < 0) throw invalid;
    return n;
  }

  num money(num value) => num.parse(value.toStringAsFixed(2));
  if (!invoice.returnedTransfer ||
      invoice.branchId != branchId ||
      id(order['branch_id']) != branchId ||
      id(order['id']) != invoice.remoteId ||
      order['status_code'] != 'ORDER_STATUS_RETURNED' ||
      order['items'] is! List ||
      invoice.lines.isEmpty ||
      revision.lines.length != invoice.lines.length ||
      (order['items'] as List).length != invoice.lines.length) {
    throw invalid;
  }
  final company = id(order['company_id']);
  final rawDate = id(order['invoice_date']);
  if (!rawDate.startsWith(receiptDay(invoice.time))) throw invalid;
  num total = amount(
    order['total_gross'] ?? order['total_amount'] ?? order['total'],
  );
  num tax = amount(order['tax'] ?? 0);
  final vat =
      tax > 0 ||
      ['1', 'true'].contains(order['is_vat'].toString().toLowerCase());
  final items = <_Row>[];
  for (final (i, line) in invoice.lines.indexed) {
    final row = order['items'][i] as _Row;
    final quantity = amount(row['quantity']);
    final price = amount(row['unit_price']);
    final oldTax = amount(row['tax'] ?? 0);
    final gross = quantity * price;
    final edit = revision.lines[i];
    if (id(row['product_id']) != line.productId ||
        id(row['variant_id']) != line.variantId ||
        id(row['warehouse_id']) != line.warehouseId ||
        row['branch_id'] != null && id(row['branch_id']) != branchId ||
        row['order_id'] != null && id(row['order_id']) != invoice.remoteId ||
        quantity != line.originalQuantity ||
        price != line.unitCost ||
        quantity <= 0 ||
        oldTax > gross ||
        amount(edit.quantity) <= 0 ||
        edit.quantity > StockBook.maxQuantity ||
        amount(edit.cost) > StockBook.maxPrice) {
      throw invalid;
    }
    final share = gross > 0 ? oldTax / gross : (vat ? 1 / 11 : 0);
    final newGross = edit.quantity * edit.cost;
    final newTax = money(newGross * share);
    tax += newTax - oldTax;
    total += newGross - gross;
    final link = row['in_invoice_id'];
    final lot = TransferLot.parse(row['note']);
    if (TransferLot.marked(row['note']) &&
        (lot == null ||
            (link != null && link != '' && link != lot.receiptId))) {
      throw invalid;
    }
    items.add({
      'productId': row['product_id'],
      'variantId': row['variant_id'],
      'warehouseId': row['warehouse_id'],
      if (lot != null)
        ...lot.fields
      else
        'inInvoiceId': link == '00000000-0000-0000-0000-000000000000'
            ? ''
            : link,
      'quantity': edit.quantity,
      'grossUnitPrice': edit.cost,
      'netUnitPrice': edit.cost - newTax / edit.quantity,
      'tax': newTax,
      'discount': row['discount'] ?? 0,
      'note': row['note'] ?? '',
    });
  }
  if (money(total) < 0 || money(tax) < 0 || money(tax) > money(total)) {
    throw invalid;
  }
  return {
    'id': invoice.remoteId,
    'branchId': branchId,
    'companyId': company,
    'invoiceNumber': revision.number,
    'invoiceDate': receiptDay(revision.time) + rawDate.substring(10),
    'dueDate': order['due_date'],
    'isVat': order['is_vat'] ?? vat,
    'discount': order['discount'] ?? 0,
    'tax': money(tax),
    'total': money(total),
    'items': items,
    'note': order['note'] ?? '',
    'vatBankAccountNumber': order['vat_bank_account_number'] ?? '',
    'noVatBankAccountNumber': order['no_vat_bank_account_number'] ?? '',
    'isLoan': order['is_loan'] ?? false,
    'loanMonths': order['loan_months'] ?? 0,
    'loanStart': order['loan_start'] ?? '',
  };
}

/// Change the existing movement pair in both ledgers. Never create a new
/// transfer or a second receipt. Reconcile in posting order, not invoice date.
({StockBook stock, InvoiceBook invoices, WarehouseInvoice invoice})
editLocalTransfer({
  required StockBook stock,
  required InvoiceBook invoices,
  required WarehouseInvoice invoice,
  required ReceiptRevision revision,
}) {
  const stale = 'Transfer history changed. Reopen the invoice.';
  final ids = invoice.movementIds;
  final lines = revision.lines;
  final number = revision.number.trim();
  if (!invoice.transfer ||
      invoice.remote ||
      invoices.hasRemote ||
      invoice.partial ||
      invoice.from == invoice.to ||
      number.isEmpty ||
      lines.isEmpty ||
      lines.length != invoice.lines.length ||
      ids.length != 2 * lines.length ||
      ids.toSet().length != ids.length) {
    throw ArgumentError(stale);
  }
  final docs = invoices.toJson();
  final history = (docs['invoices'] as List).cast<_Row>();
  final record = history.where((r) => r['id'] == invoice.id).singleOrNull;
  if (record == null || jsonEncode(record) != jsonEncode(invoice.toJson())) {
    throw ArgumentError(stale);
  }
  String key(String s) =>
      s.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
  final linked = ids.toSet();
  for (final other in history) {
    if (identical(other, record)) continue;
    if ((other['movementIds'] as List).any(linked.contains)) {
      throw ArgumentError(stale);
    }
    if (other['from'] != null && key(other['number']) == key(number)) {
      throw ArgumentError(InvoiceBook.duplicateTransfer);
    }
  }
  final data = stock.toJson();
  final ledger = (data['movements'] as List).cast<_Row>();
  final movements = {for (final row in ledger) row['id']: row};
  final items = {
    for (final row in (data['items'] as List).cast<_Row>()) row['id']: row,
  };
  if (movements.length != ledger.length || items.length != stock.items.length) {
    throw ArgumentError(stale);
  }
  final deltas = <String, int>{};
  final affected = <String, List<_Row>>{};
  for (final (index, edit) in lines.indexed) {
    final original = invoice.lines[index];
    final outId = ids[2 * index], inId = ids[2 * index + 1];
    final out = movements[outId], incoming = movements[inId];
    if (out == null ||
        incoming == null ||
        !outId.endsWith('-OUT') ||
        inId != '${outId.substring(0, outId.length - 4)}-IN' ||
        incoming['itemId'] != original.itemId ||
        incoming['delta'] != original.quantity ||
        out['delta'] != -original.quantity ||
        out['branch'] != invoice.from!.name ||
        incoming['branch'] != invoice.to.name ||
        [out, incoming].any(
          (m) =>
              m['type'] != ActionType.transfer.name ||
              items[m['itemId']]?['branch'] != m['branch'],
        ) ||
        items[out['itemId']]?['variantId'] !=
            items[original.itemId]?['variantId']) {
      throw ArgumentError(stale);
    }
    if (edit.quantity < 1 ||
        edit.quantity > StockBook.maxQuantity ||
        edit.quantity != edit.quantity.truncate() ||
        edit.cost < 0 ||
        edit.cost > StockBook.maxPrice ||
        edit.cost != edit.cost.truncate() ||
        edit.lot != original.lot.trim() ||
        receiptDay(edit.expiry) != receiptDay(original.expiry)) {
      throw ArgumentError('Check the transfer quantity and unit price.');
    }
    final q = edit.quantity.toInt();
    record['lines'][index]['quantity'] = q;
    record['lines'][index]['price'] = edit.cost.toInt();
    if (q == original.quantity) continue;
    deltas[outId] = -q;
    deltas[inId] = q;
    affected.putIfAbsent(out['itemId'], () => []);
    affected.putIfAbsent(original.itemId, () => []);
  }
  for (final m in ledger) {
    affected[m['itemId']]?.add(m);
  }
  int sequence(_Row m) =>
      int.tryParse((m['id'] as String).split('-').elementAtOrNull(1) ?? '') ??
      (throw ArgumentError(stale));
  for (final entry in affected.entries) {
    final rows = entry.value
      ..sort((a, b) => sequence(a).compareTo(sequence(b)));
    int previous = rows.first['after'] - rows.first['delta'];
    int balance = previous;
    for (final m in rows) {
      final delta = m['delta'] as int;
      previous += delta;
      if (previous != m['after']) throw ArgumentError(stale);
      final updated = deltas[m['id']] ?? delta;
      balance += updated;
      if (balance < 0 || balance > StockBook.maxQuantity) {
        throw ArgumentError('Insufficient stock in one of the branches.');
      }
      if (m['type'] == ActionType.count.name && balance != previous) {
        throw ArgumentError('A later count has reconciled this transfer.');
      }
      m['after'] = balance;
      m['delta'] = updated;
    }
    final item = items[entry.key]!;
    if (previous != item['qty']) throw ArgumentError(stale);
    item['qty'] = balance;
  }
  record['number'] = number;
  record['time'] = invoice.time
      .copyWith(
        year: revision.time.year,
        month: revision.time.month,
        day: revision.time.day,
      )
      .toIso8601String();
  final updated = InvoiceBook.fromJson(docs);
  return (
    stock: StockBook.fromJson(data, generateMissingBarcodes: false),
    invoices: updated,
    invoice: updated
        .transfers(invoice.to)
        .singleWhere((i) => i.id == invoice.id),
  );
}
