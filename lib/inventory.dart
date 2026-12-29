part of 'main.dart';

extension _Inventory on _HomeState {
  Widget titleRow(String title, Widget button) => Row(
    children: [
      Expanded(
        child: FittedBox(
          alignment: Alignment.centerLeft,
          fit: BoxFit.scaleDown,
          child: label(title, size: 27, weight: FontWeight.w700),
        ),
      ),
      gap(12),
      button,
    ],
  );
  Widget empty(String text, {VoidCallback? reset}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 38, horizontal: 18),
    child: Column(
      children: [
        Icon(Icons.manage_search_outlined, size: 36, color: muted),
        gap(12),
        label(text, color: muted, lines: 2),
        if (reset != null)
          TextButton(
            onPressed: reset,
            child: Text(t('Clear filters', 'Шүүлт арилгах')),
          ),
      ],
    ),
  );
  Widget chip(String text, bool active, VoidCallback tap) => Material(
    color: active ? soft : cardSurface,
    shape: RoundedRectangleBorder(
      borderRadius: radius(9),
      side: BorderSide(color: active ? indigo : panelEdge),
    ),
    child: InkWell(
      borderRadius: radius(9),
      onTap: tap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
        child: label(
          text,
          size: 13,
          weight: active ? FontWeight.w700 : FontWeight.w500,
          color: active ? indigo : muted,
        ),
      ),
    ),
  );
  Widget inventory(double width) {
    if (w.remote?.stockAvailable == false) {
      return ListView(
        controller: scroll,
        padding: const EdgeInsets.all(20),
        children: [
          Panel(
            Column(
              children: [
                tileIcon(Icons.cloud_off_outlined, amber),
                gap(12),
                label(
                  t('Stock unavailable', 'Үлдэгдэл ачаалагдсангүй'),
                  size: 18,
                  weight: FontWeight.w700,
                ),
                gap(14),
                primary(
                  t('Reload stock', 'Үлдэгдэл дахин татах'),
                  Icons.refresh_rounded,
                  w.onlineBusy || w.sending ? null : () => w.refreshOnline(),
                ),
              ],
            ),
          ),
        ],
      );
    }
    final narrow = width < 620;
    final words = _searchWords(query);
    final selectedBrand = brandKey(catalogBrand);
    final limit = alertLimit;
    final items = w.items
        .where(
          (i) =>
              (selectedBrand.isEmpty ||
                  selectedBrand == brandKey(i.product.manufacturer)) &&
              (category.isEmpty || i.category == category) &&
              (words.isEmpty || _matchesWords(i, words)) &&
              switch (filter) {
                _Filter.all => true,
                _Filter.available => i.qty > 0,
                _Filter.low => i.qty <= (limit ?? i.minimum),
                _Filter.empty => i.qty == 0,
                _Filter.expiry => soon(i),
                _Filter.expired => i.qty > 0 && expired(i),
                _Filter.attention => flagged(i, limit),
                _Filter.incomplete => _missingDetails(i),
              },
        )
        .toList();
    if (filter == _Filter.expiry || filter == _Filter.expired) {
      items.sort((a, b) => a.expiry!.compareTo(b.expiry!));
    }
    if (filter == _Filter.low) items.sort((a, b) => a.qty.compareTo(b.qty));
    String filterName(_Filter f) => switch (f) {
      _Filter.all => t('All stock', 'Бүгд'),
      _Filter.available => t('Positive balance', 'Үлдэгдэлтэй'),
      _Filter.low =>
        t('Low stock', 'Нөөц бага') + (limit == null ? '' : ' ≤ $limit'),
      _Filter.empty => t('Zero balance', 'Үлдэгдэлгүй'),
      _Filter.expiry => t('Expiry alerts', 'Хугацаа'),
      _Filter.expired => t('Expired only', 'Хугацаа хэтэрсэн'),
      _Filter.attention => t('Needs attention', 'Анхаарах'),
      _Filter.incomplete => t(
        'Missing lot or expiry',
        'Цуврал эсвэл хугацаа дутуу',
      ),
    };
    final products = <String, List<Item>>{};
    for (final item in items) {
      (products[item.product.id] ??= []).add(item);
    }
    final searching = query.trim().isNotEmpty || filter != _Filter.all;
    final productCount = products.length;
    final stockCount = t(
      '$productCount ${searching ? 'matching ' : ''}${productCount == 1 ? 'product' : 'products'}',
      searching ? '$productCount бараа олдлоо' : '$productCount бараа',
    );
    void changeFilter(VoidCallback change) {
      update(() {
        openProduct = null;
        change();
      });
      top();
    }

    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        catalogHeader(width),
        gap(16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final f in _Filter.values)
              chip(
                filterName(f),
                f == filter,
                () => changeFilter(() => filter = f),
              ),
            PopupMenuButton<String>(
              initialValue: category,
              onSelected: (value) => changeFilter(() => category = value),
              tooltip: t('Category', 'Ангилал'),
              itemBuilder: (_) => [
                for (final c in ['', ...w.categories])
                  PopupMenuItem(
                    value: c,
                    child: Text(
                      c.isEmpty
                          ? t('All categories', 'Бүх ангилал')
                          : w.category(c),
                    ),
                  ),
              ],
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: cardSurface,
                  border: Border.all(color: panelEdge),
                  borderRadius: radius(9),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.tune_rounded, size: 16, color: muted),
                    gap(7),
                    label(
                      category.isEmpty
                          ? t('Category', 'Ангилал')
                          : w.category(category),
                      size: 13,
                    ),
                    gap(7),
                    Icon(Icons.expand_more_rounded, color: muted, size: 16),
                  ],
                ),
              ),
            ),
            SizedBox(
              width: width < 570 ? width : 215,
              child: catalogBrandFilter(),
            ),
          ],
        ),
        if (filter == _Filter.expiry) ...[
          gap(12),
          label(
            t(
              'Includes expired lots and lots expiring in the next 30 days.',
              'Хугацаа хэтэрсэн болон 30 хоногийн дотор дуусах бараа.',
            ),
            color: muted,
            size: 13,
            lines: 2,
          ),
        ],
        gap(16),
        Panel(
          pad: 0,
          corners: items.isEmpty
              ? radius(16)
              : const BorderRadius.vertical(top: Radius.circular(16)),
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 16,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: label(
                        narrow
                            ? stockCount
                            : t(
                                '$stockCount  ·  ${items.length} stock ${items.length == 1 ? 'entry' : 'entries'}',
                                '$stockCount  ·  ${items.length} бүртгэл',
                              ),
                        weight: FontWeight.w700,
                        lines: 2,
                      ),
                    ),
                  ],
                ),
              ),
              if (items.isEmpty)
                empty(
                  t('No matching products', 'Бараа олдсонгүй'),
                  reset: () => go(_Page.inventory),
                )
              else if (!narrow) ...[
                Divider(height: 1, color: line),
                ColoredBox(color: paper, child: _productLine(width)),
              ],
            ],
          ),
        ),
      ],
    );
    return catalogRows(
      width,
      header,
      products.values.indexed,
      (row) => _productGroup(row.$2, width, searching, row.$1.isOdd),
    );
  }

  Widget _productLine(
    double width, {
    List<Item>? rows,
    int? variants,
    bool expanded = false,
  }) {
    final narrow = width < 620;
    final wide = width >= 820;
    final first = rows?.firstWhere(
      (i) => i.spec.photos.isNotEmpty,
      orElse: () => rows.first,
    );
    final p = first?.product;
    final qty = rows?.fold<int>(0, (sum, i) => sum + i.qty) ?? 0;
    final count = t(
      '$variants ${variants == 1 ? 'variant' : 'variants'}',
      '$variants хувилбар',
    );
    final refs =
        rows?.map((i) => i.ref).where((s) => s.isNotEmpty).toSet() ??
        <String>{};
    final codes = [
      if (p != null && p.code.isNotEmpty) p.code,
      if (refs.isNotEmpty)
        'REF ${refs.take(2).join(' / ')}${refs.length > 2 ? ' +${refs.length - 2}' : ''}',
    ];
    final summary = [
      if (p != null && !wide) w.category(p.category),
      ...codes,
      if (codes.isEmpty && p != null && p.manufacturer.isNotEmpty)
        p.manufacturer,
    ].join('  ·  ');
    Widget heading(String text) =>
        label(text, color: muted, size: 12, weight: FontWeight.w700);
    Widget column(double size, Widget child, {bool end = false}) => SizedBox(
      width: size,
      child: Align(
        alignment: end ? Alignment.centerRight : Alignment.centerLeft,
        child: child,
      ),
    );
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: narrow ? 12 : 18,
        vertical: p == null ? 11 : 15,
      ),
      child: Row(
        children: [
          Expanded(
            child: first == null || p == null
                ? heading(t('Product / REF', 'Бараа / REF'))
                : Row(
                    children: [
                      itemIcon(first),
                      gap(narrow ? 9 : 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            label(
                              w.mn && p.mongolianName.isNotEmpty
                                  ? p.mongolianName
                                  : p.name,
                              size: narrow ? 14 : 15,
                              weight: FontWeight.w700,
                              lines: 2,
                            ),
                            if (summary.isNotEmpty) ...[
                              gap(4),
                              label(summary, size: 12, color: muted, lines: 2),
                            ],
                            if (narrow) ...[
                              gap(4),
                              label(
                                count,
                                size: 12,
                                color: indigo,
                                weight: FontWeight.w700,
                              ),
                            ],
                          ],
                        ),
                      ),
                      gap(8),
                    ],
                  ),
          ),
          if (wide)
            column(
              160,
              p == null
                  ? heading(t('Category', 'Ангилал'))
                  : label(
                      w.category(p.category),
                      size: 13,
                      color: muted,
                      lines: 2,
                    ),
            ),
          if (!narrow)
            column(
              130,
              p == null
                  ? heading(t('Variants', 'Хувилбар'))
                  : badge(count, indigo),
            ),
          column(
            narrow ? 66 : 92,
            p == null
                ? heading(t('On hand', 'Үлдэгдэл'))
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: label(
                          nf.format(qty),
                          weight: FontWeight.w700,
                          size: 16,
                          color: qty == 0 ? red : ink,
                        ),
                      ),
                      if (narrow) ...[
                        gap(3),
                        heading(t('On hand', 'Үлдэгдэл')),
                      ],
                    ],
                  ),
            end: true,
          ),
          gap(narrow ? 5 : 16),
          if (p == null)
            gap(22)
          else
            AnimatedRotation(
              turns: expanded ? .25 : 0,
              duration: const Duration(milliseconds: 160),
              child: Icon(
                Icons.chevron_right_rounded,
                size: 22,
                color: expanded ? indigo : muted,
              ),
            ),
        ],
      ),
    );
  }

  Widget _productGroup(
    List<Item> rows,
    double width,
    bool searching,
    bool alternate,
  ) {
    final p = rows.first.product;
    final variants = <String, List<Item>>{};
    for (final i in rows) {
      (variants[i.spec.id] ??= []).add(i);
    }
    // While filtering, show the matching lots without requiring a second click.
    final expanded = searching ? openProduct != p.id : openProduct == p.id;
    final narrow = width < 620;
    return DecoratedBox(
      key: ValueKey('group-${p.id}'),
      position: DecorationPosition.foreground,
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(color: panelEdge),
          right: BorderSide(color: panelEdge),
          bottom: BorderSide(color: line),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Builder(
            builder: (rowContext) => Material(
              color: expanded ? soft : (alternate ? lightSilver : cardSurface),
              child: Semantics(
                expanded: expanded,
                button: true,
                child: InkWell(
                  key: ValueKey('product-${p.id}'),
                  onTap: () {
                    update(
                      () => openProduct = openProduct == p.id ? null : p.id,
                    );
                    if (!expanded) _showExpandedProduct(rowContext);
                  },
                  child: _productLine(
                    width,
                    rows: rows,
                    variants: variants.length,
                    expanded: expanded,
                  ),
                ),
              ),
            ),
          ),
          if (expanded)
            ColoredBox(
              color: paper,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  narrow ? 9 : 24,
                  4,
                  narrow ? 9 : 18,
                  16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        gap(3),
                        Expanded(
                          child: label(
                            t('Variants', 'Хувилбар'),
                            color: muted,
                            size: 13,
                            weight: FontWeight.w700,
                          ),
                        ),
                        TextButton.icon(
                          key: ValueKey('variant-ADD-${p.id}'),
                          onPressed: () => addVariant(p),
                          icon: const Icon(Icons.add_rounded, size: 18),
                          label: Text(t('Add variant', 'Хувилбар нэмэх')),
                        ),
                      ],
                    ),
                    WarehousePages(
                      w: w,
                      id: 'inventory-variants-${p.id}',
                      rows: variants.values.toList(),
                      resetKey: (query, p.id, filter),
                      builder: (page) => Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final lots in page) ...[
                            if (lots != page.first) gap(10),
                            _variantGroup(lots, width),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  // Expanding a new product may close a large group above the visible area.
  void _showExpandedProduct(BuildContext row) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!row.mounted) return;
      final box = row.findRenderObject() as RenderBox?;
      final viewport =
          Scrollable.of(row).context.findRenderObject() as RenderBox?;
      if (box == null ||
          viewport == null ||
          !box.hasSize ||
          !viewport.hasSize) {
        return;
      }
      final offset = box.localToGlobal(Offset.zero, ancestor: viewport).dy;
      if (offset < 0 || offset + box.size.height + 205 > viewport.size.height) {
        Scrollable.ensureVisible(
          row,
          alignment: .08,
          duration: const Duration(milliseconds: 210),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Widget _variantGroup(List<Item> lots, double width) {
    final item = lots.first;
    final spec = item.spec;
    final narrow = width < 620;
    final tiny = width < 450;
    final qty = lots.fold<int>(0, (sum, i) => sum + i.qty);
    final name = spec.label.isEmpty || spec.label == 'Standard'
        ? t('Standard', 'Үндсэн')
        : spec.label;
    final refs = [
      if (spec.ref.isNotEmpty) 'REF ${spec.ref}',
      if (spec.barcode.isNotEmpty && lots.every((i) => i.lot.isEmpty))
        spec.barcode,
      if (spec.unit.isNotEmpty) catalogTitle('unit', spec.unit, w.mn),
    ].join('  ·  ');
    final add = TextButton.icon(
      key: ValueKey('lot-ADD-${spec.id}'),
      onPressed: () => receiveVariant(spec),
      icon: const Icon(Icons.add_rounded, size: 17),
      label: Text(t('Receive a lot', 'Цуврал орлогодох')),
    );
    return Material(
      color: cardSurface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: line),
        borderRadius: radius(11),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              narrow ? 11 : 15,
              10,
              10,
              tiny ? 2 : 10,
            ),
            child: Row(
              children: [
                InkWell(
                  key: ValueKey('photos-${spec.id}'),
                  borderRadius: radius(10),
                  onTap: () => managePhotos(item, returnToDetail: false),
                  child: Tooltip(
                    message: t(
                      'Manage variant photos',
                      'Хувилбарын зураг засах',
                    ),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        itemIcon(item),
                        Positioned(
                          bottom: -3,
                          right: -3,
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: indigo,
                              shape: BoxShape.circle,
                              border: Border.all(color: white),
                            ),
                            child: Icon(
                              spec.photos.isEmpty
                                  ? Icons.add_a_photo_outlined
                                  : Icons.collections_outlined,
                              color: white,
                              size: 11,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                gap(10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label(name, weight: FontWeight.w700, lines: 2),
                      if (refs.isNotEmpty) ...[
                        gap(4),
                        label(refs, size: 12, color: muted, lines: 2),
                      ],
                    ],
                  ),
                ),
                if (lots.length > 1 && !tiny) ...[
                  gap(8),
                  label(
                    t('${nf.format(qty)} total', 'Нийт ${nf.format(qty)}'),
                    color: indigo,
                    weight: FontWeight.w700,
                    size: 13,
                  ),
                ],
                IconButton(
                  key: ValueKey('inventory-edit-${spec.id}'),
                  onPressed: () => editVariant(spec),
                  tooltip: t('Edit variant', 'Хувилбар засах'),
                  color: indigo,
                  icon: const Icon(Icons.edit_outlined, size: 19),
                ),
                if (!tiny) ...[gap(6), add],
              ],
            ),
          ),
          if (tiny)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                children: [
                  Expanded(
                    child: lots.length > 1
                        ? label(
                            t(
                              '${nf.format(qty)} total',
                              'Нийт ${nf.format(qty)}',
                            ),
                            size: 12,
                            color: indigo,
                          )
                        : const SizedBox.shrink(),
                  ),
                  add,
                ],
              ),
            ),
          WarehousePages(
            w: w,
            id: 'inventory-lots-${lots.first.spec.id}',
            rows: lots,
            resetKey: (query, lots.first.spec.id, filter),
            builder: (page) => Column(
              children: [for (final i in page) _locationRow(i, width)],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _moveBalance(Item item) async {
    final source = w.remote;
    if (source == null || w.sending || w.onlineBusy) return;
    final targets = source.moveTargets(item);
    final from = source.locationIdForItem(item);
    if (from.isNotEmpty) targets[''] = t('Unassigned', 'Оноогоогүй');
    if (targets.isEmpty) return;
    String? destination;
    int? amount;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          scrollable: true,
          title: Text(t('Move stock', 'Тавиур солих')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                [
                  item.ref,
                  item.lot,
                  item.shelf.isEmpty
                      ? t('Unassigned', 'Оноогоогүй')
                      : item.shelf,
                ].where((s) => s.isNotEmpty).join(' · '),
              ),
              gap(16),
              DropdownButtonFormField<String>(
                key: const ValueKey('move-destination'),
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: t('Destination', 'Очих тавиур'),
                ),
                items: [
                  for (final e in targets.entries)
                    DropdownMenuItem(
                      value: e.key,
                      child: Text(e.value, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (v) => update(() => destination = v),
              ),
              gap(12),
              TextField(
                key: const ValueKey('move-quantity'),
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: t('Quantity', 'Тоо ширхэг'),
                  helperText: t(
                    'Available: ${item.qty}',
                    'Үлдэгдэл: ${item.qty}',
                  ),
                ),
                onChanged: (v) => update(() => amount = int.tryParse(v)),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(t('Cancel', 'Цуцлах')),
            ),
            FilledButton(
              key: const ValueKey('confirm-move'),
              onPressed:
                  destination == null ||
                      amount == null ||
                      amount! <= 0 ||
                      amount! > item.qty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text(t('Move', 'Шилжүүлэх')),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted || w.remote != source) return;
    final saved = await _saveToServer(context, w, (api, scope) async {
      if (source != w.remote || scope != source.scope) throw _refreshNeeded;
      await api.saveLocation(scope, {
        'kind': 'move',
        'stock_id': source.stockId(item),
        'from_id': from.isEmpty ? null : from,
        'to_id': destination == '' ? null : destination,
        'expected': item.qty,
        'quantity': amount,
      });
    });
    if (saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(t('Stock moved', 'Байршил шинэчлэгдлээ.'))),
      );
    }
  }

  Widget _locationRow(Item item, double width) {
    final narrow = width < 690;
    final lot = item.lot.isEmpty ? '—' : item.lot;
    final qty = nf.format(item.qty);
    final expiryColor = soon(item) ? red : muted;
    Widget field(String title, String value, {Color? color}) => Expanded(
      child: Padding(
        padding: const EdgeInsets.only(right: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            label(title, size: 11, color: muted),
            gap(3),
            label(
              value,
              size: 13,
              weight: FontWeight.w600,
              color: color,
              lines: 2,
            ),
          ],
        ),
      ),
    );
    return InkWell(
      key: ValueKey('item-${item.id}'),
      onTap: () => detail(item),
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: line)),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: narrow ? 11 : 15,
          vertical: 13,
        ),
        child: Row(
          children: [
            if (narrow) ...[
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label(
                      t('Shelf ${item.shelf}', 'Тавиур ${item.shelf}'),
                      size: 13,
                      weight: FontWeight.w700,
                      lines: 2,
                    ),
                    gap(4),
                    label(
                      t('Lot $lot', 'Цуврал $lot'),
                      size: 12,
                      color: muted,
                      lines: 2,
                    ),
                    if (item.expiry != null) ...[
                      gap(3),
                      label(
                        t(
                          'Exp. ${date(item.expiry)}',
                          'Дуусах ${date(item.expiry)}',
                        ),
                        size: 12,
                        color: expiryColor,
                        lines: 2,
                      ),
                    ],
                  ],
                ),
              ),
              gap(6),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    label(qty, weight: FontWeight.w700, size: 15),
                    gap(4),
                    FittedBox(fit: BoxFit.scaleDown, child: stockBadge(item)),
                  ],
                ),
              ),
            ] else ...[
              field(t('Shelf', 'Тавиур'), item.shelf),
              field(t('Lot', 'Цуврал'), lot),
              field(
                t('Expiry', 'Хугацаа'),
                date(item.expiry),
                color: soon(item) ? red : ink,
              ),
              field(t('On hand', 'Үлдэгдэл'), qty),
              SizedBox(
                width: w.mn ? 140 : 110,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: stockBadge(item),
                ),
              ),
            ],
            if (w.connected &&
                item.qty > 0 &&
                w.remote?.stockId(item).isNotEmpty == true &&
                (w.remote!.locationIdForItem(item).isNotEmpty ||
                    w.remote!.moveTargets(item).isNotEmpty))
              IconButton(
                key: ValueKey('move-stock-${item.id}'),
                tooltip: t('Move stock', 'Тавиур солих'),
                onPressed: w.sending || w.onlineBusy
                    ? null
                    : () => _moveBalance(item),
                icon: Icon(Icons.swap_horiz_rounded, color: indigo),
              ),
            gap(6),
            Icon(Icons.chevron_right_rounded, size: 18, color: muted),
          ],
        ),
      ),
    );
  }

  Widget activity(double width) {
    final q = historySearch.text.trim().toLowerCase();
    final logs = w.log
        .where(
          (m) =>
              (historyFilter == null || m.type == historyFilter) &&
              (matches(w.book.item(m.itemId), q) ||
                  m.id.toLowerCase().contains(q) ||
                  m.note.toLowerCase().contains(q)),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        label(pageTitle(section), size: 27, weight: FontWeight.w700),
        gap(15),
        TextField(
          controller: historySearch,
          onChanged: (_) => update(() {}),
          decoration: InputDecoration(
            hintText: t(
              'Search by transaction, product, REF or note',
              'Гүйлгээ, бараа, REF, тайлбар хайх',
            ),
            prefixIcon: ProductScanButton(
              w: w,
              key: const ValueKey('activity-scan'),
              onCode: (code) => update(() => historySearch.text = code),
            ),
            suffixIcon: q.isEmpty
                ? null
                : IconButton(
                    onPressed: () => update(historySearch.clear),
                    icon: const Icon(Icons.close),
                  ),
          ),
        ),
        gap(12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            chip(
              t('All activity', 'Бүгд'),
              historyFilter == null,
              () => update(() => historyFilter = null),
            ),
            for (final a in ActionType.values.where(
              (a) => a != ActionType.issue,
            ))
              chip(
                w.status(a),
                historyFilter == a,
                () => update(() => historyFilter = a),
              ),
          ],
        ),
        gap(18),
        WarehousePages(
          w: w,
          id: 'activity',
          rows: logs,
          resetKey: (q, historyFilter),
          builder: (page) => movementList(page, width, total: logs.length),
        ),
      ],
    );
  }

  Widget movementList(
    List<Movement> logs,
    double width, {
    bool preview = false,
    int? total,
  }) {
    final slim = width < 650;
    final heading = preview
        ? t('Recent activity', 'Сүүлийн хөдөлгөөн')
        : t(
            '${total ?? logs.length} transactions',
            '${total ?? logs.length} гүйлгээ',
          );
    return Panel(
      pad: 0,
      Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              preview ? 6 : 17,
              10,
              preview ? 6 : 17,
            ),
            child: Row(
              children: [
                Expanded(
                  child: label(heading, size: 17, weight: FontWeight.w700),
                ),
                if (preview)
                  TextButton(
                    onPressed: () => go(_Page.history),
                    child: Text(t('View all', 'Бүгд')),
                  ),
              ],
            ),
          ),
          if (logs.isEmpty)
            empty(
              t('No matching activity', 'Хөдөлгөөн олдсонгүй'),
              reset: () => go(_Page.history),
            ),
          for (final m in logs)
            Builder(
              builder: (_) {
                final i = w.book.item(m.itemId);
                final stamp = DateFormat(
                  'MMM d, HH:mm',
                  w.mn ? 'mn' : 'en',
                ).format(m.time);
                final color = actionColor(m.type);
                return InkWell(
                  key: ValueKey(m.id),
                  onTap: () => recordDetail(m),
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: slim ? 14 : 20,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(color: line)),
                    ),
                    child: Row(
                      children: [
                        tileIcon(actionIcon(m.type), color, size: 35),
                        gap(11),
                        if (!slim)
                          SizedBox(
                            width: 105,
                            child: label(
                              w.status(m.type),
                              size: 13,
                              weight: FontWeight.w700,
                              color: color,
                            ),
                          ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              label(i.name, weight: FontWeight.w700, size: 14),
                              gap(3),
                              label(
                                slim
                                    ? '${w.status(m.type)} · $stamp'
                                    : '${i.ref}  ·  ${i.shelf}',
                                color: muted,
                                size: 12,
                              ),
                            ],
                          ),
                        ),
                        if (width > 815)
                          SizedBox(
                            width: 133,
                            child: label(m.id, color: muted, size: 13),
                          ),
                        if (!slim)
                          SizedBox(
                            width: 155,
                            child: label(stamp, size: 13, color: muted),
                          ),
                        gap(6),
                        label(
                          qtySigned(m.delta),
                          color: m.delta > 0
                              ? teal
                              : m.delta < 0
                              ? red
                              : muted,
                          weight: FontWeight.w700,
                        ),
                        gap(10),
                        Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: muted,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  void recordDetail(Movement m) {
    final i = w.book.item(m.itemId);
    showDialog<void>(
      context: context,
      builder: (c) => _Sheet(
        title: '${w.status(m.type)}  ·  ${m.id}',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            summary(i),
            gap(18),
            pair(
              t('Date and time', 'Огноо, цаг'),
              DateFormat('yyyy-MM-dd  HH:mm').format(m.time),
            ),
            gap(18),
            Row(
              children: [
                Expanded(
                  child: pair(
                    t('Before', 'Өмнөх'),
                    nf.format(m.after - m.delta),
                    large: true,
                  ),
                ),
                Expanded(
                  child: pair(
                    t('Change', 'Зөрүү'),
                    qtySigned(m.delta),
                    large: true,
                  ),
                ),
                Expanded(
                  child: pair(
                    t('After', 'Дараах'),
                    nf.format(m.after),
                    large: true,
                  ),
                ),
              ],
            ),
            if (m.type == ActionType.transfer) ...[
              gap(16),
              pair(
                t('Route', 'Чиглэл'),
                m.delta > 0
                    ? '${w.destination} → ${w.branchName}'
                    : '${w.branchName} → ${w.destination}',
              ),
            ],
            if (m.note.isNotEmpty) ...[
              gap(16),
              pair(t('Note', 'Тайлбар'), m.note),
            ],
            gap(20),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(c);
                detail(i);
              },
              child: Text(t('View product', 'Бараа харах')),
            ),
          ],
        ),
      ),
    );
  }
}
