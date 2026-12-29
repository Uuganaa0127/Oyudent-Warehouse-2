part of 'main.dart';

/// POS-style picking uses a single source branch. Only the opposite branch
/// can receive the goods. A connected transfer becomes a pending order; stock
/// moves when that order is shipped.
Future<WarehouseInvoice?> openTransfer(
  BuildContext context,
  Workspace w, {
  Item? selected,
  String initialBrand = '',
}) async {
  if (w.connected ? w.remote == null || w.onlineBusy : w.invoices.hasRemote) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          w.t(
            'Wait for the branch data to load, then try again.',
            'Салбарын мэдээлэл ачаалж дуусахыг хүлээгээд дахин оролдоно уу.',
          ),
        ),
      ),
    );
    return null;
  }
  return showDialog<WarehouseInvoice>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _TransferForm(w, selected, initialBrand),
  );
}

class _TransferForm extends StatefulWidget {
  const _TransferForm(this.w, this.selected, this.initialBrand);
  final String initialBrand;
  final Workspace w;
  final Item? selected;
  @override
  State<_TransferForm> createState() => _TransferState();
}

class _TransferEntry {
  _TransferEntry(this.item, {this.priced = false})
    : price = TextEditingController(text: '${item.price}');
  final Item item;

  /// The server replaces a zero price with the stock price.
  final bool priced;
  final controller = TextEditingController(text: '1');
  final TextEditingController price;
  int get units => int.tryParse(controller.text) ?? 0;
  int? get unitPrice => int.tryParse(price.text, radix: 10);
  bool get validUnits => units > 0 && units <= item.qty;
  bool get validPrice {
    final amount = unitPrice;
    return amount != null &&
        amount >= (priced ? 1 : 0) &&
        amount <= StockBook.maxPrice;
  }

  bool get valid => validUnits && validPrice;
  int get subtotal => valid ? units * unitPrice! : 0;

  void dispose() {
    controller.dispose();
    price.dispose();
  }
}

class _TransferState extends State<_TransferForm> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  final search = TextEditingController(), note = TextEditingController();
  final number = TextEditingController(), invoiceDay = TextEditingController();
  late final String automaticNumber, today;
  final scan = FocusNode();
  final resultScroll = ScrollController();
  final cart = <String, _TransferEntry>{};
  bool cartTab = false, posted = false;
  String warning = '', brand = '', productId = '';
  ({StockBook stock, InvoiceBook invoices, WarehouseInvoice invoice})? review;
  int get quantity => cart.values.fold<int>(0, (v, e) => v + e.units);
  int get total => cart.values.fold<int>(0, (v, e) => v + e.subtotal);
  DateTime? get selectedDay => _invoiceDay(invoiceDay.text);

  bool get validLines => cart.isNotEmpty && cart.values.every((e) => e.valid);
  bool get valid => validLines && selectedDay != null;
  late final String draftKey;
  bool restored = false;
  void remember() {
    if (posted || !mounted) return;
    w.saveDraft(
      draftKey,
      cart.isEmpty &&
              note.text.isEmpty &&
              number.text == automaticNumber &&
              invoiceDay.text == today
          ? null
          : {
              'note': note.text,
              if (brand.isNotEmpty) 'brand': brand,
              if (productId.isNotEmpty) 'product': productId,
              if (number.text != automaticNumber) 'number': number.text,
              'date': invoiceDay.text,
              'prices': {for (final e in cart.values) e.item.id: e.price.text},
              'cart': {
                for (final e in cart.values) e.item.id: e.controller.text,
              },
            },
    );
  }

  void update(VoidCallback mutation) {
    setState(mutation);
    remember();
  }

  Future<void> discardDraft() async {
    if (!await _confirmDiscard(context, w) || !mounted) return;
    update(() {
      for (final e in cart.values) {
        e.dispose();
      }
      cart.clear();
      number.text = automaticNumber;
      invoiceDay.text = today;
      note.clear();
      search.clear();
      brand = productId = '';
      cartTab = false;
      review = null;
      warning = '';
      restored = false;
    });
    w.flushDrafts();
  }

  @override
  void initState() {
    super.initState();
    draftKey = 'transfer:${w.branch.name}';
    if (w.drafts[draftKey] == null &&
        widget.initialBrand.isNotEmpty &&
        w.items.any(
          (i) => sameBrand(i.product.manufacturer, widget.initialBrand),
        )) {
      brand = widget.initialBrand;
    }
    automaticNumber = w.invoices.nextTransferNumber(w.book);
    today = date(DateTime.now());
    number.text = automaticNumber;
    invoiceDay.text = today;
    final data = w.drafts[draftKey];
    if (data is Map) {
      restored = true;
      note.text = data['note'] ?? '';
      final savedBrand = data['brand'] as String? ?? '';
      if (savedBrand.isNotEmpty &&
          w.items.any(
            (i) => i.qty > 0 && sameBrand(i.product.manufacturer, savedBrand),
          )) {
        brand = savedBrand;
        if (availableLots.any((i) => i.product.id == data['product'])) {
          productId = data['product'];
        }
      }
      number.text = data['number'] ?? automaticNumber;
      invoiceDay.text = data['date'] ?? today;
      final prices = data['prices'] as Map? ?? const {};
      final rows = data['cart'] as Map;
      for (final item in w.items) {
        if (rows.containsKey(item.id)) {
          cart[item.id] = _TransferEntry(item, priced: w.connected)
            ..controller.text = rows[item.id]
            ..price.text = prices[item.id] ?? '${item.price}';
        }
      }
      cartTab = cart.isNotEmpty;
    }
    note.addListener(remember);
    final selected = widget.selected;
    if (selected != null && selected.branch == w.branch) {
      if (selected.qty > 0) {
        cart.putIfAbsent(
          selected.id,
          () => _TransferEntry(selected, priced: w.connected),
        );
        remember();
        cartTab = true;
      } else {
        search.text = selected.ref;
        warning = t(
          'That lot is out of stock. Choose an available lot.',
          'Энэ цуврал үлдэгдэлгүй. Үлдэгдэлтэй цуврал сонгоно уу.',
        );
      }
    }
  }

  @override
  void dispose() {
    w.flushDrafts();
    search.dispose();
    note.dispose();
    number.dispose();
    invoiceDay.dispose();
    scan.dispose();
    resultScroll.dispose();
    for (final entry in cart.values) {
      entry.dispose();
    }
    super.dispose();
  }

  void remove(_TransferEntry entry) {
    update(() {
      cart.remove(entry.item.id);
      if (cart.isEmpty) cartTab = false;
      warning = '';
    });
    entry.dispose();
  }

  void adjust(_TransferEntry entry, int n) {
    update(() {
      entry.controller.value = TextEditingValue(
        text: '$n',
        selection: TextSelection.collapsed(offset: '$n'.length),
      );
      warning = '';
    });
  }

  void add(Item item, {bool scanned = false}) {
    final row = cart[item.id];
    if (row != null && row.units >= item.qty) {
      update(
        () => warning = t(
          'Only ${item.qty} available on ${item.shelf}.',
          '${item.shelf} дээр ${item.qty} ширхэг байна.',
        ),
      );
      return;
    }
    if (row != null) {
      adjust(row, row.units + 1);
    } else {
      update(() {
        cart[item.id] = _TransferEntry(item, priced: w.connected);
        warning = '';
      });
    }
    if (scanned) {
      search.clear();
      if (resultScroll.hasClients) resultScroll.jumpTo(0);
      scan.requestFocus();
    }
  }

  // The same selection limits both visible results and automatic scanner adds.
  // A filter never mutates the cart or hides other brands in the cart.
  Iterable<Item> get availableLots => w.items.where(
    (i) =>
        i.qty > 0 &&
        (brand.isEmpty || sameBrand(i.product.manufacturer, brand)),
  );

  List<Item> matchingLots(String query) => availableLots
      .where(
        (i) =>
            (productId.isEmpty || i.product.id == productId) &&
            matches(i, query),
      )
      .toList();

  void chooseFilter(String value, {required bool isBrand}) {
    if (resultScroll.hasClients) resultScroll.jumpTo(0);
    update(() {
      if (isBrand) {
        brand = value;
        productId = '';
      } else {
        productId = value;
      }
      search.clear();
      warning = '';
    });
  }

  void submitScan(String text) {
    if (text.trim().isEmpty) return;
    final q = text.trim().toLowerCase();
    final rows = matchingLots(q);
    final exact = rows
        .where(
          (i) =>
              [i.spec.barcode, i.ref, i.lot].any((v) => v.toLowerCase() == q),
        )
        .toList();
    final byLot = exact.where((i) => i.lot.toLowerCase() == q).toList();
    final choices =
        byLot.isNotEmpty && exact.every((i) => i.spec == byLot.first.spec)
        ? byLot
        : exact.isEmpty
        ? rows
        : exact;
    if (choices.length == 1) {
      add(choices.single, scanned: true);
    } else {
      update(
        () => warning = choices.isEmpty
            ? t(
                'No available stock for that code.',
                'Энэ кодоор үлдэгдэл олдсонгүй.',
              )
            : t(
                'Several matches. Choose the lot and shelf below.',
                'Цуврал болон тавиурыг сонгоно уу.',
              ),
      );
    }
  }

  void prepare() {
    if (!valid) return;
    FocusScope.of(context).unfocus();
    try {
      final next = (w.connected ? InvoiceBook() : w.invoices).prepareTransfer(
        stock: w.book,
        from: w.branch,
        number: w.connected ? null : number.text,
        invoiceDate: selectedDay,
        unitPrices: {
          for (final entry in cart.values) entry.item.id: entry.unitPrice!,
        },
        quantities: {
          for (final entry in cart.values) entry.item.id: entry.units,
        },
        note: note.text,
      );
      update(() {
        review = next;
        warning = '';
      });
    } on ArgumentError catch (error) {
      if (error.message == InvoiceBook.duplicateTransfer) {
        update(() {
          cartTab = true;
          warning = t(
            'That transfer number is already in use. Enter another number.',
            'Падааны дугаар давхардсан байна. Өөр дугаар оруулна уу.',
          );
        });
        return;
      }
      update(
        () => warning = t(
          'Check available quantities and the expiry of the receiving lot. No stock moved.',
          'Үлдэгдэл болон хүлээн авах цувралын хугацааг шалгана уу. Шилжүүлэг хийгдээгүй.',
        ),
      );
    } on StateError {
      update(
        () => warning = t(
          'This transfer is unavailable. Reopen the demo.',
          'Шилжүүлэг хийх боломжгүй байна. Жишээ горимд буцна уу.',
        ),
      );
    }
  }

  // Repeating a request whose reply was lost must not create a second order.
  final requestId = newRecordId();
  bool sending = false, uncertain = false;

  Future<void> send() async {
    if (posted || sending || review == null) return;
    setState(() => sending = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final number = await _savingOnline(
        context,
        w,
        (source) => ConnectedActions(source).transfer(
          [
            for (final e in cart.values)
              (item: e.item, quantity: e.units, price: e.unitPrice!),
          ],
          requestId: requestId,
          day: selectedDay!,
          note: note.text,
        ),
      );
      posted = true;
      w.saveDraft(draftKey, null);
      w.commit();
      if (!mounted) return;
      Navigator.pop(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            t(
              'Order $number saved. Open it in Transfers to dispatch.',
              '$number захиалга хадгалагдлаа. Шилжүүлэг хэсгээс нээж зарлага гаргана уу.',
            ),
          ),
        ),
      );
      unawaited(w.refreshInvoices());
    } on InvoiceSignInExpired {
      w.signOut();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        sending = false;
        uncertain = e is! WarehouseApiException || e.uncertain;
        warning = uncertain
            ? t(
                'The save is unconfirmed. Press Create order again: it will not be duplicated.',
                'Хадгалалт баталгаажаагүй. “Захиалга үүсгэх”-ийг дахин дарна уу, давхардахгүй.',
              )
            : _submissionError(w, e);
      });
    }
  }

  void post() {
    if (w.connected) {
      unawaited(send());
      return;
    }
    final draft = review;
    if (posted ||
        draft == null ||
        w.invoices.hasRemote ||
        w.branch != draft.invoice.from) {
      return;
    }
    posted = true;
    w.saveDraft(draftKey, null);
    w.book = draft.stock;
    w.invoices = draft.invoices;
    w.commit();
    Navigator.pop(context, draft.invoice);
  }

  Widget product(Item item) {
    final name = w.mn && item.product.mongolianName.isNotEmpty
        ? item.product.mongolianName
        : item.name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        label(name, weight: FontWeight.w700, lines: 2),
        gap(3),
        label(
          [item.ref, item.variant].where((s) => s.isNotEmpty).join(' · '),
          size: 12,
          color: indigo,
          lines: 2,
        ),
        gap(3),
        label(
          [
            if (item.lot.isNotEmpty) 'LOT ${item.lot}',
            t('Shelf ${item.shelf}', 'Тавиур ${item.shelf}'),
            if (item.expiry != null) date(item.expiry),
          ].join(' · '),
          size: 12,
          color: expired(item) ? red : muted,
          lines: 2,
        ),
      ],
    );
  }

  Widget brandPicker() {
    final stocked = <String, String>{};
    for (final item in w.items) {
      final name = item.product.manufacturer.trim();
      if (item.qty > 0 && name.isNotEmpty) {
        stocked.putIfAbsent(brandKey(name), () => name);
      }
    }
    // Keep aliases when available. Hiding a reference must not hide stocked lots.
    final options = <CatalogOption>[
      for (final entry in w.choices('manufacturer'))
        if (stocked.remove(brandKey(entry.value)) != null) entry,
      for (final name in stocked.values) CatalogOption(name),
    ];
    return _CatalogPicker(
      key: const ValueKey('transfer-brand'),
      id: 'transfer-brand',
      title: t('Brand', 'Брэнд'),
      hint: t('All brands', 'Бүх брэнд'),
      options: options,
      mn: w.mn,
      allowCustom: false,
      value: brand,
      onChoose: (v) => chooseFilter(v, isBrand: true),
    );
  }

  Widget productPicker() {
    final products = <Product, Set<String>>{};
    for (final item in availableLots) {
      (products[item.product] ??= <String>{}).addAll([
        item.ref,
        item.spec.barcode,
        item.lot,
        item.variant,
      ]);
    }
    return _CatalogPicker(
      key: const ValueKey('transfer-product'),
      id: 'transfer-product',
      scanner: w,
      title: t('Product', 'Бараа'),
      hint: t('All products', 'Бүх бараа'),
      options: [
        for (final MapEntry(key: p, value: codes) in products.entries)
          CatalogOption(
            p.id,
            en: p.name,
            mn: p.mongolianName.isEmpty ? p.name : p.mongolianName,
            aliases: [p.code, ...codes].join(' '),
          ),
      ],
      mn: w.mn,
      allowCustom: false,
      value: productId,
      onChoose: (v) => chooseFilter(v, isBrand: false),
    );
  }

  Widget picker() {
    final query = search.text.trim();
    final rows = matchingLots(query);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (MediaQuery.sizeOf(context).width < 780) ...[
          if (brand.isEmpty)
            brandPicker()
          else
            Row(
              children: [
                Expanded(flex: 6, child: productPicker()),
                gap(8),
                Expanded(flex: 5, child: brandPicker()),
              ],
            ),
          gap(10),
        ] else if (brand.isNotEmpty) ...[
          productPicker(),
          gap(10),
        ],
        TextField(
          key: const ValueKey('transfer-search'),
          controller: search,
          focusNode: scan,
          autofocus: MediaQuery.sizeOf(context).width >= 800,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.search,
          style: txt(14),
          onChanged: (_) {
            if (resultScroll.hasClients) resultScroll.jumpTo(0);
            update(() => warning = '');
          },
          onSubmitted: submitScan,
          decoration: InputDecoration(
            prefixIcon: ProductScanButton(
              w: w,
              key: const ValueKey('transfer-scan'),
              onCode: (code) {
                search.text = code;
                if (resultScroll.hasClients) resultScroll.jumpTo(0);
                update(() => warning = '');
                submitScan(code);
              },
            ),
            hintText: t(
              'Scan lot number, REF or product',
              'Цувралын дугаар, REF, бараа',
            ),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    onPressed: () {
                      update(() {
                        search.clear();
                        warning = '';
                      });
                      scan.requestFocus();
                    },
                    icon: const Icon(Icons.close_rounded, size: 17),
                  ),
          ),
        ),
        gap(10),
        label(
          t(
            '${rows.length} available lots',
            'Үлдэгдэлтэй ${rows.length} цуврал',
          ),
          color: muted,
          size: 12,
        ),
        gap(6),
        Expanded(
          child: rows.isEmpty
              ? Center(
                  child: label(
                    t('No stock found', 'Үлдэгдэл олдсонгүй'),
                    color: muted,
                  ),
                )
              : WarehousePages(
                  w: w,
                  id: 'transfer-lots',
                  rows: rows,
                  resetKey: (query, brand, productId),
                  bounded: true,
                  scrollController: resultScroll,
                  builder: (page) => ListView.separated(
                    controller: resultScroll,
                    itemCount: page.length,
                    separatorBuilder: (_, _) => Divider(height: 1, color: line),
                    itemBuilder: (c, index) {
                      final item = page[index];
                      final picked = cart[item.id]?.units ?? 0;
                      return Material(
                        color: picked > 0 ? soft : cardSurface,
                        borderRadius: radius(9),
                        child: InkWell(
                          key: ValueKey('transfer-add-${item.id}'),
                          onTap: () => add(item),
                          borderRadius: radius(9),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 13,
                            ),
                            child: Row(
                              children: [
                                Expanded(child: product(item)),
                                gap(7),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (picked > 0)
                                          label(
                                            '× $picked',
                                            size: 12,
                                            color: indigo,
                                            weight: FontWeight.w700,
                                          ),
                                        gap(3),
                                        Icon(
                                          Icons.add_circle_outline_rounded,
                                          color: indigo,
                                          size: 21,
                                        ),
                                      ],
                                    ),
                                    gap(6),
                                    label(
                                      t('${item.qty} left', '${item.qty} ш'),
                                      size: 12,
                                      color: muted,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  Widget entry(_TransferEntry e) {
    final item = e.item;
    return Container(
      key: ValueKey('transfer-line-${item.id}'),
      padding: const EdgeInsets.all(11),
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: cardSurface,
        borderRadius: radius(12),
        border: Border.all(color: e.valid ? line : red),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: product(item)),
              IconButton(
                key: ValueKey('transfer-remove-${item.id}'),
                icon: Icon(
                  Icons.delete_outline_rounded,
                  size: 20,
                  color: muted,
                ),
                tooltip: t('Remove', 'Хасах'),
                onPressed: () => remove(e),
              ),
            ],
          ),
          gap(10),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    onPressed: e.units > 1
                        ? () => adjust(e, e.units - 1)
                        : null,
                    tooltip: t('Decrease', 'Хасах'),
                    icon: const Icon(Icons.remove_rounded, size: 18),
                  ),
                  SizedBox(
                    width: 76,
                    child: TextField(
                      key: ValueKey('transfer-qty-${item.id}'),
                      controller: e.controller,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      style: txt(14, FontWeight.w700),
                      textAlign: TextAlign.center,
                      decoration: InputDecoration(
                        labelText: t('Qty', 'Тоо'),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 11,
                        ),
                      ),
                      onChanged: (_) => update(() => warning = ''),
                    ),
                  ),
                  IconButton(
                    onPressed: e.units < item.qty
                        ? () => adjust(e, e.units + 1)
                        : null,
                    tooltip: t('Increase', 'Нэмэх'),
                    icon: const Icon(Icons.add_rounded, size: 18),
                  ),
                ],
              ),
              label(
                e.validUnits
                    ? t(
                        'Left after transfer · ${item.qty - e.units}',
                        'Шилжүүлсний дараа · ${item.qty - e.units}',
                      )
                    : t('Enter 1–${item.qty}', '1–${item.qty} оруулна уу'),
                color: e.validUnits ? muted : red,
                size: 12,
                lines: 2,
              ),
            ],
          ),
          gap(13),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: ValueKey('transfer-price-${item.id}'),
                  controller: e.price,
                  keyboardType: TextInputType.number,
                  style: txt(14, FontWeight.w700),
                  decoration: InputDecoration(
                    labelText: t('Unit price', 'Нэгж үнэ'),
                    floatingLabelBehavior: FloatingLabelBehavior.always,
                    suffixText: 'MNT',
                    suffixStyle: txt(11, FontWeight.w600, muted),
                    isDense: true,
                    errorText: e.validPrice
                        ? null
                        : '${e.priced ? 1 : 0}–${nf.format(StockBook.maxPrice)}',
                  ),
                  onChanged: (_) => update(() => warning = ''),
                ),
              ),
              gap(10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    label(t('Subtotal', 'Дүн'), size: 12, color: muted),
                    gap(2),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        e.valid ? cash(e.subtotal) : '—',
                        style: txt(14, FontWeight.w700),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> chooseDay() async {
    final day = await _pickWarehouseDay(
      context,
      w,
      t('Invoice date', 'Падааны огноо'),
      invoiceDay.text,
    );
    if (mounted && day != null) {
      update(() {
        invoiceDay.text = receiptDay(day);
        warning = '';
      });
    }
  }

  Widget invoiceFields() => LayoutBuilder(
    builder: (context, bounds) {
      final width = bounds.maxWidth < 360
          ? bounds.maxWidth
          : (bounds.maxWidth - 10) / 2;
      return Wrap(
        spacing: 10,
        runSpacing: 14,
        children: [
          if (!w.connected)
            SizedBox(
              width: width,
              child: TextField(
                key: const ValueKey('transfer-number'),
                controller: number,
                style: txt(14, FontWeight.w600),
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: t('Invoice number', 'Падааны дугаар'),
                  hintText: automaticNumber,
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                  suffixIcon: number.text == automaticNumber
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.refresh_rounded, size: 19),
                          tooltip: t(
                            'Use automatic number',
                            'Автомат дугаар ашиглах',
                          ),
                          onPressed: () => update(() {
                            number.text = automaticNumber;
                            warning = '';
                          }),
                        ),
                ),
                onChanged: (_) => update(() => warning = ''),
              ),
            ),
          SizedBox(
            width: width,
            child: TextField(
              key: const ValueKey('transfer-date'),
              controller: invoiceDay,
              keyboardType: TextInputType.datetime,
              style: txt(14, FontWeight.w600),
              decoration: InputDecoration(
                labelText: t('Invoice date', 'Падааны огноо'),
                hintText: 'YYYY-MM-DD',
                errorText: selectedDay == null
                    ? t('Use YYYY-MM-DD', 'ЖЖЖЖ-СС-ӨӨ')
                    : null,
                suffixIcon: IconButton(
                  icon: const Icon(Icons.calendar_month_outlined, size: 19),
                  onPressed: chooseDay,
                  tooltip: t('Choose date', 'Огноо сонгох'),
                ),
              ),
              onChanged: (_) => update(() => warning = ''),
            ),
          ),
        ],
      );
    },
  );

  Widget basket() => ListView(
    key: const PageStorageKey('transfer-cart-list'),
    padding: const EdgeInsets.only(top: 8),
    children: [
      invoiceFields(),
      gap(15),
      if (cart.isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 32),
          child: Text(
            t(
              'Choose a product and lot to start.',
              'Бараа болон цувралаа сонгоно уу.',
            ),
            style: txt(14, FontWeight.w500, muted),
            textAlign: TextAlign.center,
          ),
        )
      else
        WarehousePages(
          w: w,
          id: 'transfer-cart',
          rows: cart.values.toList(),
          resetKey: w.branch,
          followAppends: true,
          builder: (page) =>
              Column(children: [for (final row in page) entry(row)]),
        ),
      gap(7),
      TextField(
        controller: note,
        key: const ValueKey('transfer-note'),
        style: txt(14),
        maxLines: 2,
        minLines: 1,
        decoration: InputDecoration(
          labelText: t('Note (optional)', 'Тайлбар (заавал биш)'),
        ),
      ),
    ],
  );

  Widget reviewPage(WarehouseInvoice invoice) => ListView(
    key: const ValueKey('transfer-summary'),
    children: [
      Text(
        w.connected
            ? date(invoice.time)
            : '${invoice.number}  ·  ${date(invoice.time)}',
        style: txt(15, FontWeight.w700),
      ),
      gap(10),
      Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(color: soft, borderRadius: radius(10)),
        child: Text(
          w.connected
              ? t(
                  'Save the selected lots and expiry dates for ${w.branchName} to ${w.destination}. Review the order in Transfers before dispatch. Stock moves only when dispatched.',
                  '${w.branchName} салбараас ${w.destination} салбарт илгээх цуврал, дуусах хугацааг хадгална. Зарлага гаргахын өмнө Шилжүүлэг хэсгээс шалгана уу. Илгээхэд үлдэгдэл шилжинэ.',
                )
              : t(
                  'Confirm to deduct stock from ${w.branchName} and receive it at ${w.destination} in one invoice.',
                  'Баталгаажуулснаар ${w.branchName} салбараас хасаж, ${w.destination} салбарт нэг падаанаар орлогод авна.',
                ),
          style: txt(14, FontWeight.w500, indigo),
        ),
      ),
      gap(14),
      WarehousePages(
        w: w,
        id: 'transfer-review',
        rows: invoice.lines.indexed.toList(),
        resetKey: invoice.number,
        builder: (page) => Column(
          children: [
            for (final (index, l) in page) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        label(
                          '${index + 1}. ${l.name}',
                          size: 15,
                          weight: FontWeight.w700,
                          lines: 3,
                        ),
                        gap(4),
                        label(
                          '${l.ref} · ${l.variant}',
                          color: indigo,
                          lines: 2,
                        ),
                        gap(5),
                        Text(
                          '${l.quantity} × ${cash(l.price)} = ${cash(l.total)}',
                          style: txt(14, FontWeight.w700),
                        ),
                        gap(5),
                        Text(
                          [
                            if (l.lot.isNotEmpty) 'LOT ${l.lot}',
                            if (l.expiry != null) date(l.expiry),
                            t(
                              'Shelf ${l.sourceShelf} to ${l.shelf}',
                              'Тавиур ${l.sourceShelf} → ${l.shelf}',
                            ),
                          ].join('  ·  '),
                          style: txt(13, FontWeight.w500, muted),
                        ),
                      ],
                    ),
                  ),
                  gap(9),
                  badge('× ${l.quantity}', indigo),
                ],
              ),
              Divider(height: 26, color: line),
            ],
          ],
        ),
      ),
      if (invoice.note.isNotEmpty)
        Text(invoice.note, style: txt(13, FontWeight.w500, muted)),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final invoice = review?.invoice;
    final small = MediaQuery.sizeOf(context).width < 780;
    final pad = small ? 12.0 : 20.0;
    final basketTitle = t('Cart (${cart.length})', 'Сагс (${cart.length})');
    return Dialog(
      insetPadding: EdgeInsets.all(small ? 7 : 24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1030, maxHeight: 790),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 10, 7, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        label(
                          invoice == null
                              ? t('New transfer', 'Шилжүүлэг хийх')
                              : w.connected
                              ? t('Review transfer', 'Шилжүүлэг шалгах')
                              : t(
                                  'Review ${invoice.number}',
                                  'Падаан ${invoice.number}',
                                ),
                          size: 18,
                          weight: FontWeight.w700,
                        ),
                        gap(4),
                        Row(
                          children: [
                            label(
                              w.branchName,
                              size: 13,
                              color: indigo,
                              weight: FontWeight.w700,
                            ),
                            gap(6),
                            Icon(
                              Icons.arrow_forward_rounded,
                              color: indigo,
                              size: 16,
                            ),
                            gap(6),
                            label(
                              w.destination,
                              size: 13,
                              color: indigo,
                              weight: FontWeight.w700,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (!small && invoice == null) ...[
                    SizedBox(width: 245, child: brandPicker()),
                    gap(12),
                  ],
                  IconButton(
                    tooltip: t('Cancel', 'Болих'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: line),
            if (restored && invoice == null)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: pad),
                child: _RestoredNotice(w, discardDraft),
              ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.all(pad),
                child: invoice != null
                    ? reviewPage(invoice)
                    : small
                    ? Column(
                        children: [
                          Row(
                            children: [
                              for (final tab in [false, true])
                                Expanded(
                                  child: TextButton(
                                    key: ValueKey(
                                      tab
                                          ? 'transfer-cart-tab'
                                          : 'transfer-products-tab',
                                    ),
                                    style: TextButton.styleFrom(
                                      backgroundColor: cartTab == tab
                                          ? soft
                                          : cardSurface,
                                    ),
                                    onPressed: () {
                                      FocusScope.of(context).unfocus();
                                      update(() => cartTab = tab);
                                    },
                                    child: Text(
                                      tab
                                          ? basketTitle
                                          : t('Products', 'Бараа'),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          gap(6),
                          Expanded(child: cartTab ? basket() : picker()),
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: picker()),
                          VerticalDivider(width: 35, color: line),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                label(
                                  basketTitle,
                                  size: 16,
                                  weight: FontWeight.w700,
                                ),
                                gap(12),
                                Expanded(child: basket()),
                              ],
                            ),
                          ),
                        ],
                      ),
              ),
            ),
            Divider(height: 1, color: line),
            if (warning.isNotEmpty)
              Padding(
                padding: EdgeInsets.fromLTRB(pad, 7, pad, 0),
                child: label(warning, color: red, size: 12, lines: 3),
              ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: pad, vertical: 10),
              child: Row(
                children: [
                  if (invoice != null && !sending && !uncertain)
                    TextButton(
                      onPressed: () => update(() {
                        review = null;
                        cartTab = true;
                      }),
                      child: Text(t('Edit', 'Засах')),
                    ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        label(
                          t('$quantity units', '$quantity ш'),
                          size: 12,
                          color: muted,
                        ),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            validLines ? cash(invoice?.total ?? total) : '—',
                            key: const ValueKey('transfer-total'),
                            style: txt(15, FontWeight.w700),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (invoice == null)
                    FilledButton(
                      key: const ValueKey('transfer-review'),
                      onPressed: valid ? prepare : null,
                      child: Text(t('Review', 'Шалгах')),
                    )
                  else
                    FilledButton(
                      key: const ValueKey('transfer-post'),
                      onPressed: sending ? null : post,
                      child: Text(
                        w.connected
                            ? t('Create order', 'Захиалга үүсгэх')
                            : t('Transfer', 'Шилжүүлэх'),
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
