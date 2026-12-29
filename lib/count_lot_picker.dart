part of 'main.dart';

/// A lot can span shelves. Select the exact balance, never a lot string.
Future<Item?> _chooseCountLot(
  BuildContext context,
  Workspace w,
  Variant spec, {
  Item? current,
}) async {
  final session = w.session;
  final branch = w.branch;
  final site = w.branchIds[branch];
  final book = w.book;
  final source = w.remote;
  if (session != null &&
      (source == null ||
          source.branch != branch ||
          source.branchId != site ||
          source.book != book)) {
    return null;
  }

  bool sameScope() =>
      identical(w.session, session) &&
      w.branch == branch &&
      w.branchIds[branch] == site &&
      identical(w.book, book) &&
      identical(w.remote, source);

  bool eligible(Item i) =>
      i.branch == branch &&
      i.spec == spec &&
      (!w.connected || source?.stockId(i).isNotEmpty == true);

  final rows = book.items.where(eligible).toList()
    ..sort((a, b) {
      if (a == b) return 0;
      if (a == current) return -1;
      if (b == current) return 1;
      final lotOrder = a.lot.compareTo(b.lot);
      return lotOrder == 0 ? a.shelf.compareTo(b.shelf) : lotOrder;
    });
  final selected = await showDialog<Item>(
    context: context,
    builder: (_) => ListenableBuilder(
      listenable: w,
      builder: (_, _) => sameScope()
          ? _CountLotPicker(w, spec, rows, current)
          : _Sheet(
              title: w.t('Stock count', 'Тооллого'),
              child: Text(
                w.t(
                  'Stock changed. Open the lot list again.',
                  'Үлдэгдэл өөрчлөгдлөө. Цувралын жагсаалтыг дахин нээнэ үү.',
                ),
              ),
            ),
    ),
  );
  if (!context.mounted ||
      !sameScope() ||
      selected == null ||
      !eligible(selected) ||
      !book.items.contains(selected)) {
    return null;
  }
  return selected;
}

class _CountLotPicker extends StatefulWidget {
  const _CountLotPicker(this.w, this.spec, this.rows, this.current);
  final Workspace w;
  final Variant spec;
  final List<Item> rows;
  final Item? current;

  @override
  State<_CountLotPicker> createState() => _CountLotPickerState();
}

class _CountLotPickerState extends State<_CountLotPicker> {
  final search = TextEditingController();
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Widget row(Item i) {
    final active = i == widget.current;
    final source = w.remote;
    final warehouseId = source?.warehouseIdForItem(i) ?? '';
    final warehouse = warehouseId.isNotEmpty
        ? source!.warehouseLabel(warehouseId)
        : w.locations.warehouseFor(w.branch, i.shelf);
    final shelf = i.shelf.isEmpty ? t('Unassigned', 'Оноогоогүй') : i.shelf;
    return Material(
      color: active ? soft : cardSurface,
      child: InkWell(
        key: ValueKey('choose-count-lot-${i.id}'),
        onTap: () => Navigator.pop(context, i),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: line)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'LOT ${i.lot.isEmpty ? "—" : i.lot}',
                      style: txt(15, FontWeight.w700),
                    ),
                    gap(4),
                    Text(
                      '${warehouse == Locations.main ? t("Main warehouse", "Үндсэн агуулах") : warehouse} · ${t("Shelf", "Тавиур")} $shelf',
                      style: txt(13, FontWeight.w600, indigo),
                    ),
                    gap(4),
                    Wrap(
                      spacing: 14,
                      runSpacing: 4,
                      children: [
                        Text(
                          '${t("Expiry", "Дуусах хугацаа")} ${date(i.expiry)}',
                          style: txt(
                            13,
                            FontWeight.w500,
                            expired(i)
                                ? red
                                : soon(i)
                                ? amber
                                : muted,
                          ),
                        ),
                        Text(
                          '${t("On hand", "Үлдэгдэл")} ${nf.format(i.qty)}',
                          style: txt(13, FontWeight.w600),
                        ),
                      ],
                    ),
                    gap(4),
                    Text(
                      _countPrice(w, i.spec, i),
                      style: txt(13, FontWeight.w600),
                    ),
                  ],
                ),
              ),
              gap(6),
              Icon(
                active ? Icons.check_circle : Icons.chevron_right_rounded,
                size: 21,
                color: active ? indigo : muted,
                semanticLabel: active
                    ? t('Current lot', 'Сонгосон цуврал')
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final v = widget.spec;
    final query = search.text.trim().toLowerCase();
    final words = _searchWords(query);
    final filtered = words.isEmpty
        ? widget.rows
        : widget.rows.where((i) {
            final text = [
              v.ref,
              v.barcode,
              i.lot,
              i.shelf,
              date(i.expiry),
              _countPrice(w, v, i),
            ].join(' ').toLowerCase();
            final ungrouped = text.replaceAll(',', '');
            return words.every(
              (word) => text.contains(word) || ungrouped.contains(word),
            );
          }).toList();
    return _Sheet(
      title: t('Choose lot and shelf', 'Цуврал, тавиур сонгох'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label(v.product.name, weight: FontWeight.w700, size: 16, lines: 2),
          gap(4),
          label(
            [
              w.branchName,
              v.ref,
              v.label,
            ].where((s) => s.isNotEmpty).join(' · '),
            size: 13,
            color: muted,
            lines: 3,
          ),
          gap(12),
          TextField(
            key: const ValueKey('count-lot-search'),
            controller: search,
            autocorrect: false,
            enableSuggestions: false,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText:
                  '${w.barcodeLotLabel}, ${t("expiry or shelf", "хугацаа, тавиур")}',
              prefixIcon: ProductScanButton(
                key: const ValueKey('count-lot-picker-scan'),
                w: w,
                onCode: (code) => setState(() => search.text = code),
              ),
              suffixIcon: search.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: t('Clear search', 'Хайлтыг арилгах'),
                      onPressed: () => setState(search.clear),
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
            ),
          ),
          gap(10),
          if (filtered.isEmpty)
            Text(
              widget.rows.isEmpty
                  ? t(
                      'No received lots at this branch.',
                      'Энэ салбарт орлогод авсан цуврал алга.',
                    )
                  : t('No matching lots.', 'Тохирох цуврал алга.'),
            )
          else
            _countRows(w, 'count-lot-picker', filtered, row, resetKey: query),
        ],
      ),
    );
  }
}
