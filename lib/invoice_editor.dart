part of 'main.dart';

class _InvoiceDetails extends StatefulWidget {
  const _InvoiceDetails(this.w, this.invoice);
  final Workspace w;
  final WarehouseInvoice invoice;
  @override
  State<_InvoiceDetails> createState() => _InvoiceDetailsState();
}

class _InvoiceDetailsState extends State<_InvoiceDetails> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  late WarehouseInvoice doc = widget.invoice;
  late final InvoiceBook book = w.invoices;
  late final site = w.branchIds[w.branch];
  late final branch = w.branch;
  late final session = w.session;
  final scroll = ScrollController();
  final search = TextEditingController();
  bool loading = false, failed = false, editing = false, busy = false;
  bool blocked = false;
  String query = '', error = '';
  Map<String, String> original = {}, changes = {};
  String version = '';

  String get draftKey => 'receipt-edit:${branch.name}:${doc.id}';
  bool get sameScope =>
      w.session == session &&
      w.branch == branch &&
      w.branchIds[branch] == site &&
      identical(w.invoices, book);
  bool get needsDetails =>
      doc.remote &&
      doc.showIncoming &&
      doc.remoteId.isNotEmpty &&
      doc.to == branch &&
      site != null &&
      w.api != null;
  bool get canEdit =>
      !loading &&
      !failed &&
      !blocked &&
      !doc.transfer &&
      doc.lines.isNotEmpty &&
      sameScope &&
      (doc.remote
          ? doc.canEditReceipt && doc.branchId == site
          : !w.connected && !book.hasRemote && !doc.partial);

  @override
  void initState() {
    super.initState();
    // Resolve even apparently complete summary lines. They may contain today's
    // balance instead of the original quantity or omit other lots.
    if (needsDetails) {
      loading = true;
      unawaited(load());
    }
  }

  @override
  void dispose() {
    search.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load() async {
    try {
      final result = await book.loadReceiptDetails(
        doc,
        api: w.api!,
        branchId: site!,
        catalog: w.book,
      );
      if (!mounted || !sameScope) return;
      setState(() {
        doc = result;
        failed = false;
        loading = false;
      });
      w.changedView();
    } on InvoiceSignInExpired {
      if (sameScope) w.signOut();
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted && sameScope) {
        setState(() {
          failed = true;
          loading = false;
        });
      }
    } finally {
      if (mounted && loading && !sameScope) {
        setState(() {
          loading = false;
          failed = true;
        });
      }
    }
  }

  void startEdit() {
    if (!canEdit) return;
    version = receiptVersion(doc);
    original = ReceiptRevision.fields(doc);
    final saved = w.drafts[draftKey];
    final restore =
        saved is Map && saved['version'] == version && saved['fields'] is Map;
    setState(() {
      changes = restore ? Map<String, String>.from(saved['fields']) : {};
      error = restore
          ? t('Unfinished edits restored.', 'Дутуу засварыг сэргээв.')
          : saved != null
          ? t(
              'The invoice changed. Showing current values.',
              'Падаан өөрчлөгдсөн тул шинэ утгыг харуулж байна.',
            )
          : '';
      query = '';
      search.clear();
      editing = true;
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void update(String key, String value) {
    if (!sameScope || busy) return;
    if (value == original[key]) {
      changes.remove(key);
    } else {
      changes[key] = value;
    }
    w.saveDraft(
      draftKey,
      changes.isEmpty ? null : {'version': version, 'fields': Map.of(changes)},
    );
    if (error.isNotEmpty) setState(() => error = '');
  }

  Future<bool> confirm() async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(t('Update this invoice?', 'Падаан засах уу?')),
          content: Text(
            t(
              'Save changes to ${doc.number} in ${w.branchName}? This can change the recorded stock for the existing receipt.',
              '${w.branchName} салбарын ${doc.number} падааны засварыг хадгалах уу? Орлогод авсан барааны үлдэгдэл өөрчлөгдөж болно.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(t('Cancel', 'Болих')),
            ),
            FilledButton(
              key: const ValueKey('confirm-edit-receipt'),
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(t('Update invoice', 'Шинэчлэх')),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> save() async {
    if (busy || blocked || !editing) return;
    if (!canEdit) {
      setState(
        () => error = t(
          'Close and reopen this invoice to refresh it.',
          'Падааныг хааж дахин нээнэ үү.',
        ),
      );
      return;
    }
    if (changes.isEmpty) {
      setState(
        () => error = t('No changes to save.', 'Өөрчлөлт оруулаагүй байна.'),
      );
      return;
    }
    setState(() {
      busy = true;
      error = '';
    });
    bool submitted = false, saved = false;
    try {
      final revision = ReceiptRevision.parse(doc, {...original, ...changes});
      if (doc.remote) {
        final payload = revision.payload(doc, site!);
        if (!await confirm() || !mounted || !sameScope) return;
        await _savingOnline(context, w, (source) async {
          if (source.scope != site || !sameScope) throw _refreshNeeded;
          final latest = await book.loadReceiptDetails(
            doc,
            api: source.api,
            branchId: source.scope,
            catalog: w.book,
          );
          if (!mounted || !sameScope || source != w.remote) {
            throw _refreshNeeded;
          }
          doc = latest;
          w.changedView();
          if (!latest.canEditReceipt || receiptVersion(latest) != version) {
            blocked = true;
            throw const ReceiptEditError(
              'This invoice changed. Reopen it before editing.',
              'Падаан өөрчлөгдсөн байна. Хааж дахин нээнэ үү.',
            );
          }
          submitted = true;
          final response = await source.api.saveReceipt(site!, payload);
          final data = response['data'];
          final id = data is Map
              ? data['in_invoice_id'] ?? data['id'] ?? response['id']
              : data is String && data.trim().isNotEmpty
              ? data
              : response['id'];
          if (id != null && id.toString() != doc.remoteId) {
            throw const WarehouseApiException(
              'Invoice ID changed. Check the server before continuing.',
              'Падааны дугаар зөрөв. Серверийн мэдээллийг шалгана уу.',
              uncertain: true,
            );
          }
          saved = true;
        });
        if (!sameScope) return;
        w.saveDraft(draftKey, null);
        await w.refreshOnline();
      } else {
        final result = editLocalReceipt(
          stock: w.book,
          invoices: book,
          invoice: doc,
          number: revision.number,
          time: revision.time,
          lines: [
            for (final row in revision.lines)
              (
                quantity: row.quantity.toInt(),
                price: row.cost.toInt(),
                lot: row.lot,
                expiry: row.expiry,
              ),
          ],
        );
        w.saveDraft(draftKey, null);
        w.book = result.stock;
        w.invoices = result.invoices;
        w.commit();
        saved = true;
      }
      if (!mounted) return;
      final message = w.onlineError.isEmpty
          ? t(
              'Invoice ${revision.number} updated',
              '${revision.number} падаан шинэчлэгдлээ',
            )
          : t(
              'Invoice saved. Refresh the branch to load its current stock.',
              'Падаан хадгалагдлаа. Салбарын үлдэгдлийг шинэчилнэ үү.',
            );
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
      Navigator.pop(context);
    } on InvoiceSignInExpired {
      if (sameScope) w.signOut();
      if (mounted) Navigator.pop(context);
    } on ReceiptEditError catch (e) {
      error = t(e.en, e.mn);
    } on ArgumentError catch (e) {
      error = t(
        e.message.toString(),
        e.message == InvoiceBook.duplicateReceipt
            ? 'Падааны дугаар давхардсан байна.'
            : 'Мөрийн тоо хэмжээ, цуврал болон дараагийн хөдөлгөөнийг шалгана уу.',
      );
    } catch (e) {
      blocked =
          saved || (submitted && (e is! WarehouseApiException || e.uncertain));
      error = e is WarehouseApiException
          ? e.message(w.mn)
          : submitted
          ? _submissionError(w, e)
          : t(
              'Could not verify the invoice. No changes sent.',
              'Падааныг шалгаж чадсангүй. Өөрчлөлт илгээгээгүй.',
            );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget field(String key, String name, {bool amount = false}) {
    return TextFormField(
      key: ValueKey('edit-receipt-$key'),
      initialValue: changes[key] ?? original[key] ?? '',
      enabled: !busy && !blocked,
      keyboardType: amount
          ? TextInputType.numberWithOptions(decimal: doc.remote)
          : TextInputType.text,
      onChanged: (value) => update(key, value),
      decoration: InputDecoration(
        labelText: name,
        isDense: true,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintText: key == 'date' || key.startsWith('expiry-')
            ? 'YYYY-MM-DD'
            : null,
      ),
    );
  }

  Widget grid(List<Widget> fields) => LayoutBuilder(
    builder: (_, box) {
      final cols = box.maxWidth < 330
          ? 1
          : box.maxWidth >= 625 && fields.length == 6
          ? 3
          : 2;
      return Wrap(
        spacing: 12,
        runSpacing: 16,
        children: [
          for (final f in fields)
            SizedBox(width: (box.maxWidth - 12 * (cols - 1)) / cols, child: f),
        ],
      );
    },
  );

  Widget rowCard(InvoiceLine row, int i) {
    final qty = row.originalQuantity ?? row.quantity;
    final price = row.unitCost ?? row.price;
    final item = row.itemId.isEmpty || doc.remote
        ? null
        : w.book.items.where((it) => it.id == row.itemId).firstOrNull;
    final meta = [
      if (row.brand.isNotEmpty) row.brand,
      if (row.ref.isNotEmpty) 'REF ${row.ref}',
      if (row.barcode.isNotEmpty && row.barcode != row.ref) row.barcode,
      if (row.warehouseId.isNotEmpty)
        w.remote?.warehouseLabel(row.warehouseId) ?? row.warehouseId,
      if (row.sourceShelf.isNotEmpty)
        '${t("From", "Эхлэл")} ${row.sourceShelf}',
      if (row.shelf.isNotEmpty) '${t("Shelf", "Тавиур")} ${row.shelf}',
      if (!editing && row.lot.isNotEmpty) 'LOT ${row.lot}',
      if (!editing && row.expiry != null)
        '${t("Expiry", "Дуусах")} ${date(row.expiry)}',
    ];
    return Container(
      key: ValueKey('invoice-line-$i'),
      padding: const EdgeInsets.symmetric(vertical: 15),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                constraints: const BoxConstraints(minWidth: 27),
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
                decoration: BoxDecoration(color: soft, borderRadius: radius(7)),
                child: Text(
                  '${i + 1}',
                  textAlign: TextAlign.center,
                  style: txt(12, FontWeight.w700, indigo),
                ),
              ),
              gap(10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      row.name.isNotEmpty
                          ? row.name
                          : t(
                              'Product ${row.productId}',
                              'Бараа ${row.productId}',
                            ),
                      style: txt(15, FontWeight.w700, ink),
                    ),
                    gap(4),
                    Text(
                      row.variant.isNotEmpty
                          ? row.variant
                          : row.variantId.isNotEmpty
                          ? t(
                              'Variant ${row.variantId}',
                              'Хувилбар ${row.variantId}',
                            )
                          : t('Variant unavailable', 'Хувилбар тодорхойгүй'),
                      style: txt(14, FontWeight.w600, indigo),
                    ),
                    if (meta.isNotEmpty) ...[
                      gap(5),
                      Text(
                        meta.join('  ·  '),
                        style: txt(12, FontWeight.w500, muted),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (editing) ...[
            gap(18),
            grid([
              field(
                'quantity-$i',
                t('Received quantity', 'Орлогын тоо'),
                amount: true,
              ),
              field(
                'cost-$i',
                t('Unit cost · MNT', 'Өртөг · MNT'),
                amount: true,
              ),
              field('lot-$i', t('Lot number', 'Цуврал')),
              field('expiry-$i', t('Expiry date', 'Дуусах огноо')),
              if (doc.remote) ...[
                field(
                  'net-$i',
                  t('Sale excl. VAT · MNT', 'НӨАТ-гүй үнэ · MNT'),
                  amount: true,
                ),
                field(
                  'gross-$i',
                  t('Sale incl. VAT · MNT', 'НӨАТ-тай үнэ · MNT'),
                  amount: true,
                ),
              ],
            ]),
          ] else ...[
            gap(10),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              runSpacing: 4,
              children: [
                Text(
                  '${_invoiceMagnitude(qty)} ${catalogTitle("unit", row.unit, w.mn)}  ×  ${row.priceUnavailable ? "—" : _invoiceMagnitude(price)} MNT',
                  style: txt(13, FontWeight.w500, ink),
                ),
                Text(
                  row.priceUnavailable
                      ? '— MNT'
                      : '${_invoiceMagnitude(row.unitCost == null ? row.total : price * qty)} MNT',
                  style: txt(14, FontWeight.w800, ink),
                ),
              ],
            ),
            if (item != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () =>
                      showBarcodeLabel(context, w, item.spec, item: item),
                  icon: const Icon(Icons.print_outlined, size: 17),
                  label: Text(
                    item.ref != row.ref ||
                            (row.barcode.isNotEmpty &&
                                item.spec.barcode != row.barcode)
                        ? t('Print current label', 'Одоогийн шошгыг хэвлэх')
                        : t('Print label', 'Шошго хэвлэх'),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget summary() {
    final display = _InvoiceDisplay(context, w);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        gap(15),
        label(display.party(doc), size: 16, weight: FontWeight.w700, lines: 3),
        gap(4),
        label(
          [
            if (!doc.missingDate) date(doc.time),
            display.status(doc),
            if (!doc.transfer) display.branch(doc.to),
          ].where((s) => s.isNotEmpty).join('  ·  '),
          color: muted,
          lines: 2,
        ),
        if (doc.note.isNotEmpty) ...[
          gap(8),
          Text(doc.note, style: txt(13, FontWeight.w400, muted)),
        ],
        if (editing) ...[
          if (doc.remote &&
              doc.lines.any(
                (l) => l.netUnitPrice == null || l.grossUnitPrice == null,
              )) ...[
            gap(10),
            Text(
              t(
                'Enter missing sale prices before saving. Check both VAT amounts.',
                'Дутуу зарах үнийг оруулж, НӨАТ-тай болон НӨАТ-гүй үнийг шалгана уу.',
              ),
              style: txt(13, FontWeight.w500, amber),
            ),
          ],
          gap(18),
          grid([
            field('number', t('Invoice number', 'Падааны дугаар')),
            field('date', t('Invoice date', 'Падааны огноо')),
          ]),
        ],
        gap(13),
        if (loading) ...[
          const LinearProgressIndicator(),
          gap(8),
          label(
            t('Loading invoice products…', 'Падааны барааг татаж байна…'),
            color: muted,
          ),
        ] else if (failed) ...[
          Text(
            t(
              'Could not load the complete invoice. Only previously loaded lines are shown.',
              'Бүх мөрийг татаж чадсангүй. Өмнө татсан мөрүүдийг харуулж байна.',
            ),
            style: txt(13, FontWeight.w500, amber),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('retry-invoice-details'),
              onPressed: sameScope
                  ? () {
                      setState(() => loading = true);
                      unawaited(load());
                    }
                  : null,
              icon: const Icon(Icons.refresh_rounded),
              label: Text(t('Retry', 'Дахин оролдох')),
            ),
          ),
        ] else if (doc.partial ||
            doc.lines.isEmpty ||
            doc.remote && !doc.transfer && !canEdit && !editing)
          Text(
            t(
              'Some original receipt details are unavailable. This invoice is read-only.',
              'Анхны мэдээлэл дутуу тул энэ падааныг зөвхөн харах боломжтой.',
            ),
            style: txt(13, FontWeight.w500, amber),
          ),
        if (doc.lines.isNotEmpty) ...[
          gap(8),
          label(
            t(
              'Products · ${doc.lines.length} lines',
              'Бараа · ${doc.lines.length} мөр',
            ),
            size: 13,
            color: muted,
            weight: FontWeight.w700,
          ),
          if (doc.lines.length > 1 && !editing) ...[
            gap(10),
            TextField(
              key: const ValueKey('search-invoice-products'),
              controller: search,
              onChanged: (s) => setState(() => query = s.trim().toLowerCase()),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search_rounded),
                hintText: t(
                  'Product, variant, REF or lot',
                  'Бараа, хувилбар, REF, цуврал',
                ),
                isDense: true,
              ),
            ),
          ],
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final compact = size.width < 560;
    final pad = compact ? 14.0 : 22.0;
    final visible = [
      for (final pair in doc.lines.indexed)
        if (query.isEmpty || pair.$2.search.toLowerCase().contains(query)) pair,
    ];
    return PopScope(
      canPop: !busy,
      child: Dialog(
        insetPadding: EdgeInsets.all(compact ? 8 : 26),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 780, maxHeight: 810),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 8, 6, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: label(
                        editing
                            ? t('Edit invoice', 'Падаан засах')
                            : doc.number.isEmpty
                            ? '—'
                            : doc.number,
                        size: 19,
                        weight: FontWeight.w800,
                        lines: 2,
                      ),
                    ),
                    if (!editing && canEdit)
                      TextButton.icon(
                        key: const ValueKey('edit-receipt'),
                        onPressed: startEdit,
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        label: Text(
                          compact
                              ? t('Edit', 'Засах')
                              : t('Edit invoice', 'Падаан засах'),
                        ),
                      ),
                    IconButton(
                      tooltip: MaterialLocalizations.of(context)
                          .closeButtonTooltip,
                      onPressed: busy ? null : () => Navigator.pop(context),
                      icon: const Icon(Icons.close_rounded, color: muted),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1, color: line),
              Expanded(
                child: ListView.builder(
                  controller: scroll,
                  padding: EdgeInsets.symmetric(horizontal: pad),
                  itemCount:
                      1 +
                      visible.length +
                      (query.isNotEmpty && visible.isEmpty ? 1 : 0),
                  itemBuilder: (c, index) {
                    if (index == 0) return summary();
                    if (visible.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.all(18),
                        child: Text(
                          t('No matching products.', 'Тохирох бараа алга.'),
                        ),
                      );
                    }
                    final (i, row) = visible[index - 1];
                    return rowCard(row, i);
                  },
                ),
              ),
              if (error.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 8, pad, 0),
                  child: Text(
                    error,
                    style: txt(13, FontWeight.w600, red),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              if (editing || doc.lines.isNotEmpty)
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 10, pad, 12),
                  child: editing
                      ? Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            TextButton(
                              key: const ValueKey('discard-receipt-edits'),
                              onPressed: busy
                                  ? null
                                  : () {
                                      if (sameScope) {
                                        w.saveDraft(draftKey, null);
                                      }
                                      if (blocked) {
                                        Navigator.pop(context);
                                        return;
                                      }
                                      setState(() {
                                        editing = false;
                                        error = '';
                                        changes.clear();
                                      });
                                    },
                              child: Text(t('Discard edits', 'Болих')),
                            ),
                            FilledButton(
                              key: const ValueKey('save-edited-receipt'),
                              onPressed: busy || blocked ? null : save,
                              child: Text(t('Save changes', 'Хадгалах')),
                            ),
                          ],
                        )
                      : Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          spacing: 12,
                          runSpacing: 5,
                          children: [
                            label(
                              t(
                                '${_invoiceQuantity(doc)} units',
                                '${_invoiceQuantity(doc)} ширхэг',
                              ),
                              color: muted,
                            ),
                            label(
                              _invoiceCost(doc),
                              size: 17,
                              weight: FontWeight.w800,
                            ),
                          ],
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
