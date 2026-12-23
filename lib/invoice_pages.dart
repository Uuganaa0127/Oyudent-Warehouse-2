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
  final search = TextEditingController();
  int limit = 24;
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
      limit = 24;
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
    final brands = i.lines
        .map((l) => l.brand)
        .where((s) => s.isNotEmpty)
        .toSet()
        .join(', ');
    final desc = [
      if (!i.missingDate) date(i.time),
      if (brands.isNotEmpty && brands != party(i)) brands,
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
                i.transfer
                    ? Icons.swap_horiz_rounded
                    : Icons.receipt_long_outlined,
                i.transfer ? indigo : teal,
              ),
              gap(14),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label(
                    i.number.isEmpty ? '—' : i.number,
                    size: 15,
                    weight: FontWeight.w800,
                    lines: 2,
                  ),
                  gap(3),
                  label(party(i), lines: 2),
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
                      i.priceUnavailable ? '— MNT' : cash(i.total),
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
                  label(
                    i.priceUnavailable ? '— MNT' : cash(i.total),
                    weight: FontWeight.w700,
                  ),
                  gap(6),
                  label(
                    t('${i.quantity} units', '${i.quantity} ш'),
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
                  i.partial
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
    final source = transfer
        ? book.transfers(w.branch)
        : book.incoming(w.branch);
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
                      : t('Receipts', 'Орлого'),
                  size: 27,
                  weight: FontWeight.w800,
                ),
                if (!transfer || (!w.connected && !book.hasRemote))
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
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                label(
                  transfer
                      ? 'Oyudent  /  Centech'
                      : '${w.branchName}   /   ${t("Received invoices", "Орлогод авсан падаан")}',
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
            if (book.hasRemote) ...[
              label(
                book.partial
                    ? t(
                        'Live view · Some records could not be loaded',
                        'Онлайн · Зарим мэдээлэл дутуу',
                      )
                    : t('Synced invoices', 'Онлайн падаан'),
                color: book.partial ? amber : teal,
                lines: 2,
              ),
              gap(10),
            ],
            if (!transfer) ...[_ReaderControls(w), gap(14)],
            _searchWithBrand(
              TextField(
                key: const ValueKey('invoice-search'),
                controller: search,
                onChanged: (s) => setState(() {
                  query = s;
                  limit = 24;
                }),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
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
                  limit = 24;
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
            Panel(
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
                  for (final i in rows.take(limit)) ...[
                    if (i != rows.first) const Divider(height: 1, color: line),
                    invoice(i, narrow),
                  ],
                  if (rows.length > limit)
                    TextButton(
                      onPressed: () => setState(() => limit += 24),
                      child: Text(t('Show more', 'Цааш үзэх')),
                    ),
                ],
              ),
              pad: 0,
            ),
          ],
        );
      },
    );
  }
}

class _InvoiceDisplay {
  const _InvoiceDisplay(this.context, this.w);
  final BuildContext context;
  final Workspace w;
  String t(String en, String mn) => w.t(en, mn);
  String branch(Branch b) => b == Branch.oyudent ? 'Oyudent' : 'Centech';
  String party(WarehouseInvoice i) => i.transfer
      ? t(
          '${branch(i.from!)} to ${branch(i.to)}',
          '${branch(i.from!)}-с ${branch(i.to)} руу',
        )
      : i.supplier == 'Opening stock'
      ? t('Opening stock', 'Эхний үлдэгдэл')
      : i.supplier.isEmpty
      ? '—'
      : i.supplier;
  String status(WarehouseInvoice i) => switch (i.status) {
    'Received' => t('Received', 'Хүлээн авсан'),
    'Transferred' => t('Transferred', 'Шилжүүлсэн'),
    _ => i.status,
  };
  String lineInfo(InvoiceLine l) => [
    if (l.brand.isNotEmpty) l.brand,
    if (l.ref.isNotEmpty) 'REF ${l.ref}',
    if (l.lot.isNotEmpty) 'LOT ${l.lot}',
    if (l.expiry != null) date(l.expiry),
    if (l.sourceShelf.isNotEmpty) '${t("From", "Эхлэл")} ${l.sourceShelf}',
    if (l.shelf.isNotEmpty) '${t("Shelf", "Тавиур")} ${l.shelf}',
  ].join('  ·  ');
  void show(WarehouseInvoice i) {
    showDialog<void>(
      context: context,
      builder: (c) => _Sheet(
        title: i.number.isEmpty ? '—' : i.number,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            label(party(i), size: 18, weight: FontWeight.w700, lines: 2),
            gap(6),
            label(
              [
                if (!i.missingDate) date(i.time),
                status(i),
                if (!i.transfer) branch(i.to),
              ].join('  ·  '),
              color: muted,
              lines: 2,
            ),
            if (i.note.isNotEmpty) ...[
              gap(8),
              Text(i.note, style: txt(13, FontWeight.w400, muted)),
            ],
            if (i.partial || i.lines.isEmpty) ...[
              gap(8),
              Text(
                t(
                  'Some invoice details are unavailable.',
                  'Падааны зарим мэдээлэл дутуу байна.',
                ),
                style: txt(13, FontWeight.w500, amber),
              ),
            ],
            gap(10),
            for (final l in i.lines) ...[
              const Divider(height: 22, color: line),
              label(l.name, weight: FontWeight.w700, lines: 3),
              gap(5),
              Text(
                l.variant.isEmpty
                    ? t('Variant unavailable', 'Хувилбар тодорхойгүй')
                    : l.variant,
                style: txt(14, FontWeight.w600, indigo),
              ),
              if (lineInfo(l).isNotEmpty) ...[
                gap(5),
                Text(lineInfo(l), style: txt(12, FontWeight.w500, muted)),
              ],
              gap(9),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                runSpacing: 6,
                children: [
                  label(
                    '${l.quantity} ${catalogTitle("unit", l.unit, w.mn)}  ×  ${l.priceUnavailable ? "— MNT" : cash(l.price)}',
                    size: 13,
                  ),
                  label(
                    l.priceUnavailable ? '— MNT' : cash(l.total),
                    weight: FontWeight.w700,
                  ),
                ],
              ),
              if (!i.remote && l.itemId.isNotEmpty)
                Builder(
                  builder: (c) {
                    final row = w.book.items
                        .where((it) => it.id == l.itemId)
                        .firstOrNull;
                    if (row == null) return const SizedBox.shrink();
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () =>
                            showBarcodeLabel(c, w, row.spec, item: row),
                        icon: const Icon(Icons.print_outlined, size: 17),
                        label: Text(
                          row.ref != l.ref ||
                                  (l.barcode.isNotEmpty &&
                                      l.barcode != row.spec.barcode)
                              ? t(
                                  'Print current label',
                                  'Одоогийн шошгыг хэвлэх',
                                )
                              : t('Print label', 'Шошго хэвлэх'),
                        ),
                      ),
                    );
                  },
                ),
            ],
            const Divider(height: 34, color: line),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [
                label(
                  t('${i.quantity} units', '${i.quantity} ширхэг'),
                  color: muted,
                ),
                label(
                  i.priceUnavailable ? '— MNT' : cash(i.total),
                  size: 18,
                  weight: FontWeight.w800,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
