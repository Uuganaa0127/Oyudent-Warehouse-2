part of 'main.dart';

// Only the first three dashboard rows are visible. Count every match while
// retaining the three highest-priority entries in a single pass.
(int, List<T>) _previewThree<T>(Iterable<T> rows, Comparator<T> compare) {
  final best = <T>[];
  var total = 0;
  for (final row in rows) {
    total++;
    if (best.length == 3 && compare(row, best.last) >= 0) continue;
    final index = best.indexWhere((e) => compare(row, e) < 0);
    best.insert(index == -1 ? best.length : index, row);
    if (best.length > 3) best.removeLast();
  }
  return (total, best);
}

extension _Overview on _HomeState {
  Widget overview(double width) {
    final items = w.book.items.where((i) => i.branch == w.branch);
    final balances = w.remote?.stockAvailable != false;
    final unavailable = t(
      'Stock unavailable. Refresh to retry.',
      'Үлдэгдэл ачаалагдсангүй. Дахин шинэчилнэ үү.',
    );
    final now = DateTime.now();
    final (lowCount, low) = _previewThree(
      items.where((i) => i.low),
      (a, b) => (a.qty - a.minimum).compareTo(b.qty - b.minimum),
    );
    final (expiryCount, expiry) = _previewThree(
      items.where((i) => i.qty > 0 && i.expiring(now)),
      (a, b) => a.expiry!.compareTo(b.expiry!),
    );
    final receipts = w.invoices
        .incoming(w.branch)
        .where((doc) => !doc.isNegativeStock)
        .toList();
    final transfers = w.invoices.transfers(w.branch);
    final (_, docs) = _previewThree(
      {
        for (final doc in receipts) doc.id: doc,
        for (final doc in transfers) doc.id: doc,
      }.values,
      (a, b) => b.time.compareTo(a.time),
    );
    final log = w.log;
    final lines = w.incomingPending
        .expand(
          (d) => (d['rows'] as List).map((l) => (d, l, w.expectedVariant(l))),
        )
        .take(3);
    final display = _InvoiceDisplay(context, w);
    final g = width < 670 ? 12.0 : 16.0;
    final dual = width >= 685;
    final cardWidth = dual ? (width - g) / 2 : width;
    final narrow = cardWidth < 335;
    Widget entry(
      Widget icon,
      String title,
      String subtitle,
      String value,
      Color tint,
      VoidCallback onTap,
    ) => InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: narrow ? 12 : 17,
          vertical: 9,
        ),
        child: Row(
          children: [
            if (!narrow) ...[icon, gap(11)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  label(title, size: 13.5, weight: FontWeight.w700),
                  gap(3),
                  label(subtitle, size: 12, color: muted),
                ],
              ),
            ),
            gap(7),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: cardWidth * .34),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: badge(value, tint),
              ),
            ),
          ],
        ),
      ),
    );
    Widget block(
      String title,
      String count,
      Color tint,
      VoidCallback goTo,
      List<Widget> rows,
      String none,
    ) => Panel(
      pad: 0,
      SizedBox(
        height: dual ? 241 : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: goTo,
              child: Padding(
                padding: EdgeInsets.fromLTRB(narrow ? 12 : 17, 15, 14, 13),
                child: Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: label(
                              title,
                              size: narrow ? 15 : 17,
                              weight: FontWeight.w700,
                            ),
                          ),
                          gap(8),
                          if (count.isNotEmpty) badge(count, tint),
                        ],
                      ),
                    ),
                    gap(8),
                    const Icon(
                      Icons.arrow_forward_rounded,
                      size: 18,
                      color: muted,
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1, color: line),
            if (rows.isEmpty)
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: dual ? 57 : 28,
                ),
                child: Text(
                  none,
                  textAlign: TextAlign.center,
                  style: txt(13, FontWeight.w500, muted),
                ),
              ),
            ...rows,
          ],
        ),
      ),
    );
    void onLow() => go(_Page.inventory, _Filter.low);
    void onExpiry() => go(_Page.inventory, _Filter.expiry);
    final lowPanel = block(
      t('Low stock', 'Нөөц бага'),
      balances ? nf.format(lowCount) : '',
      amber,
      onLow,
      [
        for (final i in low)
          entry(
            itemIcon(i),
            i.name,
            '${i.ref}  ·  ${i.shelf}',
            t('${i.qty} / min ${i.minimum}', '${i.qty} / доод ${i.minimum}'),
            i.qty == 0 ? red : amber,
            () => detail(i),
          ),
      ],
      !balances
          ? unavailable
          : t(
              'All stocked items are above minimum.',
              'Үлдэгдэл доод хэмжээнээс их байна.',
            ),
    );
    final expiryPanel = block(
      t('Near expiry', 'Хугацаа дөхсөн'),
      balances ? nf.format(expiryCount) : '',
      red,
      onExpiry,
      [
        for (final i in expiry)
          entry(
            itemIcon(i),
            i.name,
            [
              i.lot.isEmpty ? i.ref : i.lot,
              i.shelf,
              if (expired(i)) t('Expired', 'Хэтэрсэн'),
            ].join('  ·  '),
            date(i.expiry),
            expired(i) ? red : amber,
            () => detail(i),
          ),
      ],
      !balances
          ? unavailable
          : t(
              'No expired lots or expiries in the next 30 days.',
              '30 хоногт хугацаа дуусах бараа байхгүй.',
            ),
    );
    final incomingPanel = block(
      t('Incoming products', 'Ирэх бараа'),
      '',
      teal,
      () => go(_Page.incoming),
      [
        for (final (d, l, v) in lines)
          entry(
            tileIcon(Icons.local_shipping_outlined, teal, size: 33),
            v?.product.name ?? l['description'],
            [
              v?.ref ?? l['ref'],
              v?.label,
              d['number'],
            ].whereType<String>().join('  ·  '),
            '× ${nf.format(int.parse(l['qty']))}',
            teal,
            () => _openArrival(context, w, d),
          ),
      ],
      t('No incoming products yet.', 'Ирэх бараа алга.'),
    );
    final invoicePanel = block(
      t('Recent invoices', 'Сүүлийн падаан'),
      '',
      indigo,
      () => go(_Page.receipts),
      [
        for (final d in docs)
          entry(
            tileIcon(
              d.transfer
                  ? Icons.swap_horiz_rounded
                  : Icons.receipt_long_outlined,
              indigo,
              size: 33,
            ),
            _invoiceNumber(w, d),
            _invoiceDate(w, d),
            t('${_invoiceQuantity(d)} units', '${_invoiceQuantity(d)} ш'),
            indigo,
            () => display.show(d),
          ),
      ],
      t('No invoices yet.', 'Падаан байхгүй.'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        hero(width),
        gap(g),
        for (final pair in [
          (lowPanel, expiryPanel),
          (incomingPanel, invoicePanel),
        ]) ...[
          if (dual)
            Row(
              children: [
                Expanded(child: pair.$1),
                gap(g),
                Expanded(child: pair.$2),
              ],
            )
          else ...[
            pair.$1,
            gap(g),
            pair.$2,
          ],
          gap(g),
        ],
        Panel(
          pad: width < 425 ? 14 : 20,
          SizedBox(
            height: 244,
            child: w.connected
                ? MovementChart.documents(
                    receipts: receipts,
                    transfers: transfers,
                    mn: w.mn,
                  )
                : MovementChart(movements: log, mn: w.mn),
          ),
        ),
        gap(g),
        if (w.connected)
          serverActivity(preview: true)
        else
          movementList(log.take(5).toList(), width, preview: true),
      ],
    );
  }

  Widget hero(double width) {
    final small = width < 620;
    final narrow = width < 380;
    final pad = small ? 18.0 : 28.0;
    final h = small ? 180.0 : 171.0;
    final visualWidth = small
        ? math.min(222.0, width * .50)
        : math.min(width * .47, 520.0);
    final now = DateTime.now();
    final dateText = w.mn
        ? DateFormat('yyyy.MM.dd, EEEE', 'mn').format(now)
        : DateFormat('EEEE, MMMM d, y', 'en').format(now);
    final heroTitle = t('Warehouse overview', 'Агуулахын тойм');
    final dateRow = Row(
      children: [
        const Icon(Icons.calendar_today_outlined, size: 15, color: indigo),
        gap(8),
        Flexible(
          child: label(dateText, size: 13, color: const Color(0xff385880)),
        ),
      ],
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: primary(
            t('Receipts', 'Орлого'),
            actionIcon(ActionType.receive),
            () => go(_Page.receipts),
          ),
        ),
        gap(narrow ? 7 : 11),
        Flexible(
          child: primary(
            t('Transfers', 'Шилжүүлэг'),
            actionIcon(ActionType.transfer),
            () => go(_Page.transfers),
            secondary: true,
          ),
        ),
      ],
    );
    return Container(
      height: h,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xffeef4ff), Color(0xffe4efff), Color(0xffd6efee)],
          stops: [0, .55, 1],
        ),
        borderRadius: radius(18),
        border: Border.all(color: const Color(0xffd1e3f0)),
      ),
      child: Stack(
        children: [
          Positioned(
            top: small ? 20 : 4,
            bottom: small ? 57 : 0,
            right: small ? 0 : width * .03,
            width: visualWidth,
            child: const WarehouseArt(),
          ),
          Positioned(
            left: pad,
            top: small ? 17 : 20,
            right: small ? pad : visualWidth + 8,
            child: dateRow,
          ),
          Positioned(
            left: pad,
            top: small ? 49 : 44,
            width: small ? width * .47 : width - visualWidth - pad - 12,
            child: small
                ? Text(
                    heroTitle,
                    style: txt(
                      narrow ? 22 : 25,
                      FontWeight.w700,
                    ).copyWith(height: 1.1),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  )
                : FittedBox(
                    alignment: Alignment.centerLeft,
                    fit: BoxFit.scaleDown,
                    child: label(heroTitle, size: 34, weight: FontWeight.w700),
                  ),
          ),
          Positioned(
            bottom: small ? 17 : 19,
            left: pad,
            right: small ? pad : visualWidth + 4,
            child: Align(alignment: Alignment.centerLeft, child: actions),
          ),
        ],
      ),
    );
  }

  Widget stockBadge(Item i) {
    if (i.qty == 0) return badge(t('Out of stock', 'Дууссан'), red);
    if (expired(i)) return badge(t('Expired', 'Хугацаа хэтэрсэн'), red);
    if (i.low) return badge(t('${i.qty} left', '${i.qty} үлдсэн'), amber);
    if (soon(i)) return badge(t('Expiring', 'Дуусах дөхсөн'), red);
    return badge(t('In stock', 'Бэлэн'), teal);
  }
}
