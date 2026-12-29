part of 'main.dart';

class _CountDialog extends StatefulWidget {
  const _CountDialog({
    super.key,
    required this.onSwitch,
    required this.w,
    required this.spec,
    required this.item,
    required this.totals,
    required this.entry,
    this.correction = false,
    this.lockedShelf,
    this.recount = false,
    this.issue,
    this.issueField,
  }) : assert(!correction || (entry != null && item != null));
  final bool correction, recount;
  final String? lockedShelf;
  final String? issue, issueField;
  final CountEntry? entry;
  final VoidCallback? onSwitch;
  final Workspace w;
  final Variant spec;
  final Item? item;
  final _LotTotals totals;
  @override
  State<_CountDialog> createState() => _CountDialogState();
}

class _CountDialogState extends State<_CountDialog> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  Item? get item => widget.item;
  late final int recorded, previousMinimum, movements;
  late final String? previousShelf, previousLocationId;
  late final List<CatalogOption> shelfOptions;
  bool get fresh => item == null;
  // A reviewer edits an isolated proposal. A missing lot on the original
  // receipt must stay blank when the reviewer elects to keep its details.
  late final String defaultLot = widget.correction
      ? widget.entry!.lot
      : w.counts.defaultLot(w, item);
  late final String formKey;
  late final Branch branch;
  late final TextEditingController minimum;
  late final num? originalNet, originalGross;
  final saleNet = TextEditingController(), saleGross = TextEditingController();
  final lot = TextEditingController(),
      expiry = TextEditingController(),
      amount = TextEditingController();
  String shelf = '', note = '';
  bool seeDetails = false;
  String? error, errorField;
  int? get counted => RegExp(r'^\d{1,6}$').hasMatch(amount.text)
      ? int.parse(amount.text)
      : null;
  String get lotCode => lot.text.trim().isEmpty ? defaultLot : lot.text.trim();
  @override
  void initState() {
    super.initState();
    branch = w.branch;
    final entry = widget.entry;
    formKey =
        'count:${branch.name}:${entry?.id ?? item?.id ?? "new-${widget.spec.id}"}';
    recorded = item?.qty ?? 0;
    previousMinimum = item?.minimum ?? 0;
    previousShelf = item?.shelf;
    final source = w.connected ? w.remote : null;
    previousLocationId = item == null ? null : source?.locationIdForItem(item!);
    shelfOptions = [
      if (previousShelf == '')
        const CatalogOption('', en: 'Unassigned', mn: 'Оноогоогүй'),
      // A locked scan never opens the move picker. Avoid sorting the whole
      // branch directory again on each product scan.
      if (widget.lockedShelf == null)
        for (final s in w.shelves)
          if (!w.connected ||
              s == previousShelf ||
              (source != null &&
                  item != null &&
                  _countShelfAllowed(source, item!, s)))
            CatalogOption(s, aliases: w.locations.warehouseFor(branch, s)),
    ];
    movements = item == null
        ? 0
        : w.log.where((m) => m.itemId == item!.id).length;
    final data = widget.correction ? null : w.drafts[formKey];
    final savedShelf = data?['shelf'] ?? entry?.shelf ?? previousShelf ?? '';
    final savedSource = data == null
        ? entry?.previousLocationId
        : data['previousLocationId'];
    final savedDestination = data == null
        ? entry?.destinationLocationId
        : data['destinationLocationId'];
    originalNet = widget.correction
        ? entry!.originalNetPrice
        : _countNet(w, widget.spec, item);
    originalGross = readOriginalGross(source);
    final changed =
        !widget.correction &&
        !fresh &&
        ((savedSource != null && savedSource != previousLocationId) ||
            (savedDestination != null &&
                savedDestination != source?.locationId(savedShelf)) ||
            (entry != null &&
                (recorded != entry.before ||
                    item!.lot != entry.lot ||
                    item!.expiry != entry.expiry ||
                    item!.price != entry.price ||
                    (entry.netPrice != null &&
                        originalNet != entry.originalNetPrice) ||
                    previousShelf != entry.previousShelf ||
                    movements != entry.movements ||
                    previousMinimum != entry.previousMinimum)) ||
            (data != null &&
                (data['before'] != recorded ||
                    (data['previousShelf'] ?? data['shelf']) != previousShelf ||
                    (data['observations'] == true &&
                        (data['sourceLot'] != item!.lot ||
                            data['sourceExpiry'] != receiptDay(item!.expiry) ||
                            data['originalNet'] != originalNet ||
                            data['sourceCost'] != item!.price)) ||
                    data['movements'] != movements ||
                    data['previousMinimum'] != previousMinimum)));
    minimum = TextEditingController(
      text: changed
          ? previousMinimum.toString()
          : data?['minimum'] ??
                entry?.minimum.toString() ??
                item?.minimum.toString() ??
                '',
    );
    shelf = changed ? previousShelf! : savedShelf;
    // Old existing-lot drafts stored empty hidden controls. Read their
    // original receipt values until an observation has actually been entered.
    final restore =
        !changed && data != null && (fresh || data['observations'] == true);
    lot.text = restore
        ? (data['lot'] ?? '')
        : changed
        ? item!.lot
        : entry?.reportLot ?? item?.lot ?? '';
    expiry.text = restore
        ? (data['expiry'] ?? '')
        : changed
        ? receiptDay(item!.expiry)
        : entry?.reportExpiry ?? receiptDay(item?.expiry);
    final net = changed ? originalNet : entry?.netPrice ?? originalNet;
    saleNet.text = !changed && data?['saleNet'] != null
        ? data['saleNet']
        : net == null
        ? ''
        : receiptDecimal(net);
    saleGross.text = !changed && data?['saleGross'] != null
        ? data['saleGross']
        : originalGross != null && originalNet != null && net == originalNet
        ? receiptDecimal(originalGross!)
        : !changed && entry?.grossPrice != null
        ? receiptDecimal(entry!.grossPrice!)
        : convertPrice(saleNet.text, true);
    amount.text = changed || widget.recount
        ? ''
        : data?['amount'] ?? entry?.quantity.toString() ?? '';
    note = data?['note'] ?? entry?.note ?? '';
    error = widget.issue;
    errorField = widget.issueField;
    seeDetails =
        widget.lockedShelf != null &&
        (data != null || entry?.detailsChanged == true || lotCode != item?.lot);
    if (changed || widget.recount) {
      errorField = 'quantity';
      error = t(
        'Stock changed. Recount this lot.',
        'Үлдэгдэл өөрчлөгдсөн. Энэ цувралыг дахин тоолно уу.',
      );
    }
  }

  void remember() {
    if (widget.correction) return;
    w.saveDraft(formKey, {
      'item': item?.id,
      'variant': widget.spec.id,
      'ref': widget.spec.ref,
      'entry': widget.entry?.id,
      'minimum': minimum.text,
      'shelf': shelf,
      'previousShelf': previousShelf,
      'previousLocationId': previousLocationId,
      'destinationLocationId': w.remote?.locationId(shelf),
      'observations': true,
      'originalNet': originalNet,
      'sourceLot': item?.lot,
      'sourceExpiry': receiptDay(item?.expiry),
      'sourceCost': item?.price,
      'saleNet': saleNet.text,
      'saleGross': saleGross.text,
      'lot': lot.text,
      'expiry': expiry.text,
      'amount': amount.text,
      'note': note,
      'before': recorded,
      'movements': movements,
      'previousMinimum': previousMinimum,
    });
  }

  @override
  void dispose() {
    for (final c in [minimum, lot, expiry, amount, saleNet, saleGross]) {
      c.dispose();
    }
    super.dispose();
  }

  void showError(String en, String mn, [String? field]) => setState(() {
    if (field != 'quantity') seeDetails = true;
    error = t(en, mn);
    errorField = field;
  });

  // POS stock can have zero net and a nonzero gross. Only the original
  // stored pair is authoritative. A discounted sale price isn't a baseline.
  num? readOriginalGross(ConnectedStock? source) {
    if (source == null || item == null) return null;
    final row = source.stockData(item!);
    for (final key in const [
      'gross_unit_price',
      'grossUnitPrice',
      'base_price',
      'basePrice',
    ]) {
      final amount = priceValue(row[key]?.toString() ?? '');
      if (amount != null) return amount;
    }
    return null;
  }

  void restorePrice() {
    saleNet.text = originalNet == null ? '' : receiptDecimal(originalNet!);
    saleGross.text = originalGross == null || originalNet == null
        ? convertPrice(saleNet.text, true)
        : receiptDecimal(originalGross!);
    if (errorField == 'price') error = null;
  }

  void keepReceipt() {
    final entry = widget.entry!;
    setState(() {
      lot.text = entry.lot;
      expiry.text = receiptDay(entry.expiry);
      restorePrice();
      if (const {'lot', 'expiry', 'price', 'receipt'}.contains(errorField)) {
        error = null;
      }
    });
  }

  // A single message stays visible in the footer even on a phone. Mark the
  // matching input without reserving space for a second copy of that text.
  Widget mark(String name, Widget child) => DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: radius(10),
      border: error != null && errorField == name
          ? Border.all(color: red, width: 2)
          : null,
    ),
    child: child,
  );

  void save() {
    final locked = widget.lockedShelf;
    if (locked != null &&
        (!Locations.same(shelf, locked) ||
            item == null ||
            !Locations.same(item!.shelf, locked) ||
            (w.connected &&
                (w.remote == null ||
                    w.onlineBusy ||
                    w.onlineError.isNotEmpty ||
                    !w.remote!.stockAvailable ||
                    !w.remote!.shelvesAvailable ||
                    w.remote!.locationId(locked) != previousLocationId)))) {
      showError(
        'Shelf changed. Check this lot in Stock count.',
        'Тавиур өөрчлөгдсөн. Энэ цувралыг Тооллого хэсэгт шалгана уу.',
        'shelf',
      );
      return;
    }
    final snapshot = widget.correction ? widget.entry : null;
    final quantity = counted;
    final low = int.tryParse(minimum.text.isEmpty ? '0' : minimum.text);
    if (quantity == null || quantity < 0 || quantity > StockBook.maxQuantity) {
      showError(
        'Enter the quantity you counted, including zero.',
        'Тоолсон тоогоо оруулна уу. Хоосон бол 0 гэж оруулна.',
        'quantity',
      );
      return;
    }
    if (low == null || low < 0 || low > StockBook.maxQuantity) {
      showError(
        'Check the minimum quantity.',
        'Доод хэмжээг шалгана уу.',
        'minimum',
      );
      return;
    }
    if (w.branch != branch ||
        (snapshot != null &&
            (item == null ||
                snapshot.itemId != item!.id ||
                snapshot.variantId != widget.spec.id ||
                snapshot.before != recorded ||
                snapshot.lot != item!.lot ||
                snapshot.expiry != item!.expiry ||
                snapshot.price != item!.price ||
                snapshot.previousShelf != previousShelf ||
                (snapshot.previousLocationId != null &&
                    snapshot.previousLocationId != previousLocationId))) ||
        !w.book.variants.contains(widget.spec) ||
        (!fresh &&
            (!w.items.contains(item) ||
                _countNet(w, widget.spec, item) != originalNet))) {
      showError(
        'Stock has changed. Reopen the count.',
        'Үлдэгдэл өөрчлөгдсөн тул тооллогыг дахин нээнэ үү.',
        'receipt',
      );
      return;
    }
    try {
      final sale = priceValue(saleNet.text);
      final gross = priceValue(saleGross.text);
      if (sale != null &&
          sale == originalNet &&
          originalGross != null &&
          gross != originalGross) {
        showError(
          'The net price is unchanged. Keep the original gross price of ${_invoiceMagnitude(originalGross!)} MNT or edit the net price.',
          'НӨАТ-гүй үнэ өөрчлөгдөөгүй. НӨАТ-тай үнийг ${_invoiceMagnitude(originalGross!)} ₮ хэвээр үлдээх эсвэл НӨАТ-гүй үнийг засна уу.',
          'price',
        );
        return;
      }
      if ((saleNet.text.trim().isNotEmpty ||
              saleGross.text.trim().isNotEmpty ||
              originalNet != null) &&
          (sale == null ||
              sale > StockBook.maxPrice ||
              gross == null ||
              (sale != originalNet &&
                  (gross - sale * (100 + vatPercent) / 100).abs() > 0.00551))) {
        showError(
          'Enter a valid sale price in MNT.',
          'Борлуулах үнийг төгрөгөөр зөв оруулна уу.',
          'price',
        );
        return;
      }
      final printed = expiry.text.trim();
      final observedDay = _invoiceDay(printed);
      if (printed.isNotEmpty && observedDay == null) {
        showError(
          'Use a valid expiry date in YYYY-MM-DD format.',
          'Дуусах хугацааг YYYY-MM-DD хэлбэрээр зөв оруулна уу.',
          'expiry',
        );
        return;
      }
      final observedLot = lotCode;
      if (observedLot.length > 512 ||
          observedLot.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
        showError(
          'Enter a lot number on one line, up to 512 characters.',
          'Цувралын дугаарыг нэг мөрөнд 512 хүртэл тэмдэгтээр оруулна уу.',
          'lot',
        );
        return;
      }
      if (!fresh && observedLot != item!.lot) {
        if (w.items.any(
          (other) =>
              other.spec == widget.spec &&
              Locations.same(other.lot, observedLot),
        )) {
          showError(
            widget.correction
                ? 'This lot already exists. Enter a different number or keep the original lot.'
                : 'This lot exists. Use Choose lot to count its own balance.',
            widget.correction
                ? 'Цуврал бүртгэлтэй байна. Өөр дугаар оруулах эсвэл эх дугаарыг хэвээр үлдээнэ үү.'
                : 'Цуврал бүртгэлтэй байна. Цуврал сонгох товчоор тухайн үлдэгдлийг сонгоно уу.',
            'lot',
          );
          return;
        }
      }
      if (!fresh && !Locations.same(previousShelf!, shelf)) {
        if (shelf.isEmpty || !shelfOptions.any((s) => s.value == shelf)) {
          showError(
            'Choose a registered shelf in the same warehouse.',
            'Нэг агуулахын бүртгэлтэй тавиурыг сонгоно уу.',
            'shelf',
          );
          return;
        }
        final source = w.remote;
        if (source != null &&
            w.items.any(
              (other) =>
                  source.stockId(other) == source.stockId(item!) &&
                  Locations.same(other.shelf, shelf),
            )) {
          showError(
            'This lot is already on that shelf. Enter the final quantity on each shelf.',
            'Уг цуврал энэ тавиур дээр байна. Тавиур бүрийн эцсийн тоог оруулна уу.',
            'shelf',
          );
          return;
        }
      }
      DateTime? day = item?.expiry;
      int cost = item?.price ?? 0;
      if (fresh) {
        if (shelf.isEmpty) {
          showError('Choose a shelf.', 'Тавиур сонгоно уу.', 'shelf');
          return;
        }
        final code = lotCode;
        final known = w.items.where(
          (i) => i.spec == widget.spec && Locations.same(i.lot, code),
        );
        if (known.any((i) => Locations.same(i.shelf, shelf))) {
          showError(
            'This lot is already on $shelf. Count its existing row.',
            'Энэ цуврал $shelf дээр бүртгэлтэй. Бүртгэлтэй мөрийг тоолно уу.',
            'shelf',
          );
          return;
        }

        final sameLot = w.counts
            .draft(branch)
            .where(
              (e) =>
                  e.id != widget.entry?.id &&
                  e.variantId == widget.spec.id &&
                  Locations.same(e.lot, code),
            )
            .firstOrNull;
        day = printed.isEmpty
            ? known.firstOrNull?.expiry ?? sameLot?.expiry
            : observedDay;
        if (known.any((i) => i.expiry != day)) {
          showError(
            'The expiry differs from this lot on another shelf. Check the printed dates.',
            'Энэ цувралын хугацаа өөр тавиурын бүртгэлтэй зөрж байна.',
            'expiry',
          );
          return;
        }
        // A new demo shelf inherits the original lot's cost. Ignore any
        // hidden cost input left in an old unfinished count form.
        final staged = widget.entry;
        cost =
            known.firstOrNull?.price ??
            sameLot?.price ??
            (staged != null && Locations.same(staged.lot, code)
                ? staged.price
                : 0);
      }
      final now = DateTime.now();
      final entry = CountEntry(
        id: widget.entry?.id ?? item?.id ?? 'new-${now.microsecondsSinceEpoch}',
        variantId: widget.spec.id,
        itemId: item?.id,
        name: [
          widget.spec.product.name,
          widget.spec.label,
        ].where((v) => v.isNotEmpty).join(' · '),
        ref: widget.spec.ref,
        shelf: shelf,
        previousShelf: previousShelf,
        previousLocationId: previousLocationId,
        destinationLocationId: w.remote?.locationId(shelf),
        lot: item?.lot ?? lotCode,
        expiry: day,
        price: cost,
        observedLot: !fresh && observedLot != item!.lot ? observedLot : null,
        observedExpiry:
            !fresh && receiptDay(observedDay) != receiptDay(item!.expiry)
            ? receiptDay(observedDay)
            : null,
        originalNetPrice: originalNet,
        netPrice: sale,
        grossPrice: gross,
        minimum: low,
        previousMinimum: previousMinimum,
        before: recorded,
        movements: movements,
        quantity: quantity,
        note: note.trim(),
        time: now,
      );
      if (!widget.correction) {
        w.counts.stage(w, entry);
        w.saveDraft(formKey, null);
        w.commit();
      }
      Navigator.pop(context, entry);
    } on StateError catch (e) {
      showError(e.message, e.message);
    } on ArgumentError {
      showError(
        'Review this shelf, lot and quantities.',
        'Тавиур, цуврал болон тоогоо шалгана уу.',
      );
    }
  }

  num? priceValue(String text) {
    final value = text.trim();
    if (!RegExp(r'^\d+(?:\.\d+)?$').hasMatch(value)) return null;
    final result = num.tryParse(value);
    return result != null && result.isFinite && result >= 0 ? result : null;
  }

  String convertPrice(String text, bool toGross) {
    final value = priceValue(text);
    if (value == null || value > StockBook.maxPrice * 2) return '';
    final converted = toGross
        ? value * (100 + vatPercent) / 100
        : value * 100 / (100 + vatPercent);
    return receiptDecimal((converted * 100).round() / 100);
  }

  Widget saleField(bool gross) => mark(
    'price',
    TextField(
      key: ValueKey(gross ? 'count-sale-gross' : 'count-sale-net'),
      controller: gross ? saleGross : saleNet,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      textInputAction: TextInputAction.next,
      style: txt(14),
      decoration: InputDecoration(
        floatingLabelBehavior: FloatingLabelBehavior.always,
        labelText: gross
            ? t('Sale incl. VAT ($vatPercent%)', 'НӨАТ-тай үнэ ($vatPercent%)')
            : t('Sale excl. VAT', 'НӨАТ-гүй үнэ'),
        suffixText: 'MNT',
        hintText: '—',
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 11,
          vertical: 15,
        ),
      ),
      onChanged: (s) => setState(() {
        final original = gross ? originalGross : originalNet;
        final paired = gross ? originalNet : originalGross;
        (gross ? saleNet : saleGross).text =
            original != null && paired != null && priceValue(s) == original
            ? receiptDecimal(paired)
            : convertPrice(s, !gross);
        error = null;
        remember();
      }),
    ),
  );

  Widget field(
    String id,
    String title,
    TextEditingController controller, {
    bool numeric = false,
    String? hint,
    Widget? suffix,
  }) => mark(
    switch (id) {
      'count-lot' => 'lot',
      'count-expiry' => 'expiry',
      'amount' => 'quantity',
      _ => 'minimum',
    },
    TextField(
      key: ValueKey(id),
      controller: controller,
      style: txt(14),

      keyboardType: numeric ? TextInputType.number : TextInputType.text,
      textInputAction: TextInputAction.next,
      inputFormatters: numeric
          ? [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ]
          : [],
      decoration: InputDecoration(
        labelText: title,
        hintText: hint,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 11,
          vertical: 15,
        ),
        floatingLabelBehavior: hint == null
            ? FloatingLabelBehavior.auto
            : FloatingLabelBehavior.always,
        suffixIcon: suffix,
      ),
      onChanged: (_) => setState(() {
        error = null;
        remember();
      }),
    ),
  );
  Widget group(Widget first, Widget second) => LayoutBuilder(
    builder: (c, b) => b.maxWidth < 330
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, gap(13), second],
          )
        : Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: first),
              gap(12),
              Expanded(child: second),
            ],
          ),
  );

  Widget quickQuantity() {
    final value = counted ?? 0;
    void adjust(int delta) {
      final next = (value + delta).toString();
      setState(() {
        amount.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        );
        error = null;
        remember();
      });
    }

    Widget step(bool plus) => IconButton.filledTonal(
      key: ValueKey(plus ? 'scan-increment' : 'scan-decrement'),
      tooltip: plus
          ? t('Add one', 'Нэгийг нэмэх')
          : t('Subtract one', 'Нэгийг хасах'),
      icon: Icon(plus ? Icons.add_rounded : Icons.remove_rounded, size: 26),
      style: IconButton.styleFrom(
        minimumSize: const Size.square(50),
        shape: RoundedRectangleBorder(borderRadius: radius(12)),
      ),
      onPressed: (plus ? value < StockBook.maxQuantity : value > 0)
          ? () => adjust(plus ? 1 : -1)
          : null,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        label(
          t('Counted quantity', 'Тоолсон тоо'),
          size: 14,
          weight: FontWeight.w700,
        ),
        gap(8),
        Row(
          children: [
            step(false),
            gap(8),
            Expanded(
              child: mark(
                'quantity',
                TextField(
                  key: const ValueKey('amount'),
                  controller: amount,
                  autofocus: true,
                  textAlign: TextAlign.center,
                  style: txt(23, FontWeight.w800),
                  keyboardType: TextInputType.number,
                  textInputAction: TextInputAction.done,
                  // Do not turn a second scan into a truncated quantity.
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    hintText: '—',
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 13,
                    ),
                  ),
                  onChanged: (_) => setState(() {
                    error = null;
                    remember();
                  }),
                  onSubmitted: (_) => save(),
                ),
              ),
            ),
            gap(8),
            step(true),
          ],
        ),
      ],
    );
  }

  Future<void> chooseDate() async {
    final day = await _pickWarehouseDay(
      context,
      w,
      t('Expiry date', 'Дуусах огноо'),
      expiry.text,
    );
    if (mounted && day != null) {
      setState(() {
        expiry.text = date(day);
        remember();
        error = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.spec;
    final change = counted == null ? null : counted! - recorded;
    final previous = widget.totals.last;
    final incoming = widget.totals.received;
    return _Sheet(
      title: widget.lockedShelf != null
          ? widget.lockedShelf!
          : widget.correction
          ? t('Correct count line', 'Тооллогын мөр засах')
          : fresh
          ? t('Count new lot / shelf', 'Шинэ цуврал / тавиур тоолох')
          : t('Stock count', 'Тооллого'),
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null) ...[
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 64),
              child: SingleChildScrollView(
                child: Semantics(
                  liveRegion: true,
                  child: Text(error!, style: txt(13, FontWeight.w600, red)),
                ),
              ),
            ),
            gap(8),
          ],
          FilledButton(
            key: const ValueKey('confirm-operation'),
            style: widget.lockedShelf == null
                ? null
                : FilledButton.styleFrom(minimumSize: const Size(48, 54)),
            onPressed: save,
            child: Text(
              widget.entry == null
                  ? t('Add to count', 'Тооллогод нэмэх')
                  : t('Update line', 'Мөр шинэчлэх'),
            ),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label(v.product.name, weight: FontWeight.w700, size: 16, lines: 2),
          gap(4),
          label(
            [w.branchName, v.ref, v.label].join('  ·  '),
            color: indigo,
            size: 13,
            lines: 3,
          ),
          if (!fresh) ...[
            gap(10),
            mark(
              'receipt',
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: paper,
                  borderRadius: radius(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      [
                        'LOT ${item!.lot.isEmpty ? "—" : item!.lot}',
                        '${t("Expiry", "Дуусах хугацаа")} ${date(item!.expiry)}',
                        previousShelf!.isEmpty
                            ? t("Unassigned", "Оноогоогүй")
                            : previousShelf!,
                      ].join('  ·  '),
                      style: txt(
                        13,
                        FontWeight.w600,
                        expired(item!) ? red : ink,
                      ),
                    ),
                    label(_countPrice(w, v, item), size: 13, lines: 2),
                    if (widget.correction && originalGross != null)
                      label(
                        '${t("Sale incl. VAT", "НӨАТ-тай үнэ")}  ${_invoiceMagnitude(originalGross!)} MNT',
                        size: 13,
                        lines: 2,
                      ),
                    if (widget.correction)
                      TextButton.icon(
                        key: const ValueKey('count-keep-receipt'),
                        onPressed: keepReceipt,
                        icon: const Icon(Icons.restore_rounded, size: 18),
                        label: Text(
                          t(
                            'Keep receipt details',
                            'Эх падааны мэдээллийг хэвээр үлдээх',
                          ),
                        ),
                      )
                    else if (widget.onSwitch != null)
                      TextButton.icon(
                        key: const ValueKey('count-switch-lot'),
                        onPressed: widget.onSwitch,
                        icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                        label: Text(t('Choose lot', 'Цуврал сонгох')),
                      ),
                  ],
                ),
              ),
            ),
            if (widget.lockedShelf != null) ...[
              gap(16),
              quickQuantity(),
              TextButton.icon(
                key: const ValueKey('shelf-count-details'),
                icon: Icon(seeDetails ? Icons.expand_less : Icons.expand_more),
                onPressed: () => setState(() => seeDetails = !seeDetails),
                label: Text(t('Lot, expiry and price', 'Цуврал, хугацаа, үнэ')),
              ),
            ],
          ],
          if (widget.lockedShelf == null || seeDetails) ...[
            if (!fresh) ...[
              gap(10),
              Text(
                w.connected
                    ? t(
                        'After approval in Warehouse, the lot number, expiry and selling price are saved to the original receipt.',
                        'Warehouse дээр баталсны дараа цувралын дугаар, дуусах хугацаа, зарах үнийг эх падаанд хадгална.',
                      )
                    : t(
                        'Approval updates the quantity, shelf, lot number, expiry and selling price on this device.',
                        'Батлахад энэ төхөөрөмж дээрх тоо, тавиур, цувралын дугаар, дуусах хугацаа, зарах үнэ шинэчлэгдэнэ.',
                      ),
                style: txt(12, FontWeight.w500, muted),
              ),
            ],
            gap(16),
            group(
              field(
                'count-lot',
                w.barcodeLotLabel,
                lot,
                hint: defaultLot.isNotEmpty
                    ? defaultLot
                    : t('Scan lot code', 'Цуврал уншуулах'),
                suffix: ProductScanButton(
                  w: w,
                  key: const ValueKey('count-lot-scan'),
                  onCode: (code) => setState(() {
                    lot.text = code;
                    error = null;
                    remember();
                  }),
                ),
              ),
              field(
                'count-expiry',
                t('Expiry', 'Дуусах хугацаа'),
                expiry,
                hint: 'YYYY-MM-DD',
                suffix: IconButton(
                  onPressed: chooseDate,
                  tooltip: t('Choose expiry date', 'Дуусах огноо сонгох'),
                  icon: const Icon(Icons.calendar_today_outlined, size: 17),
                ),
              ),
            ),
            if (lot.text.trim().isEmpty && defaultLot.isNotEmpty) ...[
              gap(7),
              label(
                item?.lot.isNotEmpty == true
                    ? t(
                        'Leave blank to keep $defaultLot.',
                        'Хоосон бол $defaultLot хэвээр үлдэнэ.',
                      )
                    : t(
                        'Automatic lot number · $defaultLot',
                        'Автомат цувралын дугаар · $defaultLot',
                      ),
                size: 12,
                color: muted,
                lines: 2,
              ),
            ],
            gap(15),
            group(saleField(false), saleField(true)),
            if (widget.correction)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const ValueKey('count-keep-price'),
                  onPressed: () => setState(restorePrice),
                  icon: const Icon(Icons.restore_rounded, size: 18),
                  label: Text(
                    t('Keep original price', 'Эх үнийг хэвээр үлдээх'),
                  ),
                ),
              ),
            if (widget.lockedShelf == null) ...[
              gap(15),
              mark(
                'shelf',
                _CatalogPicker(
                  key: const ValueKey('count-shelf'),
                  id: 'count-shelf',
                  title: t('Shelf', 'Тавиур'),
                  hint: t('Choose a shelf', 'Тавиур сонгох'),
                  options: shelfOptions,
                  value: shelf,
                  allowCustom: false,
                  mn: w.mn,
                  onChoose: (s) => setState(() {
                    shelf = s;
                    remember();
                    error = null;
                  }),
                ),
              ),
              if (!fresh && previousShelf != shelf) ...[
                gap(6),
                Text(
                  t(
                    'After approval, the counted quantity will be assigned to $shelf.',
                    'Баталсны дараа тоолсон үлдэгдлийг $shelf тавиурт онооно.',
                  ),
                  style: txt(13, FontWeight.w600, indigo),
                ),
              ] else if (w.connected &&
                  !shelfOptions.any((s) => s.value != previousShelf)) ...[
                gap(6),
                Text(
                  t(
                    'No other shelf is available in this warehouse. Check Warehouses and refresh.',
                    'Уг агуулахад өөр тавиур алга. Агуулах цэсийг шалгаад шинэчилнэ үү.',
                  ),
                  style: txt(13, FontWeight.w400, muted),
                ),
              ],
              gap(15),
              if (!fresh) ...[
                if (!w.connected)
                  Text(
                    t(
                      'Received ${nf.format(incoming)} in total.',
                      'Нийт орлого ${nf.format(incoming)}.',
                    ),
                    style: txt(13, FontWeight.w400, muted),
                  ),
                if (previous != null) ...[
                  gap(4),
                  label(
                    t(
                      'Last count ${date(previous.time)}  ·  ${previous.after} (${qtySigned(previous.delta)})',
                      'Сүүлчийн тооллого ${date(previous.time)}  ·  ${previous.after} (${qtySigned(previous.delta)})',
                    ),
                    size: 12,
                    color: muted,
                    lines: 2,
                  ),
                ],
                gap(16),
              ],
            ],
          ],
          if (widget.lockedShelf == null)
            if (w.connected)
              field(
                'amount',
                t('Counted quantity', 'Тоолсон тоо'),
                amount,
                numeric: true,
              )
            else
              group(
                field(
                  'amount',
                  t('Counted quantity', 'Тоолсон тоо'),
                  amount,
                  numeric: true,
                ),
                field(
                  'count-minimum',
                  t('Minimum quantity', 'Доод хэмжээ'),
                  minimum,
                  numeric: true,
                  hint: '0',
                ),
              ),
          gap(14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: paper, borderRadius: radius(12)),
            child: Row(
              children: [
                Expanded(
                  child: pair(
                    t('On hand', 'Үлдэгдэл'),
                    nf.format(recorded),
                    large: true,
                  ),
                ),
                Expanded(
                  child: pair(
                    t('Counted', 'Тоолсон'),
                    counted == null ? '—' : nf.format(counted),
                    large: true,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label(t('Difference', 'Зөрүү'), size: 12, color: muted),
                      gap(4),
                      Text(
                        change == null ? '—' : qtySigned(change),
                        key: const ValueKey('count-difference'),
                        style: txt(
                          18,
                          FontWeight.w700,
                          change == null
                              ? muted
                              : change < 0
                              ? red
                              : change > 0
                              ? indigo
                              : teal,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          gap(14),

          TextFormField(
            key: const ValueKey('count-note'),
            initialValue: note,
            decoration: InputDecoration(
              labelText: t('Note (optional)', 'Тайлбар (заавал биш)'),
            ),
            onChanged: (s) {
              note = s;
              remember();
            },
          ),
        ],
      ),
    );
  }
}
