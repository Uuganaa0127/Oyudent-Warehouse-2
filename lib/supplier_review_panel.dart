part of 'main.dart';

String _supplierScope(Workspace w) => !w.connected
    ? 'demo/${w.branch.name}'
    : w.branchIds[w.branch] == null
    ? ''
    : 'site/${w.branch.name}/${w.branchIds[w.branch]}';

String _recognition(SupplierStats s, Workspace w) => s.reviewed == 0
    ? w.t('No numbered reviews yet', 'Дугаартай падаан хараахан шалгаагүй')
    : w.t(
        '${s.percent}% matched before review · ${s.matched}/${s.reviewed} lines',
        'Засваргүй таарсан мөр ${s.percent}% · ${s.matched}/${s.reviewed}',
      );

class _SupplierPerformance extends StatelessWidget {
  const _SupplierPerformance(this.w);
  final Workspace w;
  @override
  Widget build(BuildContext context) {
    final scope = _supplierScope(w);
    final stats = w.learning.suppliers.summaries(scope);
    final t = w.t;
    if (stats.isEmpty) return const SizedBox.shrink();
    return ExpansionTile(
      key: const ValueKey('supplier-reviews'),
      tilePadding: EdgeInsets.zero,
      title: Text(
        t('Product matching by supplier', 'Нийлүүлэгчээр бараа тулгалт'),
        style: txt(14, FontWeight.w700),
      ),
      children: [
        Text(
          t(
            'For the last 50 reviewed invoices per supplier, this compares the initial product match with your final selection. Unmatched lines count as misses. Prices and dates are excluded.',
            'Нийлүүлэгч бүрийн сүүлийн 50 шалгасан падааны анхны барааны саналыг эцсийн сонголттой харьцуулна. Таараагүй мөрийг алдаанд тооцно. Үнэ, огноо энэ үзүүлэлтэд орохгүй.',
          ),
          style: txt(12, FontWeight.w500, muted),
        ),
        for (final s in stats)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(s.supplier, style: txt(14, FontWeight.w700)),
            subtitle: Text(
              _recognition(s, w),
              style: txt(12, FontWeight.w500, muted),
            ),
            trailing: s.hasLayout
                ? Tooltip(
                    message: t('Saved columns', 'Хадгалсан багана'),
                    child: Icon(Icons.table_chart_outlined, color: indigo),
                  )
                : null,
          ),
        TextButton(
          onPressed: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: Text(
                  t(
                    'Forget supplier reviews?',
                    'Нийлүүлэгчийн түүхийг арилгах уу?',
                  ),
                ),
                content: Text(
                  t(
                    'Remove the saved columns, supplier matches and scores for this branch on this PC? Invoices stay unchanged.',
                    'Энэ компьютер дээрх тухайн салбарын хадгалсан багана, нийлүүлэгчийн тулгалт, үзүүлэлтийг арилгах уу? Падаан хэвээр үлдэнэ.',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: Text(t('Cancel', 'Болих')),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: Text(t('Forget', 'Арилгах')),
                  ),
                ],
              ),
            );
            if (context.mounted && ok == true && scope == _supplierScope(w)) {
              w.learning.suppliers.clear(scope);
              w.commit();
            }
          },
          child: Text(
            t(
              'Forget supplier reviews on this PC',
              'Нийлүүлэгчийн түүхийг арилгах',
            ),
          ),
        ),
      ],
    );
  }
}

Future<SupplierLayout?> _editSupplierLayout(
  BuildContext context,
  Workspace w,
  SupplierTable table,
  SupplierLayout? saved,
) {
  var heading = saved?.heading ?? table.hasHeading;
  final fields = [...?saved?.fields];
  if (fields.isEmpty) fields.addAll(table.suggested);
  final t = w.t;
  final titles = [
    'REF',
    t('Product', 'Бараа'),
    t('Quantity', 'Тоо'),
    t('Lot', 'Цуврал'),
    t('Expiry', 'Хугацаа'),
    t('Invoice unit price', 'Падааны нэгж үнэ'),
  ];
  return showDialog<SupplierLayout>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, refresh) {
        final layout = table.layout(heading, fields);
        final example = table.rows[heading ? 1 : 0];
        final valid = table.accepts(layout);
        return AlertDialog(
          scrollable: true,
          insetPadding: const EdgeInsets.all(14),
          title: Text(t('Invoice columns', 'Падааны багана')),
          content: SizedBox(
            width: 460,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (table.supplier.isNotEmpty)
                  Text(table.supplier, style: txt(15, FontWeight.w700, indigo)),
                Text(
                  saved != null
                      ? t(
                          'Check the saved columns against the first item.',
                          'Хадгалсан багануудыг эхний бараатай тулгана уу.',
                        )
                      : t(
                          'Choose the column for each field. The example comes from the first item.',
                          'Талбар бүрийн баганыг сонгоно уу. Жишээ нь эхний барааны утга.',
                        ),
                  style: txt(13, FontWeight.w500, muted),
                ),
                CheckboxListTile(
                  key: const ValueKey('supplier-heading'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(
                    t(
                      'First row contains headings',
                      'Эхний мөр баганын нэртэй',
                    ),
                    style: txt(13),
                  ),
                  value: heading,
                  onChanged: table.rows.length < 2
                      ? null
                      : (v) => refresh(() => heading = v == true),
                ),
                for (int i = 0; i < fields.length; i++) ...[
                  gap(10),
                  DropdownButtonFormField<int>(
                    key: ValueKey('supplier-column-$i'),
                    initialValue: fields[i],
                    isExpanded: true,
                    decoration: InputDecoration(labelText: titles[i]),
                    items: [
                      DropdownMenuItem(
                        value: -1,
                        child: label(
                          i < 3
                              ? t('Select', 'Сонгох')
                              : t('Not printed', 'Байхгүй'),
                        ),
                      ),
                      for (int n = 0; n < table.width; n++)
                        DropdownMenuItem(
                          value: n,
                          child: label(
                            [
                              '#${n + 1}',
                              if (heading) table.rows.first[n],
                              if (example[n].isNotEmpty) example[n],
                            ].join(' · '),
                            size: 13,
                          ),
                        ),
                    ],
                    onChanged: (n) => refresh(() => fields[i] = n ?? -1),
                  ),
                ],
                gap(12),
                if (!valid)
                  Text(
                    t(
                      'Choose distinct columns for REF, product and quantity. Use each column once.',
                      'REF, бараа, тоо хэмжээг заавал сонгоно уу. Багана давхардуулахгүй.',
                    ),
                    style: txt(13, FontWeight.w500, red),
                  )
                else if (table.supplier.isEmpty)
                  Text(
                    t(
                      'Add a “Supplier: Name” line above the table to reuse its layout.',
                      'Загвар сануулахын тулд дээр нь “Нийлүүлэгч: Нэр” гэсэн мөр нэмнэ үү.',
                    ),
                    style: txt(12, FontWeight.w500, muted),
                  )
                else if (w.matchingActive)
                  Text(
                    t(
                      'Save reviewed matches or post a receipt to remember this layout on this PC.',
                      'Тулгалтаа хадгалах эсвэл орлого бүртгэхэд энэ компьютер багануудыг санана.',
                    ),
                    style: txt(12, FontWeight.w500, muted),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(t('Cancel', 'Болих')),
            ),
            FilledButton(
              key: const ValueKey('supplier-apply'),
              onPressed: valid ? () => Navigator.pop(c, layout) : null,
              child: Text(t('Review lines', 'Мөр шалгах')),
            ),
          ],
        );
      },
    ),
  );
}

extension _SupplierChecks on _ReceiptFormState {
  String get scope => _supplierScope(w);
  SupplierReviews get reviews => w.learning.suppliers;

  Variant? _supplierSuggestion(ReceiptRow row) => w.matchingActive
      ? reviews.suggest(
          scope,
          reviewVendor,
          row,
          w.book,
          manufacturer: matchManufacturer,
        )
      : null;

  Variant? _recommend(ReceiptRow row) {
    if (!w.matchingActive) return null;
    return _supplierSuggestion(row) ??
        w.learning.suggest(
          row,
          w.book,
          manufacturer: matchManufacturer,
          useModel: w.trainingActive && w.learning.active != null,
        );
  }

  void _saveMatches() {
    if (!w.matchingActive) return;
    if (reviewVendor.isEmpty) {
      w.learnReviewed(draft.rows, manufacturer: matchManufacturer);
      return;
    }
    reviews.remember(
      scope,
      reviewVendor,
      number.text,
      draft.rows,
      w.book,
      manufacturer: matchManufacturer,
      layout: reviewLayout,
    );
    w.commit();
  }

  Widget _reviewHeader() {
    final stats = w.matchingActive ? reviews.stats(scope, reviewVendor) : null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Wrap(
        spacing: 10,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          label(reviewVendor, weight: FontWeight.w700),
          if (reviewLayout != null)
            badge(t('Mapped columns', 'Багана тохируулсан'), indigo),
          if (stats != null)
            Text(
              _recognition(stats, w),
              style: txt(12, FontWeight.w500, muted),
            ),
        ],
      ),
    );
  }

  Widget _compareLine(
    ReceiptRow row,
    int index,
    Variant? variant,
    CalculatedPrice? calculated,
    int quantityForVariant,
  ) {
    final qty = int.tryParse(row.quantity);
    final unit = calculated != null && qty != null && qty > 0
        ? calculated.total / qty
        : draft.pricing.enabled ||
              row.source.isEmpty ||
              draft.pricing.currency != 'MNT'
        ? null
        : double.tryParse(row.price);
    final sale = int.tryParse(row.salePrice);
    final source = w.remote;
    final prior = variant == null
        ? null
        : references[(
            source?.productId(variant.product) ?? variant.product.id,
            source?.variantId(variant) ?? variant.id,
          )];
    final alerts = <String>[];
    if (qty != null && (qty <= 0 || qty > StockBook.maxQuantity)) {
      alerts.add(t('Check quantity', 'Тоо хэмжээг шалгана уу'));
    }
    if (unit != null && unit <= 0) {
      alerts.add(
        t('Zero or negative unit cost', 'Нэгжийн өртөг тэг эсвэл сөрөг'),
      );
    }
    if (unit != null && sale != null && sale < unit) {
      alerts.add(
        t(
          'Selling price before VAT is below unit cost',
          'НӨАТ-гүй зарах үнэ нэгжийн өртгөөс бага',
        ),
      );
    }
    if (prior != null) {
      if (qty != null && prior.unusualQty(quantityForVariant)) {
        alerts.add(
          t(
            'Quantity differs threefold or more',
            'Тоо хэмжээ 3 ба түүнээс олон дахин зөрүүтэй',
          ),
        );
      }
      if (unit != null && unit > 0 && prior.unusualPrice(unit)) {
        final pct = (100 * (unit / prior.unitCost - 1)).round();
        alerts.add(
          t(
            'Unit cost ${pct > 0 ? "+" : ""}$pct%',
            'Нэгжийн өртөг ${pct > 0 ? "+" : ""}$pct%',
          ),
        );
      }
    }
    if (alerts.isEmpty && prior == null) return const SizedBox.shrink();
    return Container(
      key: ValueKey('purchase-comparison-$index'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: alerts.isEmpty ? lightSilver : amber.withValues(alpha: .08),
        borderRadius: radius(9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (prior != null)
            Text(
              [
                t('Last loaded receipt', 'Сүүлд ачаалсан орлого'),
                prior.number,
                date(prior.date),
                '${_invoiceMagnitude(prior.quantity)} × ${_invoiceMagnitude(prior.unitCost)} MNT',
              ].join(' · '),
              style: txt(12, FontWeight.w600, muted),
            ),
          if (alerts.isNotEmpty) ...[
            if (prior != null) gap(4),
            Row(
              children: [
                Icon(Icons.warning_amber_rounded, size: 18, color: amber),
                gap(7),
                Expanded(
                  child: Text(
                    alerts.join(' · '),
                    key: ValueKey('invoice-alert-$index'),
                    style: txt(13, FontWeight.w700, amber),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
