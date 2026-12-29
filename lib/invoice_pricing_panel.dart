part of 'main.dart';

extension _InvoicePricingPanel on _ReceiptFormState {
  int sellingTotal(ReceiptRow row, {bool gross = false}) {
    final net = int.tryParse(row.salePrice) ?? 0;
    final qty = int.tryParse(row.quantity) ?? 0;
    if (qty > StockBook.maxQuantity || net > StockBook.maxPrice) return 0;
    return (gross ? (row.saleGross ?? withVat(net)) : net) * qty;
  }

  Widget priceField(
    String id,
    String title,
    String value,
    ValueChanged<String> change, {
    bool decimal = false,
    bool currency = false,
    String suffix = 'MNT',
  }) => TextFormField(
    key: ValueKey(id),
    initialValue: value,
    enabled: !busy && !uncertain,
    autocorrect: false,
    textCapitalization: currency
        ? TextCapitalization.characters
        : TextCapitalization.none,
    keyboardType: currency
        ? TextInputType.text
        : TextInputType.numberWithOptions(decimal: decimal),
    inputFormatters: [
      if (currency) ...[
        FilteringTextInputFormatter.allow(RegExp('[a-zA-Z]')),
        LengthLimitingTextInputFormatter(3),
      ],
    ],
    style: txt(13, FontWeight.w600),
    decoration: InputDecoration(
      filled: true,
      fillColor: cardSurface,
      labelText: title,
      floatingLabelBehavior: FloatingLabelBehavior.always,
      hintText: currency
          ? 'MNT'
          : decimal
          ? '—'
          : '0',
      suffixText: suffix.isEmpty ? null : suffix,
      suffixStyle: txt(10, FontWeight.w600, muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
    ),
    onChanged: (value) => update(() {
      // Preserve bad signs and decimal points for validation. Stripping them
      // would silently turn a pasted -12.50 into a charge of 1250 MNT.
      change(
        currency
            ? value.toUpperCase()
            : RegExp(r'^[0-9 ,\.\u00a0\u202f]+$').hasMatch(value)
            ? invoiceAmount(value)
            : value,
      );
      error = '';
    }),
  );

  Widget pricingPanel(InvoiceQuote? quote, String? issue) {
    final p = draft.pricing;
    final names = [
      t('Freight', 'Тээврийн зардал'),
      t('Customs', 'Гаалийн зардал'),
      t('Other charge 1', 'Бусад зардал 1'),
      t('Other charge 2', 'Бусад зардал 2'),
    ];
    const ids = ['freight', 'customs', 'other-1', 'other-2'];
    return Container(
      decoration: BoxDecoration(
        color: p.enabled ? soft : paper,
        border: Border.all(color: p.enabled ? indigo : panelEdge),
        borderRadius: radius(12),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.calculate_outlined, color: indigo),
              gap(10),
              Expanded(
                child: Text(
                  t('AI invoice pricing', 'AI үнэ тооцоолол'),
                  style: txt(15, FontWeight.w700),
                ),
              ),
              Switch(
                key: const ValueKey('invoice-pricing-switch'),
                value: p.enabled,
                onChanged: busy || uncertain
                    ? null
                    : (value) => update(() {
                        p.enabled = value;
                        error = '';
                      }),
              ),
            ],
          ),
          Text(
            p.enabled
                ? t(
                    'Check each printed unit price. Charges are shared by line value. Enter your selling prices below.',
                    'Падааны нэгж үнийг шалгана уу. Зардлыг мөр бүрийн үнийн дүнд хувь тэнцүүлж хуваарилна. Зарах үнийг доор оруулна уу.',
                  )
                : t(
                    'Use invoice prices and spread freight, customs and other charges across products.',
                    'Падааны үнэд тээвэр, гааль болон бусад зардлыг хуваарилж тооцно.',
                  ),
            style: txt(12, FontWeight.w500, muted),
          ),
          if (p.enabled) ...[
            gap(16),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final columns = width >= 690
                    ? 4
                    : width >= 290
                    ? 2
                    : 1;
                final cell = (width - 10 * (columns - 1)) / columns;
                Widget slot(Widget child) =>
                    SizedBox(width: cell, child: child);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 10,
                      runSpacing: 14,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        slot(
                          priceField(
                            'pricing-currency',
                            t('Invoice currency', 'Падааны валют'),
                            p.currency,
                            (s) {
                              if (s != p.currency) p.rate = '';
                              p.currency = s;
                            },
                            currency: true,
                            suffix: '',
                          ),
                        ),
                        if (p.currency != 'MNT')
                          slot(
                            KeyedSubtree(
                              key: ValueKey(p.currency),
                              child: priceField(
                                'pricing-rate',
                                t(
                                  'Rate for 1 ${p.currency}',
                                  '1 ${p.currency} ханш',
                                ),
                                p.rate,
                                (s) => p.rate = s,
                                decimal: true,
                              ),
                            ),
                          ),
                      ],
                    ),
                    gap(14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 14,
                      children: [
                        for (final (index, title) in names.indexed)
                          slot(
                            priceField(
                              'pricing-${ids[index]}',
                              title,
                              p.charges[index],
                              (s) => p.charges[index] = s,
                            ),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
            gap(14),
            if (quote != null)
              Wrap(
                spacing: 22,
                runSpacing: 9,
                children: [
                  for (final (name, amount, highlight) in [
                    (t('Invoice value', 'Падааны дүн'), quote.goods, false),
                    (t('Extra charges', 'Нэмэлт зардал'), quote.extras, false),
                    (
                      t('Total cost', 'Нийт дүн'),
                      quote.goods + quote.extras,
                      true,
                    ),
                  ])
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(name, style: txt(12, FontWeight.w500, muted)),
                        Text(
                          cash(amount),
                          style: txt(
                            15,
                            FontWeight.w800,
                            highlight ? indigo : ink,
                          ),
                        ),
                      ],
                    ),
                ],
              )
            else if (issue != null)
              Text(issue, style: txt(12, FontWeight.w600, amber)),
          ],
        ],
      ),
    );
  }

  List<Widget> calculatedFields(
    ReceiptRow line,
    int index,
    double width,
    CalculatedPrice? price,
  ) => [
    SizedBox(
      width: width,
      child: priceField(
        'pricing-unit-$index',
        t('Invoice unit price', 'Падааны нэгж үнэ'),
        line.invoicePrice,
        (s) => line.invoicePrice = s,
        decimal: true,
        suffix: draft.pricing.currency,
      ),
    ),
    SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            t('Per unit with charges', 'Зардалтай нэгж үнэ'),
            style: txt(11, FontWeight.w500, muted),
          ),
          Text(
            price == null
                ? '—'
                : '${_invoiceMagnitude(price.total / int.parse(line.quantity))} MNT',
            style: txt(14, FontWeight.w700, indigo),
          ),
          if (price != null)
            Text(
              t(
                'Added to line · ${cash(price.allocated)}',
                'Мөрийн зардал · ${cash(price.allocated)}',
              ),
              style: txt(11, FontWeight.w500, muted),
            ),
        ],
      ),
    ),
  ];
}
