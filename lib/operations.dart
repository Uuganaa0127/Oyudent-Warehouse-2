part of 'main.dart';

class _Sheet extends StatelessWidget {
  const _Sheet({
    required this.title,
    required this.child,
    this.footer,
    this.maxWidth = 520,
  });
  final double maxWidth;
  final Widget? footer;
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final small = MediaQuery.sizeOf(context).width < 480;
    final pad = small ? 16.0 : 24.0;
    return Dialog(
      insetPadding: EdgeInsets.all(small ? 10 : 30),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(pad, 10, 10, 10),
              child: Row(
                children: [
                  Expanded(
                    child: label(
                      title,
                      size: 20,
                      weight: FontWeight.w700,
                      lines: 2,
                    ),
                  ),
                  IconButton(
                    tooltip: MaterialLocalizations.of(context)
                        .closeButtonTooltip,
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(
                      Icons.close_rounded,
                      color: muted,
                      size: 22,
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: line),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(pad),
                child: child,
              ),
            ),
            if (footer != null) ...[
              Divider(height: 1, color: line),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: pad, vertical: 10),
                child: footer,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

extension _Operations on _HomeState {
  Widget summary(Item i) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: paper, borderRadius: radius(12)),
    child: Row(
      children: [
        itemIcon(i),
        gap(12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              label(i.name, weight: FontWeight.w700, size: 15, lines: 3),
              gap(4),
              Text(
                [i.ref, if (i.variant.isNotEmpty) i.variant].join('  ·  '),
                style: txt(13, FontWeight.w500, muted),
              ),
              gap(3),
              Text(
                [
                  w.branchName,
                  i.shelf,
                  if (i.lot.isNotEmpty) i.lot,
                ].join('  ·  '),
                style: txt(12, FontWeight.w500, muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );
  Widget duo(Widget a, Widget b) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: a),
      gap(12),
      Expanded(child: b),
    ],
  );
  Future<void> detail(Item i) async {
    final result = await showDialog<Object>(
      context: context,
      builder: (c) {
        Widget option(ActionType a) => OutlinedButton(
          onPressed: () => Navigator.pop(c, a),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 6),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(actionIcon(a), color: indigo, size: 19),
              gap(7),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(w.action(a)),
                ),
              ),
            ],
          ),
        );
        return _Sheet(
          title: t('Product details', 'Барааны мэдээлэл'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              summary(i),
              gap(8),
              Row(
                children: [
                  Expanded(
                    child: label(
                      t('Variant photos', 'Хувилбарын зураг'),
                      size: 14,
                      weight: FontWeight.w700,
                    ),
                  ),
                  TextButton.icon(
                    key: const ValueKey('edit-photos'),
                    onPressed: () => Navigator.pop(c, 'photos'),
                    icon: const Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 18,
                    ),
                    label: Text(
                      i.spec.photos.isEmpty
                          ? t('Add photos', 'Зураг нэмэх')
                          : t('Manage', 'Засах'),
                    ),
                  ),
                ],
              ),
              if (i.spec.photos.isNotEmpty) ...[
                Wrap(
                  spacing: 9,
                  runSpacing: 9,
                  children: [
                    for (final photo in i.spec.photos)
                      InkWell(
                        borderRadius: radius(10),
                        onTap: () => _previewPhoto(c, photo),
                        child: _Photo(photo, size: 78),
                      ),
                  ],
                ),
                gap(15),
              ],
              Divider(height: 1, color: line),
              gap(15),
              Row(
                children: [
                  Expanded(
                    child: pair(
                      t('On hand', 'Үлдэгдэл'),
                      nf.format(i.qty),
                      large: true,
                    ),
                  ),
                  stockBadge(i),
                ],
              ),
              gap(18),
              duo(
                pair(
                  t('Warehouse', 'Агуулах'),
                  w.locations.warehouseFor(w.branch, i.shelf),
                ),
                pair(t('Shelf', 'Тавиур'), i.shelf),
              ),
              gap(16),
              duo(
                pair(t('Category', 'Ангилал'), w.category(i.category)),
                pair(
                  t('Minimum quantity', 'Доод хэмжээ'),
                  nf.format(i.minimum),
                ),
              ),
              gap(16),
              duo(
                pair(
                  w.barcodeLotLabel,
                  i.lot.isEmpty
                      ? (i.spec.barcode.isEmpty ? '—' : i.spec.barcode)
                      : i.lot,
                ),
                pair(t('Expiry date', 'Дуусах хугацаа'), date(i.expiry)),
              ),
              gap(22),
              duo(option(ActionType.receive), option(ActionType.transfer)),
              gap(10),
              option(ActionType.count),
              gap(12),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    key: const ValueKey('detail-variant'),
                    onPressed: () => Navigator.pop(c, 'variant'),
                    icon: const Icon(Icons.add, size: 17),
                    label: Text(t('Add variant', 'Хувилбар нэмэх')),
                  ),
                  TextButton.icon(
                    key: const ValueKey('print-lot-label'),
                    onPressed: () => showBarcodeLabel(c, w, i.spec, item: i),
                    icon: const Icon(Icons.print_outlined, size: 17),
                    label: Text(t('Lot number / QR label', 'Цувралын дугаар / QR хэвлэх')),
                  ),
                ],
              ),
              if ([
                i.product.manufacturer,
                i.product.mongolianName,
                i.product.code,
                i.product.country,
                i.product.descriptionEn,
                i.product.descriptionMn,
                i.spec.size,
                i.spec.color,
                i.spec.weight,
                i.spec.unit,
                if (i.lot.isNotEmpty && i.spec.barcode != i.lot) i.spec.barcode,
              ].any((s) => s.isNotEmpty)) ...[
                Divider(height: 1, color: line),
                ExpansionTile(
                  title: label(
                    t('Specifications', 'Дэлгэрэнгүй'),
                    weight: FontWeight.w700,
                  ),
                  tilePadding: EdgeInsets.zero,
                  shape: const Border(),
                  children: [
                    for (final a in <String, String>{
                      t('Manufacturer', 'Үйлдвэрлэгч'): i.product.manufacturer,
                      t('Product code', 'Барааны код'): i.product.code,
                      t('Country', 'Улс'): catalogTitle(
                        'country',
                        i.product.country,
                        w.mn,
                      ),
                      t('Mongolian name', 'Монгол нэр'):
                          i.product.mongolianName,
                      if (i.lot.isNotEmpty && i.spec.barcode != i.lot)
                        t('Variant code', 'Хувилбарын код'): i.spec.barcode,
                      t('Size', 'Хэмжээ'): catalogTitle(
                        'size',
                        i.spec.size,
                        w.mn,
                      ),
                      t('Color / shade', 'Өнгө'): catalogTitle(
                        'color',
                        i.spec.color,
                        w.mn,
                      ),
                      t('Weight / volume', 'Жин / эзлэхүүн'): catalogTitle(
                        'weight',
                        i.spec.weight,
                        w.mn,
                      ),
                      t('Unit', 'Нэгж'): catalogTitle(
                        'unit',
                        i.spec.unit,
                        w.mn,
                      ),
                      t('English description', 'Англи тайлбар'):
                          i.product.descriptionEn,
                      t('Mongolian description', 'Монгол тайлбар'):
                          i.product.descriptionMn,
                    }.entries)
                      if (a.value.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: pair(a.key, a.value),
                          ),
                        ),
                  ],
                ),
              ],
              gap(12),
              label(
                t('Recent activity', 'Сүүлийн хөдөлгөөн'),
                size: 15,
                weight: FontWeight.w700,
              ),
              if (w.connected) lotActivity(i),
              for (final m in w.log.where((m) => m.itemId == i.id).take(4))
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: label(
                          w.status(m.type),
                          size: 13,
                          color: actionColor(m.type),
                        ),
                      ),
                      label(date(m.time), size: 12, color: muted),
                      gap(12),
                      label(
                        qtySigned(m.delta),
                        size: 13,
                        weight: FontWeight.w700,
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
    if (!mounted) return;
    if (result == ActionType.count) {
      countStock(i.id);
      return;
    }
    if (result is ActionType) await transact(result, i);
    if (result == 'photos') await managePhotos(i);
    if (result == 'variant') await addVariant(i.product);
  }

  Future<Item?> pick(ActionType type) async {
    var q = '';
    final input = pickSearch..clear();
    return showDialog<Item>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, refresh) {
          final rows = w.items.where((i) => matches(i, q)).toList();
          return _Sheet(
            title: '${w.action(type)}  ·  ${w.branchName}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: input,
                  autofocus: MediaQuery.sizeOf(c).width > 640,
                  onChanged: (v) => refresh(() => q = v),
                  onSubmitted: (_) {
                    if (rows.length == 1) Navigator.pop(c, rows.first);
                  },
                  decoration: InputDecoration(
                    prefixIcon: ProductScanButton(
                      w: w,
                      key: const ValueKey('pick-scan'),
                      onCode: (code) {
                        input.text = code;
                        refresh(() => q = code);
                      },
                    ),
                    hintText: t(
                      'Search products, REF, lot or shelf',
                      'Бараа, REF, цуврал, тавиур хайх',
                    ),
                  ),
                ),
                gap(12),
                if (rows.isEmpty)
                  empty(t('No matching products', 'Бараа олдсонгүй')),
                WarehousePages(
                  w: w,
                  id: 'pick',
                  rows: rows,
                  resetKey: q,
                  builder: (page) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final i in page)
                        InkWell(
                          key: ValueKey('pick-${i.id}'),
                          onTap: () => Navigator.pop(c, i),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            decoration: BoxDecoration(
                              border: Border(bottom: BorderSide(color: line)),
                            ),
                            child: Row(
                              children: [
                                itemIcon(i),
                                gap(12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      label(
                                        i.name,
                                        weight: FontWeight.w700,
                                        lines: 2,
                                      ),
                                      gap(3),
                                      label(
                                        [
                                          i.ref,
                                          i.shelf,
                                          if (i.lot.isNotEmpty) i.lot,
                                        ].join('  ·  '),
                                        color: muted,
                                        size: 12,
                                        lines: 2,
                                      ),
                                      if (i.variant.isNotEmpty)
                                        label(
                                          i.variant,
                                          color: muted,
                                          size: 12,
                                          lines: 2,
                                        ),
                                    ],
                                  ),
                                ),
                                gap(8),
                                label(
                                  nf.format(i.qty),
                                  weight: FontWeight.w700,
                                  color: i.low ? amber : ink,
                                ),
                                gap(5),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  color: muted,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> transact(ActionType type, [Item? selected]) async {
    if (type == ActionType.transfer) {
      final invoice = await openTransfer(context, w, selected: selected);
      if (invoice != null && mounted) {
        tell(
          '${invoice.number}  ·  ${w.status(type)}  ·  ${nf.format(invoice.quantity)}',
        );
      }
      return;
    }
    final i = selected ?? await pick(type);
    if (!mounted || i == null) return;
    if (type != ActionType.receive) return;
    if (w.connected) return receiveVariant(i.spec);
    final key = 'quick:${w.branch.name}:${i.id}';
    final previous = w.drafts[key];
    var quantity = (previous?['qty'] as int?) ?? 1;
    var note = (previous?['note'] as String?) ?? '';
    bool restored = previous != null;
    void remember() => w.saveDraft(key, {'qty': quantity, 'note': note});
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, refresh) {
          final after = i.qty + quantity;
          final valid = quantity >= 1 && after <= StockBook.maxQuantity;
          final invalid = t(
            'Enter a valid whole quantity.',
            'Тоо ширхгийг зөв оруулна уу.',
          );
          void submit() {
            if (!valid) return;
            try {
              w.book.apply(
                itemId: i.id,
                type: type,
                quantity: quantity,
                note: note,
              );
              w.saveDraft(key, null);
              w.commit();
              Navigator.pop(c, true);
            } on ArgumentError {
              refresh(
                () => error = t(
                  'Check the receiving lot, variant, expiry and capacity.',
                  'Хүлээн авах цуврал, төрөл, хугацаа, тоог шалгана уу.',
                ),
              );
            }
          }

          return _Sheet(
            title: w.action(type),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (restored)
                  _RestoredNotice(w, () async {
                    if (!await _confirmDiscard(c, w) || !c.mounted) return;
                    w.saveDraft(key, null);
                    Navigator.pop(c);
                  }),
                summary(i),
                gap(16),
                if (i.expiry != null) ...[
                  label(
                    "${t('Expiry', 'Дуусах хугацаа')}  ·  ${date(i.expiry)}",
                    size: 13,
                    color: expired(i) ? red : muted,
                  ),
                  gap(16),
                ],
                TextFormField(
                  key: const ValueKey('amount'),
                  initialValue: quantity < 0 ? '' : '$quantity',
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(6),
                  ],
                  onChanged: (v) => refresh(() {
                    quantity = int.tryParse(v) ?? -1;
                    remember();
                    error = null;
                  }),
                  decoration: InputDecoration(
                    labelText: t('Quantity', 'Тоо ширхэг'),
                    errorText: valid ? null : invalid,
                    errorMaxLines: 2,
                  ),
                ),
                gap(16),
                TextFormField(
                  initialValue: note,
                  onChanged: (v) {
                    note = v;
                    remember();
                  },
                  inputFormatters: [LengthLimitingTextInputFormatter(150)],
                  decoration: InputDecoration(
                    labelText: t(
                      'Note or invoice number (optional)',
                      'Тайлбар эсвэл падаан (заавал биш)',
                    ),
                  ),
                ),
                gap(18),
                duo(
                  pair(
                    t('Current stock', 'Одоогийн үлдэгдэл'),
                    nf.format(i.qty),
                    large: true,
                  ),
                  pair(
                    t('New stock', 'Шинэ үлдэгдэл'),
                    valid ? nf.format(after) : '—',
                    large: true,
                  ),
                ),
                if (error != null) ...[
                  gap(12),
                  Text(error!, style: txt(13, FontWeight.w500, red)),
                ],
                gap(22),
                FilledButton(
                  key: const ValueKey('confirm-operation'),
                  onPressed: valid ? submit : null,
                  child: Text(w.action(type)),
                ),
              ],
            ),
          );
        },
      ),
    );
    w.flushDrafts();
    if (mounted && saved == true) {
      tell(
        '${w.status(type)}  ·  ${i.name}  ·  ${w.branchName}  ${nf.format(i.qty)}',
      );
    }
  }
}
