import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'invoices.dart';
import 'stock.dart';
import 'warehouse_api.dart';

String receiptDay(DateTime? d) => d == null
    ? ''
    : '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String receiptDecimal(num n) =>
    n == n.truncate() ? n.truncate().toString() : n.toString();

/// Identify the original receipt, independent of today's remaining balance.
String receiptVersion(WarehouseInvoice doc) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          doc.id,
          doc.remoteId,
          doc.branchId,
          doc.number,
          receiptDay(doc.time),
          for (final l in doc.lines)
            [
              l.stockId,
              l.itemId,
              l.productId,
              l.variantId,
              l.warehouseId,
              receiptDecimal(l.originalQuantity ?? l.quantity),
              l.lot,
              receiptDay(l.expiry),
              receiptDecimal(l.unitCost ?? l.price),
              l.netUnitPrice == null ? null : receiptDecimal(l.netUnitPrice!),
              l.grossUnitPrice == null
                  ? null
                  : receiptDecimal(l.grossUnitPrice!),
              l.includeInStockReport,
            ],
        ]),
      ),
    )
    .toString();

class ReceiptEditError implements Exception {
  const ReceiptEditError(this.en, this.mn);
  final String en, mn;
}

class ReceiptLineEdit {
  const ReceiptLineEdit({
    required this.quantity,
    required this.cost,
    required this.lot,
    this.expiry,
    this.net,
    this.gross,
  });
  final num quantity, cost;
  final String lot;
  final DateTime? expiry;
  final num? net, gross;
}

/// Existing receipts always go back to the original document and stock rows.
/// Only editable inputs appear in the draft. Identity comes from server data.
class ReceiptRevision {
  const ReceiptRevision(this.number, this.time, this.lines);
  final String number;
  final DateTime time;
  final List<ReceiptLineEdit> lines;

  static Map<String, String> fields(WarehouseInvoice doc) => {
    'number': doc.number,
    'date': doc.missingDate ? '' : receiptDay(doc.time),
    for (final (i, l) in doc.lines.indexed) ...{
      'quantity-$i': receiptDecimal(l.originalQuantity ?? l.quantity),
      'lot-$i': l.lot,
      'expiry-$i': receiptDay(l.expiry),
      'cost-$i': receiptDecimal(l.unitCost ?? l.price),
      if (doc.remote && !doc.transfer) ...{
        'net-$i': l.netUnitPrice?.toString() ?? '',
        'gross-$i': l.grossUnitPrice?.toString() ?? '',
      },
    },
  };

  factory ReceiptRevision.parse(
    WarehouseInvoice original,
    Map<String, String> values, {
    bool forCount = false,
  }) {
    String field(String key) => (values[key] ?? '').trim();
    DateTime? day(String key) {
      final text = field(key);
      final parsed = DateTime.tryParse(text);
      return parsed != null && parsed.year > 1 && receiptDay(parsed) == text
          ? parsed
          : null;
    }

    final number = field('number');
    final date = day('date');
    if ((number.isEmpty &&
            !(forCount && original.canCorrectUnnumberedReceipt)) ||
        date == null) {
      throw const ReceiptEditError(
        'Enter an invoice number and a valid date (YYYY-MM-DD).',
        'Падааны дугаар болон зөв огноо оруулна уу (YYYY-MM-DD).',
      );
    }
    final lines = <ReceiptLineEdit>[];
    for (var i = 0; i < original.lines.length; i++) {
      num amount(String key) {
        final raw = field('$key-$i');
        final n = num.tryParse(raw);
        if (!RegExp(r'^\d+(?:\.\d+)?$').hasMatch(raw) ||
            n == null ||
            !n.isFinite ||
            n < 0 ||
            (key == 'quantity' && n == 0) ||
            (!original.remote &&
                (n != n.truncate() ||
                    n >
                        (key == 'quantity'
                            ? StockBook.maxQuantity
                            : StockBook.maxPrice)))) {
          throw ReceiptEditError(
            'Check quantity and MNT amounts on line ${i + 1}.',
            '${i + 1}-р мөрийн тоо хэмжээ, үнийг шалгана уу.',
          );
        }
        return n;
      }

      final expiry = day('expiry-$i');
      if (expiry == null && field('expiry-$i').isNotEmpty) {
        throw ReceiptEditError(
          'Check the expiry date on line ${i + 1} (YYYY-MM-DD).',
          '${i + 1}-р мөрийн дуусах огноог шалгана уу (YYYY-MM-DD).',
        );
      }
      lines.add(
        ReceiptLineEdit(
          quantity: amount('quantity'),
          lot: field('lot-$i'),
          expiry: expiry,
          cost: amount('cost'),
          net: original.remote && !original.transfer ? amount('net') : null,
          gross: original.remote && !original.transfer ? amount('gross') : null,
        ),
      );
    }
    return ReceiptRevision(number, date, lines);
  }

  WarehouseApiRow payload(
    WarehouseInvoice doc,
    String branch, {
    bool forCount = false,
  }) {
    const invalid = ReceiptEditError(
      'Reload the complete invoice before editing.',
      'Засахын өмнө падааныг бүрэн татна уу.',
    );
    if (!doc.remote ||
        !(doc.canEditReceipt ||
            (forCount &&
                doc.canCorrectUnnumberedReceipt &&
                number.isEmpty &&
                receiptDay(time) == receiptDay(doc.time))) ||
        doc.transfer ||
        doc.remoteId.isEmpty ||
        doc.branchId != branch ||
        branch.isEmpty ||
        lines.isEmpty ||
        lines.length != doc.lines.length) {
      throw invalid;
    }

    final groups = <String, WarehouseApiRow>{};
    final stockIds = <String>{}, lots = <String>{};
    for (final (i, original) in doc.lines.indexed) {
      final row = lines[i];
      if (original.stockId.isEmpty ||
          !stockIds.add(original.stockId) ||
          original.productId.isEmpty ||
          original.variantId.isEmpty ||
          original.warehouseId.isEmpty ||
          original.originalQuantity == null ||
          original.originalQuantity! <= 0 ||
          row.net == null ||
          row.gross == null) {
        throw invalid;
      }
      final expiry = row.expiry == null
          ? null
          : '${receiptDay(row.expiry)} 00:00';
      final identity = jsonEncode([
        original.productId,
        original.variantId,
        original.warehouseId,
        row.lot,
        expiry,
      ]);
      if (!lots.add(identity)) {
        throw ReceiptEditError(
          'Check the duplicate lot on line ${i + 1}.',
          '${i + 1}-р мөрийн давхардсан цувралыг шалгана уу.',
        );
      }
      final item = <String, dynamic>{
        'product_id': original.productId,
        'product_variant_id': original.variantId,
        'branch_id': branch,
        'unit_cost': row.cost,
        'net_unit_price': row.net,
        'gross_unit_price': row.gross,
        'expiration_date': expiry,
      };
      final group = groups.putIfAbsent(
        jsonEncode(item),
        () => {...item, 'lines': <WarehouseApiRow>[]},
      );
      (group['lines'] as List<WarehouseApiRow>).add({
        'stock_id': original.stockId,
        'warehouse_id': original.warehouseId,
        'quantity': row.quantity,
        'batch_number': row.lot,
        if (original.includeInStockReport != null)
          'include_in_stock_report': original.includeInStockReport,
      });
    }
    return {
      'id': doc.remoteId,
      'branchId': branch,
      'invoice_number': number,
      'in_invoice_date': receiptDay(time),
      'list': groups.values.toList(),
    };
  }
}
