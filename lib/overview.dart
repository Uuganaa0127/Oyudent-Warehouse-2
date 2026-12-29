part of 'main.dart';

extension _Overview on _HomeState {
  Widget overview(double width) {
    final limit = alertLimit;
    final skipped = w.remote?.skippedBalances ?? 0;
    final stock = w.remote?.stockAvailable == false
        ? null
        : _DashboardStock(w.book, w.branch, DateTime.now(), limit);
    final unavailable = t(
      'Stock unavailable. Refresh to retry.',
      'Үлдэгдэл ачаалагдсангүй. Дахин шинэчилнэ үү.',
    );
    final allReceipts = w.invoices.incoming(w.branch);
    final receipts = allReceipts.where((doc) => !doc.isNegativeStock).toList();
    final transfers = w.invoices.transfers(w.branch);
    // The two lists are already sorted by date. Only their leading rows
    // can appear in this preview. A transfer can also have a linked receipt.
    final recent = {
      for (final doc in receipts.take(3)) doc.id: doc,
      for (final doc in transfers.take(3)) doc.id: doc,
    }.values.toList()..sort((a, b) => b.time.compareTo(a.time));
    final log = w.connected ? const <Movement>[] : w.log;
    final incoming = w.incomingPending;
    final lines = <(Map<String, dynamic>, Map, Variant?, int)>[];
    var expected = 0;
    for (final invoice in incoming) {
      for (final row
          in (invoice['rows'] as List? ?? const []).whereType<Map>()) {
        final quantity = int.tryParse('${row['qty']}') ?? 0;
        expected += quantity;
        if (lines.length < 3) {
          lines.add((invoice, row, w.expectedVariant(row), quantity));
        }
      }
    }
    final invoiceState = w.invoicesBusy
        ? t('Loading invoices…', 'Падаан ачаалж байна…')
        : w.connected && !w.invoices.hasRemote
        ? t('Invoices unavailable', 'Падаан ачаалагдсангүй')
        : w.invoiceError.isNotEmpty || w.invoices.partial
        ? t('Partial data', 'Дутуу мэдээлэл')
        : '';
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
      VoidCallback? goTo,
      List<Widget> rows,
      String none, {
      String? shortcut,
      _Filter? filter,
    }) => Panel(
      pad: 0,
      SizedBox(
        height: dual ? 241 : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: goTo,
              child: Ink(
                color: paper,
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
                    if (shortcut != null && filter != null)
                      InkWell(
                        key: ValueKey('dash-${filter.name}'),
                        onTap: () => go(_Page.inventory, filter),
                        borderRadius: radius(8),
                        child: badge(shortcut, tint),
                      ),
                    gap(8),
                    if (goTo != null)
                      Icon(Icons.arrow_forward_rounded, size: 18, color: muted),
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: line),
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
      t('Reorder list', 'Нөөц нөхөх'),
      '',
      amber,
      stock == null ? null : onLow,
      [
        for (final i in stock?.low.rows ?? const <Item>[])
          entry(
            itemIcon(i),
            i.name,
            '${i.ref}  ·  ${i.shelf}',
            limit == null
                ? t(
                    '${i.qty} / min ${i.minimum}',
                    '${i.qty} / доод ${i.minimum}',
                  )
                : nf.format(i.qty),
            i.qty <= 0 ? red : amber,
            () => detail(i),
          ),
      ],
      stock == null
          ? unavailable
          : t(
              'No low balances in the loaded stock.',
              'Уншсан үлдэгдэлд нөөц багатай бараа алга.',
            ),
      shortcut: stock == null
          ? null
          : t('Zero · ${stock.empty}', 'Үлдэгдэлгүй · ${stock.empty}'),
      filter: _Filter.empty,
    );
    final expiryPanel = block(
      t('Expiry dates', 'Дуусах огноо'),
      '',
      red,
      stock == null ? null : onExpiry,
      [
        for (final i in stock?.expiry.rows ?? const <Item>[])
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
      stock == null
          ? unavailable
          : t(
              'No expired lots or expiries in the next 30 days.',
              '30 хоногт хугацаа дуусах бараа байхгүй.',
            ),
      shortcut: stock == null
          ? null
          : t('Expired · ${stock.expired}', 'Хэтэрсэн · ${stock.expired}'),
      filter: _Filter.expired,
    );
    final incomingPanel = block(
      t('Incoming products', 'Ирэх бараа'),
      nf.format(expected) + t(' units', ' ш'),
      teal,
      () => go(_Page.incoming),
      [
        for (final (d, l, v, qty) in lines)
          entry(
            tileIcon(Icons.local_shipping_outlined, teal, size: 33),
            v?.product.name ?? l['description'] ?? l['ref'] ?? '—',
            [
              v?.ref ?? l['ref'],
              v?.label,
              d['number'],
            ].whereType<String>().join('  ·  '),
            '× ${nf.format(qty)}',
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
        for (final d in recent.take(3))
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
      invoiceState.isEmpty
          ? t('No invoices yet.', 'Падаан байхгүй.')
          : invoiceState,
    );
    Widget chart(Widget child) => Panel(
      pad: cardWidth < 425 ? 14 : 18,
      SizedBox(height: 244, child: child),
    );
    final historyChart = chart(
      w.connected
          ? Column(
              children: [
                if (invoiceState.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: label(invoiceState, size: 12, color: amber),
                  ),
                Expanded(
                  child: MovementChart.documents(
                    receipts: receipts,
                    transfers: transfers,
                    mn: w.mn,
                  ),
                ),
              ],
            )
          : MovementChart(movements: log, mn: w.mn),
    );
    final groups = chart(
      _StockBreakdown(w, stock, (byBrand, name) {
        go(_Page.inventory, _Filter.available);
        update(() {
          if (byBrand) {
            catalogBrand = name;
          } else {
            category = name;
          }
        });
      }),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        hero(width),
        if (skipped > 0)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: label(
              t(
                'Partial stock totals · $skipped fractional or missing balances excluded',
                'Дутуу үлдэгдэл · Бутархай эсвэл тоо дутуу $skipped мөрийг хассан',
              ),
              lines: 3,
              color: amber,
              size: 13,
            ),
          ),
        gap(g),
        overviewTiles(width, g, stock, incoming.length, expected),
        _attention(stock, allReceipts, transfers, incoming.length, g),
        if (_canCompare(w)) ...[
          gap(g),
          _BranchComparison(
            key: ValueKey((w.branch, w.branchIds[w.branch])),
            w: w,
          ),
        ],
        gap(g),
        for (final pair in [
          (historyChart, groups),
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
        if (w.connected)
          serverActivity(preview: true)
        else
          movementList(log.take(5).toList(), width, preview: true),
      ],
    );
  }

  Widget hero(double width) {
    final small = width < 620;
    final compact = width < 380;
    final dateText = w.mn
        ? DateFormat('yyyy.MM.dd, EEEE', 'mn').format(DateTime.now())
        : DateFormat('EEEE, MMMM d, y', 'en').format(DateTime.now());
    final refresh = w.lastStockRefresh;
    final busy = w.onlineBusy || w.invoicesBusy || w.sending;
    final time = refresh == null ? '' : DateFormat('HH:mm').format(refresh);
    final canReview =
        w.remote != null &&
        w.session != null &&
        CountAccess.fromUser(w.session!.access) != CountAccess.none;
    final draft = w.counts.draft(w.branch).length;
    void review() => showDialog<void>(
      context: context,
      builder: (_) => _ServerCountHistory(w, review: true),
    );
    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: primary(
            t(small ? 'Add invoice' : 'Add incoming invoice', 'Падаан нэмэх'),
            Icons.add_rounded,
            w.sending || (!w.connected && w.invoices.hasRemote)
                ? null
                : () => _openArrival(context, w),
          ),
        ),
        gap(compact ? 6 : 10),
        Flexible(
          child: primary(
            draft > 0
                ? t('Resume count ($draft)', 'Үргэлжлүүлэх ($draft)')
                : t('Count stock', 'Тоолох'),
            Icons.fact_check_outlined,
            () => countStock(),
            secondary: true,
          ),
        ),
        if (canReview) ...[
          gap(compact ? 5 : 10),
          if (width < 950)
            IconButton.filledTonal(
              tooltip: t('Review counts', 'Тооллого хянах'),
              icon: const Icon(Icons.rule_rounded),
              onPressed: busy ? null : review,
            )
          else
            Flexible(
              child: primary(
                t('Review counts', 'Тооллого хянах'),
                Icons.rule_rounded,
                busy ? null : review,
                secondary: true,
              ),
            ),
        ],
      ],
    );
    final stacked = width < (canReview ? 930 : 810);
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          alignment: Alignment.centerLeft,
          fit: BoxFit.scaleDown,
          child: label(
            t('Warehouse overview', 'Агуулахын тойм'),
            size: small ? 25 : 31,
            weight: FontWeight.w800,
          ),
        ),
        gap(5),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.calendar_today_outlined, size: 14, color: muted),
                gap(6),
                Flexible(child: label(dateText, size: 13, color: muted)),
              ],
            ),
            if (w.connected)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    w.onlineBusy
                        ? Icons.sync_rounded
                        : refresh == null
                        ? Icons.cloud_off_outlined
                        : Icons.cloud_done_outlined,
                    size: 16,
                    color: w.onlineBusy
                        ? muted
                        : refresh == null
                        ? amber
                        : teal,
                  ),
                  gap(5),
                  Flexible(
                    child: label(
                      w.onlineBusy
                          ? t('Refreshing stock…', 'Шинэчилж байна…')
                          : refresh == null
                          ? t('Stock unavailable', 'Үлдэгдэл ачаалагдсангүй')
                          : t('Stock updated $time', 'Шинэчилсэн $time'),
                      size: 13,
                      color: refresh == null && !w.onlineBusy ? amber : muted,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
    final toolbar = Row(
      children: [
        Expanded(child: title),
        if (w.connected) ...[
          gap(8),
          IconButton.outlined(
            key: const ValueKey('dash-refresh'),
            style: IconButton.styleFrom(
              backgroundColor: cardSurface,
              foregroundColor: indigo,
              side: BorderSide(color: panelEdge),
              shape: RoundedRectangleBorder(borderRadius: radius(10)),
              minimumSize: const Size.square(44),
            ),
            tooltip: t('Refresh overview', 'Тойм шинэчлэх'),
            onPressed: busy ? null : () => w.refreshOnline(),
            icon: const Icon(Icons.refresh_rounded, size: 21),
          ),
        ],
        if (!stacked) ...[gap(10), actions],
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        toolbar,
        if (stacked) ...[gap(14), actions],
        if (!small) gap(6),
      ],
    );
  }

  Widget stockBadge(Item i) {
    if (i.qty == 0) return badge(t('Out of stock', 'Дууссан'), red);
    if (expired(i)) return badge(t('Expired', 'Хугацаа хэтэрсэн'), red);
    if (i.qty <= (alertLimit ?? i.minimum)) {
      return badge(t('${i.qty} left', '${i.qty} үлдсэн'), amber);
    }
    if (soon(i)) return badge(t('Expiring', 'Дуусах дөхсөн'), red);
    return badge(t('In stock', 'Бэлэн'), teal);
  }
}
