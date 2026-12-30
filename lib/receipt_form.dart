part of 'main.dart';

class _ReceiptForm extends StatefulWidget {
  const _ReceiptForm(
    this.w, {
    this.variant,
    this.incoming = false,
    this.pending,
    this.initialBrand = '',
  });
  final String initialBrand;
  final bool incoming;
  final Map<String, dynamic>? pending;
  final Variant? variant;
  final Workspace w;
  @override
  State<_ReceiptForm> createState() => _ReceiptFormState();
}

class _ReceiptFormState extends State<_ReceiptForm> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  ReceiptDraft draft = ReceiptDraft()..rows.add(ReceiptRow());
  final number = TextEditingController();
  final today = receiptDay(DateTime.now());
  late String invoiceDay = today;
  final area = ScrollController();
  String brand = '';
  String reviewVendor = '';
  SupplierLayout? reviewLayout;
  PurchaseHistory? _references;
  (InvoiceBook, StockBook, String, String)? _purchaseKey;
  PurchaseHistory get references {
    final key = (w.invoices, w.book, invoiceDay, scope);
    if (_purchaseKey != key) {
      _references = PurchaseHistory(
        w.invoices.incoming(w.branch),
        w.book,
        w.branch,
        w.connected ? w.branchIds[w.branch] ?? '' : null,
        _invoiceDay(invoiceDay) ?? DateTime.now(),
      );
      _purchaseKey = key;
    }
    return _references!;
  }

  Future<String>? status;

  void readerChanged() => update(() {
    status = w.readerActive ? aiStatus(model: w.readerModel) : null;
  });

  @override
  void initState() {
    super.initState();
    baseVersion = widget.pending?['version'] as int?;
    if (w.readerActive) status = aiStatus(model: w.readerModel);
    if (widget.variant != null) {
      draft.rows.first.select(widget.variant!, w.book, w.branch);
      brand = brandOf(widget.variant!.product);
    } else {
      brand = widget.initialBrand;
    }
    restoreDraft();
    _checkShelves();
    w.addListener(modelChanged);
  }

  void modelChanged() {
    if (!mounted || finished) return;
    setState(() {
      if (w.readerActive) {
        status ??= aiStatus(model: w.readerModel);
      } else {
        status = null;
      }
    });
  }

  late final String draftKey = widget.incoming
      ? 'incoming:${w.branch.name}:${widget.pending?['id'] ?? 'new'}'
      : 'receipt:${w.branch.name}:${widget.variant?.id ?? 'new'}';
  int? baseVersion;
  bool restoredDraft = false, finished = false, loadingDraft = false;
  bool uncertain = false;
  void _checkShelves() {
    if (!w.connected) return;
    for (final row in draft.rows) {
      if ((w.remote?.locationId(row.shelf) ?? '').isEmpty) row.shelf = '';
    }
  }

  void update(VoidCallback mutate) {
    setState(mutate);
    _checkShelves();
    remember();
  }

  void remember() {
    if (finished || loadingDraft || !mounted) return;
    final live = hasWork || original.text.trim().isNotEmpty;
    w.saveDraft(draftKey, live ? snapshot() : null);
  }

  Map<String, dynamic> snapshot() => {
    'brandFilter': brand,
    if (reviewVendor.isNotEmpty) 'reviewVendor': reviewVendor,
    'reviewLayout': ?reviewLayout?.toJson(),
    'printedSupplier': draft.supplier,
    'manufacturer': draft.manufacturer,
    'pricing': draft.pricing.toJson(),
    'source': source,
    'raw': raw,
    'text': original.text,
    'number': number.text,
    'invoiceDate': invoiceDay,
    'supplier': receiptSupplier,
    'rows': [
      for (final r in draft.rows)
        {
          'source': r.source,
          'printedRef': r.printedRef,
          'suggestedRef': ?r.suggestedRef,
          'description': r.description,
          'ref': r.ref,
          'variant': matched(r)?.id,
          'parent': r.parent?.id,
          'ambiguous': r.ambiguous,
          'conflict': r.conflict,
          'confirmed': r.confirmed,
          'qty': r.quantity,
          'minimum': r.minimum,
          'lot': r.lot,
          'price': r.price,
          'invoicePrice': r.invoicePrice,
          'salePrice': r.salePrice,
          if (r.saleGross != null) 'saleGross': r.saleGross,
          'expiry': r.expiry,
          'shelf': r.shelf,
        },
    ],
  };

  void restoreDraft() {
    // Earlier versions saved unfinished OCR imports in the Add with AI dialog.
    // Move one to Receipts only when the user has no current receipt draft.
    final legacyKey = 'receipt:${w.branch.name}:ai';
    if (!widget.incoming &&
        widget.variant == null &&
        !w.drafts.containsKey(draftKey) &&
        w.drafts[legacyKey] is Map) {
      w.saveDraft(draftKey, w.drafts[legacyKey]);
      w.saveDraft(legacyKey, null);
    }
    final data = w.drafts[draftKey] ?? widget.pending;
    if (data is Map) {
      restoredDraft = w.drafts.containsKey(draftKey);
      loadSnapshot(data);
    }
    for (final c in [number, original]) {
      c.addListener(remember);
    }
  }

  void loadSnapshot(Map data) {
    draft = ReceiptDraft();
    reviewVendor = data['reviewVendor'] is String ? data['reviewVendor'] : '';
    reviewLayout = SupplierLayout.read(data['reviewLayout']);
    if (data['pricing'] is Map) {
      draft.pricing = InvoicePricing.fromJson(data['pricing']);
    }
    number.text = draft.number = data['number'] ?? '';
    invoiceDay = data['invoiceDate'] ?? today;
    draft.supplier = data['printedSupplier'] ?? data['supplier'] ?? '';
    draft.manufacturer = data['manufacturer'] ?? '';
    brand =
        data['brandFilter'] ??
        (data['mixed'] == true || (data['text'] ?? '').isNotEmpty
            ? ''
            : draft.supplier);
    raw = data['raw'] ?? '';
    source = data['source'] ?? '';
    original.text = data['text'] ?? '';
    expanded =
        original.text.isNotEmpty &&
        (data['rows'] as List).every((j) => j['source'] == '');
    for (final j in data['rows']) {
      final spec = w.book.variants
          .where((v) => v.id == j['variant'])
          .firstOrNull;
      draft.rows.add(
        ReceiptRow()
          ..source = j['source']
          ..printedRef = j['printedRef']
          ..suggestedRef = j['suggestedRef'] is String
              ? j['suggestedRef']
              : null
          ..description = j['description']
          ..ref = spec?.ref ?? ''
          ..parent = w.book.products
              .where((p) => p.id == j['parent'])
              .firstOrNull
          ..ambiguous = j['ambiguous']
          ..conflict = j['conflict']
          ..confirmed = j['confirmed']
          ..quantity = j['qty']
          ..minimum = j['minimum']
          ..lot = j['lot']
          ..price = j['price']
          ..invoicePrice =
              j['invoicePrice'] ?? (j['source'] != '' ? j['price'] : '')
          ..salePrice = j['salePrice'] ?? ''
          ..saleGross = spec == null ? null : int.tryParse('${j['saleGross']}')
          ..expiry = j['expiry']
          ..shelf = j['shelf'],
      );
    }
    if (draft.rows.isEmpty) draft.rows.add(ReceiptRow());
  }

  Future<void> discard() async {
    if (!await _confirmDiscard(context, w) || !mounted) return;
    loadingDraft = true;
    setState(() {
      restoredDraft = false;
      draft = ReceiptDraft();
      number.clear();
      invoiceDay = today;
      brand = widget.variant == null
          ? widget.initialBrand
          : brandOf(widget.variant!.product);
      original.clear();
      source = raw = error = '';
      reviewVendor = '';
      reviewLayout = null;
      expanded = false;
      final row = ReceiptRow();
      if (widget.variant != null) {
        row.select(widget.variant!, w.book, w.branch);
      }
      draft.rows.add(row);
      if (widget.pending != null) loadSnapshot(widget.pending!);
      _checkShelves();
    });
    loadingDraft = false;
    w.saveDraft(draftKey, null);
    w.flushDrafts();
  }

  String scan(ReceiptRow line, String code) {
    if (busy || code.isEmpty) return '';
    try {
      final result = draft.scan(
        code,
        w.book,
        w.branch,
        target: line,
        brand: brand.isEmpty ? null : actualBrand,
        productId: line.parent?.id,
      );
      final v = w.book.variants.firstWhere((v) => v.ref == result.ref);
      update(() {
        error = '';
      });
      return '${v.product.name} · ${v.label}  ×  ${result.quantity}';
    } on ArgumentError catch (e) {
      throw FormatException(switch (e.message) {
        'different' => t(
          'Different product or lot. Use another line.',
          'Өөр бараа эсвэл цуврал. Шинэ мөр ашиглана уу.',
        ),
        'quantity' => t('Check the quantity.', 'Тоо хэмжээг шалгана уу.'),
        'ambiguous' => t(
          'Multiple matches. Choose the variant manually.',
          'Олон утга таарлаа. Хувилбарыг сонгоно уу.',
        ),
        _ => t(
          'No match for $code. Check brand and product or add the item.',
          '$code олдсонгүй. Кодоо шалгах эсвэл бараа бүртгэнэ үү.',
        ),
      });
    }
  }

  final original = TextEditingController();
  String error = '', source = '', raw = '';
  bool busy = false, expanded = false;
  @override
  void dispose() {
    w.removeListener(modelChanged);
    w.flushDrafts();
    number.dispose();
    original.dispose();
    area.dispose();
    super.dispose();
  }

  bool validateHeader() {
    try {
      draft.quote();
    } on PricingIssue catch (issue) {
      setState(() => error = t(issue.en, issue.mn));
      return false;
    }
    if (finished || busy || uncertain) return false;
    if (_invoiceDay(invoiceDay) == null) {
      setState(
        () => error = t(
          'Enter a valid invoice date (YYYY-MM-DD).',
          'Падааны огноог зөв оруулна уу (ЖЖЖЖ-СС-ӨӨ).',
        ),
      );
      return false;
    }
    if ((!w.connected && w.invoices.hasRemote) ||
        (widget.pending != null &&
            !w.incomingPending.contains(widget.pending))) {
      setState(
        () => error = t(
          'Reopen the invoice from Incoming invoices.',
          'Ирэх падаанаас дахин нээнэ үү.',
        ),
      );
      return false;
    }
    if (draft.rows.any(
      (row) =>
          row.ref.isNotEmpty &&
          (matched(row) == null || !includesProduct(matched(row)!.product)),
    )) {
      setState(
        () => error = t(
          'Check the brand and choose a matching product for every line.',
          'Брэндийг шалгаж, мөр бүрд тохирох бараа сонгоно уу.',
        ),
      );
      return false;
    }
    if (w.connected &&
        w._awaitingReceipts.keys.any(
          (key) =>
              key.$1 == w.branchIds[w.branch] &&
              key.$2.toLowerCase() == number.text.trim().toLowerCase() &&
              sameBrand(key.$3, receiptSupplier),
        )) {
      setState(
        () => error = t(
          'The server accepted this receipt. Refresh Receipts before submitting again.',
          'Сервер энэ орлогыг хүлээн авсан. Дахин илгээхээс өмнө орлогын жагсаалтыг шинэчилнэ үү.',
        ),
      );
      return false;
    }
    final message = w.receiptProblem(
      number.text,
      receiptSupplier,
      editing: widget.pending,
    );
    if (message != null) {
      setState(() => error = message);
      return false;
    }
    return true;
  }

  void saveExpected() {
    if (!validateHeader()) return;
    for (final (i, row) in draft.rows.indexed) {
      if (row.expiry.trim().isNotEmpty && expiryDay(row.expiry) == null) {
        setState(
          () => error = t(
            'Check the expiry date on line ${i + 1} (YYYY-MM-DD).',
            '${i + 1}-р мөрийн дуусах огноог шалгана уу (ЖЖЖЖ-СС-ӨӨ).',
          ),
        );
        return;
      }
      final qty = int.tryParse(row.quantity) ?? 0;
      if (row.ref.isEmpty ||
          row.needsReview ||
          qty < 1 ||
          qty > StockBook.maxQuantity) {
        setState(
          () => error = t(
            'Check variant and quantity on line ${i + 1}.',
            '${i + 1}-р мөрийн хувилбар, тоог шалгана уу.',
          ),
        );
        return;
      }
    }
    if (draft.rows.isEmpty) return;
    final now = DateTime.now();
    final record = {
      ...snapshot(),
      'id': widget.pending?['id'] ?? newRecordId(),
      'branch': w.branch.name,
      'updated': now.toIso8601String(),
      'number': number.text.trim(),
      'invoiceDate': receiptDay(_invoiceDay(invoiceDay)),
      // The version this form was opened with, so a newer edit is not lost.
      if (baseVersion != null) ...{'version': baseVersion, 'changed': true},
    };
    finished = true;
    w.saveDraft(draftKey, null);
    w.arrivals.remove(widget.pending);
    w.arrivals.insert(0, record);
    w.commit();
    unawaited(w.syncInbox());
    Navigator.pop(context);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          t(
            '${number.text.trim()} saved in Incoming invoices.',
            '${number.text.trim()} ирэх падаанд хадгалагдлаа.',
          ),
        ),
      ),
    );
  }

  Future<void> save() async {
    if (!validateHeader()) return;
    draft.number = number.text;
    try {
      final (next, inv) = draft.post(
        w.book,
        w.connected ? InvoiceBook() : w.invoices,
        w.branch,
        reserved: w.counts.reservedLots,
        invoiceDate: _invoiceDay(invoiceDay),
        requireSalePrice: w.connected,
      );
      final connected = w.connected;
      if (connected) {
        setState(() => busy = true);
        try {
          final user = w.session;
          final site = w.branchIds[w.branch];
          final submission = await _savingOnline(
            context,
            w,
            (source) => ConnectedActions(source)._receive(next, inv),
          );
          if (site == null ||
              user != w.session ||
              site != w.branchIds[w.branch]) {
            return;
          }
          w._awaitingReceipts[(site, inv.number, inv.supplier)] = submission;
        } on InvoiceSignInExpired {
          w.signOut();
          return;
        } catch (e) {
          if (!mounted) return;
          setState(() {
            busy = false;
            uncertain = e is! WarehouseApiException || e.uncertain;
            error = _submissionError(w, e);
          });
          if (uncertain) unawaited(w.refreshOnline());
          return;
        }
        if (!mounted || !w.connected || w.branch != inv.to) return;
      }
      finished = true;
      w.saveDraft(draftKey, null);
      w.closeArrival(widget.pending, 'received');
      if (!connected) w.book = next;
      _saveMatches();
      w.commit();
      Navigator.pop(context, inv);
      if (connected) {
        unawaited(w.syncInbox());
        unawaited(w.refreshOnline());
      }
    } on ArgumentError catch (e) {
      final msg = e.message.toString();
      final index = msg.split('-').last;
      update(
        () => error = msg == InvoiceBook.duplicateReceipt
            ? t(
                'This invoice is already registered for this brand.',
                'Энэ үйлдвэрлэгчийн падаан бүртгэлтэй байна.',
              )
            : msg == 'header'
            ? t(
                'Enter an invoice number and choose at least one variant.',
                'Падааны дугаар оруулж, хамгийн багадаа нэг хувилбар сонгоно уу.',
              )
            : msg.startsWith('sale-')
            ? t(
                'Check the sale price on line $index. Use one sale price per lot.',
                '$index-р мөрийн зарах үнийг шалгана уу. Нэг цувралд нэг үнэ оруулна уу.',
              )
            : msg.startsWith('expiry-')
            ? t(
                'Line $index has a different expiry from the existing lot.',
                '$index-р мөрийн хугацаа өмнөх цувралтай зөрж байна.',
              )
            : t(
                'Check the variant, quantity, invoice price, shelf and expiry on line $index.',
                '$index-р мөрийн хувилбар, тоо, падааны үнэ, тавиур, хугацааг шалгана уу.',
              ),
      );
    }
  }

  bool get hasWork =>
      draft.pricing.enabled ||
      number.text.isNotEmpty ||
      invoiceDay != today ||
      brand.isNotEmpty ||
      hasLines;
  bool get hasLines =>
      draft.rows.length > 1 ||
      draft.rows.any(
        (l) =>
            l.ref.isNotEmpty ||
            l.parent != null ||
            l.quantity.isNotEmpty ||
            l.source.isNotEmpty ||
            l.price.isNotEmpty ||
            l.salePrice.isNotEmpty ||
            l.minimum.isNotEmpty ||
            l.lot.isNotEmpty ||
            l.expiry.isNotEmpty ||
            (w.connected ? l.shelf.isNotEmpty : l.shelf != 'R-01'),
      );
  Future<void> match({bool arrange = false}) async {
    if (original.text.trim().isEmpty) return;
    if (number.text.isNotEmpty || hasLines) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(t('Replace this draft?', 'Одоогийн нооргийг солих уу?')),
          content: Text(
            t(
              'The new text will replace the invoice fields and lines.',
              'Шинэ текстээр падааны мэдээлэл болон мөрүүдийг солино.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(t('Cancel', 'Болих')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(t('Replace', 'Солих')),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    final text = original.text;
    final table = SupplierTable.scan(text);
    final vendor = table?.supplier ?? SupplierTable.vendor(text);
    final saved = w.matchingActive && table != null
        ? reviews.previousLayout(scope, table)
        : null;
    SupplierLayout? layout;
    if (arrange && table == null) {
      update(
        () => error = t(
          'Use a table with the same columns on every row, separated by tabs, pipes or semicolons.',
          'Мөр бүр ижил тооны баганатай байна. Таб, босоо зураас эсвэл цэгтэй таслалаар тусгаарлана уу.',
        ),
      );
      return;
    }
    if (table != null && (arrange || saved != null || table.needsMapping)) {
      layout = await _editSupplierLayout(context, w, table, saved);
      if (!mounted || layout == null) return;
    }
    final next = ReceiptDraft.parse(
      layout == null ? text : table!.convert(layout),
      w.book,
      w.branch,
      raw: raw,
    );
    if (next.rows.isEmpty) {
      update(
        () => error = t('No product lines found.', 'Барааны мөр олдсонгүй.'),
      );
      return;
    }
    update(() {
      next.pricing.enabled = draft.pricing.enabled;
      final previous = number.text.trim().toUpperCase();
      if (draft.pricing.enabled &&
          (previous.isEmpty || previous == next.number.trim().toUpperCase())) {
        final importedCurrency = next.pricing.currency;
        next.pricing = draft.pricing;
        if (importedCurrency != next.pricing.currency) {
          next.pricing.currency = importedCurrency;
          next.pricing.rate = '';
        }
      }
      draft = next;
      reviewVendor = vendor;
      reviewLayout = layout;
      number.text = next.number;
      // The invoice can span manufacturers even if the previous draft was filtered.
      brand = '';
      for (final row in draft.rows) {
        row.suggestedRef = row.ref.isNotEmpty
            ? row.ref
            : _recommend(row)?.ref ?? '';
      }
      error = '';
      expanded = false;
    });
  }

  Future<void> read() async {
    update(() {
      busy = true;
      error = '';
    });
    try {
      final result = await readInvoiceResult(
        ocrOnly: !w.readerActive,
        model: w.readerModel,
      );
      if (!mounted || result == null) return;
      update(() {
        source = result.source;
        original.text = result.text;
        raw = result.raw;
        expanded = true;
      });
      await match();
    } catch (e) {
      if (mounted) {
        update(
          () => error = e is FormatException
              ? e.message
              : t(
                  'File unavailable. Paste the text instead.',
                  'Файл уншсангүй. Бичвэрээ хуулж оруулна уу.',
                ),
        );
      }
    } finally {
      if (mounted) update(() => busy = false);
    }
  }

  Widget importer() => Container(
    padding: const EdgeInsets.all(13),
    decoration: BoxDecoration(color: paper, borderRadius: radius(12)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (windowsReader)
              OutlinedButton.icon(
                key: const ValueKey('read-file'),
                onPressed: busy ? null : read,
                icon: const Icon(Icons.upload_file_outlined, size: 18),
                label: Text(
                  w.readerActive
                      ? t('Read photo / PDF', 'Зураг / PDF унших')
                      : t('Photo / PDF · OCR', 'Зураг / PDF · OCR'),
                ),
              ),
            TextButton.icon(
              key: const ValueKey('paste-data'),
              onPressed: busy ? null : () => update(() => expanded = !expanded),
              icon: Icon(
                expanded ? Icons.expand_less : Icons.text_snippet_outlined,
                size: 18,
              ),
              label: Text(
                expanded
                    ? t('Hide text', 'Бичвэр нуух')
                    : original.text.isEmpty
                    ? t('Paste text', 'Бичвэр оруулах')
                    : t('Review text', 'Бичвэр шалгах'),
              ),
            ),
          ],
        ),
        if (busy) ...[
          gap(10),
          const LinearProgressIndicator(),
          gap(6),
          label(
            t('Reading on this PC…', 'Компьютер дээр уншиж байна…'),
            size: 12,
          ),
        ],
        if (w.readerActive)
          FutureBuilder<String>(
            future: status,
            builder: (c, s) => Padding(
              padding: const EdgeInsets.only(top: 7),
              child: Text(
                s.data ?? t('Checking local AI…', 'AI шалгаж байна…'),
                style: txt(12, FontWeight.w400, muted),
              ),
            ),
          ),
        if (source.isNotEmpty) ...[
          gap(6),
          Text(source, style: txt(12, FontWeight.w600, indigo)),
        ],
        if (expanded) ...[
          gap(12),
          TextField(
            key: const ValueKey('import-text'),
            controller: original,
            minLines: 4,
            maxLines: 8,
            style: txt(13),
            decoration: const InputDecoration(
              hintText: 'Invoice: INV-103\nREF | Product | Qty | Lot | YYYY-MM-DD | MNT',
            ),
          ),
          if (raw.isNotEmpty && raw != original.text)
            ExpansionTile(
              title: const Text('Windows OCR'),
              children: [SelectableText(raw, style: txt(12))],
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            children: [
              TextButton.icon(
                onPressed: busy ? null : () => match(arrange: true),
                key: const ValueKey('arrange-columns'),
                icon: const Icon(Icons.view_column_outlined, size: 19),
                label: Text(t('Arrange columns', 'Багана тохируулах')),
              ),
              TextButton(
                onPressed: busy ? null : match,
                key: const ValueKey('match-lines'),
                child: Text(t('Match variants', 'Хувилбар тулгах')),
              ),
            ],
          ),
        ],
      ],
    ),
  );

  Future<void> register(
    ReceiptRow row,
    Product? parent, {
    String query = '',
  }) async {
    final existing =
        row.printedRef.isNotEmpty &&
        w.book.variants.any(
          (v) =>
              v.ref.toUpperCase() == row.printedRef.toUpperCase() ||
              v.barcode.toUpperCase() == row.printedRef.toUpperCase(),
        );
    final saved = await showDialog<List<Variant>>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _CatalogDialog(
        w,
        product: parent,
        draftSource: jsonEncode([
          number.text,
          row.source,
          draft.rows.indexOf(row),
        ]),
        initialName: parent == null
            ? (query.isEmpty ? row.description : query)
            : '',
        lockManufacturer: actualBrand.isNotEmpty,
        initialManufacturer:
            parent?.manufacturer ??
            (actualBrand.isNotEmpty
                ? actualBrand
                : w.book.products
                          .map((p) => p.manufacturer)
                          .where(
                            (m) =>
                                m.isNotEmpty &&
                                row.description.toLowerCase().startsWith(
                                  '${m.toLowerCase()} ',
                                ),
                          )
                          .toSet()
                          .singleOrNull ??
                      ''),
        initialVariant: VariantInput(
          ref: existing ? '' : row.printedRef,
          label: parent == null
              ? ''
              : query.isNotEmpty
              ? query
              : row.variantSuggestion,
        ),
      ),
    );
    if (!mounted || saved == null || saved.isEmpty) return;
    indexedBook = null;
    update(() {
      for (final r in draft.rows) {
        r.parent = parentOf(r);
      }
      if (!includesProduct(saved.first.product)) {
        error = t(
          'The registered product has a different brand.',
          'Бүртгэсэн бараа өөр брэндтэй байна.',
        );
        return;
      }
      row.parent = saved.first.product;
      final chosen = saved.length == 1
          ? saved.single
          : saved
                .where(
                  (s) => s.ref.toUpperCase() == row.printedRef.toUpperCase(),
                )
                .singleOrNull;
      if (chosen == null) {
        clearChoice(row, parent: saved.first.product);
      }
      if (chosen != null) {
        final cost = row.price;
        row.select(chosen, w.book, w.branch);
        row.price = cost;
        row.parent = chosen.product;
        row.revision++;
      }
      for (final other in draft.rows) {
        if (other == row || other.source.isEmpty || other.ref.isNotEmpty) {
          continue;
        }
        final recheck = ReceiptDraft.parse(
          other.source,
          w.book,
          w.branch,
        ).rows.firstOrNull;
        if (recheck == null) continue;
        if (recheck.parent != null && !includesProduct(recheck.parent!)) {
          continue;
        }
        other.parent = recheck.parent;
        other.ambiguous = recheck.ambiguous;
        final found = w.book.variants
            .where((v) => v.ref == recheck.ref)
            .singleOrNull;
        if (found != null && includesProduct(found.product)) {
          final cost = other.price;
          other.select(found, w.book, w.branch);
          other.price = cost;
          other.revision++;
        }
      }
      error = '';
    });
  }

  static const unbranded = 'Unbranded';
  String get receiptSupplier =>
      brand.isEmpty ? draft.supplierFor(w.book) : brand;
  String get actualBrand => brand == unbranded ? '' : brand;
  // A selected brand is a picker filter. Keep the printed manufacturer
  // constraint even if that filter is later changed or cleared.
  String get matchManufacturer =>
      draft.manufacturer.trim().isEmpty ? actualBrand : draft.manufacturer;
  String brandOf(Product p) =>
      p.manufacturer.trim().isEmpty ? unbranded : p.manufacturer.trim();
  bool includesProduct(Product p) =>
      brand.isEmpty || sameBrand(brandOf(p), brand);
  // Every line shares the same catalog. Rebuild it once after registration,
  // a brand switch or a product-specific variant download.
  StockBook? indexedBook;
  String? indexedBrand;
  int indexedVariants = -1;
  final byProduct = <String, List<Variant>>{};
  final byRef = <String, Variant>{};
  final productsById = <String, Product>{};
  List<CatalogOption> productOptions = const [];
  final loadingProducts = <Product>{};
  final failedProducts = <Product>{};

  void indexCatalog() {
    if (identical(indexedBook, w.book) &&
        indexedBrand == brand &&
        productsById.length == w.book.products.length &&
        indexedVariants == w.book.variants.length) {
      return;
    }
    indexedBook = w.book;
    indexedBrand = brand;
    indexedVariants = w.book.variants.length;
    productsById.clear();
    byProduct.clear();
    byRef.clear();
    for (final product in w.book.products) {
      productsById[product.id] = product;
    }
    for (final v in w.book.variants) {
      (byProduct[v.product.id] ??= []).add(v);
      byRef.putIfAbsent(v.ref, () => v);
    }
    productOptions = [
      for (final p in productsById.values.where(includesProduct))
        CatalogOption(
          p.id,
          en: brand.isEmpty ? '${p.name} · ${brandOf(p)}' : p.name,
          mn: [
            p.mongolianName.isEmpty ? p.name : p.mongolianName,
            if (brand.isEmpty) brandOf(p),
          ].join(' · '),
          aliases: [
            p.manufacturer,
            p.name,
            p.code,
            p.mongolianName,
            for (final v in byProduct[p.id] ?? const <Variant>[])
              '${v.ref} ${v.label} ${v.barcode}',
          ].join(' '),
        ),
    ];
  }

  Variant? matched(ReceiptRow r) {
    if (r.ref.isEmpty) return null;
    indexCatalog();
    return byRef[r.ref];
  }

  Product? parentOf(ReceiptRow r) {
    indexCatalog();
    return matched(r)?.product ?? productsById[r.parent?.id];
  }

  Future<void> fetchVariants(Product product) async {
    final source = w.remote;
    if (source == null ||
        !source.needsVariantsFor(product) ||
        !loadingProducts.add(product)) {
      return;
    }
    setState(() => failedProducts.remove(product));
    try {
      await w.ensureVariants(product);
    } catch (_) {
      if (mounted && w.remote == source) failedProducts.add(product);
    } finally {
      loadingProducts.remove(product);
      if (mounted) setState(() {});
    }
  }

  List<CatalogOption> get brandOptions {
    final options = <String, CatalogOption>{
      for (final o in w.choices('manufacturer')) brandKey(o.value): o,
    };
    for (final p in w.book.products) {
      if (p.manufacturer.trim().isNotEmpty) {
        options.putIfAbsent(
          brandKey(p.manufacturer),
          () => CatalogOption(p.manufacturer),
        );
      } else {
        options[brandKey(unbranded)] = const CatalogOption(
          unbranded,
          mn: 'Брэндгүй',
        );
      }
    }
    if (brand.isNotEmpty) {
      options.putIfAbsent(brandKey(brand), () => CatalogOption(brand));
    }
    return [
      const CatalogOption('', en: 'All brands', mn: 'Бүх брэнд'),
      ...options.values.where((option) => option.value.isNotEmpty),
    ];
  }

  void clearChoice(ReceiptRow r, {Product? parent}) {
    r.parent = parent;
    r.ref = '';
    r.saleGross = null;
    r.revision++;
    r.confirmed = false;
    if (r.source.isEmpty) {
      r.invoicePrice = r.salePrice = r.price = r.lot = r.minimum = r.expiry =
          '';
      r.shelf = 'R-01';
    }
  }

  Future<void> chooseBrand(String value) async {
    if (sameBrand(value, brand)) return;
    final incompatible = draft.rows.where((row) {
      final p = parentOf(row);
      return value.isNotEmpty && p != null && !sameBrand(brandOf(p), value);
    }).toList();
    if (incompatible.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(t('Change brand?', 'Брэнд солих уу?')),
          content: Text(
            t(
              '${incompatible.length} line(s) belong to another brand. Their selections and related lot details will be cleared. Quantities and imported text will stay.',
              'Өөр брэндийн ${incompatible.length} мөрийн сонголт, цувралын мэдээллийг арилгана. Тоо хэмжээ болон эх текст хэвээр үлдэнэ.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(t('Cancel', 'Болих')),
            ),
            FilledButton(
              key: const ValueKey('change-brand'),
              onPressed: () => Navigator.pop(c, true),
              child: Text(t('Change brand', 'Брэнд солих')),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    update(() {
      brand = value;
      for (final row in incompatible) {
        clearChoice(row);
      }
      error = '';
    });
  }

  Widget brandPicker() => _CatalogPicker(
    key: const ValueKey('invoice-manufacturer'),
    id: 'manufacturer',
    title: t('Brand', 'Брэнд'),
    hint: t('All brands', 'Бүх брэнд'),
    allowCustom: !w.connected,
    mn: w.mn,
    value: brand,
    options: brandOptions,
    onChoose: chooseBrand,
  );

  Widget chooseProduct(ReceiptRow row, int i) {
    final parent = parentOf(row);
    final current = parent != null && includesProduct(parent) ? parent : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (busy)
          const LinearProgressIndicator()
        else
          _CatalogPicker(
            key: ValueKey('match-parent-$i'),
            id: 'parent',
            scanner: w,
            title: t('Product', 'Бараа'),
            hint: t(
              'Search name, REF or lot number',
              'Нэр, REF эсвэл цувралын дугаараар хайх',
            ),
            value: current?.id ?? '',
            mn: w.mn,
            allowCustom: false,
            options: productOptions,
            addLabel: t('Add product', 'Бараа нэмэх'),
            onAddQuery: (query) => register(row, null, query: query),
            onChoose: (id) {
              final p = productsById[id];
              if (p == null || !includesProduct(p)) return;
              if (current != p) {
                update(() {
                  if (current == null) {
                    row.parent = p;
                  } else {
                    clearChoice(row, parent: p);
                  }
                  error = '';
                });
              }
              unawaited(fetchVariants(p));
            },
          ),
        if (current != null) ...[
          gap(10),
          if (loadingProducts.contains(current))
            const LinearProgressIndicator()
          else if (w.remote?.needsVariantsFor(current) == true)
            TextButton.icon(
              key: ValueKey('load-variants-$i'),
              icon: const Icon(Icons.refresh_rounded),
              label: Text(
                failedProducts.contains(current)
                    ? t(
                        'Could not load variants. Retry',
                        'Хувилбар татаж чадсангүй. Дахин оролдох',
                      )
                    : t('Load variants', 'Хувилбар татах'),
              ),
              onPressed: busy ? null : () => fetchVariants(current),
            ),
          if (!loadingProducts.contains(current))
            _CatalogPicker(
              key: ValueKey('match-$i'),
              id: 'variant',
              scanner: w,
              title: t('Variant', 'Хувилбар'),
              hint: t(
                'Choose variant or search REF',
                'Хувилбар сонгох эсвэл REF хайх',
              ),
              mn: w.mn,
              value: row.ref,
              allowCustom: false,
              options: [
                for (final v in byProduct[current.id] ?? const <Variant>[])
                  CatalogOption(
                    v.ref,
                    en: '${v.ref} · ${v.label}',
                    mn: '${v.ref} · ${v.label}',
                    aliases: '${v.barcode} ${v.color} ${v.size} ${v.weight}',
                  ),
              ],
              addLabel: t('Add variant', 'Хувилбар нэмэх'),
              onAddQuery: (query) => register(row, current, query: query),
              onChoose: (ref) => update(() {
                if (ref == row.ref) return;
                if (ref.isEmpty) {
                  clearChoice(row, parent: current);
                  return;
                }
                final v = byProduct[current.id]!.firstWhere(
                  (v) => v.ref == ref,
                );
                if (row.ref.isNotEmpty) clearChoice(row, parent: current);
                final cost = row.price;
                row.select(v, w.book, w.branch, replace: row.source.isEmpty);
                if (row.source.isNotEmpty || cost.isNotEmpty) row.price = cost;
                row.revision++;
                error = '';
              }),
            ),
        ],
      ],
    );
  }

  Widget registrationOptions(ReceiptRow row, int i) {
    final parent = parentOf(row);
    return Wrap(
      spacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (parent != null && includesProduct(parent))
          TextButton.icon(
            key: ValueKey('register-variant-$i'),
            icon: const Icon(Icons.add_circle_outline, size: 17),
            label: Text(t('Add variant', 'Хувилбар нэмэх')),
            onPressed: busy || loadingProducts.contains(parent)
                ? null
                : () => register(row, parent),
          ),
        TextButton.icon(
          key: ValueKey('register-product-$i'),
          icon: const Icon(Icons.add_rounded, size: 17),
          label: Text(t('Add product', 'Бараа нэмэх')),
          onPressed: busy ? null : () => register(row, null),
        ),
      ],
    );
  }

  Widget reviewState(ReceiptRow row, Variant? spec, int i) {
    final title = spec != null
        ? t('Registered variant', 'Бүртгэлтэй хувилбар')
        : row.ambiguous
        ? t('Check match', 'Тулгалт шалгах')
        : row.parent != null
        ? t('Missing variant', 'Шинэ хувилбар')
        : t('New product', 'Шинэ бараа');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 4,
          children: [
            badge(title, spec != null ? teal : amber),
            if (spec == null && row.parent != null)
              label(row.parent!.name, size: 13, weight: FontWeight.w700),
          ],
        ),
        gap(7),
        SelectableText(row.source, style: txt(12, FontWeight.w500, muted)),
        if (row.conflict.isNotEmpty) ...[
          gap(8),
          Container(
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: amber.withValues(alpha: .08),
              borderRadius: radius(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.conflict == 'AI'
                      ? t(
                          'Only AI found this line. Check the original or remove it.',
                          'Зөвхөн AI энэ мөрийг олсон. Эх хувийг шалгах эсвэл мөрийг хасна уу.',
                        )
                      : row.conflict == 'OCR'
                      ? t(
                          'Only Windows OCR found this line. Check the original or remove it.',
                          'Зөвхөн Windows OCR энэ мөрийг олсон. Эх хувийг шалгах эсвэл мөрийг хасна уу.',
                        )
                      : t(
                          'AI and OCR disagree. Compare both readings with the original invoice.',
                          'AI болон OCR зөрсөн. Хоёр үр дүнг эх падаантай тулгана уу.',
                        ),
                  style: txt(13, FontWeight.w700, ink),
                ),
                gap(5),
                if (!const {'AI', 'OCR'}.contains(row.conflict))
                  SelectableText(
                    row.conflict,
                    style: txt(12, FontWeight.w500, muted),
                  ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  controlAffinity: ListTileControlAffinity.leading,
                  key: ValueKey('verified-$i'),
                  value: row.confirmed,
                  title: Text(
                    t(
                      'I checked this line against the invoice',
                      'Энэ мөрийг падаантай тулгаж шалгасан',
                    ),
                    style: txt(13),
                  ),
                  onChanged: (v) => update(() => row.confirmed = v == true),
                ),
              ],
            ),
          ),
        ],
        gap(13),
      ],
    );
  }

  Widget summary() {
    final imported = draft.rows.where((r) => r.source.isNotEmpty);
    final products = imported
        .where((r) => r.ref.isEmpty && !r.ambiguous && r.parent == null)
        .length;
    final variants = imported
        .where((r) => r.ref.isEmpty && !r.ambiguous && r.parent != null)
        .length;
    final registered = imported.where((r) => r.ref.isNotEmpty).length;
    final check = imported
        .where((r) => r.needsReview || (r.ambiguous && r.ref.isEmpty))
        .length;
    return Wrap(
      spacing: 7,
      runSpacing: 6,
      children: [
        badge(t('$registered registered', '$registered бүртгэлтэй'), teal),
        badge(
          t(
            variants == 1 ? '1 missing variant' : '$variants missing variants',
            '$variants шинэ хувилбар',
          ),
          indigo,
        ),
        badge(
          t(
            products == 1 ? '1 new product' : '$products new products',
            '$products шинэ бараа',
          ),
          amber,
        ),
        if (check > 0) badge(t('$check to review', '$check шалгах'), red),
      ],
    );
  }

  Widget row(
    ReceiptRow line,
    int i,
    double width,
    String lotCode,
    CalculatedPrice? quoted,
    int quantityForVariant,
  ) {
    final spec = matched(line);
    final gapSize = width < 430 ? 10.0 : 12.0;
    final cellWidth =
        (width - 2 * 14 - (width >= 650 ? 3 : 1) * gapSize) /
            (width >= 650 ? 4 : 2) -
        1;
    Widget field(
      String id,
      String title,
      String value,
      ValueChanged<String> change, {
      bool numeric = false,
      String? hint,
    }) => SizedBox(
      width: cellWidth,
      child: TextFormField(
        key: ValueKey(('receipt-$id-$i', line.ref, line.revision)),
        initialValue: value,
        style: txt(13),
        decoration: InputDecoration(
          labelText: title,
          hintText: hint,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 15,
          ),
        ),
        keyboardType: numeric ? TextInputType.number : TextInputType.text,
        inputFormatters: numeric ? [_receiptInteger] : [],
        onChanged: (v) => update(() {
          change(v.trim());
          error = '';
        }),
      ),
    );
    final picker = chooseProduct(line, i);
    final useModel = w.trainingActive && w.learning.active != null;
    final suggestion = _recommend(line);
    final learned =
        suggestion != null &&
            includesProduct(suggestion.product) &&
            (line.parent == null || line.parent?.id == suggestion.product.id)
        ? suggestion
        : null;
    final scanField = _LineScanner(
      w,
      i,
      (value) => scan(line, value),
      disabled: busy,
    );
    return Container(
      key: ObjectKey(line),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        border: Border.all(
          color: spec == null && line.source.isNotEmpty ? amber : thisBorder,
        ),
        borderRadius: radius(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: label(
                  t('Line ${i + 1}', '${i + 1}-р мөр'),
                  weight: FontWeight.w700,
                ),
              ),
              if (line.salePrice.isNotEmpty)
                label(cash(sellingTotal(line)), weight: FontWeight.w700),
              IconButton(
                tooltip: t('Remove line', 'Мөр хасах'),
                onPressed: () => update(() => draft.rows.remove(line)),
                icon: Icon(Icons.delete_outline, size: 19, color: muted),
              ),
            ],
          ),
          if (line.source.isNotEmpty) reviewState(line, spec, i),
          _compareLine(line, i, spec, quoted, quantityForVariant),
          if (!draft.pricing.enabled &&
              line.source.isNotEmpty &&
              line.price.isEmpty) ...[
            Text(
              t(
                'Turn on AI pricing to check the invoice price and currency.',
                'AI үнэ тооцооллыг асааж падааны үнэ, валютыг шалгана уу.',
              ),
              style: txt(12, FontWeight.w500, amber),
            ),
            gap(10),
          ],
          if (learned != null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: ValueKey('learned-$i'),
                icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                onPressed: busy
                    ? null
                    : () => update(() {
                        final price = line.price;
                        line.select(learned, w.book, w.branch);
                        line.price = price;
                        line.revision++;
                        line.confirmed = false;
                      }),
                label: Text(
                  '${line.ref.isNotEmpty
                      ? t("Use previous correction", "Өмнөх засварыг ашиглах")
                      : useModel
                      ? t("Use AI suggestion", "AI санал сонгох")
                      : t("Use reviewed match", "Шалгасан хувилбар сонгох")} · ${brandOf(learned.product)} · ${learned.ref} · ${learned.product.name} · ${learned.label}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            gap(10),
          ],
          if (width >= 650)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 6, child: picker),
                gap(12),
                Expanded(flex: 4, child: scanField),
              ],
            )
          else ...[
            picker,
            gap(11),
            scanField,
          ],
          if (spec != null) ...[
            gap(6),
            label(
              [
                spec.product.manufacturer,
                spec.product.name,
                spec.label,
                spec.ref,
              ].where((s) => s.isNotEmpty).join(' · '),
              size: 12,
              color: indigo,
              lines: 4,
            ),
          ] else
            registrationOptions(line, i),
          gap(14),
          Wrap(
            spacing: gapSize,
            runSpacing: 13,
            children: [
              field(
                'qty',
                t('Quantity', 'Тоо'),
                line.quantity,
                (v) => line.quantity = v,
                numeric: true,
              ),
              if (!w.connected)
                field(
                  'minimum',
                  t('Minimum qty', 'Доод хэмжээ'),
                  line.minimum,
                  (v) => line.minimum = v,
                  numeric: true,
                ),
              if (draft.pricing.enabled)
                ...calculatedFields(line, i, cellWidth, quoted),
              _SaleFields(
                key: ValueKey(('sale', line.ref, i, line.revision)),
                w: w,
                row: line,
                width: cellWidth,
                spacing: gapSize,
                index: i,
                changed: () => update(() => error = ''),
              ),
              field(
                'lot',
                w.barcodeLotLabel,
                line.lot,
                (v) => line.lot = v,
                hint: lotCode,
              ),
              SizedBox(
                width: cellWidth < 170 ? 2 * cellWidth + gapSize : cellWidth,
                child: _DateInput(
                  w: w,
                  inputKey: ValueKey((
                    'receipt-expiry-$i',
                    line.ref,
                    line.revision,
                  )),
                  label: t('Expiry', 'Хугацаа'),
                  value: line.expiry,
                  optional: true,
                  enabled: !busy && !uncertain,
                  onChanged: (v) => update(() {
                    line.expiry = v.trim();
                    error = '';
                  }),
                ),
              ),
              SizedBox(
                width: cellWidth,
                child: _CatalogPicker(
                  key: ValueKey('shelf-$i'),
                  id: 'shelf',
                  title: t('Shelf', 'Тавиур'),
                  allowCustom: false,
                  hint: t('Select', 'Сонгох'),
                  mn: w.mn,
                  value: line.shelf,
                  options: [
                    for (final s in {...w.shelves, if (!w.connected) 'R-01'})
                      if (!w.connected ||
                          (w.remote?.locationId(s) ?? '').isNotEmpty)
                        CatalogOption(
                          s,
                          aliases: w.locations.warehouseFor(w.branch, s),
                        ),
                  ],
                  onChoose: (v) => update(() => line.shelf = v),
                ),
              ),
            ],
          ),
          if (line.lot.trim().isEmpty) ...[
            gap(7),
            label(
              t(
                'Automatic lot number · $lotCode',
                'Автомат цувралын дугаар · $lotCode',
              ),
              color: muted,
              size: 12,
            ),
          ],
        ],
      ),
    );
  }

  Color get thisBorder => line;
  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 610;
    final padding = compact ? 14.0 : 22.0;
    InvoiceQuote? quote;
    String? issue;
    try {
      quote = draft.quote();
    } on PricingIssue catch (problem) {
      issue = t(problem.en, problem.mn);
    }
    final complete =
        draft.rows.isNotEmpty &&
        draft.rows.every(
          (r) => r.salePrice.isNotEmpty && r.quantity.isNotEmpty,
        );
    final saleTotal = draft.rows.fold<int>(
      0,
      (sum, line) => sum + sellingTotal(line),
    );
    final grossTotal = draft.rows.fold<int>(
      0,
      (sum, line) => sum + sellingTotal(line, gross: true),
    );
    final missing = draft.rows.where((r) => r.ref.isEmpty).length;
    // The earlier receipt groups all lots of a variant. Compare quantities
    // across this invoice on the same basis, including off-page lines.
    final totals = <String, int>{};
    for (final r in draft.rows) {
      totals[r.ref] = (totals[r.ref] ?? 0) + (int.tryParse(r.quantity) ?? 0);
    }
    final blocked =
        busy ||
        uncertain ||
        finished ||
        missing > 0 ||
        draft.rows.isEmpty ||
        draft.rows.any((r) => r.needsReview);
    final codes = draft.lotsFor(w.book, reserved: w.counts.reservedLots);
    return Dialog(
      insetPadding: EdgeInsets.all(compact ? 8 : 25),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 865, maxHeight: 850),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(padding, 9, 10, 9),
              child: Row(
                children: [
                  Expanded(
                    child: label(
                      widget.incoming
                          ? (widget.pending == null
                                ? t('New incoming invoice', 'Ирэх падаан нэмэх')
                                : t('Incoming invoice', 'Ирэх падаан'))
                          : t('New receipt', 'Орлого нэмэх'),
                      size: 19,
                      weight: FontWeight.w700,
                    ),
                  ),
                  badge(w.branchName, indigo),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: line),
            Expanded(
              child: SingleChildScrollView(
                controller: area,
                padding: EdgeInsets.all(padding),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (restoredDraft)
                      _RestoredNotice(w, busy ? null : discard),
                    if (widget.incoming) ...[
                      _ReaderControls(
                        w,
                        disabled: busy,
                        changed: readerChanged,
                      ),
                      gap(12),
                    ],
                    LayoutBuilder(
                      builder: (_, b) {
                        final invoiceNumber = TextField(
                          controller: number,
                          key: const ValueKey('invoice-number'),
                          style: txt(14),
                          decoration: InputDecoration(
                            labelText: t('Invoice number', 'Падааны дугаар'),
                          ),
                        );
                        final invoiceDate = _DateInput(
                          w: w,
                          inputKey: const ValueKey('invoice-date'),
                          label: t('Invoice date', 'Падааны огноо'),
                          value: invoiceDay,
                          enabled: !busy && !uncertain,
                          onChanged: (v) => update(() {
                            invoiceDay = v;
                            error = '';
                          }),
                        );
                        if (b.maxWidth < 610) {
                          return Column(
                            children: [
                              brandPicker(),
                              gap(14),
                              invoiceNumber,
                              gap(14),
                              invoiceDate,
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: invoiceNumber),
                            gap(14),
                            Expanded(child: invoiceDate),
                            gap(14),
                            Expanded(child: brandPicker()),
                          ],
                        );
                      },
                    ),
                    gap(16),
                    importer(),
                    gap(17),
                    if (widget.incoming ||
                        draft.pricing.enabled ||
                        draft.rows.any((r) => r.source.isNotEmpty)) ...[
                      KeyedSubtree(
                        key: ObjectKey(draft),
                        child: pricingPanel(quote, issue),
                      ),
                      gap(16),
                    ],
                    if (draft.rows.any((r) => r.source.isNotEmpty)) ...[
                      if (reviewVendor.isNotEmpty) _reviewHeader(),
                      summary(),
                      if (w.matchingActive)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            key: const ValueKey('save-reviewed-matches'),
                            onPressed:
                                busy ||
                                    w.learning.busy ||
                                    draft.rows.any(
                                      (r) => r.needsReview || r.ref.isEmpty,
                                    )
                                ? null
                                : () {
                                    _saveMatches();
                                    update(() {});
                                  },
                            icon: const Icon(
                              Icons.model_training_outlined,
                              size: 18,
                            ),
                            label: Text(
                              t(
                                'Save reviewed matches',
                                'Шалгасан тулгалтыг хадгалах',
                              ),
                            ),
                          ),
                        ),
                      gap(16),
                    ],
                    label(
                      widget.incoming
                          ? t(
                              'Save expected quantities now. Check selling prices and shelves when the delivery arrives.',
                              'Ирэх барааны тоог хадгална уу. Бараа ирэхэд зарах үнэ, тавиурыг шалгаж батална уу.',
                            )
                          : t(
                              'Review each line before receiving stock.',
                              'Орлого авахын өмнө мөр бүрийг шалгана уу.',
                            ),
                      color: muted,
                      size: 13,
                      lines: 2,
                    ),
                    gap(8),
                    LayoutBuilder(
                      builder: (c, b) => WarehousePages(
                        w: w,
                        id: 'receipt-draft',
                        rows: draft.rows.indexed.toList(),
                        resetKey: draft,
                        followAppends: true,
                        builder: (page) => Column(
                          children: [
                            for (final (i, r) in page)
                              row(
                                r,
                                i,
                                b.maxWidth,
                                codes[i],
                                quote?.lines[i],
                                totals[r.ref] ?? 0,
                              ),
                          ],
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.add),
                      onPressed: () =>
                          update(() => draft.rows.add(ReceiptRow())),
                      label: Text(t('Add line', 'Мөр нэмэх')),
                    ),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: line),
            if (error.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(padding, 8, padding, 0),
                child: Text(error, style: txt(13, FontWeight.w500, red)),
              ),
            Padding(
              padding: EdgeInsets.all(padding),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        label(
                          t(
                            'Sale excl. VAT  ${complete ? cash(saleTotal) : '—'}',
                            'НӨАТ-гүй үнэ  ${complete ? cash(saleTotal) : '—'}',
                          ),
                          weight: FontWeight.w800,
                          size: 15,
                          lines: 2,
                        ),
                        label(
                          t(
                            'Incl. VAT  ${complete ? cash(grossTotal) : '—'}',
                            'НӨАТ-тай  ${complete ? cash(grossTotal) : '—'}',
                          ),
                          color: muted,
                          size: 12,
                          lines: 2,
                        ),
                        label(
                          draft.rows.any((r) => r.needsReview)
                              ? t('Verify flagged lines', 'Зөрүүг шалгана уу')
                              : missing == 0
                              ? t(
                                  draft.rows.length == 1
                                      ? '1 line'
                                      : '${draft.rows.length} lines',
                                  '${draft.rows.length} мөр',
                                )
                              : t('$missing unmatched', '$missing сонгоогүй'),
                          color: missing == 0 ? teal : amber,
                          size: 12,
                        ),
                      ],
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: compact ? 146 : 420),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 10,
                      runSpacing: 5,
                      children: [
                        if (widget.incoming && widget.pending == null)
                          FilledButton(
                            key: const ValueKey('save-incoming'),
                            onPressed: blocked ? null : saveExpected,
                            child: Text(
                              t('Save incoming', 'Хадгалах'),
                              textAlign: TextAlign.center,
                            ),
                          )
                        else ...[
                          TextButton(
                            key: const ValueKey('save-incoming'),
                            onPressed: blocked ? null : saveExpected,
                            child: Text(
                              widget.pending != null
                                  ? t('Save changes', 'Хадгалах')
                                  : t(
                                      'Save as incoming',
                                      'Ирэх падаанд хадгалах',
                                    ),
                              textAlign: TextAlign.center,
                            ),
                          ),
                          FilledButton(
                            key: const ValueKey('post-invoice'),
                            onPressed: blocked ? null : save,
                            child: Text(
                              widget.pending != null
                                  ? t('Confirm receipt', 'Орлого батлах')
                                  : t('Receive stock', 'Орлого авах'),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SaleFields extends StatefulWidget {
  const _SaleFields({
    super.key,
    required this.w,
    required this.row,
    required this.width,
    required this.spacing,
    required this.changed,
    required this.index,
  });
  final Workspace w;
  final ReceiptRow row;
  final double width, spacing;
  final int index;
  final VoidCallback changed;
  @override
  State<_SaleFields> createState() => _SaleFieldsState();
}

// Reject the whole edit so an invalid pasted price or quantity cannot be
// silently multiplied by stripping a decimal point or minus sign.
final _receiptInteger = TextInputFormatter.withFunction(
  (before, after) =>
      RegExp(r'^\d{0,10}$').hasMatch(after.text) ? after : before,
);

class _SaleFieldsState extends State<_SaleFields> {
  String get initial => widget.row.salePrice;
  late final net = TextEditingController(text: initial);
  late final gross = TextEditingController(
    text: widget.row.saleGross?.toString() ?? convert(initial, true),
  );
  String convert(String value, bool add) {
    final amount = int.tryParse(value);
    if (amount == null) return '';
    return (add ? withVat(amount) : withoutVat(amount)).toString();
  }

  @override
  void dispose() {
    net.dispose();
    gross.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.w.t;
    Widget price(bool incl) => SizedBox(
      width: widget.width,
      child: TextField(
        key: ValueKey(
          'receipt-sale-${incl ? "gross" : "cost"}-${widget.index}',
        ),
        controller: incl ? gross : net,
        style: txt(13),
        keyboardType: TextInputType.number,
        inputFormatters: [_receiptInteger],
        decoration: InputDecoration(
          suffixText: 'MNT',
          suffixStyle: txt(10, FontWeight.w600, muted),
          labelText: incl
              ? t('Sale incl. VAT', 'НӨАТ-тай үнэ')
              : t('Sale excl. VAT', 'НӨАТ-гүй үнэ'),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 15,
          ),
        ),
        onChanged: (s) {
          if (incl) {
            net.text = convert(s, false);
          } else {
            gross.text = convert(s, true);
          }
          widget.row.salePrice = net.text;
          if (incl) widget.row.saleGross = int.tryParse(s);
          widget.changed();
        },
      ),
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [price(false), gap(widget.spacing), price(true)],
    );
  }
}

class _LineScanner extends StatefulWidget {
  const _LineScanner(this.w, this.index, this.submit, {required this.disabled});
  final Workspace w;
  final int index;
  final bool disabled;
  final String Function(String) submit;
  @override
  State<_LineScanner> createState() => _LineScannerState();
}

class _LineScannerState extends State<_LineScanner> {
  final code = TextEditingController();
  late final focus = _readerFocus(code, submit);
  String message = '';
  bool failed = false;
  @override
  void dispose() {
    code.dispose();
    focus.dispose();
    super.dispose();
  }

  void submit() {
    if (widget.disabled) return;
    try {
      message = widget.submit(code.text.trim());
      failed = false;
    } on FormatException catch (e) {
      message = e.message;
      failed = true;
    }
    code.clear();
    focus.requestFocus();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.w.t;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: ValueKey(
            widget.index == 0
                ? 'receipt-scanner'
                : 'receipt-scanner-${widget.index}',
          ),
          controller: code,
          focusNode: focus,
          enabled: !widget.disabled,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => submit(),
          style: txt(13),
          decoration: InputDecoration(
            prefixIcon: ProductScanButton(
              w: widget.w,
              enabled: !widget.disabled,
              key: ValueKey('scan-line-${widget.index}'),
              onCode: (v) {
                code.text = v;
                submit();
              },
            ),
            suffixIcon: IconButton(
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              tooltip: t('Add scan', 'Уншуулах'),
              onPressed: submit,
            ),
            labelText: t('Scan lot number or REF', 'Цувралын дугаар эсвэл REF'),
            hintText: t('Code + Enter', 'Код + Enter'),
          ),
        ),
        if (message.isNotEmpty) ...[
          gap(5),
          Text(message, style: txt(12, FontWeight.w500, failed ? red : teal)),
        ],
      ],
    );
  }
}
