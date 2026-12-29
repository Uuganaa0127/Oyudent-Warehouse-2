part of 'main.dart';

bool _canCompare(Workspace w) =>
    !w.connected ||
    (w.branchChoices.length > 1 &&
        CountAccess.fromUser(w.session!.access) != CountAccess.none);

class _BranchComparison extends StatefulWidget {
  const _BranchComparison({super.key, required this.w});
  final Workspace w;
  @override
  State<_BranchComparison> createState() => _BranchComparisonState();
}

class _BranchComparisonState extends State<_BranchComparison> {
  Workspace get w => widget.w;
  bool visible = false, loading = false;
  final data = <String, _DashboardStock?>{};
  int generation = 0;

  Future<void> refresh({bool reuseCurrent = false}) async {
    final run = ++generation;
    final account = w.session;
    final site = w.branchIds[w.branch];
    bool active() =>
        mounted &&
        generation == run &&
        account == w.session &&
        site == w.branchIds[w.branch] &&
        _canCompare(w);
    final now = DateTime.now();
    setState(() {
      loading = true;
      data.clear();
    });
    if (!w.connected) {
      for (final b in Branch.values) {
        data[b.name] = _DashboardStock(w.book, b, now, null);
      }
    } else {
      final source = ConnectedWarehouse(w.api!);
      try {
        final allowed = await source.branchChoices();
        if (!active()) return;
        for (final site in allowed) {
          if (!w.branchChoices.any(
            (b) => b.id == site.id && b.branch == site.branch,
          )) {
            continue;
          }
          try {
            final remote = reuseCurrent && w.remote?.branchId == site.id
                ? w.remote!
                : await source.load(site.branch, site.id);
            if (!active()) return;
            data[site.id] = remote.stockAvailable && remote.skippedBalances == 0
                ? _DashboardStock(remote.book, site.branch, now, null)
                : null;
          } catch (_) {
            if (!active()) return;
            data[site.id] = null;
          }
          setState(() {});
        }
      } catch (_) {
        if (!active()) return;
        data.clear();
      }
    }
    if (active()) setState(() => loading = false);
  }

  @override
  void didUpdateWidget(_BranchComparison oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (snapshot != w.lastStockRefresh && visible) {
      data.clear();
      generation++;
      visible = loading = false;
    }
    snapshot = w.lastStockRefresh;
  }

  late DateTime? snapshot = w.lastStockRefresh;

  @override
  Widget build(BuildContext context) {
    final t = w.t;
    final choices = w.connected
        ? [for (final s in w.branchChoices) (s.id, s.label, s.branch)]
        : [
            for (final b in Branch.values)
              (b.name, b == Branch.centech ? 'Centech' : 'Oyudent', b),
          ];
    return Panel(
      pad: 10,
      Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextButton.icon(
                  key: const ValueKey('compare-branches'),
                  icon: const Icon(Icons.compare_arrows_rounded),
                  label: Text(t('Compare branches', 'Салбарууд харьцуулах')),
                  onPressed: () {
                    setState(() => visible = !visible);
                    if (visible) {
                      snapshot = w.lastStockRefresh;
                      unawaited(refresh(reuseCurrent: true));
                    } else {
                      generation++;
                      loading = false;
                    }
                  },
                  style: TextButton.styleFrom(alignment: Alignment.centerLeft),
                ),
              ),
              if (visible)
                IconButton(
                  onPressed: loading ? null : refresh,
                  tooltip: t('Refresh comparison', 'Харьцуулалт шинэчлэх'),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              Icon(
                visible ? Icons.expand_less : Icons.expand_more,
                color: muted,
              ),
            ],
          ),
          if (visible) ...[
            if (loading) const LinearProgressIndicator(),
            for (final (id, name, b) in choices)
              Container(
                margin: const EdgeInsets.only(top: 6),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: lightSilver,
                  borderRadius: radius(10),
                ),
                child: Row(
                  children: [
                    branchMark(b),
                    gap(10),
                    Expanded(
                      child: Wrap(
                        spacing: 22,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          label(name, weight: FontWeight.w700),
                          if (data[id] case final s?) ...[
                            pair(t('Units', 'Ширхэг'), nf.format(s.units)),
                            pair(t('Products', 'Бараа'), nf.format(s.products)),
                            pair(
                              t('Zero balance', 'Үлдэгдэлгүй'),
                              nf.format(s.empty),
                            ),
                            pair(
                              t('Expiry ≤ 30 days', 'Хугацаа ≤ 30 хоног'),
                              nf.format(s.expiry.count),
                            ),
                          ] else
                            label(
                              loading && !data.containsKey(id)
                                  ? t('Loading…', 'Уншиж байна…')
                                  : t(
                                      'Unavailable or partial',
                                      'Дутуу эсвэл боломжгүй',
                                    ),
                              color: muted,
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _PlanningPage extends StatefulWidget {
  const _PlanningPage({super.key, required this.w, required this.openItem});
  final Workspace w;
  final ValueChanged<String> openItem;
  @override
  State<_PlanningPage> createState() => _PlanningPageState();
}

class _PlanningPageState extends State<_PlanningPage> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  int days = 30, horizon = 30, filter = 0, version = 0;
  String query = '';
  List<WarehouseApiRow>? orders, lines;
  final _windows = <(DateTime, int), SalesWindow>{};
  int excludedInbound = 0, unmatchedSales = 0;
  bool failed = false, loading = false;
  late ConnectedStock? loadedSource = w.remote;
  List<StockOutlook> rows = [];
  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void didUpdateWidget(_PlanningPage old) {
    super.didUpdateWidget(old);
    if (loadedSource != w.remote) {
      loadedSource = w.remote;
      unawaited(load());
    } else if (!loading && !failed) {
      calculate();
    }
  }

  void calculate() {
    final now = DateTime.now();
    final remote = w.remote;
    final inbound = <String, int>{};
    final variants = w.items.map((x) => x.spec.id).toSet();
    final invoiceIds = <String>{};
    excludedInbound = 0;
    for (final invoice in w.incomingPending) {
      final id = invoice['id']?.toString() ?? '';
      final excluded =
          invoice['issue'] != null ||
          invoice['changed'] == true ||
          (w.inboxShared && invoice['version'] == null) ||
          (id.isNotEmpty && !invoiceIds.add(id));
      for (final row
          in (invoice['rows'] as List? ?? const []).whereType<Map>()) {
        final key = row['variant']?.toString() ?? '';
        final qty = int.tryParse(row['qty'].toString()) ?? 0;
        if (excluded || !variants.contains(key) || qty <= 0) {
          excludedInbound++;
          continue;
        }
        inbound[key] = (inbound[key] ?? 0) + qty;
      }
    }
    try {
      if (w.connected &&
          (remote == null ||
              !remote.stockAvailable ||
              remote.skippedBalances > 0)) {
        throw const FormatException();
      }
      final sales = w.connected
          ? _windows.putIfAbsent((
              DateUtils.dateOnly(now),
              days,
            ), () => SalesWindow.server(w.branchId, now, days, orders!, lines!))
          : SalesWindow.demo(w.book, w.branch, now, days);
      String variantKey(Variant v) => remote?.variantId(v) ?? v.id;
      unmatchedSales = sales.units.keys
          .toSet()
          .difference(w.items.map((x) => variantKey(x.spec)).toSet())
          .length;
      rows = StockOutlook.project(
        items: w.items,
        sales: sales,
        targetDays: horizon,
        inbound: inbound,
        variantId: variantKey,
      );
      failed = false;
    } on FormatException {
      failed = true;
      rows = [];
    }
  }

  Future<void> load() async {
    final token = ++version;
    _windows.clear();
    loading = w.connected;
    failed = false;
    rows = [];
    if (w.connected) {
      final id = w.branchId;
      final api = w.api!;
      try {
        final result = await Future.wait([api.orders(id), api.salesLines(id)]);
        if (!mounted ||
            token != version ||
            api != w.api ||
            id != w.branchIds[w.branch]) {
          return;
        }
        orders = result[0];
        lines = result[1];
      } catch (_) {
        if (mounted && token == version) {
          setState(() {
            loading = false;
            failed = true;
          });
        }
        return;
      }
    }
    setState(() {
      loading = false;
      calculate();
    });
  }

  Widget period(
    String title,
    int current,
    List<int> options,
    ValueChanged<int> change,
  ) => PopupMenuButton<int>(
    enabled: !loading && !failed,
    initialValue: current,
    position: PopupMenuPosition.under,
    onSelected: (value) => setState(() {
      change(value);
      calculate();
    }),
    itemBuilder: (_) => [
      for (final n in options)
        PopupMenuItem(value: n, child: Text(t('$n days', '$n хоног'))),
    ],
    child: Container(
      decoration: BoxDecoration(
        borderRadius: radius(10),
        border: Border.all(color: panelEdge),
        color: cardSurface,
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 9, 10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: label(
              '$title · ${t('$current days', '$current хоног')}',
              size: 13,
              lines: 2,
            ),
          ),
          const Icon(Icons.expand_more_rounded, size: 18),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final names = [
      t('All', 'Бүгд'),
      t('Reorder', 'Захиалах'),
      t('Slow moving', 'Удаан эргэлттэй'),
      t('Expiry risk', 'Хугацааны эрсдэл'),
    ];
    bool matchesFilter(StockOutlook x, int f) => switch (f) {
      1 => x.reorder > 0,
      2 => x.slow,
      3 => x.expiryRisk > 0,
      _ => true,
    };
    final visible = rows
        .where((row) => matchesFilter(row, filter) && matches(row.item, query))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: label(
                t('Stock forecast', 'Нөөцийн тооцоо'),
                size: 26,
                weight: FontWeight.w800,
                lines: 2,
              ),
            ),
            IconButton.filledTonal(
              key: const ValueKey('forecast-refresh'),
              onPressed: loading
                  ? null
                  : () {
                      if (w.connected) {
                        unawaited(w.refreshOnline());
                      } else {
                        unawaited(load());
                      }
                    },
              tooltip: t('Refresh forecast', 'Тооцоо шинэчлэх'),
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        gap(10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            period(t('Sales history', 'Борлуулалт'), days, [
              14,
              30,
              60,
              90,
            ], (n) => days = n),
            period(t('Target stock', 'Нөөцийн зорилт'), horizon, [
              14,
              30,
              60,
              90,
            ], (n) => horizon = n),
          ],
        ),
        gap(14),
        if (loading)
          const LinearProgressIndicator()
        else if (failed)
          Panel(
            Column(
              children: [
                Text(
                  t(
                    'Sales or stock history is unavailable or incomplete. Check access and refresh to calculate orders.',
                    'Борлуулалт эсвэл үлдэгдлийн мэдээлэл дутуу байна. Эрхээ шалгаж дахин ачаална уу.',
                  ),
                  style: txt(14, FontWeight.w600, amber),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    unawaited(load());
                  }),
                  child: Text(t('Retry', 'Дахин оролдох')),
                ),
              ],
            ),
          )
        else ...[
          if (_canCompare(w)) ...[_BranchComparison(w: w), gap(12)],
          Panel(
            pad: 16,
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  w.connected
                      ? t(
                          'Based on shipped and delivered sales. Internal transfers are excluded.',
                          'Хүргэлтэд гарсан болон хүргэгдсэн борлуулалтаар тооцно. Дотоод шилжүүлэг орохгүй.',
                        )
                      : t(
                          'Demo forecast uses recorded stock issues.',
                          'Туршилтын тооцоонд зарлагын түүх ашиглана.',
                        ),
                  style: txt(14, FontWeight.w700),
                ),
                gap(7),
                Text(
                  t(
                    'Estimates use average daily sales, earliest expiry first and matched inbound units arriving within the target period. Slow moving means no sales or at least 90 days of supply. Review before ordering.',
                    'Өдрийн дундаж борлуулалтаар тооцно. Хугацаа дөхсөн барааг эхэлж зарж, таарсан ирэх барааг сонгосон хугацаанд ирнэ гэж үзнэ. Удаан эргэлттэй бараа борлуулалтгүй эсвэл 90-ээс дээш хоногийн нөөцтэй.',
                  ),
                  style: txt(13, FontWeight.w500, muted),
                ),
                if (excludedInbound > 0 || unmatchedSales > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      t(
                        'Excluded from estimates · $excludedInbound unconfirmed or unmatched incoming lines · $unmatchedSales sold variants without a stock record',
                        'Тооцоонд ороогүй · Ирэх падааны $excludedInbound мөр · Үлдэгдэлд таараагүй $unmatchedSales нэрийн бараа',
                      ),
                      style: txt(13, FontWeight.w600, amber),
                    ),
                  ),
                gap(14),
                TextField(
                  onChanged: (v) => setState(() => query = v),
                  decoration: InputDecoration(
                    hintText: t(
                      'Search product or REF',
                      'Бараа эсвэл REF хайх',
                    ),
                    prefixIcon: const Icon(Icons.search),
                  ),
                ),
                gap(12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    for (var i = 0; i < names.length; i++)
                      ChoiceChip(
                        key: ValueKey('forecast-filter-$i'),
                        selected: filter == i,
                        showCheckmark: false,
                        onSelected: (_) => setState(() => filter = i),
                        label: Text(
                          '${names[i]} · ${rows.where((x) => matchesFilter(x, i)).length}',
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          gap(12),
          if (visible.isEmpty)
            Panel(
              Text(
                t('No matching stock', 'Тохирох бараа байхгүй'),
                style: txt(),
              ),
            )
          else
            WarehousePages<StockOutlook>(
              w: w,
              id: 'forecast',
              rows: visible,
              resetKey: (days, horizon, filter, query),
              builder: (page) => LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 900;
                  final amount = NumberFormat('#,##0.##', 'en_US');
                  Widget metric(String value, {Color? tint}) => SizedBox(
                    width: 95,
                    child: label(
                      value,
                      size: 13,
                      weight: FontWeight.w700,
                      color: tint ?? ink,
                      lines: 2,
                    ),
                  );
                  final heads = [
                    t('On hand', 'Үлдэгдэл'),
                    t('Sold', 'Зарсан'),
                    t('Days left', 'Хүрэх хоног'),
                    t('Inbound', 'Ирэх'),
                  ];
                  Widget tableRow(StockOutlook r, int index) {
                    final values = [
                      nf.format(r.onHand),
                      amount.format(r.sold),
                      r.cover?.toStringAsFixed(1) ?? '—',
                      nf.format(r.inbound),
                    ];
                    final product = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        label(r.item.name, weight: FontWeight.w700, lines: 2),
                        if (r.item.ref.isNotEmpty ||
                            r.item.variant.isNotEmpty) ...[
                          gap(4),
                          label(
                            [
                              r.item.ref,
                              r.item.variant,
                            ].where((s) => s.isNotEmpty).join(' · '),
                            size: 12,
                            color: muted,
                          ),
                        ],
                      ],
                    );
                    final flags = Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        badge(
                          t('Order · ${r.reorder}', 'Захиалах · ${r.reorder}'),
                          r.reorder > 0 ? indigo : muted,
                        ),
                        if (r.expiryRisk > 0)
                          badge(
                            t(
                              'At risk · ${r.expiryRisk}',
                              'Эрсдэлтэй · ${r.expiryRisk}',
                            ),
                            red,
                          ),
                        if (r.slow) badge(names[2], amber),
                      ],
                    );
                    return Ink(
                      color: index.isEven ? cardSurface : lightSilver,
                      child: InkWell(
                        onTap: () => widget.openItem(
                          r.item.ref.isNotEmpty ? r.item.ref : r.item.name,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 14,
                          ),
                          child: wide
                              ? Row(
                                  children: [
                                    Expanded(child: product),
                                    gap(10),
                                    for (final v in values) metric(v),
                                    SizedBox(width: 220, child: flags),
                                    Icon(
                                      Icons.arrow_outward_rounded,
                                      color: muted,
                                      size: 16,
                                    ),
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(child: product),
                                        Icon(
                                          Icons.arrow_outward_rounded,
                                          color: muted,
                                          size: 16,
                                        ),
                                      ],
                                    ),
                                    gap(12),
                                    Wrap(
                                      spacing: 20,
                                      runSpacing: 10,
                                      children: [
                                        for (var i = 0; i < 4; i++)
                                          pair(heads[i], values[i]),
                                      ],
                                    ),
                                    gap(9),
                                    flags,
                                  ],
                                ),
                        ),
                      ),
                    );
                  }

                  return Panel(
                    pad: 0,
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (wide)
                          Ink(
                            color: paper,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 13,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: label(
                                    t('Product · variant', 'Бараа · хувилбар'),
                                    weight: FontWeight.w700,
                                  ),
                                ),
                                gap(10),
                                for (final h in heads) metric(h, tint: muted),
                                SizedBox(
                                  width: 236,
                                  child: label(
                                    t('Recommendation', 'Зөвлөмж'),
                                    weight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        for (final (i, r) in page.indexed) tableRow(r, i),
                      ],
                    ),
                  );
                },
              ),
            ),
        ],
      ],
    );
  }
}
