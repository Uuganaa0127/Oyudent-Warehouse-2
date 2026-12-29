part of 'invoices.dart';

const _dispatchChanged = WarehouseApiException(
  'The order changed or its lines are incomplete. Refresh Transfers and review it again.',
  'Захиалга өөрчлөгдсөн эсвэл мөрүүд дутуу байна. Шилжүүлгээ шинэчилж дахин шалгана уу.',
);
const _dispatchRoute = WarehouseApiException(
  'Cannot verify the sending branch and receiving company. Check the branch names and company in Admin.',
  'Илгээх салбар болон хүлээн авах компанийг баталгаажуулж чадсангүй. Админ дээр нэр, харилцагчийг шалгана уу.',
);

// Go checks the actual branch and billing company names before generating
// a receipt. Some aliases accepted by the directory are not valid here.
Branch? _dispatchEntity(String name) {
  final lower = name.toLowerCase();
  final oyudent = const ['oyudent', 'оюудент', 'оюдент'].any(lower.contains);
  final centech = const [
    'centech',
    'sentech',
    'сэнтех',
    'центех',
  ].any(lower.contains);
  if (oyudent == centech) return null;
  return oyudent ? Branch.oyudent : Branch.centech;
}

typedef _StockKey = (String, String, String);

class TransferDispatch {
  TransferDispatch._(
    this.invoice,
    this.receiver,
    this.warehouses,
    this._snapshot,
    this._lots,
  );
  final WarehouseInvoice invoice;
  final String receiver;
  final List<String> warehouses;
  final String _snapshot;
  final List<TransferLot> _lots;
  bool get exactLots => _lots.isNotEmpty;

  // The backend can open a negative POS lot. Check the net quantity for
  // each FIFO pool, including repeated lines and existing negative balances.
  void checkStock(List<Map<String, dynamic>> stocks) {
    final required = <_StockKey, num>{};
    final balance = <_StockKey, num>{};
    final seen = <String>{};
    final received = <String, _Row>{};
    for (final item in invoice.lines) {
      final key = (item.productId, item.variantId, item.warehouseId);
      required[key] = (required[key] ?? 0) + item.originalQuantity!;
    }
    for (final row in stocks) {
      final key = (
        _text(row['product_id']),
        _text(row['variant_id']),
        _text(row['warehouse_id']),
      );
      if (!required.containsKey(key)) continue;
      final id = _text(row['stock_id']);
      final qty = num.tryParse(_text(row['quantity']));
      if (_text(row['branch_id']) != invoice.branchId ||
          id.isEmpty ||
          !seen.add(id) ||
          qty == null ||
          !qty.isFinite ||
          incompleteReceipt(row)) {
        throw const WarehouseApiException(
          'The sending warehouse balance is incomplete. Refresh stock before dispatch.',
          'Илгээх агуулахын үлдэгдэл дутуу байна. Илгээхийн өмнө үлдэгдлээ шинэчилнэ үү.',
        );
      }
      if (qty > 0 &&
          (row['is_virtual'] == true || _text(row['in_invoice_id']).isEmpty)) {
        continue;
      }
      balance[key] = (balance[key] ?? 0) + qty;
      if (exactLots) received[id] = row;
    }
    final byStock = <String, num>{};
    for (final (i, item) in invoice.lines.indexed) {
      final key = (item.productId, item.variantId, item.warehouseId);
      final available = balance[key] ?? 0;
      final need = required[key]!;
      if (available < need) {
        final location = '${item.name} · ${warehouses[i]}';
        throw WarehouseApiException(
          '$location — $available available, $need required. Nothing was dispatched.',
          '$location — Үлдэгдэл $available, шаардлагатай $need. Илгээгээгүй.',
        );
      }
      if (!exactLots) continue;
      final lot = _lots[i];
      final row = received[lot.stockId];
      final used = (byStock[lot.stockId] ?? 0) + item.originalQuantity!;
      byStock[lot.stockId] = used;
      final stamp = _text(row?['expiration_date']).split(RegExp('[T ]')).first;
      final expiry = stamp == '0001-01-01' ? '' : stamp;
      if (row == null ||
          _text(row['in_invoice_id']) != lot.receiptId ||
          _text(row['product_id']) != item.productId ||
          _text(row['variant_id']) != item.variantId ||
          _text(row['warehouse_id']) != item.warehouseId ||
          _text(row['batch_number']) != lot.batch ||
          expiry != lot.expiry ||
          num.parse(_text(row['quantity'])) < used) {
        throw WarehouseApiException(
          '${item.name} · ${lot.batch} — Selected lot, expiry or balance changed. No stock moved.',
          '${item.name} · ${lot.batch} — Цуврал, хугацаа эсвэл үлдэгдэл өөрчлөгдсөн. Зарлага гараагүй.',
        );
      }
    }
  }

  void ensureUnchanged(TransferDispatch current) {
    if (_snapshot != current._snapshot || receiver != current.receiver) {
      throw _dispatchChanged;
    }
  }
}

extension DispatchReview on InvoiceBook {
  Future<TransferDispatch> reviewDispatch(
    WarehouseInvoice order, {
    required WarehouseApi api,
    required String sender,
    required String receiver,
    required List<ConnectedBranch> directory,
  }) async {
    final from = order.from;
    final receiptId = transferReceiptId(order.remoteId);
    if (!order.remote ||
        !order.transfer ||
        !order.showTransfer ||
        order.showIncoming ||
        !const {'PENDING', 'PROCESSING'}.contains(order.status) ||
        _online?.contains(order) != true ||
        receiptId == null ||
        order.number.isEmpty ||
        sender.isEmpty ||
        receiver.isEmpty ||
        order.branchId != sender ||
        sender == receiver ||
        from == order.to ||
        !directory.any((b) => b.id == sender && b.branch == from) ||
        receiptsIncomplete(receiver)) {
      throw _dispatchChanged;
    }
    final target = directory.where((b) => b.branch == order.to).singleOrNull;
    if (target == null ||
        target.id != receiver ||
        _dispatchEntity(target.name) != order.to) {
      throw _dispatchRoute;
    }
    if (_online!.any(
      (d) =>
          d.showIncoming &&
          (d.remoteId == receiptId ||
              d.number.toUpperCase() == 'TR-${order.remoteId}'.toUpperCase()),
    )) {
      throw const WarehouseApiException(
        'A receiving invoice already exists. Check the TR- receipt before taking action.',
        'Хүлээн авсан падаан бүртгэлтэй байна. TR- орлогын падааныг шалгана уу.',
      );
    }
    final data = await api.orderDetails(sender, order.remoteId);
    final company = _text(data['company_name']);
    if (_text(data['branch_id']) != sender ||
        !_idsMatch(data, _InvoiceApi._source, sender) ||
        !_idsMatch(data, _InvoiceApi._target, receiver) ||
        _dispatchEntity(_text(data['branch_name'])) != from ||
        _text(data['company_id']).isEmpty ||
        _dispatchEntity(company) != order.to ||
        _site(company, strict: true) != order.to) {
      throw _dispatchRoute;
    }
    if (_text(data['id']) != order.remoteId ||
        !_idsMatch(data, 'order_id orderId', order.remoteId) ||
        _text(data['status_code']) != 'ORDER_STATUS_${order.status}' ||
        _text(data['invoice_number']) != order.number ||
        data['is_loan'] == true ||
        data['deleted_at'] != null ||
        incompleteReceipt(data)) {
      throw _dispatchChanged;
    }
    final rows = (data['items'] as List).cast<_Row>();
    final ids = <String>{};
    final lots = <TransferLot>[];
    for (final item in rows) {
      final qty = num.tryParse(_text(item['quantity']));
      if (const [
            'id',
            'product_id',
            'variant_id',
            'warehouse_id',
          ].any((k) => _text(item[k]).isEmpty) ||
          !ids.add(_text(item['id'])) ||
          incompleteReceipt(item) ||
          !_idsMatch(item, 'order_id orderId', order.remoteId) ||
          !_idsMatch(item, 'branch_id branchId', sender) ||
          qty == null ||
          !qty.isFinite ||
          qty <= 0) {
        throw _dispatchChanged;
      }
      if (TransferLot.marked(item['note'])) {
        final lot = TransferLot.parse(item['note']);
        if (lot == null) throw _dispatchChanged;
        lots.add(lot);
      }
    }
    if (order.selectedTransferLots && lots.isEmpty) throw _dispatchChanged;
    if (lots.isNotEmpty) {
      if (lots.length != rows.length) throw _dispatchChanged;
      // Older servers ignore stockId and leave the receiving batch empty.
      // A matching FIFO balance cannot guarantee a matching receipt.
      if (data['transfer_lots_supported'] != true) {
        throw const WarehouseApiException(
          'Server update required to keep the selected lot and expiry. Order saved. Do not dispatch it in POS yet.',
          'Цуврал, хугацааг хадгалахын тулд сервер шинэчлэх шаардлагатай. Захиалга хадгалагдсан. POS-оос түр илгээхгүй байна уу.',
        );
      }
    }
    final fresh = _invoice(
      data,
      order.remoteId,
      rows,
      order.to,
      from,
      true,
      branchId: sender,
    );
    if (fresh.partial ||
        fresh.lines.length != rows.length ||
        fresh.lines.length < order.lines.length ||
        fresh.lines.any(
          (line) =>
              line.productId.isEmpty ||
              line.variantId.isEmpty ||
              line.warehouseId.isEmpty,
        )) {
      throw _dispatchChanged;
    }
    // Go's preload order may vary. Compare by line identity, never by index.
    final sorted = rows.toList()
      ..sort((a, b) => _text(a['id']).compareTo(_text(b['id'])));
    return TransferDispatch._(
      fresh,
      receiver,
      [
        for (final row in rows) _read([row], 'warehouse_name warehouse_id'),
      ],
      jsonEncode({...data, 'items': sorted}),
      lots,
    );
  }
}
