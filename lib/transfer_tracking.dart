part of 'invoices.dart';

// The shipping transaction names the receipt with the order's UUID. Go also
// generates its primary key as UUID v5 using the order UUID as the namespace.
// Never conflate a similarly numbered supplier invoice with a transfer.
final _orderUuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);

String? transferReceiptId(String order) {
  if (!_orderUuid.hasMatch(order) || _text(order).isEmpty) return null;
  final hex = order.replaceAll('-', '');
  final bytes = sha1
      .convert([
        for (int i = 0; i < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
        ...utf8.encode('internal-transfer-receipt'),
      ])
      .bytes
      .take(16)
      .toList();
  bytes[6] = (bytes[6] & 15) | 0x50;
  bytes[8] = (bytes[8] & 63) | 0x80;
  final value = StringBuffer();
  for (final (index, byte) in bytes.indexed) {
    if (const [4, 6, 8, 10].contains(index)) value.write('-');
    value.write(byte.toRadixString(16).padLeft(2, '0'));
  }
  return value.toString();
}

enum TransferOutcome { matched, different, unavailable, notListed }

class TransferComparison {
  const TransferComparison._(
    this.outcome, [
    this.receipt,
    this.rows = const [],
    this.checkedLots = false,
  ]);
  static const unavailable = TransferComparison._(TransferOutcome.unavailable);
  final TransferOutcome outcome;
  final WarehouseInvoice? receipt;
  final List<TransferQuantity> rows;
  final bool checkedLots;
}

class TransferQuantity {
  const TransferQuantity(this.item, this.sent, this.received);
  final InvoiceLine item;
  final num sent, received;
  bool get matches => sent == received;
}

// Only compare the original quantities. Receipts can be split into multiple
// stock lines, and the current balance changes as units are subsequently sold.
extension TransferTracking on InvoiceBook {
  Future<TransferComparison> compareTransfer(
    WarehouseInvoice order, {
    required WarehouseApi api,
    required Map<Branch, String> branchIds,
  }) async {
    const unavailable = TransferComparison.unavailable;
    final request = _request;
    final sender = branchIds[order.from];
    final destination = branchIds[order.to];
    final expectedId = transferReceiptId(order.remoteId);
    if (expectedId == null ||
        !order.remote ||
        !order.transfer ||
        !order.showTransfer ||
        order.showIncoming ||
        !const {'SHIPPING', 'DELIVERED'}.contains(order.status) ||
        sender == null ||
        sender.isEmpty ||
        sender != order.branchId ||
        destination == null ||
        destination.isEmpty ||
        destination == sender ||
        _online?.contains(order) != true ||
        listPartial ||
        receiptsIncomplete(destination)) {
      return unavailable;
    }
    final number = 'TR-${order.remoteId}';
    final candidates = _online!.where(
      (doc) =>
          doc.showIncoming &&
          (doc.remoteId == expectedId ||
              doc.number.toUpperCase() == number.toUpperCase()),
    );
    if (candidates.isEmpty) {
      return const TransferComparison._(TransferOutcome.notListed);
    }
    final target = candidates.singleOrNull;
    if (target == null ||
        !target.generatedTransferReceipt ||
        target.to != order.to ||
        target.branchId != destination ||
        target.remoteId != expectedId ||
        target.number != number ||
        (target.from != null && target.from != order.from)) {
      return unavailable;
    }

    // A report row can have been filled from the receipt itself. Always
    // reload the sending order independently before confirming a match.
    try {
      final source = await api.orderDetails(sender, order.remoteId);
      if (_request != request ||
          _text(source['id']) != order.remoteId ||
          !_idsMatch(source, 'order_id orderId', order.remoteId) ||
          _text(source['branch_id']) != sender ||
          !_idsMatch(source, _InvoiceApi._source, sender) ||
          !_idsMatch(source, _InvoiceApi._target, destination) ||
          _site(_text(source['company_name']), strict: true) != order.to ||
          _state(source) != order.status ||
          incompleteReceipt(source)) {
        return unavailable;
      }
      final items = (source['items'] as List).cast<_Row>();
      final ids = <String>{};
      for (final item in items) {
        final id = _text(item['id']);
        if (id.isEmpty ||
            !ids.add(id) ||
            incompleteReceipt(item) ||
            !_idsMatch(item, 'order_id orderId', order.remoteId) ||
            !_idsMatch(item, 'branch_id branchId', sender)) {
          return unavailable;
        }
      }
      final sent = _invoice(
        source,
        order.remoteId,
        items,
        order.to,
        order.from,
        true,
        branchId: sender,
      );
      if (sent.partial ||
          sent.lines.length != items.length ||
          sent.lines.length < order.lines.length ||
          (order.number.isNotEmpty && sent.number != order.number)) {
        return unavailable;
      }
      final receipt = await loadReceiptDetails(
        target,
        api: api,
        branchId: destination,
      );
      if (_request != request ||
          receipt.partial ||
          !receipt.generatedTransferReceipt ||
          receipt.number != number ||
          !receipt.detailsLoaded ||
          receipt.lines.any((line) => line.stockId.isEmpty)) {
        return unavailable;
      }
      final checkLots = order.selectedTransferLots || sent.selectedTransferLots;
      if (checkLots &&
          items.any((item) => TransferLot.parse(item['note']) == null)) {
        return unavailable;
      }
      final lines = <(String, String, String, DateTime?), InvoiceLine>{};
      final outbound = <(String, String, String, DateTime?), num>{};
      final inbound = <(String, String, String, DateTime?), num>{};
      final products = <String, String>{};
      for (final (invoice, totals) in [(sent, outbound), (receipt, inbound)]) {
        for (final line in invoice.lines) {
          final key = (
            line.variantId,
            checkLots ? line.warehouseId : '',
            checkLots ? line.lot : '',
            checkLots ? line.expiry : null,
          );
          final quantity = line.originalQuantity;
          if (line.variantId.isEmpty ||
              (checkLots && line.warehouseId.isEmpty) ||
              line.productId.isEmpty ||
              quantity == null ||
              quantity <= 0 ||
              products.putIfAbsent(line.variantId, () => line.productId) !=
                  line.productId) {
            return unavailable;
          }
          lines.putIfAbsent(key, () => line);
          totals[key] = (totals[key] ?? 0) + quantity;
        }
      }
      final rows = [
        for (final e in lines.entries)
          TransferQuantity(e.value, outbound[e.key] ?? 0, inbound[e.key] ?? 0),
      ];
      return TransferComparison._(
        rows.every((row) => row.matches)
            ? TransferOutcome.matched
            : TransferOutcome.different,
        receipt,
        rows,
        checkLots,
      );
    } on InvoiceSignInExpired {
      rethrow;
    } on Exception {
      return unavailable;
    }
  }
}

bool _idsMatch(_Row row, String keys, String expected) {
  return keys.split(' ').every((name) {
    final value = _text(row[name]);
    return value.isEmpty || value == expected;
  });
}
