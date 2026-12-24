part of 'main.dart';

/// A snapshot of the physical count, including the balance the counter saw.
/// Product and shelf labels stay readable in history after catalog edits.
class CountEntry {
  CountEntry({
    required this.id,
    required this.itemId,
    required this.variantId,
    required this.name,
    required this.ref,
    required this.shelf,
    required this.lot,
    required this.expiry,
    required this.price,
    required this.minimum,
    required this.before,
    required this.previousMinimum,
    required this.movements,
    required this.quantity,
    required this.note,
    required this.time,
  });
  final String id, variantId, name, ref, shelf, lot, note;
  final String? itemId;
  final DateTime? expiry;
  final DateTime time;
  final int price, minimum, before, previousMinimum, movements, quantity;
  int get delta => quantity - before;
  CountEntry.fromJson(Map<String, dynamic> j)
    : this(
        id: j['id'],
        itemId: j['itemId'],
        variantId: j['variantId'],
        name: j['name'],
        ref: j['ref'],
        shelf: j['shelf'],
        lot: j['lot'],
        expiry: j['expiry'] == null ? null : DateTime.parse(j['expiry']),
        time: DateTime.parse(j['time']),
        price: j['price'],
        minimum: j['minimum'],
        before: j['before'],
        previousMinimum: j['previousMinimum'],
        movements: j['movements'],
        quantity: j['quantity'],
        note: j['note'],
      );
  Map<String, dynamic> toJson() => {
    'id': id,
    'itemId': itemId,
    'variantId': variantId,
    'name': name,
    'ref': ref,
    'shelf': shelf,
    'lot': lot,
    'expiry': expiry?.toIso8601String(),
    'time': time.toIso8601String(),
    'price': price,
    'minimum': minimum,
    'before': before,
    'previousMinimum': previousMinimum,
    'movements': movements,
    'quantity': quantity,
    'note': note,
  };
}

class CountRequest {
  CountRequest(
    this.number,
    this.branch,
    List<CountEntry> lines,
    this.submitted, {
    this.reviewed,
    this.approved,
  }) : entries = List.unmodifiable(lines);
  final int number;
  String get id => 'SC-${number.toString().padLeft(4, '0')}';
  final Branch branch;
  final List<CountEntry> entries;
  final DateTime submitted;
  final DateTime? reviewed;
  final bool? approved;
  CountRequest.fromJson(Map<String, dynamic> j)
    : this(
        j['number'],
        Branch.values.byName(j['branch']),
        [for (final e in j['entries']) CountEntry.fromJson(e)],
        DateTime.parse(j['submitted']),
        reviewed: j['reviewed'] == null ? null : DateTime.parse(j['reviewed']),
        approved: j['approved'],
      );
  Map<String, dynamic> toJson() => {
    'number': number,
    'branch': branch.name,
    'entries': [for (final e in entries) e.toJson()],
    'submitted': submitted.toIso8601String(),
    'reviewed': reviewed?.toIso8601String(),
    'approved': approved,
  };
}

/// One open batch per branch. Rejection archives the submitted snapshot, then
/// returns a separate editable list so the counter can correct and resubmit.
class CountBatches {
  CountBatches();
  final _drafts = {for (final b in Branch.values) b: <CountEntry>[]};
  final _requests = <CountRequest>[];
  List<CountEntry> draft(Branch b) => List.unmodifiable(_drafts[b]!);
  CountRequest? pending(Branch b) =>
      _requests.where((r) => r.branch == b && r.approved == null).firstOrNull;
  List<CountRequest> history(Branch b) =>
      _requests.where((r) => r.branch == b && r.approved != null).toList();
  Iterable<String> get reservedLots sync* {
    for (final b in Branch.values) {
      for (final e in _drafts[b]!) {
        yield e.lot;
      }
      for (final e in pending(b)?.entries ?? const <CountEntry>[]) {
        yield e.lot;
      }
    }
  }

  CountBatches.fromJson(Map<String, dynamic> j) {
    for (final b in Branch.values) {
      for (final e in j[b.name] ?? const []) {
        _drafts[b]!.add(CountEntry.fromJson(e));
      }
    }
    for (final r in j['requests'] ?? const []) {
      _requests.add(CountRequest.fromJson(r));
    }
  }
  Map<String, dynamic> toJson() => {
    for (final b in Branch.values)
      b.name: [for (final e in _drafts[b]!) e.toJson()],
    'requests': [for (final r in _requests) r.toJson()],
  };

  void remove(Branch b, String id) =>
      _drafts[b]!.removeWhere((e) => e.id == id);

  void stage(Workspace w, CountEntry entry) {
    final b = w.branch;
    if (w.connected && entry.itemId == null) {
      throw StateError(
        w.t(
          'Receive this lot before counting it.',
          'Энэ цувралыг эхлээд орлогод авна уу.',
        ),
      );
    }
    if (pending(b) != null) {
      throw StateError(
        w.t(
          'Review the pending request first.',
          'Хүлээгдэж буй хүсэлтийг эхлээд шийднэ үү.',
        ),
      );
    }
    final list = _drafts[b]!;
    final index = list.indexWhere((e) => e.id == entry.id);
    _validate(w, [entry], others: list.where((e) => e.id != entry.id));
    if (index < 0) {
      list.insert(0, entry);
    } else {
      list[index] = entry;
    }
  }

  void submit(Workspace w) {
    if (w.connected) {
      throw StateError('Connected counts must be submitted to Oyudent.');
    }
    final b = w.branch, lines = _drafts[b]!;
    if (pending(b) != null || lines.isEmpty) {
      throw StateError(w.t('No count to submit.', 'Илгээх тооллого алга.'));
    }
    _validate(w, lines);
    _requests.insert(
      0,
      CountRequest(_requests.length + 1, b, lines, DateTime.now()),
    );
    lines.clear();
  }

  void approve(Workspace w) => _review(w, true);
  void reject(Workspace w) => _review(w, false);

  void _review(Workspace w, bool approve) {
    if (w.connected) {
      throw StateError('Connected counts must be reviewed in Oyudent.');
    }
    final b = w.branch, request = pending(b);
    if (request == null) {
      throw StateError(
        w.t('No pending request.', 'Хүлээгдэж буй хүсэлт алга.'),
      );
    }
    final now = DateTime.now();
    if (approve) {
      // Preflight every row before the first mutation. No asynchronous work
      // can intervene between these checks and the stock writes.
      _validate(w, request.entries);
      final book = w.book;
      for (final e in request.entries) {
        final row = e.itemId == null
            ? book.addLot(
                branch: b,
                spec: book.variants.firstWhere((s) => s.id == e.variantId),
                shelf: e.shelf,
                lot: e.lot,
                price: e.price,
                minimum: e.minimum,
                expiry: e.expiry,
              )
            : book.item(e.itemId!);
        if (row.minimum != e.minimum) book.setMinimum(row, e.minimum);
        book.apply(
          itemId: row.id,
          type: ActionType.count,
          quantity: e.quantity,
          note: [request.id, if (e.note.isNotEmpty) e.note].join(' · '),
          now: now,
        );
      }
    } else {
      _drafts[b]!.addAll(request.entries);
    }
    _requests.remove(request);
    _requests.insert(
      0,
      CountRequest(
        request.number,
        b,
        request.entries,
        request.submitted,
        reviewed: now,
        approved: approve,
      ),
    );
  }

  /// Oyudent accepts one balance per stock ID. A split lot must be counted
  /// on every shelf before sending its combined quantity for approval.
  List<WarehouseApiRow> serverRows(Workspace w) {
    final source = w.remote;
    final entries = draft(w.branch);
    if (!w.connected ||
        source == null ||
        source.branch != w.branch ||
        source.book != w.book ||
        entries.isEmpty) {
      throw StateError(
        w.t(
          'Reload the branch and check your draft.',
          'Салбарыг шинэчилж нооргоо шалгана уу.',
        ),
      );
    }
    _validate(w, entries);
    final items = {for (final item in w.items) item.id: item};
    final lots = <String, List<Item>>{};
    for (final item in items.values) {
      final stock = source.stockId(item);
      if (stock.isNotEmpty) (lots[stock] ??= []).add(item);
    }
    final groups = <String, List<CountEntry>>{};
    for (final entry in entries) {
      final item = items[entry.itemId];
      final stock = item == null ? '' : source.stockId(item);
      if (stock.isEmpty) {
        throw StateError(
          w.t(
            'Only received lots with a stock ID can be counted.',
            'Зөвхөн үлдэгдлийн дугаартай, орлогод авсан цувралыг тоолно.',
          ),
        );
      }
      (groups[stock] ??= []).add(entry);
    }
    final result = <WarehouseApiRow>[];
    for (final group in groups.entries) {
      final lines = group.value, lot = lots[group.key]!;
      final first = lines.first;
      if (lines.length != lot.length) {
        final done = lines.map((e) => e.itemId).toSet();
        final missing = lot
            .where((i) => !done.contains(i.id))
            .map(
              (i) =>
                  i.shelf.isEmpty ? w.t('Unassigned', 'Оноогоогүй') : i.shelf,
            )
            .join(', ');
        throw StateError(
          w.t(
            '${first.ref} · Count all shelves for this lot (${lines.length}/${lot.length}) · $missing',
            '${first.ref} · Энэ цувралын бүх тавиурыг тоолно уу (${lines.length}/${lot.length}) · $missing',
          ),
        );
      }
      if (lines.any(
        (e) =>
            e.expiry != first.expiry ||
            e.variantId != first.variantId ||
            e.lot != first.lot,
      )) {
        throw StateError(
          w.t(
            'Lot details differ between shelves. Refresh and recount.',
            'Тавиуруудын цувралын мэдээлэл зөрлөө. Шинэчилж дахин тоолно уу.',
          ),
        );
      }

      final at = lines
          .map((e) => e.time)
          .reduce((a, b) => a.isAfter(b) ? a : b);
      result.add({
        'stock_id': group.key,
        'placements': [
          for (final line in lines)
            {
              'location_id': switch (source.locationIdForItem(
                items[line.itemId]!,
              )) {
                '' => null,
                final id => id,
              },
              'expected': line.before,
              'counted': line.quantity,
              if (line.note.trim().isNotEmpty) 'note': line.note.trim(),
            },
        ],
        'expected': lines.fold<int>(0, (n, e) => n + e.before),
        'counted': lines.fold<int>(0, (n, e) => n + e.quantity),
        if (first.expiry != null)
          'expiration_date': DateFormat('yyyy-MM-dd').format(first.expiry!),
        'at': at.toUtc().toIso8601String(),
      });
    }
    return result;
  }

  void _validate(
    Workspace w,
    List<CountEntry> entries, {
    Iterable<CountEntry> others = const [],
  }) {
    final variants = {for (final v in w.book.variants) v.id: v};
    final items = {for (final i in w.items) i.id: i};
    final revisions = <String, int>{};
    for (final m in w.log) {
      revisions[m.itemId] = (revisions[m.itemId] ?? 0) + 1;
    }
    final stock = <(String, String, String)>{};
    final dates = <(String, String), DateTime?>{};
    final shelves = w.shelves.map(Locations._key).toSet();
    final contested = <(String, String)>{};
    String key(String name) => Locations._key(name);
    void register(String ref, String lot, String shelf, DateTime? expiry) {
      stock.add((key(ref), key(lot), key(shelf)));
      final code = (key(ref), key(lot));
      if (dates.containsKey(code) && dates[code] != expiry) contested.add(code);
      dates[code] = expiry;
    }

    for (final i in items.values) {
      register(i.ref, i.lot, i.shelf, i.expiry);
    }
    for (final e in others) {
      register(e.ref, e.lot, e.shelf, e.expiry);
    }
    final seen = <String>{};
    for (final e in entries) {
      Never invalid(String en, String mn) =>
          throw StateError('${e.ref} · ${e.lot} · ${e.shelf} — ${w.t(en, mn)}');
      final v = variants[e.variantId];
      if (v == null ||
          v.ref != e.ref ||
          e.quantity < 0 ||
          e.quantity > StockBook.maxQuantity ||
          e.minimum < 0 ||
          e.minimum > StockBook.maxQuantity ||
          e.price < 0 ||
          e.price > StockBook.maxPrice) {
        invalid(
          'Check the product, cost and quantities.',
          'Бараа, өртөг, тоогоо шалгана уу.',
        );
      }
      if (e.itemId != null) {
        final i = items[e.itemId];
        if (i == null ||
            !seen.add(i.id) ||
            i.spec != v ||
            i.shelf != e.shelf ||
            i.lot != e.lot ||
            i.expiry != e.expiry ||
            i.price != e.price ||
            i.minimum != e.previousMinimum ||
            i.qty != e.before ||
            (revisions[i.id] ?? 0) != e.movements) {
          invalid(
            'Stock changed. Recount this lot.',
            'Үлдэгдэл өөрчлөгдсөн. Энэ цувралыг дахин тоолно уу.',
          );
        }
      } else {
        final lot = (key(e.ref), key(e.lot));
        if (e.lot.trim().isEmpty ||
            e.shelf.trim().isEmpty ||
            !shelves.contains(key(e.shelf)) ||
            stock.contains((lot.$1, lot.$2, key(e.shelf)))) {
          invalid(
            'Choose an existing shelf and an unused lot on that shelf.',
            'Бүртгэлтэй тавиур болон түүн дээр давхцаагүй цуврал сонгоно уу.',
          );
        }
        if (contested.contains(lot) ||
            (dates.containsKey(lot) && dates[lot] != e.expiry)) {
          invalid(
            'Expiry differs from the same lot on another shelf.',
            'Энэ цувралын хугацаа өөр тавиурын бүртгэлтэй зөрж байна.',
          );
        }
        register(e.ref, e.lot, e.shelf, e.expiry);
      }
    }
  }
}
