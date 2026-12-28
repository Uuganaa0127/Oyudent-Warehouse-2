part of 'main.dart';

// A count can change quantities and placements. Receiving or correcting the
// underlying lot is a separate, explicit invoice operation.
bool _canReceiveCountLot(Workspace w, Variant spec) {
  final source = w.remote;
  return w.connected &&
      source != null &&
      source.branch == w.branch &&
      source.branchId == w.branchIds[w.branch] &&
      source.book == w.book &&
      source.productId(spec.product).isNotEmpty &&
      source.variantId(spec).isNotEmpty &&
      !w.onlineBusy &&
      !w.sending &&
      w.onlineError.isEmpty;
}

Future<void> _receiveCountLot(
  BuildContext context,
  Workspace w,
  Variant spec,
) async {
  if (!_canReceiveCountLot(w, spec) || !w.book.variants.contains(spec)) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(_refreshNeeded.message(w.mn))));
    return;
  }
  final user = w.session;
  final branch = w.branch;
  final site = w.branchIds[branch];
  final receipt = await showDialog<WarehouseInvoice>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ReceiptForm(w, variant: spec),
  );
  if (!context.mounted ||
      receipt == null ||
      user != w.session ||
      w.branch != branch ||
      w.branchIds[branch] != site) {
    return;
  }
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(
        w.t(
          'Receipt ${receipt.number} saved. Count the lot after stock refreshes.',
          '${receipt.number} падаан хадгалагдлаа. Үлдэгдэл шинэчлэгдсэний дараа цувралыг тоолно уу.',
        ),
      ),
    ),
  );
}

class _CountReceiptAction extends StatefulWidget {
  const _CountReceiptAction({required this.w, required this.spec, this.item});

  final Workspace w;
  final Variant spec;
  final Item? item;

  @override
  State<_CountReceiptAction> createState() => _CountReceiptActionState();
}

class _CountReceiptActionState extends State<_CountReceiptAction> {
  bool checking = false;
  (InvoiceBook, Item)? blocked;

  String get unavailableReason => widget.w.t(
    'Could not verify an editable receipt for this lot. Refresh Receipts and check access.',
    'Энэ цувралын засах боломжтой падааныг баталгаажуулж чадсангүй. Орлогоо шинэчилж, эрхээ шалгана уу.',
  );

  Future<void> edit(Item item) async {
    final w = widget.w;
    final source = w.remote;
    final spec = widget.spec;
    if (checking ||
        source == null ||
        !_canReceiveCountLot(w, spec) ||
        w.invoicesBusy ||
        item.spec != spec ||
        !w.items.contains(item)) {
      return;
    }
    final user = w.session;
    final book = w.invoices;
    final site = source.branchId;
    final stock = source.stockId(item);
    final links = receiptLinks(source.stockData(item));
    void unavailable({bool retryable = false}) {
      if (!retryable) setState(() => blocked = (book, item));
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(unavailableReason)));
    }

    // Resolve only at click time. A repeated lot number, REF or display
    // label is never enough to select an invoice, even within one branch.
    final doc = book
        .incoming(w.branch)
        .where(
          (d) =>
              d.remote &&
              d.branchId == site &&
              d.remoteId.isNotEmpty &&
              (links.contains(d.remoteId) ||
                  d.lines.any((line) => line.stockId == stock)),
        )
        .singleOrNull;
    if (stock.isEmpty ||
        doc == null ||
        doc.transfer ||
        links.length > 1 ||
        (links.isNotEmpty && !links.contains(doc.remoteId))) {
      unavailable();
      return;
    }
    bool sameScope() =>
        mounted &&
        widget.w == w &&
        widget.item == item &&
        w.session == user &&
        w.remote == source &&
        w.invoices == book &&
        !w.invoicesBusy &&
        _canReceiveCountLot(w, spec);
    setState(() => checking = true);
    try {
      final invoice = await book.loadReceiptDetails(
        doc,
        api: source.api,
        branchId: site,
        catalog: source.book,
      );
      if (!sameScope() ||
          !mounted ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final line = invoice.lines.where((l) => l.stockId == stock).singleOrNull;
      final warehouse = source.warehouseIdForItem(item);
      if (!invoice.canEditReceipt ||
          invoice.remoteId != doc.remoteId ||
          invoice.branchId != site ||
          invoice.to != w.branch ||
          line == null ||
          line.productId != source.productId(spec.product) ||
          line.variantId != source.variantId(spec) ||
          (warehouse.isNotEmpty && line.warehouseId != warehouse)) {
        unavailable();
        return;
      }
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _InvoiceDetails(w, invoice, editStockId: stock),
      );
    } on InvoiceSignInExpired {
      if (w.session == user && w.remote == source) w.signOut();
    } catch (_) {
      if (sameScope()) unavailable(retryable: true);
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.w, spec = widget.spec, item = widget.item;
    final t = w.t;
    if (!w.connected) return const SizedBox.shrink();
    final unavailable =
        item != null &&
        (blocked == (w.invoices, item) ||
            w.remote?.stockId(item).isEmpty == true);
    final enabled =
        _canReceiveCountLot(w, spec) &&
        !checking &&
        !unavailable &&
        (item == null || !w.invoicesBusy);
    return Tooltip(
      message: unavailable
          ? unavailableReason
          : !enabled
          ? t(
              'Wait for stock and receipts to load, then refresh if needed.',
              'Үлдэгдэл, орлогоо татаж дуустал хүлээгээд шаардлагатай бол шинэчилнэ үү.',
            )
          : item == null
          ? t(
              'Open a new receipt for this variant',
              'Энэ хувилбарт орлого авах',
            )
          : t(
              'Correct lot, expiry or sale price on the original receipt',
              'Эх падаан дээр цуврал, хугацаа, зарах үнийг засах',
            ),
      child: TextButton.icon(
        key: ValueKey(
          item == null
              ? 'count-receive-${spec.id}'
              : 'count-edit-receipt-${item.id}',
        ),
        onPressed: !enabled
            ? null
            : () => item == null
                  ? _receiveCountLot(context, w, spec)
                  : edit(item),
        icon: Icon(
          item == null ? Icons.add_rounded : Icons.edit_outlined,
          size: 17,
        ),
        label: Text(
          checking
              ? t('Checking…', 'Шалгаж байна…')
              : unavailable
              ? t('Receipt unavailable', 'Падаан олдсонгүй')
              : item == null
              ? t('Receive new lot', 'Шинэ цуврал авах')
              : t('Edit receipt', 'Падаан засах'),
        ),
      ),
    );
  }
}
