part of 'main.dart';

class _InvoicesPage extends StatefulWidget {
  final Workspace w;
  final bool transfer;
  final VoidCallback? openIncoming;
  const _InvoicesPage({
    super.key,
    required this.w,
    required this.transfer,
    this.openIncoming,
  });
  @override
  State<_InvoicesPage> createState() => _InvoicesState();
}

class _InvoicesState extends State<_InvoicesPage> {
  Workspace get w => widget.w;
  InvoiceBook get book => w.invoices;
  bool get transfer => widget.transfer;
  String t(String en, String mn) => w.t(en, mn);
  String query = '', brand = '';
  bool negative = false;
  final search = TextEditingController();

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  void clear() {
    search.clear();
    setState(() {
      query = '';
      brand = '';
    });
  }

  Future<void> transferStock() async {
    final invoice = await openTransfer(context, w, initialBrand: brand);
    if (!mounted || invoice == null) return;
    clear();
    show(invoice);
  }

  String party(WarehouseInvoice i) => _InvoiceDisplay(context, w).party(i);
  String status(WarehouseInvoice i) => _InvoiceDisplay(context, w).status(i);
  void show(WarehouseInvoice i) => _InvoiceDisplay(context, w).show(i);

  Future<void> create() async {
    final invoice = await showDialog<WarehouseInvoice>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _ReceiptForm(w, initialBrand: brand),
    );
    if (invoice == null || !mounted) return;
    clear();
    show(invoice);
  }

  Widget invoice(WarehouseInvoice i, bool narrow) {
    final desc = [
      if (i.transfer) party(i),
      if (i.remote && i.lines.isEmpty)
        t('Open to load products', 'Нээж барааг харна уу')
      else
        t(
          i.lines.length == 1 ? '1 line' : '${i.lines.length} lines',
          '${i.lines.length} мөр',
        ),
    ].join('   ·   ');
    return InkWell(
      key: ValueKey('invoice-${i.id}'),
      onTap: () => show(i),
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: 15,
          horizontal: narrow ? 12 : 18,
        ),
        child: Row(
          children: [
            if (!narrow) ...[
              tileIcon(
                i.isNegativeStock
                    ? Icons.inventory_2_outlined
                    : i.transfer
                    ? Icons.swap_horiz_rounded
                    : Icons.receipt_long_outlined,
                i.isNegativeStock
                    ? amber
                    : i.transfer
                    ? indigo
                    : teal,
              ),
              gap(14),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label(
                    _invoiceNumber(w, i),
                    size: 15,
                    weight: FontWeight.w800,
                    lines: 2,
                  ),
                  gap(3),
                  label(_invoiceDate(w, i), size: 14, weight: FontWeight.w600),
                  if (i.lines.isNotEmpty) ...[
                    gap(4),
                    label(
                      [
                        i.lines.first.name,
                        i.lines.first.variant,
                        if (i.lines.first.lot.isNotEmpty)
                          'LOT ${i.lines.first.lot}',
                        if (i.lines.length > 1) '+${i.lines.length - 1}',
                      ].where((s) => s.isNotEmpty).join(' · '),
                      size: 13,
                      color: indigo,
                      lines: 2,
                    ),
                  ],
                  gap(4),
                  label(desc, size: 12, color: muted, lines: 2),
                  if (narrow) ...[
                    gap(7),
                    label(
                      i.isNegativeStock ? _invoiceUnits(w, i) : _invoiceCost(i),
                      weight: FontWeight.w700,
                    ),
                  ],
                ],
              ),
            ),
            if (!narrow) ...[
              gap(10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (!i.isNegativeStock) ...[
                    label(_invoiceCost(i), weight: FontWeight.w700),
                    gap(6),
                  ],
                  label(
                    _invoiceUnits(w, i),
                    size: 12,
                    color: muted,
                  ),
                ],
              ),
              gap(18),
            ],
            if (!narrow)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 135),
                child: badge(
                  i.partial ? t('Partial', 'Дутуу') : status(i),
                  i.partial || i.isNegativeStock
                      ? amber
                      : i.transfer
                      ? indigo
                      : teal,
                ),
              ),
            gap(10),
            const Icon(Icons.chevron_right_rounded, color: muted, size: 21),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final documents = transfer
        ? book.transfers(w.branch)
        : book.incoming(w.branch);
    final internalCount = transfer
        ? 0
        : documents.where((i) => i.isNegativeStock).length;
    final source = transfer
        ? documents
        : documents.where((i) => i.isNegativeStock == negative);
    final incomplete = book.listPartial || source.any((doc) => doc.partial);
    final rows = source
        .where(
          (doc) =>
              doc.matches(query) &&
              (brand.isEmpty ||
                  doc.lines.any((l) => sameBrand(l.brand, brand)) ||
                  (!doc.transfer && sameBrand(doc.supplier, brand))),
        )
        .toList();
    final brands = {
      for (final doc in source) ...[
        for (final l in doc.lines) l.brand,
        if (!doc.transfer &&
            doc.supplier != 'Opening stock' &&
            doc.lines.every((l) => l.brand.isEmpty))
          doc.supplier,
      ],
    };
    return LayoutBuilder(
      builder: (c, constraints) {
        final narrow = constraints.maxWidth < 640;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              runSpacing: 12,
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                label(
                  transfer
                      ? t('Transfers', 'Шилжүүлэг')
                      : t('Received invoices', 'Орлогын падаан'),
                  size: 27,
                  weight: FontWeight.w800,
                ),
                if (!negative && (!transfer || w.connected || !book.hasRemote))
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!transfer && widget.openIncoming != null)
                        OutlinedButton.icon(
                          key: const ValueKey('receipt-open-incoming'),
                          onPressed: widget.openIncoming,
                          icon: const Icon(
                            Icons.local_shipping_outlined,
                            size: 18,
                          ),
                          label: Text(
                            t('View incoming invoices', 'Ирэх падаан харах'),
                          ),
                        ),
                      primary(
                        transfer
                            ? t('New transfer', 'Шилжүүлэх')
                            : t('New receipt', 'Орлого нэмэх'),
                        Icons.add_rounded,
                        transfer ? transferStock : create,
                      ),
                    ],
                  ),
              ],
            ),
            gap(13),
            if (!transfer) ...[
              Wrap(
                spacing: 10,
                runSpacing: 6,
                children: [
                  for (final internal in [false, true])
                    ChoiceChip(
                      key: ValueKey(
                        internal ? 'receipts-negative' : 'receipts-normal',
                      ),
                      label: Text(
                        internal
                            ? '${t("Negative stock", "Сөрөг үлдэгдэл")} · $internalCount'
                            : '${t("Regular receipts", "Энгийн падаан")} · ${documents.length - internalCount}',
                      ),
                      selected: negative == internal,
                      onSelected: (selected) {
                        if (!selected) return;
                        negative = internal;
                        clear();
                      },
                    ),
                ],
              ),
              gap(10),
            ],
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                label(
                  transfer
                      ? 'Oyudent  /  Centech'
                      : negative
                      ? t(
                          'POS opens these lots at zero. Shipping can take their balance below zero.',
                          'POS эдгээр бүртгэлийг тэг үлдэгдэлтэй үүсгэдэг. Зарлага гаргахад үлдэгдэл сөрөг болж болно.',
                        )
                      : '${w.branchName}   /   ${t("Open an invoice to see its products", "Падаанаа нээж барааг харна уу")}',
                  color: muted,
                  lines: 2,
                ),
                if (w.session != null)
                  TextButton.icon(
                    key: const ValueKey('invoice-refresh'),
                    onPressed: w.invoicesBusy ? null : w.refreshInvoices,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: Text(t('Refresh invoices', 'Падаан шинэчлэх')),
                  ),
              ],
            ),
            if (w.invoicesBusy) const LinearProgressIndicator(),
            if (w.invoiceError.isNotEmpty)
              Text(w.invoiceError, style: txt(13, FontWeight.w500, red)),
            if (!transfer && w.awaitingReceiptNumbers.isNotEmpty)
              Text(
                t(
                  'Server accepted ${w.awaitingReceiptNumbers.join(", ")}. Waiting for receipt history to update. Refresh instead of posting again.',
                  'Сервер ${w.awaitingReceiptNumbers.join(", ")} орлогыг хүлээн авсан. Орлогын түүх шинэчлэгдэхийг хүлээж байна. Дахин бүртгэлгүй жагсаалтыг шинэчилнэ үү.',
                ),
                key: const ValueKey('receipt-awaiting-history'),
                style: txt(13, FontWeight.w600, amber),
              ),
            if (book.hasRemote) ...[
              label(
                incomplete
                    ? t(
                        'Live view · Some records could not be loaded',
                        'Онлайн · Зарим мэдээлэл дутуу',
                      )
                    : t('Synced invoices', 'Онлайн падаан'),
                color: incomplete ? amber : teal,
                lines: 2,
              ),
              gap(10),
            ],
            if (!transfer && !negative) ...[_ReaderControls(w), gap(14)],
            _searchWithBrand(
              TextField(
                key: const ValueKey('invoice-search'),
                controller: search,
                onChanged: (s) => setState(() {
                  query = s;
                }),
                decoration: InputDecoration(
                  prefixIcon: ProductScanButton(
                    w: w,
                    key: const ValueKey('invoice-scan'),
                    onCode: (v) {
                      search.text = v;
                      setState(() => query = v);
                    },
                  ),
                  hintText: t(
                    'Invoice number, brand, lot or REF',
                    'Падааны дугаар, брэнд, цуврал, REF',
                  ),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          onPressed: clear,
                          icon: const Icon(Icons.close_rounded, size: 17),
                        ),
                ),
              ),
              _BrandFilter(
                w,
                'invoice-brand',
                brand,
                brands,
                (v) => setState(() {
                  brand = v;
                }),
              ),
            ),
            gap(16),
            label(
              t(
                rows.length == 1 ? '1 invoice' : '${rows.length} invoices',
                '${rows.length} падаан',
              ),
              color: muted,
              size: 13,
              weight: FontWeight.w700,
            ),
            gap(9),
            WarehousePages(
              w: w,
              id: transfer ? 'transfers' : 'receipts',
              rows: rows,
              resetKey: (query, brand, negative),
              builder: (page) => Panel(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (rows.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Text(
                          t('No invoices found.', 'Падаан олдсонгүй.'),
                          textAlign: TextAlign.center,
                          style: txt(14, FontWeight.w500, muted),
                        ),
                      ),
                    for (final i in page) ...[
                      if (i != page.first)
                        const Divider(height: 1, color: line),
                      invoice(i, narrow),
                    ],
                  ],
                ),
                pad: 0,
              ),
            ),
          ],
        );
      },
    );
  }
}

String _invoiceNumber(Workspace w, WarehouseInvoice doc) =>
    doc.number.trim().isNotEmpty
    ? doc.number
    : w.t('Invoice number unavailable', 'Падааны дугаар байхгүй');

String _invoiceDate(Workspace w, WarehouseInvoice doc) =>
    doc.missingDate ? w.t('Date unavailable', 'Огноо байхгүй') : date(doc.time);

class _InvoiceDisplay {
  const _InvoiceDisplay(this.context, this.w);
  final BuildContext context;
  final Workspace w;
  String t(String en, String mn) => w.t(en, mn);
  String branch(Branch b) => b == Branch.oyudent ? 'Oyudent' : 'Centech';
  String party(WarehouseInvoice i) {
    if (i.isNegativeStock) {
      return t('Internal POS record', 'POS-ийн дотоод бүртгэл');
    }
    final brands = i.lines
        .map((line) => line.brand.trim())
        .where((b) => b.isNotEmpty)
        .toSet();
    if (!i.transfer && brands.isNotEmpty && i.supplier != 'Opening stock') {
      return brands.join(', ');
    }
    return i.transfer
        ? t(
            '${branch(i.from!)} to ${branch(i.to)}',
            '${branch(i.from!)}-с ${branch(i.to)} руу',
          )
        : i.supplier == 'Opening stock'
        ? t('Opening stock', 'Эхний үлдэгдэл')
        : i.supplier.isEmpty
        ? '—'
        : i.supplier;
  }

  String status(WarehouseInvoice i) => i.isNegativeStock
      ? t('Negative stock', 'Сөрөг үлдэгдэл')
      : switch (i.status) {
          'RETURNED' => t('Returned', 'Буцаагдсан'),
          'DELIVERED' => t('Delivered', 'Хүргэгдсэн'),
          'Received' => t('Received', 'Хүлээн авсан'),
          'Transferred' => t('Transferred', 'Шилжүүлсэн'),
          _ => i.status,
        };
  void show(WarehouseInvoice i) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _InvoiceDetails(w, i),
    );
  }
}

String _invoiceQuantity(WarehouseInvoice doc) {
  if (doc.isNegativeStock) {
    final balance = doc.stockBalance;
    return balance == null ? '—' : _invoiceMagnitude(balance);
  }
  if (doc.lines.isEmpty) return '—';
  return _invoiceMagnitude(doc.quantity);
}

String _invoiceUnits(Workspace w, WarehouseInvoice doc) {
  final value = _invoiceQuantity(doc);
  return doc.isNegativeStock
      ? w.t('Balance $value', 'Үлдэгдэл $value')
      : w.t('$value units', '$value ш');
}

String _invoiceMagnitude(num n) => n == n.truncate()
    ? nf.format(n)
    : NumberFormat('#,##0.########', 'en_US').format(n);

String _invoiceCost(WarehouseInvoice doc) {
  if (doc.priceUnavailable) return '— MNT';
  if (doc.transfer || doc.lines.isEmpty) return cash(doc.total);
  final total = doc.lines.fold<num>(
    0,
    (n, l) => n + (l.originalQuantity ?? l.quantity) * (l.unitCost ?? l.price),
  );
  return '${_invoiceMagnitude(total)} MNT';
}
