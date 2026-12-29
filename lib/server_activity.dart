part of 'main.dart';

// Keep the server's document and shelf snapshots separate from StockBook.
// They can refer to the same goods and cannot be replayed as stock changes.
enum _ActivityKind {
  all,
  receipt,
  negativeStock,
  transfer,
  move,
  count,
  out,
  other,
}

class _ActivityRow {
  _ActivityRow.document(WarehouseInvoice doc)
    : invoice = doc,
      movement = null,
      kind = doc.isNegativeStock
          ? _ActivityKind.negativeStock
          : doc.showIncoming
          ? _ActivityKind.receipt
          : _ActivityKind.transfer,
      time = doc.missingDate ? null : doc.time;
  _ActivityRow.shelf(ShelfMovement m)
    : invoice = null,
      movement = m,
      time = m.time,
      kind = switch (m.kind) {
        'move' => _ActivityKind.move,
        'out' => _ActivityKind.out,
        'count' => _ActivityKind.count,
        _ => _ActivityKind.other,
      };

  final WarehouseInvoice? invoice;
  final ShelfMovement? movement;
  final _ActivityKind kind;
  final DateTime? time;

  static int newest(_ActivityRow a, _ActivityRow b) {
    final x = a.time, y = b.time;
    if (x == null) return y == null ? 0 : 1;
    return y == null ? -1 : y.compareTo(x);
  }
}

extension _ServerActivity on _HomeState {
  String _activityTitle(_ActivityKind kind) => switch (kind) {
    _ActivityKind.all => t('All activity', 'Бүгд'),
    _ActivityKind.receipt => t('Receipt', 'Орлогын падаан'),
    _ActivityKind.negativeStock => t('Negative stock', 'Сөрөг үлдэгдэл'),
    _ActivityKind.transfer => t('Transfer order', 'Шилжүүлгийн захиалга'),
    _ActivityKind.move => t('Shelf move', 'Тавиур солилт'),
    _ActivityKind.count => t('Counted', 'Тооллого'),
    _ActivityKind.out => t('Issued', 'Зарлага'),
    _ActivityKind.other => t('Other', 'Бусад'),
  };

  String _units(num? n) => n == null ? '—' : _invoiceMagnitude(n);
  String _shelfTime(ShelfMovement m) => m.time == null
      ? t('Date unavailable', 'Огноо байхгүй')
      : DateFormat('yyyy-MM-dd  HH:mm').format(m.time!);
  String _route(ShelfMovement m) {
    final from = m.source, to = m.destination;
    if (from.isEmpty && to.isEmpty) return '';
    if (m.kind != 'move' && (from.isEmpty || to.isEmpty)) {
      return from.isEmpty ? to : from;
    }
    final none = t('Unassigned', 'Хуваарилаагүй');
    return '${from.isEmpty ? none : from} → ${to.isEmpty ? none : to}';
  }

  void _openMovement(_ActivityRow row) {
    final m = row.movement!;
    final fields = {
      t('Product', 'Бараа'): m.product,
      'REF': m.ref,
      w.barcodeLotLabel: m.lot.isEmpty ? m.barcode : m.lot,
      if (m.lot.isNotEmpty && m.barcode.isNotEmpty && m.barcode != m.lot)
        t('Variant code', 'Хувилбарын код'): m.barcode,
      t('Date and time', 'Огноо, цаг'): _shelfTime(m),
      t('Warehouse', 'Агуулах'): m.warehouse,
      if (m.source.isNotEmpty || m.kind == 'move')
        t('From shelf', 'Аль тавиураас'): m.source.isEmpty
            ? t('Unassigned', 'Хуваарилаагүй')
            : m.source,
      if (m.destination.isNotEmpty || m.kind == 'move')
        t('To shelf', 'Аль тавиурт'): m.destination.isEmpty
            ? t('Unassigned', 'Хуваарилаагүй')
            : m.destination,
      if (m.kind == 'count') ...{
        t('Expected', 'Бүртгэлээр'): _units(m.expected),
        t('Counted', 'Тоолсон'): _units(m.quantity),
        if (m.quantity != null && m.expected != null)
          t('Difference', 'Зөрүү'): _units(m.quantity! - m.expected!),
      } else
        t('Quantity', 'Тоо ширхэг'): _units(m.quantity),
      if (row.kind == _ActivityKind.other) t('Type', 'Төрөл'): m.kind,
      t('Movement ID', 'Хөдөлгөөний ID'): m.id,
      t('Stock ID', 'Үлдэгдлийн ID'): m.stockId,
    };
    showDialog<void>(
      context: context,
      builder: (_) => _Sheet(
        title: _activityTitle(row.kind),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final field in fields.entries)
              if (field.value.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: pair(field.key, field.value),
                ),
          ],
        ),
      ),
    );
  }

  Widget _activityTile(_ActivityRow row) {
    final doc = row.invoice, m = row.movement;
    final display = _InvoiceDisplay(context, w);
    final (icon, color) = switch (row.kind) {
      _ActivityKind.receipt => (Icons.receipt_long_outlined, teal),
      _ActivityKind.negativeStock => (Icons.inventory_2_outlined, amber),
      _ActivityKind.transfer => (Icons.swap_horiz_rounded, indigo),
      _ActivityKind.count => (Icons.fact_check_outlined, indigo),
      _ActivityKind.out => (Icons.outbox_outlined, amber),
      _ => (Icons.warehouse_outlined, muted),
    };
    final title = doc != null
        ? _invoiceNumber(w, doc)
        : [
            m!.product,
            m.ref,
            m.barcode,
            m.lot,
            m.stockId,
          ].firstWhere((s) => s.isNotEmpty, orElse: () => m.warehouse);
    final details = doc != null
        ? [
            _invoiceDate(w, doc),
            if (doc.transfer) display.party(doc),
            display.status(doc),
          ]
        : [
            _shelfTime(m!),
            m.warehouse,
            _route(m),
            if (m.lot.isNotEmpty) 'LOT ${m.lot}',
            if (row.kind == _ActivityKind.other) m.kind,
          ];
    final quantity = doc != null
        ? _invoiceQuantity(doc)
        : m!.kind == 'count' && m.expected != null
        ? '${_units(m.expected)} → ${_units(m.quantity)}'
        : _units(m.quantity);
    return InkWell(
      key: doc != null
          ? ValueKey('activity-document-${doc.id}')
          : m!.id.isEmpty
          ? null
          : ValueKey('activity-movement-${m.id}'),
      onTap: () => doc != null ? display.show(doc) : _openMovement(row),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            tileIcon(icon, color, size: 34),
            gap(12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 2,
                    children: [
                      label(
                        _activityTitle(row.kind),
                        size: 12,
                        weight: FontWeight.w700,
                        color: color,
                      ),
                      if (quantity != '—')
                        label(quantity, size: 13, weight: FontWeight.w700),
                    ],
                  ),
                  gap(3),
                  label(title, size: 14, weight: FontWeight.w700, lines: 2),
                  gap(3),
                  label(
                    details
                        .where((s) => s.isNotEmpty && s != '—')
                        .join('  ·  '),
                    color: muted,
                    size: 12,
                    lines: 3,
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: muted, size: 18),
          ],
        ),
      ),
    );
  }

  Widget lotActivity(Item item) {
    final source = w.remote;
    if (source == null || source.branchId != w.branchIds[w.branch]) {
      return const SizedBox.shrink();
    }
    final stockId = source.stockId(item);
    final site = source.warehouseIdForItem(item);
    final rows = source.shelfHistory
        .where(
          (m) =>
              stockId.isNotEmpty &&
              m.stockId == stockId &&
              m.warehouseId == site,
        )
        .take(4);
    if (rows.isEmpty) {
      return label(
        source.historyAvailable
            ? t(
                'No recent shelf records for this lot.',
                'Энэ цувралын тавиурын хөдөлгөөн алга.',
              )
            : t('Shelf history unavailable.', 'Тавиурын түүх харах боломжгүй.'),
        size: 13,
        color: muted,
        lines: 2,
      );
    }
    return Column(
      children: [for (final m in rows) _activityTile(_ActivityRow.shelf(m))],
    );
  }

  Widget serverActivity({bool preview = false}) {
    final source = w.remote!;
    final selection = preview ? _ActivityKind.all : activityFilter;
    final query = preview ? '' : historySearch.text.trim();
    final words = _searchWords(query);
    final rows = <_ActivityRow>[];
    // The dashboard already has a recent invoices card. Its activity
    // preview is reserved for shelf changes, issues and counts.
    final receipts =
        !preview &&
        (selection == _ActivityKind.all ||
            selection == _ActivityKind.receipt ||
            selection == _ActivityKind.negativeStock);
    final transfers =
        !preview &&
        (selection == _ActivityKind.all || selection == _ActivityKind.transfer);
    final shelves =
        selection != _ActivityKind.transfer &&
        selection != _ActivityKind.negativeStock &&
        selection != _ActivityKind.receipt;
    for (final doc in [
      if (receipts) ...w.invoices.incoming(w.branch),
      if (transfers) ...w.invoices.transfers(w.branch),
    ]) {
      if (!doc.remote ||
          doc.branchId != w.branchIds[doc.showIncoming ? doc.to : doc.from]) {
        continue;
      }
      final row = _ActivityRow.document(doc);
      if (selection != _ActivityKind.all && row.kind != selection) continue;
      if (query.isNotEmpty &&
          !doc.matches(query) &&
          !doc.remoteId.toLowerCase().contains(query.toLowerCase())) {
        continue;
      }
      rows.add(row);
    }
    for (final m
        in preview ? source.shelfHistory.take(5) : source.shelfHistory) {
      final row = _ActivityRow.shelf(m);
      if (selection != _ActivityKind.all && row.kind != selection) continue;
      if (words.isNotEmpty && !words.every(m.search.contains)) continue;
      rows.add(row);
    }
    rows.sort(_ActivityRow.newest);
    final busy = w.onlineBusy || (receipts || transfers) && w.invoicesBusy;
    final missing = [
      if (shelves && (!source.historyAvailable || w.onlineError.isNotEmpty))
        t('Shelf history unavailable.', 'Тавиурын түүх харах боломжгүй.'),
      if ((receipts || transfers) &&
          (w.invoiceError.isNotEmpty ||
              !w.invoices.hasRemote ||
              w.invoices.listPartial))
        t(
          'Invoice history may be incomplete.',
          'Падааны түүх дутуу байж магадгүй.',
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!preview) ...[
          Row(
            children: [
              Expanded(
                child: label(
                  pageTitle(section),
                  size: 27,
                  weight: FontWeight.w700,
                ),
              ),
              IconButton(
                tooltip: t('Refresh activity', 'Хөдөлгөөн шинэчлэх'),
                icon: const Icon(Icons.refresh_rounded),
                onPressed: busy || w.sending ? null : () => w.refreshOnline(),
              ),
            ],
          ),
          gap(6),
          label(
            t(
              'Invoices and recent shelf records for this branch. Counts show expected → counted.',
              'Энэ салбарын падаан болон тавиурын сүүлийн хөдөлгөөн. Тооллого нь бүртгэлээр → тоолсон тоог харуулна.',
            ),
            size: 13,
            color: muted,
            lines: 4,
          ),
          gap(14),
          TextField(
            key: const ValueKey('activity-search'),
            controller: historySearch,
            onChanged: (_) => update(() {}),
            decoration: InputDecoration(
              hintText: t(
                'Invoice, product, REF, lot or shelf',
                'Падаан, бараа, REF, цуврал, тавиур',
              ),
              prefixIcon: ProductScanButton(
                w: w,
                key: const ValueKey('activity-scan'),
                onCode: (code) => update(() => historySearch.text = code),
              ),
              suffixIcon: query.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => update(() {
                        historySearch.clear();
                      }),
                    ),
            ),
          ),
          gap(12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final kind in _ActivityKind.values)
                KeyedSubtree(
                  key: ValueKey('activity-filter-${kind.name}'),
                  child: chip(
                    _activityTitle(kind),
                    selection == kind,
                    () => update(() {
                      activityFilter = kind;
                    }),
                  ),
                ),
            ],
          ),
          gap(16),
        ],
        Panel(
          pad: 0,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  16,
                  preview ? 6 : 16,
                  10,
                  preview ? 6 : 16,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: label(
                        preview
                            ? t(
                                'Recent shelf activity',
                                'Тавиурын сүүлийн хөдөлгөөн',
                              )
                            : t(
                                '${rows.length} records',
                                '${rows.length} бүртгэл',
                              ),
                        size: 16,
                        weight: FontWeight.w700,
                      ),
                    ),
                    if (preview)
                      TextButton(
                        onPressed: () => go(_Page.history),
                        child: Text(t('View all', 'Бүгд')),
                      ),
                  ],
                ),
              ),
              if (busy)
                const LinearProgressIndicator()
              else if (missing.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                  child: label(
                    missing.join(' '),
                    color: amber,
                    size: 13,
                    lines: 4,
                  ),
                ),
              if (rows.isEmpty &&
                  !busy &&
                  (missing.isEmpty || query.isNotEmpty))
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: label(
                    preview
                        ? t(
                            'No recent shelf changes.',
                            'Тавиурын сүүлийн хөдөлгөөн алга.',
                          )
                        : query.isNotEmpty || selection != _ActivityKind.all
                        ? t('No matching activity', 'Хөдөлгөөн олдсонгүй')
                        : t(
                            'No activity returned for this branch.',
                            'Энэ салбарт хөдөлгөөн алга.',
                          ),
                    color: muted,
                    size: 14,
                    lines: 2,
                  ),
                ),
              WarehousePages(
                w: w,
                id: 'activity',
                rows: preview ? rows.take(5).toList() : rows,
                resetKey: (selection, query),
                builder: (page) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final row in page) ...[
                      Divider(height: 1, color: line),
                      KeyedSubtree(
                        key: ObjectKey(row.movement ?? row.invoice!),
                        child: _activityTile(row),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
