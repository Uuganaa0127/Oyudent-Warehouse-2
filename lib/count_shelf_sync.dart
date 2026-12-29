part of 'main.dart';

// The count endpoint only accepts addresses already holding this stock.
// Keep moves in the report's line note, separate from the operator's notes
// on placements, so a reviewer on a second PC sees the same destinations.
class _CountShelfMove {
  const _CountShelfMove(
    this.stock,
    this.warehouse,
    this.from,
    this.to,
    this.label,
    this.quantity,
    this.total,
  );

  final String stock, warehouse, from, to, label;
  final int quantity, total;
  static const prefix = 'W2-SHELF/1 ';
  static bool isProposal(Object? value) =>
      value is String && value.startsWith('W2-SHELF/');

  static String encode(
    String branch,
    String stock,
    String warehouse,
    List<WarehouseApiRow> moves,
  ) =>
      prefix +
      jsonEncode({
        'branch': branch,
        'stock': stock,
        'warehouse': warehouse,
        'moves': moves,
      });

  static List<_CountShelfMove> read(WarehouseApiRow row, String branch) {
    final note = row['note'];
    if (!isProposal(note)) return [];
    if (note is! String || !note.startsWith(prefix)) {
      throw const FormatException();
    }
    final data = jsonDecode(note.substring(prefix.length));
    final placements = row['placements'];
    final total = num.tryParse('${row['counted']}');
    if (data is! Map ||
        data['branch'] != branch ||
        data['stock'] != row['stock_id']?.toString() ||
        data['stock'] is! String ||
        data['stock'] == '' ||
        data['warehouse'] is! String ||
        data['warehouse'] == '' ||
        (row['warehouse_id'] != null &&
            '${row['warehouse_id']}' != data['warehouse']) ||
        data['moves'] is! List ||
        data['moves'].isEmpty ||
        placements is! List ||
        total == null ||
        !total.isFinite ||
        total < 1 ||
        total != total.toInt()) {
      throw const FormatException();
    }
    final amounts = <String, num>{};
    for (final p in placements) {
      if (p is! Map) throw const FormatException();
      final id = p['location_id']?.toString() ?? '';
      final n = num.tryParse('${p["counted"]}');
      if (amounts.containsKey(id) || n == null || !n.isFinite || n < 0) {
        throw const FormatException();
      }
      amounts[id] = n;
    }
    if (amounts.values.fold<num>(0, (a, b) => a + b) != total) {
      throw const FormatException();
    }
    final result = <_CountShelfMove>[];
    final sources = <String>{}, targets = <String>{};
    for (final m in data['moves']) {
      if (m is! Map) throw const FormatException();
      final from = m['from'],
          to = m['to'],
          label = m['shelf'],
          n = m['quantity'];
      if (from is! String ||
          to is! String ||
          to.isEmpty ||
          label is! String ||
          label.trim().isEmpty ||
          label.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
          n is! int ||
          n <= 0 ||
          n != amounts[from] ||
          amounts.containsKey(to) ||
          !sources.add(from) ||
          !targets.add(to)) {
        throw const FormatException();
      }
      result.add(
        _CountShelfMove(
          data['stock'],
          data['warehouse'],
          from,
          to,
          label,
          n,
          total.toInt(),
        ),
      );
    }
    return result;
  }

  String describe(Workspace w) {
    final current = w.remote?.countShelfLabel(to, warehouse, label) ?? label;
    return '${w.t("Shelf", "Тавиур")} → $current · $quantity';
  }

  _CountIssue _issue(String en, String mn) =>
      _CountIssue(stock, 'shelf', en, mn);

  _CountIssue get _changedTarget => _issue(
    'Shelf $label was renamed, removed or moved to another warehouse. Check the destination.',
    '$label тавиурын нэр, агуулах өөрчлөгдсөн эсвэл тавиур устсан байна. Зорилтот тавиурыг шалгана уу.',
  );

  Item validate(Workspace w, ConnectedStock source) {
    if (w.remote != source ||
        w.branch != source.branch ||
        w.book != source.book) {
      throw _issue(
        'The branch changed. Reopen this count in the original branch.',
        'Салбар өөрчлөгдсөн байна. Анхны салбарт энэ тооллогыг дахин нээнэ үү.',
      );
    }
    if (!source.stockAvailable || !source.shelvesAvailable) {
      throw _issue(
        'Stock or shelf data did not load. Refresh the branch before checking $label.',
        'Үлдэгдэл эсвэл тавиурын мэдээллийг татаж чадсангүй. $label тавиурыг шалгахын өмнө салбараа шинэчилнэ үү.',
      );
    }
    if (source.countShelfLabel(to, warehouse, label) == null) {
      throw _changedTarget;
    }
    final place = source.countPlacement(stock, from, to);
    if (!place.stocked) {
      throw _issue(
        'This lot is missing from the branch stock list. Check its stock record before moving it to $label.',
        'Энэ цуврал салбарын үлдэгдэлд алга. $label тавиур руу шилжүүлэхээс өмнө үлдэгдлийн бүртгэлийг шалгана уу.',
      );
    }
    if (place.occupied) {
      throw _issue(
        'This lot is already on $label. Check whether another count moved it.',
        'Энэ цуврал $label тавиур дээр байна. Өөр тооллогоор шилжсэн эсэхийг шалгана уу.',
      );
    }
    if (place.duplicate) {
      throw _issue(
        'This lot has duplicate entries at the original location. Check shelf balances before moving it.',
        'Энэ цуврал анхны байршилд давхар бүртгэгдсэн байна. Шилжүүлэхийн өмнө тавиурын үлдэгдлээ шалгана уу.',
      );
    }
    final item = place.item;
    if (item == null || source.warehouseIdForItem(item) != warehouse) {
      throw _issue(
        'This lot is no longer at the original location. Check its current shelf and other approved counts.',
        'Энэ цуврал анхны байршилд байхгүй байна. Одоогийн тавиур болон бусад баталсан тооллогыг шалгана уу.',
      );
    }
    return item;
  }

  // Read one branch snapshot for all moves. If a write succeeded but its
  // reply was lost, its destination already holds the exact amount. Never
  // move it twice, or overwrite a later change to the lot or either shelf.
  static Future<List<_CountShelfMove>> pending(
    ConnectedStock source,
    List<_CountShelfMove> moves,
  ) async {
    if (moves.isEmpty) return [];
    final data = await source.api.locationData(source.scope);
    final locations = <String, Map?>{};
    for (final row in (data['locations'] as List? ?? []).whereType<Map>()) {
      final id = '${row['id']}';
      locations.update(id, (_) => null, ifAbsent: () => row);
    }
    final stocks = moves.map((m) => m.stock).toSet();
    final amounts = <(String, String), num>{};
    final totals = <String, num>{};
    final warehouses = <String, String>{};
    for (final row in (data['rows'] as List).whereType<Map>()) {
      final stock = row['stock_id']?.toString() ?? '';
      if (!stocks.contains(stock)) continue;
      final id = row['location_id']?.toString() ?? '';
      final warehouse = '${row['warehouse_id']}';
      final n = num.tryParse('${row["location_quantity"] ?? row["qty"]}');
      if (n == null ||
          !n.isFinite ||
          n < 0 ||
          amounts.containsKey((stock, id)) ||
          warehouses.putIfAbsent(stock, () => warehouse) != warehouse) {
        throw _CountIssue(
          stock,
          'shelf',
          'Shelf balances for this lot are incomplete or duplicated. Check the stock locations.',
          'Энэ цувралын тавиурын үлдэгдэл дутуу эсвэл давхар байна. Байршлуудыг шалгана уу.',
        );
      }
      amounts[(stock, id)] = n;
      totals[stock] = (totals[stock] ?? 0) + n;
    }
    final remaining = <_CountShelfMove>[];
    for (final m in moves) {
      final target = locations[m.to];
      if (target == null ||
          '${target['warehouse_id']}' != m.warehouse ||
          source.countShelfLabel(m.to, m.warehouse, m.label) == null ||
          target['code']?.toString().trim() != source.locationCode(m.to)) {
        throw m._changedTarget;
      }
      if (warehouses[m.stock] != m.warehouse) {
        throw m._issue(
          'This lot has no verified balance in its original warehouse. Check the approved count before syncing.',
          'Энэ цувралын анхны агуулахын үлдэгдлийг баталгаажуулж чадсангүй. Илгээхийн өмнө баталсан тооллогыг шалгана уу.',
        );
      }
      final balance = totals[m.stock];
      if (balance != m.total) {
        throw m._issue(
          'The approved count was ${m.total}, but this lot now has $balance. Check later stock movements.',
          'Баталсан тоо ${m.total}, одоогийн үлдэгдэл $balance байна. Дараа хийгдсэн хөдөлгөөнийг шалгана уу.',
        );
      }
      final from = amounts[(m.stock, m.from)] ?? 0;
      final to = amounts[(m.stock, m.to)] ?? 0;
      if (from == 0 && to == m.quantity) continue;
      if (from != m.quantity || to != 0) {
        throw m._issue(
          'Shelf balances changed. Expected ${m.quantity} at the source and 0 on ${m.label}, found $from and $to.',
          'Тавиурын үлдэгдэл өөрчлөгдлөө. Анхны байршилд ${m.quantity}, ${m.label} дээр 0 байх ёстой боловч $from ба $to байна.',
        );
      }
      remaining.add(m);
    }
    return remaining;
  }

  static Future<void> apply(
    ConnectedStock source,
    List<_CountShelfMove> moves,
    void Function() checkScope,
  ) async {
    if (moves.isEmpty) return;
    checkScope();
    final remaining = await pending(source, moves);
    for (final m in remaining) {
      checkScope();
      try {
        await source.api.saveLocation(source.scope, {
          'kind': 'move',
          'stock_id': m.stock,
          'from_id': m.from.isEmpty ? null : m.from,
          'to_id': m.to,
          'quantity': m.quantity,
          'expected': m.quantity,
        });
      } on WarehouseApiException catch (reason) {
        throw _CountIssue.wrap(m.stock, reason, 'shelf');
      }
    }
    checkScope();
    final outstanding = remaining.isEmpty
        ? const <_CountShelfMove>[]
        : await pending(source, moves);
    if (outstanding.isNotEmpty) {
      throw _CountIssue(
        outstanding.first.stock,
        'shelf',
        'Shelf move unconfirmed. Refresh and check the approved count.',
        'Тавиурын шилжилт баталгаажаагүй. Шинэчлээд баталсан тооллогыг шалгана уу.',
        uncertain: true,
      );
    }
    checkScope();
  }
}
