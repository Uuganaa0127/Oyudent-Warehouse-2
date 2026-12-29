part of 'main.dart';

// The Go API stores immutable reports. Keep edits separate from both the
// original snapshot and any new count the operator is working on.
class _CountCorrection {
  _CountCorrection(this.w, this.branch, this.id, this.original);
  final Workspace w;
  final String branch, id;
  final List<WarehouseApiRow> original;
  final edits = <String, WarehouseApiRow>{};
  final excluded = <String>{};
  Iterable<WarehouseApiRow> get omitted =>
      original.where((row) => excluded.contains(stock(row)));
  String? rejection;
  bool started = false;
  String get key => 'count-revision:$branch:$id';
  bool get dirty => edits.isNotEmpty || excluded.isNotEmpty;
  static String stock(Map row) => row['stock_id']?.toString() ?? '';

  List<WarehouseApiRow> get preview => [
    for (final row in original)
      if (!excluded.contains(stock(row)))
        if (edits.containsKey(stock(row)))
          {
            for (final k in [
              'branch_id',
              'report_id',
              'product',
              'product_name',
              'variant_id',
              'warehouse_id',
              'status',
            ])
              if (row.containsKey(k)) k: row[k],
            ...edits[stock(row)]!,
          }
        else
          row,
  ];

  // Save the exact timestamped inputs before the first decision. If submission
  // times out, Go de-duplicates a retry of the identical payload by digest.
  void save() {
    w.saveDraft(
      key,
      dirty
          ? {
              'edits': edits,
              'excluded': excluded.toList(),
              'reason': rejection,
              'started': started,
            }
          : null,
    );
  }

  void restore(WarehouseApiRow header) {
    final data = w.drafts[key];
    if (data is! Map || data['edits'] is! Map) return;
    if (header['status'] != 'pending' &&
        !(header['status'] == 'rejected' &&
            data['reason'] is String &&
            data['reason'] == header['reason'])) {
      return;
    }
    final ids = original.map(stock).toSet();
    final saved = data['edits'] as Map;
    final removed = data['excluded'] ?? const [];
    if (ids.length != original.length ||
        removed is! List ||
        removed.length >= ids.length ||
        !removed.every(ids.contains) ||
        saved.entries.any(
          (e) =>
              !ids.contains(e.key) ||
              e.value is! WarehouseApiRow ||
              stock(e.value) != e.key,
        )) {
      return;
    }
    edits.addAll(saved.cast<String, WarehouseApiRow>());
    excluded.addAll(removed.cast<String>());
    rejection = data['reason'] as String?;
    started = data['started'] == true;
  }

  // Select only fields owned by the count submission schema. Never turn
  // display text, an invoice lookup or a receipt row into an inventory ID.
  List<WarehouseApiRow> payload() {
    num amount(Map row, String field) {
      final n = num.tryParse('${row[field]}');
      if (n == null || !n.isFinite || n < 0) throw const FormatException();
      return n;
    }

    return [
      for (final row in preview)
        {
          'stock_id': stock(row),
          'expected': amount(row, 'expected'),
          'counted': amount(row, 'counted'),
          'at': row['at'],
          for (final k in ['location_id', 'expiration_date', 'note'])
            if (row[k] != null && row[k] != '') k: row[k],
          if (row['placements'] is List)
            'placements': [
              for (final p in (row['placements'] as List).cast<Map>())
                {
                  'location_id': p['location_id'],
                  'expected': amount(p, 'expected'),
                  'counted': amount(p, 'counted'),
                  if (p['note'] != null && p['note'] != '') 'note': p['note'],
                },
            ],
        },
    ];
  }

  void validate(ConnectedStock source, List<WarehouseApiRow> body) {
    final balances = <String, Map<String, int>>{};
    for (final item in w.items) {
      (balances[source.stockId(item)] ??= {})[source.locationIdForItem(item)] =
          item.qty;
    }
    final seen = <String>{};
    for (final row in body) {
      final id = stock(row), places = balances[id];
      if (id.isEmpty ||
          !seen.add(id) ||
          places == null ||
          row['at'] == null ||
          DateTime.tryParse(row['at'].toString()) == null) {
        throw _CountIssue(
          id,
          'quantity',
          'Stock or count time is missing. Recount this line.',
          'Үлдэгдэл эсвэл тоолсон цаг олдсонгүй. Мөрийг дахин тоолно уу.',
        );
      }
      final lines = row['placements'] as List?;
      final total = places.values.fold<int>(0, (a, b) => a + b);
      if ((row['location_id'] == null ? total : places[row['location_id']]) !=
              row['expected'] ||
          (lines != null &&
              (lines.length != places.length ||
                  lines.any(
                    (p) => places[p['location_id'] ?? ''] != p['expected'],
                  ) ||
                  lines.fold<num>(0, (n, p) => n + (p['counted'] as num)) !=
                      row['counted']))) {
        throw _CountIssue(
          id,
          'quantity',
          'The balance or shelves changed. Recount this line before replacing the request.',
          'Үлдэгдэл эсвэл тавиур өөрчлөгдсөн. Энэ мөрийг дахин тоолно уу.',
        );
      }
    }
  }

  // Reuse the normal count editor for each physical placement. Recount a
  // changed address instead of silently assigning its old balance elsewhere.
  Future<WarehouseApiRow?> edit(
    BuildContext context,
    ConnectedStock source,
    WarehouseApiRow row,
    _CountChange? change,
    List<_CountShelfMove> moves,
    _CountIssue? issue,
  ) async {
    final id = stock(row);
    final items = w.items.where((item) => source.stockId(item) == id).toList();
    if (id.isEmpty ||
        items.isEmpty ||
        !source.stockAvailable ||
        !source.shelvesAvailable ||
        source.scope != branch ||
        original.where((r) => stock(r) == id).length != 1 ||
        items.any(
          (i) =>
              (row['variant_id'] != null &&
                  source.variantId(i.spec) != row['variant_id'].toString()) ||
              (row['warehouse_id'] != null &&
                  source.warehouseIdForItem(i) !=
                      row['warehouse_id'].toString()),
        )) {
      throw _CountIssue(
        id,
        'shelf',
        'This stock or its warehouse is unavailable. Refresh the branch and check its locations.',
        'Үлдэгдэл эсвэл агуулах олдсонгүй. Салбарыг шинэчилж байршлыг шалгана уу.',
      );
    }
    final places = row['placements'] is List
        ? (row['placements'] as List).whereType<Map>().toList()
        : [row];
    final updated = <CountEntry>[];
    for (final item in items) {
      final from = source.locationIdForItem(item);
      final place = places
          .where((p) => (p['location_id']?.toString() ?? '') == from)
          .singleOrNull;
      final move = moves.where((m) => m.from == from).singleOrNull;
      final destination = move == null
          ? null
          : source.countShelfLabel(move.to, move.warehouse, move.label);
      final amount = num.tryParse('${place?['counted']}');
      final changed =
          place == null ||
          num.tryParse('${place['expected']}') != item.qty ||
          amount == null ||
          !amount.isFinite ||
          amount != amount.truncate();
      final shelf = destination ?? item.shelf;
      final price = _countNet(w, item.spec, item);
      final net = change?.net ?? price;
      var note = _CountChange.displayNote(place?['note']);
      // Strip only the generated description, retaining the operator's note.
      final generated = [
        if (change?.lotChanged == true) 'LOT: ${change!.lot}',
        if (change?.expiryChanged == true && change?.expiry == '') 'Expiry: —',
        if (change?.net != null)
          'Sale excl. VAT: ${receiptDecimal(change!.net!)} MNT',
      ].join(' · ');
      if (generated.isNotEmpty) {
        if (note == generated) note = '';
        if (note.startsWith('$generated · ')) {
          note = note.substring(generated.length + 3);
        }
      }
      final entry = CountEntry(
        id: item.id,
        itemId: item.id,
        variantId: item.spec.id,
        name: item.product.name,
        ref: item.ref,
        shelf: shelf,
        previousShelf: item.shelf,
        previousLocationId: from,
        destinationLocationId: source.locationId(shelf),
        lot: item.lot,
        expiry: item.expiry,
        price: item.price,
        observedLot: change?.lotChanged == true ? change!.lot : null,
        observedExpiry: change?.expiryChanged == true ? change!.expiry : null,
        originalNetPrice: price,
        netPrice: net,
        grossPrice: change?.gross,
        minimum: item.minimum,
        previousMinimum: item.minimum,
        before: item.qty,
        movements: w.log.where((m) => m.itemId == item.id).length,
        quantity: changed ? item.qty : amount.toInt(),
        note: note,
        time: DateTime.now(),
      );
      if (!context.mounted || w.remote != source) return null;
      final result = await showDialog<CountEntry>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _CountDialog(
          w: w,
          item: item,
          spec: item.spec,
          totals: _LotTotals(),
          entry: entry,
          onSwitch: null,
          correction: true,
          recount: changed,
          issue: issue?.message(w.mn),
          issueField: issue?.field,
        ),
      );
      if (result == null || !context.mounted || w.remote != source) return null;
      updated.add(result);
    }
    final rows = w.counts.serverRows(w, corrections: updated);
    if (rows.length != 1 || stock(rows.single) != id) throw _refreshNeeded;
    return rows.single;
  }
}
