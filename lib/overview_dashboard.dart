part of 'main.dart';

/// Keep only the visible alerts. Ordering a whole warehouse to render three
/// rows is expensive, particularly when most stock is below its minimum.
class _StockAlerts {
  _StockAlerts(this.compare);
  final Comparator<Item> compare;
  final rows = <Item>[];
  int count = 0;

  void add(Item row) {
    count++;
    if (rows.length == 3 && compare(row, rows.last) >= 0) return;
    final index = rows.indexWhere((e) => compare(row, e) < 0);
    rows.insert(index == -1 ? rows.length : index, row);
    if (rows.length > 3) rows.removeLast();
  }
}

class _DashboardStock {
  final low = _StockAlerts(
    (a, b) => (a.qty - a.minimum).compareTo(b.qty - b.minimum),
  );
  final expiry = _StockAlerts((a, b) => a.expiry!.compareTo(b.expiry!));
  final categories = <String, int>{}, brands = <String, int>{};
  int units = 0, products = 0, empty = 0, expired = 0, incomplete = 0;

  _DashboardStock(StockBook book, Branch branch, DateTime now, this.limit) {
    final today = DateUtils.dateOnly(now);
    final totals = <Product, int>{};
    for (final i in book.items) {
      if (i.branch != branch) continue;
      if (i.qty <= (limit ?? i.minimum)) low.add(i);
      if (i.qty == 0) empty++;
      if (i.qty <= 0) continue;
      if (_missingDetails(i)) incomplete++;
      if (i.expiring(now)) {
        expiry.add(i);
        if (i.expiry!.isBefore(today)) expired++;
      }
      units += i.qty;
      totals[i.product] = (totals[i.product] ?? 0) + i.qty;
    }
    products = totals.length;
    // Group only once per stocked product, even for many lots and shelves.
    final names = <String, String>{};
    totals.forEach((product, qty) {
      final category = product.category;
      final brand = product.manufacturer.trim();
      final name = names.putIfAbsent(brandKey(brand), () => brand);
      categories[category] = (categories[category] ?? 0) + qty;
      brands[name] = (brands[name] ?? 0) + qty;
    });
  }
  final int? limit;
}

extension _OverviewTiles on _HomeState {
  Widget _limitPicker(int limit) {
    final site = w.remote!.branchId;
    return PopupMenuButton<int>(
      key: const ValueKey('dash-limit'),
      tooltip: t(
        'Set the low stock alert for this branch and session',
        'Энэ салбарын нөөцийн дохиог түр тохируулах',
      ),
      initialValue: limit,
      position: PopupMenuPosition.under,
      onSelected: (n) => update(() => _alertLimits[site] = n),
      itemBuilder: (_) => [
        PopupMenuItem<int>(
          enabled: false,
          child: Text(
            t('This branch · Current session', 'Энэ салбар · Түр тохиргоо'),
          ),
        ),
        for (final n in [0, 1, 3, 5, 10, 20])
          PopupMenuItem(value: n, child: Text(t('≤ $n units', '≤ $n ш'))),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          label(
            t('Alert at ≤ $limit', 'Дохио ≤ $limit ш'),
            size: 12.5,
            color: amber,
            weight: FontWeight.w700,
          ),
          Icon(Icons.keyboard_arrow_down_rounded, size: 16, color: amber),
        ],
      ),
    );
  }

  Widget overviewTiles(
    double width,
    double spacing,
    _DashboardStock? stock,
    int expected,
    int incomingUnits,
  ) {
    final across = width >= 760 ? 4 : 2;
    final size = (width - (across - 1) * spacing) / across;
    final small = size < 175;
    Widget tile(
      String id,
      IconData icon,
      Color tint,
      String title,
      int? count,
      String subtitle,
      VoidCallback open,
    ) {
      final main = id == 'on-hand' && count != null;
      return Panel(
        key: ValueKey('dash-$id'),
        background: main ? cobalt : null,
        pad: small ? 12 : 17,
        onTap: count == null ? null : open,
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (!small) ...[
                  tileIcon(icon, main ? white : tint, size: 32),
                  gap(9),
                ],
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: label(
                      title,
                      color: main ? white : ink,
                      weight: FontWeight.w700,
                      size: 14.5,
                    ),
                  ),
                ),
                if (small) ...[
                  gap(3),
                  Icon(icon, size: 17, color: main ? white : tint),
                ] else
                  Icon(
                    Icons.arrow_outward_rounded,
                    size: 16,
                    color: main ? white : muted,
                  ),
              ],
            ),
            gap(7),
            SizedBox(
              height: small ? 33 : 42,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: label(
                  count == null ? '—' : nf.format(count),
                  color: main
                      ? white
                      : count == null
                      ? muted
                      : id == 'incoming' || count == 0
                      ? ink
                      : tint,
                  size: 35,
                  weight: FontWeight.w800,
                ),
              ),
            ),
            gap(3),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: id == 'low' && stock?.limit != null
                  ? _limitPicker(stock!.limit!)
                  : label(
                      count == null
                          ? t('Unavailable', 'Мэдээлэл алга')
                          : subtitle,
                      size: 13,
                      color: main ? white : muted,
                    ),
            ),
          ],
        ),
      );
    }

    final products = nf.format(stock?.products ?? 0);
    final empty = nf.format(stock?.empty ?? 0);
    final expired = nf.format(stock?.expired ?? 0);
    final units = nf.format(incomingUnits);
    final cards = [
      tile(
        'on-hand',
        Icons.inventory_2_outlined,
        indigo,
        t('Units on hand', 'Нийт үлдэгдэл'),
        stock?.units,
        t(
          stock?.products == 1
              ? '1 product in stock'
              : '$products products in stock',
          '$products нэрийн бараа',
        ),
        () => go(_Page.inventory, _Filter.available),
      ),
      tile(
        'incoming',
        Icons.local_shipping_outlined,
        teal,
        t('Pending deliveries', 'Ирэх падаан'),
        expected,
        t(
          incomingUnits == 1 ? '1 unit expected' : '$units units expected',
          '$units ш ирнэ',
        ),
        () => go(_Page.incoming),
      ),
      tile(
        'low',
        Icons.trending_down_rounded,
        amber,
        t('Low stock', 'Нөөц бага'),
        stock?.low.count,
        t('$empty out of stock', 'Үлдэгдэлгүй $empty'),
        () => go(_Page.inventory, _Filter.low),
      ),
      tile(
        'expiry',
        Icons.event_outlined,
        red,
        t('Near expiry', 'Хугацаа дөхсөн'),
        stock?.expiry.count,
        t('30 days · $expired expired', '30 хоног · $expired хэтэрсэн'),
        () => go(_Page.inventory, _Filter.expiry),
      ),
    ];
    return Column(
      children: [
        for (int row = 0; row < cards.length; row += across) ...[
          if (row > 0) gap(spacing),
          Row(
            children: [
              for (int i = 0; i < across; i++) ...[
                if (i > 0) gap(spacing),
                Expanded(child: cards[row + i]),
              ],
            ],
          ),
        ],
      ],
    );
  }
}

class _StockBreakdown extends StatefulWidget {
  const _StockBreakdown(this.w, this.stock, this.open);
  final Workspace w;
  final _DashboardStock? stock;
  final void Function(bool byBrand, String name) open;
  @override
  State<_StockBreakdown> createState() => _StockBreakdownState();
}

class _StockBreakdownState extends State<_StockBreakdown> {
  bool byBrand = false;

  @override
  Widget build(BuildContext context) {
    final stock = widget.stock;
    final t = widget.w.t;
    final entries =
        (byBrand ? stock?.brands : stock?.categories)?.entries.toList() ?? [];
    entries.sort((a, b) {
      final byUnits = b.value.compareTo(a.value);
      return byUnits != 0 ? byUnits : a.key.compareTo(b.key);
    });
    final category = t('Category', 'Ангилал'), brand = t('Brand', 'Брэнд');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: label(
                  t('Stock by units', 'Үлдэгдэл, ширхгээр'),
                  weight: FontWeight.w700,
                  size: 17,
                ),
              ),
            ),
            gap(10),
            PopupMenuButton<bool>(
              key: const ValueKey('dash-group'),
              tooltip: t('Group stock by', 'Үлдэгдэл бүлэглэх'),
              initialValue: byBrand,
              position: PopupMenuPosition.under,
              onSelected: (v) => setState(() => byBrand = v),
              itemBuilder: (_) => [
                PopupMenuItem(value: false, child: Text(category)),
                PopupMenuItem(value: true, child: Text(brand)),
              ],
              child: Container(
                decoration: BoxDecoration(
                  border: Border.all(color: line),
                  borderRadius: radius(8),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    label(byBrand ? brand : category, size: 12),
                    gap(6),
                    const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
                  ],
                ),
              ),
            ),
          ],
        ),
        gap(10),
        if (stock == null || entries.isEmpty)
          Expanded(
            child: Center(
              child: label(
                stock == null
                    ? t('Stock unavailable', 'Үлдэгдэл ачаалагдсангүй')
                    : t(
                        'No positive balances loaded',
                        'Үлдэгдэлтэй бараа ачаалагдаагүй',
                      ),
                color: muted,
              ),
            ),
          )
        else
          Expanded(child: _distribution(entries, stock.units)),
      ],
    );
  }

  Widget _distribution(List<MapEntry<String, int>> entries, int total) {
    final t = widget.w.t;
    final top = entries.take(4).toList();
    final values = top.map((e) => e.value).toList();
    // The muted fifth arc includes every other category or brand.
    if (entries.length > top.length) {
      values.add(total - values.reduce((a, b) => a + b));
    }
    Widget row(int rank) {
      final item = rank < top.length ? top[rank] : null;
      final share = values[rank] / total;
      final name = item == null
          ? t('Other', 'Бусад')
          : item.key.isEmpty
          ? t('Unassigned', 'Тодорхойгүй')
          : byBrand
          ? item.key
          : widget.w.category(item.key);
      return InkWell(
        key: ValueKey('dash-group-$rank'),
        onTap: item == null || item.key.isEmpty
            ? null
            : () => widget.open(byBrand, item.key),
        borderRadius: radius(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: _StockRing.colors[rank],
                  borderRadius: radius(3),
                ),
              ),
              gap(9),
              Expanded(
                child: Tooltip(
                  message: name,
                  child: label(name, size: 13.5, weight: FontWeight.w600),
                ),
              ),
              gap(6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 88),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: label(
                    nf.format(values[rank]),
                    size: 14,
                    weight: FontWeight.w700,
                  ),
                ),
              ),
              gap(9),
              SizedBox(
                width: 41,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: label(
                    share < .01 ? '<1%' : '${(share * 100).round()}%',
                    size: 12,
                    color: muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (_, bounds) {
        final ring = math.min(bounds.maxHeight - 12, bounds.maxWidth * .35);
        return Row(
          children: [
            if (bounds.maxWidth >= 392) ...[
              SizedBox.square(
                dimension: ring,
                child: CustomPaint(
                  painter: _StockRing(values, total),
                  child: Center(
                    child: SizedBox(
                      width: ring * .59,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: label(
                              nf.format(total),
                              size: 25,
                              weight: FontWeight.w800,
                            ),
                          ),
                          label(t('Units', 'Ширхэг'), color: muted, size: 12),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              gap(bounds.maxWidth * .04),
            ],
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (int i = 0; i < values.length; i++) ...[
                    if (i > 0) Divider(height: 1, color: paper),
                    SizedBox(
                      height: math.min(
                        44.0,
                        (bounds.maxHeight - values.length) / values.length,
                      ),
                      child: row(i),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _StockRing extends CustomPainter {
  const _StockRing(this.values, this.total);
  final List<int> values;
  final int total;
  static const colors = [
    cobalt,
    Color(0xff0a9c92),
    Color(0xffffa740),
    Color(0xff8763df),
    Color(0xffa8b7ca),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * .107;
    final bounds = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    var start = -math.pi / 2;
    for (final (i, value) in values.indexed) {
      final sweep = math.pi * 2 * value / total;
      final space = values.length == 1 ? 0.0 : math.min(.034, sweep / 4);
      canvas.drawArc(
        bounds,
        start + space / 2,
        sweep - space,
        false,
        paint..color = colors[i],
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_StockRing old) =>
      total != old.total || !listEquals(values, old.values);
}
