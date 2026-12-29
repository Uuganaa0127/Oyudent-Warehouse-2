part of 'main.dart';

void showBarcodeLabel(
  BuildContext context,
  Workspace w,
  Variant spec, {
  Item? item,
}) {
  final t = w.t;
  final product = w.mn && spec.product.mongolianName.isNotEmpty
      ? spec.product.mongolianName
      : spec.product.name;
  // A lot can span several shelves. Never borrow another lot's code for a
  // specific item, or print an arbitrary expiration date for a split lot.
  final lots = <String, Set<DateTime?>>{};
  for (final row in item == null ? w.items : [item]) {
    if (row.spec == spec && row.lot.trim().isNotEmpty) {
      (lots[row.lot] ??= {}).add(row.expiry);
    }
  }
  final barcode = spec.barcode.isEmpty ? spec.ref : spec.barcode;
  final hasVariantCode = spec.barcode.isNotEmpty && !lots.containsKey(barcode);
  String selected = lots.isEmpty ? barcode : lots.keys.singleOrNull ?? '';
  bool busy = false;
  bool useQr = selected.isNotEmpty && !Barcode128.supports(selected);
  String feedback = '';
  showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (c, refresh) {
        final code = selected;
        final useLot = lots.containsKey(code);
        final lot = item?.lot ?? (useLot ? code : '');
        final expiry = item?.expiry ?? lots[lot]?.singleOrNull;
        final details = [
          if (lot.isNotEmpty) 'LOT $lot',
          if (expiry != null) '${t("Expiry", "Хугацаа")} ${date(expiry)}',
        ].join('  ·  ');
        void select(String value) => refresh(() {
          selected = value;
          if (!Barcode128.supports(value)) useQr = true;
          feedback = '';
        });
        final LabelSymbol? symbol = useQr
            ? (QrLabel.supports(code) ? QrLabel(code) : null)
            : (Barcode128.supports(code) ? Barcode128(code) : null);
        Future<void> export(bool preview) async {
          if (busy || symbol == null) return;
          refresh(() {
            busy = true;
            feedback = '';
          });
          try {
            final html = barcodeDocument(
              symbol: symbol,
              product: product,
              variant: spec.label,
              ref: spec.ref,
              details: details,
              lot: useLot,
              mn: w.mn,
            );
            final done = await exportLabelDocument(
              labelFileName(code, lot: useLot, qr: useQr),
              html,
              preview: preview,
            );
            if (done) {
              feedback = preview
                  ? t(
                      'Choose Print in the browser preview.',
                      'Хөтөч дээр Хэвлэх товчийг дарна уу.',
                    )
                  : t('Label saved as HTML.', 'Шошгыг HTML файлаар хадгаллаа.');
            }
          } catch (_) {
            feedback = preview
                ? t(
                    'Cannot open the preview. Save the label and open it in your browser.',
                    'Урьдчилан харах боломжгүй. Шошгыг хадгалаад хөтөч дээр нээнэ үү.',
                  )
                : t(
                    'Could not save the label. Choose another location.',
                    'Шошгыг хадгалж чадсангүй. Өөр хавтас сонгоно уу.',
                  );
          } finally {
            if (c.mounted) refresh(() => busy = false);
          }
        }

        return _Sheet(
          title: t('Lot number / QR label', 'Цувралын дугаар / QR шошго'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 5,
                children: [
                  for (final qr in [false, true])
                    ChoiceChip(
                      key: ValueKey(qr ? 'format-qr' : 'format-barcode'),
                      selected: useQr == qr,
                      selectedColor: soft,
                      label: Text(qr ? t('QR code', 'QR код') : 'Code 128'),
                      onSelected: busy
                          ? null
                          : (_) => refresh(() {
                              useQr = qr;
                              feedback = '';
                            }),
                    ),
                ],
              ),
              gap(10),
              if (lots.length > 1) ...[
                IgnorePointer(
                  ignoring: busy,
                  child: _CatalogPicker(
                    key: const ValueKey('label-lot'),
                    id: 'label-lot',
                    title: w.barcodeLotLabel,
                    hint: t('Choose lot', 'Цуврал сонгох'),
                    options: [
                      for (final number in lots.keys) CatalogOption(number),
                      if (hasVariantCode)
                        CatalogOption(
                          barcode,
                          en: 'Variant · $barcode',
                          mn: 'Хувилбар · $barcode',
                        ),
                    ],
                    value: code,
                    mn: w.mn,
                    allowCustom: false,
                    onChoose: select,
                  ),
                ),
                gap(14),
              ] else if (lots.isNotEmpty && hasVariantCode) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 5,
                  children: [
                    for (final flag in [true, false])
                      ChoiceChip(
                        key: ValueKey(flag ? 'encode-lot' : 'encode-variant'),
                        selected: useLot == flag,
                        selectedColor: soft,
                        label: Text(
                          flag ? t('Lot', 'Цуврал') : t('Variant', 'Хувилбар'),
                        ),
                        onSelected: busy
                            ? null
                            : (_) => select(flag ? lots.keys.single : barcode),
                      ),
                  ],
                ),
                gap(14),
              ],
              Container(
                decoration: BoxDecoration(
                  color: white,
                  borderRadius: radius(12),
                  border: Border.all(color: line),
                ),
                padding: const EdgeInsets.symmetric(
                  vertical: 15,
                  horizontal: 12,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        label('OYUDENT', weight: FontWeight.w900, size: 12),
                        gap(12),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: label(
                              'REF ${spec.ref}',
                              size: 12,
                              weight: FontWeight.w600,
                              lines: 2,
                            ),
                          ),
                        ),
                      ],
                    ),
                    gap(12),
                    Text(
                      product,
                      style: txt(17, FontWeight.w700),
                      textAlign: TextAlign.center,
                    ),
                    gap(4),
                    Text(
                      spec.label,
                      style: txt(13),
                      textAlign: TextAlign.center,
                    ),
                    if (details.isNotEmpty) ...[
                      gap(4),
                      Text(
                        details,
                        style: txt(12),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    gap(16),
                    if (symbol != null) ...[
                      Semantics(
                        label: code,
                        image: true,
                        child: switch (symbol) {
                          QrLabel() => Center(
                            child: SizedBox.square(
                              dimension: 152,
                              child: CustomPaint(
                                key: const ValueKey('qr-art'),
                                painter: _QrPainter(symbol),
                              ),
                            ),
                          ),
                          Barcode128() => SizedBox(
                            height: 86,
                            child: CustomPaint(
                              key: const ValueKey('barcode-art'),
                              painter: _BarcodePainter(symbol),
                            ),
                          ),
                        },
                      ),
                      gap(7),
                      SelectableText(
                        code,
                        textAlign: TextAlign.center,
                        style: txt(15, FontWeight.w700),
                      ),
                    ] else if (code.isEmpty && lots.isNotEmpty)
                      Text(
                        t(
                          'Choose a lot to preview its label.',
                          'Шошгыг харахын тулд цувралаа сонгоно уу.',
                        ),
                        textAlign: TextAlign.center,
                        style: txt(13, FontWeight.w500, indigo),
                      )
                    else
                      Text(
                        useQr
                            ? t(
                                'Select a shorter, non-empty code.',
                                'Хоосон бус богино код сонгоно уу.',
                              )
                            : t(
                                'Choose QR code to print non-Latin characters.',
                                'Кирилл болон бусад үсэг хэвлэх бол QR код сонгоно уу.',
                              ),
                        style: txt(13, FontWeight.w500, amber),
                      ),
                  ],
                ),
              ),
              gap(12),
              if (canExportLabel) ...[
                Text(
                  useQr
                      ? t(
                          'Print at actual size. Keep the white border around the QR code.',
                          'Бодит хэмжээгээр хэвлэж, QR кодын цагаан хүрээг үлдээнэ үү.',
                        )
                      : symbol != null && symbol.modules > 620
                      ? t(
                          'Use wide paper at actual size for this long lot number.',
                          'Урт цувралын дугаарыг өргөн цаасан дээр бодит хэмжээгээр хэвлэнэ үү.',
                        )
                      : t(
                          'Code 128 · Print at actual size with browser headers and footers off.',
                          'Code 128 · Бодит хэмжээгээр хэвлэж, хөтчийн толгой, хөлийг унтраана уу.',
                        ),
                  style: txt(12, FontWeight.w500, muted),
                ),
                gap(14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        key: const ValueKey('save-label'),
                        onPressed: symbol == null || busy
                            ? null
                            : () => export(false),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            children: [
                              const Icon(Icons.save_alt_rounded, size: 18),
                              gap(7),
                              Text(t('Save label', 'Хадгалах')),
                            ],
                          ),
                        ),
                      ),
                    ),
                    gap(10),
                    Expanded(
                      child: FilledButton(
                        key: const ValueKey('print-label'),
                        onPressed: symbol == null || busy
                            ? null
                            : () => export(true),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            children: [
                              const Icon(Icons.print_outlined, size: 18),
                              gap(7),
                              Text(t('Print', 'Хэвлэх')),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ] else
                Text(
                  t(
                    'Save or print labels in the Windows app or browser.',
                    'Шошгыг Windows программ эсвэл хөтчөөс хадгалж хэвлэнэ үү.',
                  ),
                  style: txt(13, FontWeight.w500, muted),
                ),
              if (feedback.isNotEmpty) ...[
                gap(10),
                Text(feedback, style: txt(13, FontWeight.w500, muted)),
              ],
            ],
          ),
        );
      },
    ),
  );
}

class _QrPainter extends CustomPainter {
  const _QrPainter(this.symbol);
  final QrLabel symbol;
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    final step = size.shortestSide / symbol.modules;
    final origin = Offset(
      (size.width - size.shortestSide) / 2,
      (size.height - size.shortestSide) / 2,
    );
    for (final (x, y) in symbol.dark) {
      canvas.drawRect(
        Rect.fromLTWH(x * step, y * step, step, step).shift(origin),
        ink,
      );
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.symbol.value != symbol.value;
}

class _BarcodePainter extends CustomPainter {
  const _BarcodePainter(this.symbol);
  final Barcode128 symbol;
  @override
  void paint(Canvas canvas, Size size) {
    final ink = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    final x = size.width / symbol.modules;
    for (final (start, width) in symbol.bars) {
      canvas.drawRect(Rect.fromLTWH(start * x, 0, width * x, size.height), ink);
    }
  }

  @override
  bool shouldRepaint(_BarcodePainter old) => old.symbol.value != symbol.value;
}
