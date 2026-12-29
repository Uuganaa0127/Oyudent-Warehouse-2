part of 'main.dart';

/// Shared by the counter, the approval queue and the archived invoice.
/// Count the entire document, independent of the current page or filter.
class _CountTotals extends StatelessWidget {
  const _CountTotals({
    required this.w,
    required this.lines,
    required this.expected,
    required this.counted,
  });
  final Workspace w;
  final int lines;
  final num expected, counted;

  factory _CountTotals.entries(Workspace w, List<CountEntry> rows) =>
      _CountTotals(
        w: w,
        lines: rows.length,
        expected: rows.fold<int>(0, (n, e) => n + e.before),
        counted: rows.fold<int>(0, (n, e) => n + e.quantity),
      );

  @override
  Widget build(BuildContext context) {
    final t = w.t;
    final delta = counted - expected;
    final metrics = [
      (t('Lines', 'Нийт мөр'), nf.format(lines), ink),
      (t('On hand', 'Үлдэгдэл'), _invoiceMagnitude(expected), ink),
      (t('Counted', 'Тоолсон'), _invoiceMagnitude(counted), indigo),
      (
        t('Net change', 'Нийт зөрүү'),
        '${delta > 0 ? '+' : ''}${_invoiceMagnitude(delta)}',
        delta < 0
            ? red
            : delta > 0
            ? indigo
            : teal,
      ),
    ];
    return Container(
      decoration: BoxDecoration(
        color: paper,
        border: Border.all(color: panelEdge),
        borderRadius: radius(12),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final columns = box.maxWidth < 408 ? 2 : 4;
          return Wrap(
            children: [
              for (final (index, metric) in metrics.indexed)
                Container(
                  width: box.maxWidth / columns,
                  decoration: BoxDecoration(
                    border: Border(
                      left: index % columns == 0
                          ? BorderSide.none
                          : BorderSide(color: line),
                      top: index < columns
                          ? BorderSide.none
                          : BorderSide(color: line),
                    ),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(metric.$1, style: txt(12, FontWeight.w500, muted)),
                      gap(3),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          metric.$2,
                          style: txt(18, FontWeight.w800, metric.$3),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

String _countSummary(Workspace w, List<CountEntry> rows) {
  final variants = rows.map((e) => e.variantId).toSet().length;
  final differences = rows.where((e) => e.changed).length;
  return [
    w.branchName,
    w.t(
      variants == 1 ? '1 variant' : '$variants variants',
      '$variants хувилбар',
    ),
    w.t(
      differences == 1 ? '1 changed line' : '$differences changed lines',
      '$differences өөрчлөлттэй мөр',
    ),
  ].join('  ·  ');
}

class _FinishCount extends StatelessWidget {
  const _FinishCount(this.w, this.entries);
  final Workspace w;
  final List<CountEntry> entries;

  @override
  Widget build(BuildContext context) {
    final t = w.t;
    return _Sheet(
      maxWidth: 800,
      title: t('Review count invoice', 'Тооллогын падаан шалгах'),
      footer: Wrap(
        alignment: WrapAlignment.end,
        spacing: 10,
        runSpacing: 6,
        children: [
          OutlinedButton(
            key: const ValueKey('continue-count'),
            onPressed: () => Navigator.pop(context, false),
            child: Text(t('Continue counting', 'Үргэлжлүүлж тоолох')),
          ),
          FilledButton.icon(
            key: const ValueKey('submit-count'),
            icon: const Icon(Icons.send_outlined, size: 18),
            onPressed: () => Navigator.pop(context, true),
            label: Text(t('Send for approval', 'Батлуулахаар илгээх')),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _countSummary(w, entries),
            style: txt(14, FontWeight.w700, indigo),
          ),
          gap(12),
          _CountTotals.entries(w, entries),
          gap(12),
          Text(
            t(
              'All lines in this session go together for one approval. Stock changes only after approval.',
              'Энэ удаагийн тооллогын бүх мөрийг нэг падаанаар илгээнэ. Баталсны дараа үлдэгдэл шинэчлэгдэнэ.',
            ),
            style: txt(13, FontWeight.w500, muted),
          ),
          gap(6),
          _countRows(
            w,
            'count-invoice-preview',
            entries,
            (e) => _CountInvoiceLine(w, e),
          ),
        ],
      ),
    );
  }
}

class _CountInvoiceLine extends StatelessWidget {
  const _CountInvoiceLine(this.w, this.entry, {this.edit, this.remove});
  final Workspace w;
  final CountEntry entry;
  final VoidCallback? edit, remove;

  @override
  Widget build(BuildContext context) {
    final e = entry, t = w.t;
    String shown(String s) => s.isEmpty ? '—' : s;
    final changes = [
      if (e.observedLot != null) ('LOT ${shown(e.lot)}', shown(e.reportLot)),
      if (e.observedExpiry != null)
        (
          '${t('Expiry', 'Хугацаа')} ${shown(receiptDay(e.expiry))}',
          shown(e.reportExpiry),
        ),
      if (e.saleChanged)
        (
          '${t('Sale excl. VAT', 'НӨАТ-гүй үнэ')} ${e.originalNetPrice == null ? "—" : _invoiceMagnitude(e.originalNetPrice!)}',
          '${_invoiceMagnitude(e.netPrice!)} MNT',
        ),
      if (e.shelfChanged)
        ('${t('Shelf', 'Тавиур')} ${shown(e.previousShelf)}', shown(e.shelf)),
      if (e.previousMinimum != e.minimum)
        ('${t('Min.', 'Доод')} ${e.previousMinimum}', '${e.minimum}'),
    ];
    Widget comparison(String before, String after, TextStyle style) =>
        Text.rich(
          TextSpan(
            children: [
              TextSpan(text: before),
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(
                    Icons.arrow_forward_rounded,
                    size: style.fontSize,
                    color: style.color,
                  ),
                ),
              ),
              TextSpan(text: after),
            ],
          ),
          semanticsLabel: '$before → $after',
          style: style,
        );
    final description = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(e.name, style: txt(14, FontWeight.w700, ink)),
        gap(4),
        Text(
          [
            e.ref,
            if (!e.shelfChanged) '${t("Shelf", "Тавиур")} ${shown(e.shelf)}',
            if (e.observedLot == null) 'LOT ${shown(e.reportLot)}',
            if (e.observedExpiry == null)
              '${t("Expiry", "Хугацаа")} ${shown(e.reportExpiry)}',
            if (e.netPrice != null && !e.saleChanged)
              '${t("Sale excl. VAT", "НӨАТ-гүй үнэ")}  ${_invoiceMagnitude(e.netPrice!)} MNT',
          ].join('  ·  '),
          style: txt(12, FontWeight.w500, muted),
        ),
        if (changes.isNotEmpty) ...[
          gap(4),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final (before, after) in changes)
                comparison(before, after, txt(12, FontWeight.w600, amber)),
            ],
          ),
        ],
        if (e.note.isNotEmpty) ...[
          gap(4),
          Text(e.note, style: txt(13, FontWeight.w400)),
        ],
      ],
    );
    final tint = e.delta < 0
        ? red
        : e.delta > 0
        ? indigo
        : teal;
    final amounts = Wrap(
      spacing: 8,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        comparison(
          nf.format(e.before),
          nf.format(e.quantity),
          txt(14, FontWeight.w700, ink),
        ),
        Container(
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.08),
            borderRadius: radius(7),
          ),
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
          child: Text(
            qtySigned(e.delta),
            style: txt(13, FontWeight.w700, tint),
          ),
        ),
        if (edit != null)
          IconButton(
            key: ValueKey('edit-count-${e.id}'),
            tooltip: t('Edit', 'Засах'),
            onPressed: edit,
            icon: Icon(Icons.edit_outlined, size: 18, color: indigo),
          ),
        if (remove != null)
          IconButton(
            key: ValueKey('remove-count-${e.id}'),
            tooltip: t('Remove', 'Хасах'),
            onPressed: remove,
            icon: Icon(Icons.delete_outline, size: 19, color: muted),
          ),
      ],
    );
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: line)),
      ),
      child: LayoutBuilder(
        builder: (context, box) => box.maxWidth < 510
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [description, gap(8), amounts],
              )
            : Row(
                children: [
                  Expanded(child: description),
                  gap(12),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth * 0.5),
                    child: amounts,
                  ),
                ],
              ),
      ),
    );
  }
}
