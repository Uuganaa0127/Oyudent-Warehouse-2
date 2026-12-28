part of 'main.dart';

/// Expected deliveries are stored independently of posted invoice history.
/// An entry holds the same stable variant IDs used by receipt drafts.
extension _Deliveries on Workspace {
  String? receiptProblem(String number, String manufacturer, {Map? editing}) {
    String key(String s) =>
        s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    if (key(number).isEmpty || key(manufacturer).isEmpty) {
      return t(
        'Enter the invoice number and choose a brand.',
        'Падааны дугаар оруулж, брэнд сонгоно уу.',
      );
    }
    if (incomingPending.any(
      (r) =>
          r != editing &&
          key(r['number']) == key(number) &&
          sameBrand(r['supplier'], manufacturer),
    )) {
      return t(
        'This invoice is already in Incoming invoices. Open it there to receive the delivery.',
        'Энэ падаан ирэх падаанд бүртгэлтэй байна. Тэндээс нээж орлого авна уу.',
      );
    }
    if (invoices.hasReceipt(branch, number, manufacturer) ||
        (connected &&
            invoices
                .incoming(branch)
                .any(
                  (i) =>
                      key(i.number) == key(number) &&
                      (sameBrand(i.supplier, manufacturer) ||
                          i.lines.any(
                            (line) => sameBrand(line.brand, manufacturer),
                          )),
                ))) {
      return t(
        'This invoice has already been received.',
        'Энэ падааныг орлогод бүртгэсэн байна.',
      );
    }
    return null;
  }

  Variant? expectedVariant(Map r) =>
      book.variants.where((v) => v.id == r['variant']).firstOrNull;
}

Future<void> _openArrival(
  BuildContext context,
  Workspace w, [
  Map<String, dynamic>? entry,
  String initialBrand = '',
]) async {
  if (!w.connected && w.invoices.hasRemote) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          w.t(
            'Return to local mode in Receipts first.',
            'Орлого цэснээс дотоод горимд буцна уу.',
          ),
        ),
      ),
    );
    return;
  }
  final invoice = await showDialog<WarehouseInvoice>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ReceiptForm(
      w,
      incoming: true,
      pending: entry,
      initialBrand: initialBrand,
    ),
  );
  if (context.mounted && invoice != null) {
    _InvoiceDisplay(context, w).show(invoice);
  }
}

class _IncomingPage extends StatefulWidget {
  const _IncomingPage(this.w, {super.key});
  final Workspace w;
  @override
  State<_IncomingPage> createState() => _IncomingPageState();
}

class _IncomingPageState extends State<_IncomingPage> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  String search = '', brand = '';
  final input = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(w.syncInbox());
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> remove(Map<String, dynamic> invoice) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t('Cancel incoming invoice?', 'Ирэх падааныг цуцлах уу?')),
        content: Text(
          t(
            'Remove ${invoice['number']} and its unfinished edits? Stock will stay the same.',
            '${invoice['number']} падаан болон нооргийг хасах уу? Үлдэгдэл өөрчлөгдөхгүй.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(t('Keep', 'Хэвээр үлдээх')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(t('Remove', 'Хасах')),
          ),
        ],
      ),
    );
    if (ok == true && mounted && w.arrivals.contains(invoice)) {
      w.closeArrival(invoice, 'cancelled');
      w.saveDraft('incoming:${w.branch.name}:${invoice['id']}', null);
      w.commit();
      unawaited(w.syncInbox());
    }
  }

  bool matchesInvoice(Map invoice) {
    if (search.isEmpty) return true;
    final values = [invoice['number'], invoice['supplier']];
    for (final r in invoice['rows']) {
      final v = w.expectedVariant(r);
      values.addAll([
        r['lot'],
        r['ref'],
        v?.ref,
        v?.label,
        v?.barcode,
        v?.product.name,
        v?.product.mongolianName,
        v?.product.manufacturer,
      ]);
    }
    return values.whereType<String>().any(
      (s) => s.toLowerCase().contains(search),
    );
  }

  Widget document(Map<String, dynamic> invoice) {
    final rows = invoice['rows'] as List;
    final dirty = w.drafts.containsKey(
      'incoming:${w.branch.name}:${invoice['id']}',
    );
    return Panel(
      key: ValueKey('incoming-${invoice['id']}'),
      pad: 16,
      onTap: () => _openArrival(context, w, invoice),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              tileIcon(Icons.local_shipping_outlined, indigo, size: 42),
              gap(12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label(invoice['number'], weight: FontWeight.w800, size: 16),
                    label(
                      '${invoice['supplier']}  ·  ${invoice['invoiceDate'] ?? date(DateTime.tryParse(invoice['updated']))}',
                      size: 13,
                      color: muted,
                      lines: 2,
                    ),
                  ],
                ),
              ),
              if (w.connected || !w.invoices.hasRemote)
                IconButton(
                  tooltip: t('Cancel incoming invoice', 'Ирэх падаан цуцлах'),
                  onPressed: () => remove(invoice),
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    color: muted,
                    size: 20,
                  ),
                ),
            ],
          ),
          const Divider(height: 24),
          WarehousePages(
            w: w,
            id: 'incoming-lines-${invoice['id']}',
            rows: rows,
            resetKey: invoice['id'],
            builder: (page) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final r in page) linePreview(r)],
            ),
          ),
          gap(8),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              badge(
                dirty
                    ? t('Unfinished edits', 'Ноорогтой')
                    : t('Awaiting delivery', 'Хүлээгдэж буй'),
                amber,
              ),
              if (w.connected && w.inboxShared)
                switch (invoice['issue']) {
                  'duplicate' => badge(
                    t(
                      'Not shared: already registered',
                      'Илгээгдээгүй · Давхардсан падаан',
                    ),
                    red,
                  ),
                  'stale' => badge(
                    t('Changed on another device', 'Өөр төхөөрөмж дээр зассан'),
                    red,
                  ),
                  _
                      when invoice['version'] == null ||
                          invoice['changed'] == true =>
                    badge(t('Not sent yet', 'Илгээгдээгүй'), amber),
                  _ => const SizedBox.shrink(),
                },
              if (w.connected || !w.invoices.hasRemote)
                OutlinedButton.icon(
                  key: ValueKey('open-${invoice['number']}'),
                  onPressed: () => _openArrival(context, w, invoice),
                  icon: const Icon(Icons.edit_note_outlined, size: 19),
                  label: Text(t('Edit & receive', 'Засах, орлого авах')),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget linePreview(Map r) {
    final v = w.expectedVariant(r);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label(
                  v?.product.name ?? r['description'],
                  weight: FontWeight.w600,
                  lines: 2,
                ),
                label(
                  [
                        v?.label,
                        v?.ref,
                        if ((r['lot'] ?? '').isNotEmpty) 'LOT ${r['lot']}',
                        r['shelf'],
                      ]
                      .whereType<String>()
                      .where((s) => s.isNotEmpty)
                      .join('  ·  '),
                  size: 12,
                  color: muted,
                  lines: 2,
                ),
              ],
            ),
          ),
          gap(8),
          label(
            '× ${nf.format(int.parse(r['qty']))}',
            size: 15,
            weight: FontWeight.w700,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final waiting = w.incomingPending;
    Iterable<String> brands(Map r) sync* {
      if (r['mixed'] != true) yield r['supplier'];
      for (final row in r['rows']) {
        yield w.expectedVariant(row)?.product.manufacturer ?? '';
      }
    }

    final shown = waiting
        .where(
          (r) =>
              matchesInvoice(r) &&
              (brand.isEmpty || brands(r).any((b) => sameBrand(b, brand))),
        )
        .toList();
    final continuing = w.drafts.containsKey('incoming:${w.branch.name}:new');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                label(
                  t('Awaiting delivery', 'Хүлээгдэж буй'),
                  size: 19,
                  weight: FontWeight.w700,
                ),
                badge('${waiting.length}', indigo),
              ],
            ),
            if (w.connected || !w.invoices.hasRemote)
              FilledButton.icon(
                key: const ValueKey('new-incoming'),
                onPressed: () => _openArrival(context, w, null, brand),
                icon: Icon(
                  continuing ? Icons.edit_outlined : Icons.add,
                  size: 19,
                ),
                label: Text(
                  continuing
                      ? t('Resume incoming invoice', 'Ноорог үргэлжлүүлэх')
                      : t('New incoming invoice', 'Ирэх падаан нэмэх'),
                ),
              ),
          ],
        ),
        gap(10),
        Text(
          w.connected && w.inboxShared
              ? t(
                  'Saved invoices sync across ${w.branchName} devices. Confirm a delivery to update stock.',
                  'Хадгалсан падаан ${w.branchName} салбарын төхөөрөмжүүдэд харагдана. Барааг хүлээн авч баталгаажуулахад үлдэгдэл нэмэгдэнэ.',
                )
              : w.connected
              ? t(
                  'Incoming invoices are saved on this device. Confirm a delivery to send it to ${w.branchName} and update stock.',
                  'Ирэх падаан энэ төхөөрөмжид хадгалагдана. Бараа ирэхэд баталгаажуулж ${w.branchName} салбарын үлдэгдэлд нэмнэ.',
                )
              : w.invoices.hasRemote
              ? t(
                  'These are local invoices. Return to local mode in Receipts to edit them.',
                  'Эдгээр нь дотоод падаан. Орлого цэснээс дотоод горимд буцаж засна уу.',
                )
              : t(
                  'Only confirmed deliveries enter inventory. Open an invoice when it arrives to review the quantities, lots and shelves.',
                  'Падааныг батлах үед үлдэгдэл нэмэгдэнэ. Бараа ирэхэд падааныг нээж тоо, цуврал, тавиурыг шалгана уу.',
                ),
          style: txt(13, FontWeight.w400, muted),
        ),
        gap(18),
        _searchWithBrand(
          TextField(
            key: const ValueKey('pending-search'),
            controller: input,
            onChanged: (value) =>
                setState(() => search = value.trim().toLowerCase()),
            decoration: InputDecoration(
              hintText: t(
                'Invoice, brand, REF or lot',
                'Падаан, брэнд, REF, цуврал',
              ),
              prefixIcon: ProductScanButton(
                w: w,
                key: const ValueKey('pending-scan'),
                onCode: (v) {
                  input.text = v;
                  setState(() => search = v.trim().toLowerCase());
                },
              ),
              suffixIcon: search.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        input.clear();
                        setState(() => search = '');
                      },
                      icon: const Icon(Icons.clear),
                    ),
            ),
          ),
          _BrandFilter(
            w,
            'incoming-brand',
            brand,
            waiting.expand(brands),
            (v) => setState(() => brand = v),
          ),
        ),
        gap(16),
        if (shown.isEmpty)
          Panel(
            Column(
              children: [
                gap(12),
                tileIcon(Icons.local_shipping_outlined, indigo, size: 50),
                gap(14),
                Text(
                  waiting.isEmpty
                      ? t('No deliveries pending', 'Хүлээгдэж буй падаан алга')
                      : t('No matching invoices', 'Тохирох падаан алга'),
                  style: txt(16, FontWeight.w700),
                  textAlign: TextAlign.center,
                ),
                gap(8),
                Text(
                  waiting.isEmpty
                      ? t(
                          'Create an incoming invoice or save one from Receipts.',
                          'Ирэх падаан үүсгэх эсвэл Орлого цэснээс хадгална уу.',
                        )
                      : t(
                          'Try another invoice number or lot.',
                          'Өөр дугаар эсвэл цувралаар хайна уу.',
                        ),
                  textAlign: TextAlign.center,
                  style: txt(13, FontWeight.w400, muted),
                ),
                gap(12),
              ],
            ),
          ),
        WarehousePages(
          w: w,
          id: 'incoming',
          rows: shown,
          resetKey: (search, brand),
          builder: (page) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final invoice in page) ...[document(invoice), gap(12)],
            ],
          ),
        ),
      ],
    );
  }
}
