part of 'main.dart';

// A failure travels with its stock ID, even when the server reorders lines.
class _CountIssue extends WarehouseApiException {
  _CountIssue(this.stock, this.field, String en, String mn, {super.uncertain})
    : super(en, mn);
  final String stock, field;

  factory _CountIssue.wrap(
    String stock,
    WarehouseApiException reason, [
    String field = 'receipt',
  ]) => _CountIssue(
    stock,
    field,
    reason.message(false),
    reason.message(true),
    uncertain: reason.uncertain,
  );
}

/// A count decision and a receipt edit are separate server operations. Resolve
/// and validate every document before approval, using first_quantity throughout.
/// Only apply() may POST, and only after the caller confirms an approved report.
class _CountReceiptPlan {
  _CountReceiptPlan._(this.w, this.source, this.owner);

  final Workspace w;
  final ConnectedStock source;
  final LoginSession owner;
  final reviewLines = <String>[];
  final _edits = <String, (WarehouseInvoice, ReceiptRevision)>{};
  final _editedStock = <String, String>{};
  final _balances = <String, ({num before, num after})>{};
  final _moves = <_CountShelfMove>[];
  bool get needsUpdate => _edits.isNotEmpty || _moves.isNotEmpty;

  static const _unavailable = WarehouseApiException(
    'The original receipt could not be matched safely. Check Receipts or edit this line and keep the original receipt details.',
    'Эх падааныг тулгаж чадсангүй. Орлогыг шалгах эсвэл энэ мөрийг засаж эх падааны мэдээллийг хэвээр үлдээнэ үү.',
  );
  static const _invalidOpening = WarehouseApiException(
    'The POS opening must match one original stock row with zero units received. Check the product in Negative stock before continuing.',
    'POS-ийн эхний үлдэгдэл нь анх 0 ширхэгээр бүртгэсэн нэг мөртэй таарах ёстой. Сөрөг үлдэгдэл хэсгээс барааг шалгана уу.',
  );
  static const _staleBalance = WarehouseApiException(
    'The balance has changed since this count. Check other approved counts for the same stock before continuing.',
    'Тооллогоос хойш үлдэгдэл өөрчлөгдсөн байна. Энэ барааны бусад баталсан тооллогыг шалгана уу.',
  );
  static const _changed = WarehouseApiException(
    'The original receipt changed. Check the lot, expiry and selling price before continuing.',
    'Эх падаан өөрчлөгдсөн байна. Цуврал, хугацаа, зарах үнийг шалгана уу.',
  );
  static const _unconfirmed = WarehouseApiException(
    'Receipt update unconfirmed. Check the receipt before retrying.',
    'Падааны өөрчлөлт баталгаажаагүй. Дахин оролдохоос өмнө падаанаа шалгана уу.',
    uncertain: true,
  );
  static const _noReceipt = WarehouseApiException(
    'The linked receipt was not found in this branch. Check the receipt in Admin or keep its original details.',
    'Холбогдсон падаан энэ салбарт олдсонгүй. Админд шалгах эсвэл эх мэдээллийг хэвээр үлдээнэ үү.',
  );
  static const _incomplete = WarehouseApiException(
    'The server returned incomplete receipt lines. Recheck the receipt or keep its original details.',
    'Серверээс падааны мөрүүд дутуу ирсэн. Падааныг дахин шалгах эсвэл эх мэдээллийг хэвээр үлдээнэ үү.',
  );
  static const _transfer = WarehouseApiException(
    'This stock came from a transfer. Keep its receipt details and correct the source transfer separately.',
    'Энэ бараа шилжүүлгээр ирсэн. Эх мэдээллийг хэвээр үлдээж, шилжүүлгийг тусад нь засна уу.',
  );

  void _checkScope() {
    if (w.session != owner ||
        w.remote != source ||
        w.book != source.book ||
        w.branch != source.branch ||
        w.branchIds[source.branch] != source.scope ||
        w.onlineBusy ||
        w.onlineError.isNotEmpty ||
        CountAccess.fromUser(owner.access) != CountAccess.decide) {
      throw _refreshNeeded;
    }
  }

  // Never use the cached header when replacing a full receipt. A renamed,
  // cancelled or transferred document may have unchanged stock details.
  Future<InvoiceBook> _freshBook(Set<String>? receiptIds) async {
    _checkScope();
    final book = InvoiceBook();
    try {
      await book.refresh(
        baseUrl: InvoiceBook.defaultBaseUrl,
        token: owner.token,
        branchIds: {source.branch: source.scope},
        catalogs: {source.branch: source.book},
        receiptsOnly: true,
        receiptIds: receiptIds,
        client: w.apiClient,
      );
    } on InvoiceSignInExpired {
      rethrow;
    } on Exception {
      throw const WarehouseApiException(
        'Receipt list unavailable. Check your connection and access to Receipts.',
        'Орлогын жагсаалт татагдсангүй. Сүлжээ болон орлого харах эрхээ шалгана уу.',
      );
    }
    _checkScope();
    if (book.receiptsIncomplete(source.scope)) throw _incomplete;
    return book;
  }

  Future<WarehouseInvoice> _read(
    InvoiceBook book,
    WarehouseInvoice header, {
    required bool approved,
  }) async {
    _checkScope();
    if (header.transfer || header.linkedToOrder) throw _transfer;
    if (!header.remote ||
        header.branchId != source.scope ||
        header.to != source.branch ||
        header.remoteId.isEmpty) {
      throw _unavailable;
    }
    final WarehouseInvoice doc;
    try {
      doc = await book.loadReceiptDetails(
        header,
        api: source.api,
        branchId: source.scope,
        catalog: source.book,
      );
    } on FormatException {
      throw header.isNegativeStock ? _invalidOpening : _incomplete;
    }
    _checkScope();
    if (doc.remoteId != header.remoteId ||
        doc.branchId != source.scope ||
        doc.to != source.branch ||
        (header.number.isNotEmpty && doc.number != header.number) ||
        (!header.missingDate &&
            receiptDay(doc.time) != receiptDay(header.time))) {
      throw _unavailable;
    }
    if (header.isNegativeStock) {
      if (!doc.canCorrectCountOpening) throw _invalidOpening;
      final line = doc.lines.single;
      final counts = _balances[line.stockId];
      if (counts == null) throw _invalidOpening;
      if (line.stockBalance != (approved ? counts.after : counts.before)) {
        throw _staleBalance;
      }
    } else if (!doc.canEditReceipt && !doc.canCorrectUnnumberedReceipt) {
      if (!doc.hasInvoiceDate) {
        throw const WarehouseApiException(
          'The receipt has no confirmed invoice date. Correct it in Admin or keep the original receipt details.',
          'Эх падааны огноо баталгаагүй. Админд огноог засах эсвэл эх мэдээллийг хэвээр үлдээнэ үү.',
        );
      }
      throw doc.linkedToOrder ? _transfer : _incomplete;
    }
    return doc;
  }

  static Future<_CountReceiptPlan> prepare(
    Workspace w,
    ConnectedStock source,
    List<_CountChange> changes, {
    required List<WarehouseApiRow> reportRows,
    List<_CountShelfMove> moves = const [],
    bool retry = false,
  }) async {
    final plan = _CountReceiptPlan._(
      w,
      source,
      w.session ?? (throw _refreshNeeded),
    );
    plan._checkScope();
    if (moves.isNotEmpty) {
      final pending = retry
          ? await _CountShelfMove.pending(source, moves)
          : moves;
      plan._checkScope();
      for (final move in pending) {
        final item = move.validate(w, source);
        plan._moves.add(move);
        plan.reviewLines.add(
          '${item.product.name} · ${item.lot} · ${move.describe(w)}',
        );
      }
    }
    if (changes.isEmpty) return plan;
    for (final row in reportRows) {
      final id = row['stock_id']?.toString() ?? '';
      final before = num.tryParse('${row['expected']}');
      final after = num.tryParse('${row['counted']}');
      if (id.isEmpty ||
          before == null ||
          after == null ||
          !before.isFinite ||
          !after.isFinite ||
          plan._balances.containsKey(id)) {
        throw _CountIssue.wrap(id, _unavailable, 'quantity');
      }
      plan._balances[id] = (before: before, after: after);
    }
    final links = <String, Set<String>>{};
    final byStock = <String, _CountChange>{};
    final targets = <(String, String, String), String>{};
    for (final change in changes) {
      if (change.branchId != source.scope ||
          change.stockId.isEmpty ||
          change.productId.isEmpty ||
          change.variantId.isEmpty ||
          change.warehouseId.isEmpty ||
          byStock.containsKey(change.stockId)) {
        throw _CountIssue.wrap(change.stockId, _unavailable);
      }
      byStock[change.stockId] = change;
      if (change.lotChanged) {
        final key = (
          change.productId,
          change.variantId,
          Locations._key(change.lot),
        );
        if (targets.containsKey(key)) {
          throw _CountIssue(
            change.stockId,
            'lot',
            'Lot ${change.lot} is already proposed on another line.',
            '${change.lot} цувралыг өөр мөрд давхар оруулсан байна.',
          );
        }
        targets[key] = change.stockId;
      }
      links[change.stockId] = {
        if (change.invoiceId.isNotEmpty) change.invoiceId,
      };
    }
    final seen = <String>{};
    for (final item in w.items) {
      final id = source.stockId(item);
      if (targets.isNotEmpty) {
        final target =
            targets[(
              source.productId(item.product),
              source.variantId(item.spec),
              Locations._key(item.lot),
            )];
        if (target != null && target != id) {
          throw _CountIssue(
            target,
            'lot',
            'Lot ${item.lot} already exists for this variant. Check the lot number.',
            '${item.lot} цуврал энэ хувилбарт бүртгэлтэй байна. Дугаарыг шалгана уу.',
          );
        }
      }
      final change = byStock[id];
      if (change == null) continue;
      if (source.productId(item.product) != change.productId ||
          source.variantId(item.spec) != change.variantId ||
          source.warehouseIdForItem(item) != change.warehouseId) {
        throw _CountIssue.wrap(id, _unavailable);
      }
      seen.add(id);
      links[id]!.addAll(receiptLinks(source.stockData(item)));
    }
    // A zero balance may no longer be returned after approval. Even then a
    // retry must still resolve the exact stock ID on one verified receipt.
    if (!retry && seen.length != byStock.length) {
      throw _CountIssue(
        byStock.keys.firstWhere((id) => !seen.contains(id)),
        'quantity',
        'The branch stock list does not contain this lot. Refresh stock before recounting.',
        'Энэ цуврал салбарын үлдэгдэлд алга. Үлдэгдлийг шинэчлээд дахин тоолно уу.',
      );
    }
    // The Go stock endpoint supplies in_invoice_id. Only a legacy report
    // without that link needs the branch-wide stock-detail lookup.
    for (final entry in links.entries) {
      if (entry.value.length > 1) {
        throw _CountIssue.wrap(entry.key, _changed, 'lot');
      }
    }
    final ids = links.values.any((ids) => ids.isEmpty)
        ? null
        : links.values.map((ids) => ids.single).toSet();
    final InvoiceBook book;
    try {
      book = await plan._freshBook(ids);
    } on WarehouseApiException catch (reason) {
      throw _CountIssue.wrap(byStock.keys.singleOrNull ?? '', reason);
    }
    final documents = <String, WarehouseInvoice>{};
    for (final header in book.incoming(source.branch)) {
      documents[header.remoteId] = header;
      for (final line in header.lines) {
        links[line.stockId]?.add(header.remoteId);
      }
    }
    final groups = <WarehouseInvoice, Map<String, _CountChange>>{};
    for (final change in changes) {
      final header = documents[links[change.stockId]!.singleOrNull];
      if (header == null) throw _CountIssue.wrap(change.stockId, _noReceipt);
      (groups[header] ??= {})[change.stockId] = change;
    }
    // A full invoice edit can remove omitted receipt lines. In addition
    // to server totals, never shrink any set of previously known stock IDs.
    final known = <String, Set<String>>{
      for (final cached in w.invoices.incoming(source.branch))
        if (cached.remote &&
            cached.branchId == source.scope &&
            documents.containsKey(cached.remoteId))
          cached.remoteId: {
            for (final line in cached.lines)
              if (line.stockId.isNotEmpty) line.stockId,
          },
    };
    // Independent preflight GETs can overlap. Keep the actual edits and
    // their final freshness checks serialized after approval.
    final headers = groups.keys.toList();
    const limit = 4;
    for (var i = 0; i < headers.length; i += limit) {
      final chunk = headers.skip(i).take(limit).toList();
      Future<WarehouseInvoice> readChecked(WarehouseInvoice header) async {
        final stock = groups[header]!.keys.first;
        try {
          return await plan._read(book, header, approved: retry);
        } on WarehouseApiException catch (reason) {
          throw _CountIssue.wrap(
            stock,
            reason,
            reason == _staleBalance ? 'quantity' : 'receipt',
          );
        }
      }

      final docs = await Future.wait([
        for (final header in chunk) readChecked(header),
      ]);
      for (final (index, doc) in docs.indexed) {
        final required = known[doc.remoteId];
        final group = groups[chunk[index]]!;
        final stock = group.keys.first;
        if (required != null &&
            !doc.lines.map((l) => l.stockId).toSet().containsAll(required)) {
          throw _CountIssue.wrap(stock, _incomplete);
        }
        try {
          plan._stage(doc, group);
        } on _CountIssue {
          rethrow;
        } on WarehouseApiException catch (reason) {
          throw _CountIssue.wrap(stock, reason);
        }
      }
    }
    return plan;
  }

  void _stage(WarehouseInvoice doc, Map<String, _CountChange> changes) {
    final fields = ReceiptRevision.fields(doc);
    bool edit = false;
    for (final (i, line) in doc.lines.indexed) {
      final change = changes.remove(line.stockId);
      if (change == null) continue;
      if (line.productId != change.productId ||
          line.variantId != change.variantId ||
          line.warehouseId != change.warehouseId) {
        throw _CountIssue.wrap(change.stockId, _unavailable);
      }
      if (doc.isNegativeStock &&
          (change.invoiceId != doc.remoteId || change.lot.isEmpty)) {
        throw _invalidOpening;
      }
      final expiry = receiptDay(line.expiry);
      final applied =
          line.lot == change.lot &&
          expiry == change.expiry &&
          (!change.priceChanged ||
              (line.netUnitPrice == change.net &&
                  line.grossUnitPrice == change.gross));
      if (applied) continue;
      _editedStock.putIfAbsent(doc.remoteId, () => line.stockId);
      if (line.lot != change.oldLot ||
          expiry != change.oldExpiry ||
          ((change.priceChanged || change.oldNet != null) &&
              line.netUnitPrice != change.oldNet) ||
          (change.oldGross != null && line.grossUnitPrice != change.oldGross)) {
        throw _CountIssue.wrap(
          line.stockId,
          _changed,
          line.lot != change.oldLot
              ? 'lot'
              : expiry != change.oldExpiry
              ? 'expiry'
              : 'price',
        );
      }
      if (change.lotChanged) fields['lot-$i'] = change.lot;
      if (change.expiryChanged) fields['expiry-$i'] = change.expiry;
      if (change.priceChanged) {
        if (change.net == null || change.gross == null) throw _unavailable;
        fields['net-$i'] = receiptDecimal(change.net!);
        fields['gross-$i'] = receiptDecimal(change.gross!);
      }
      edit = true;
      reviewLines.add(
        [
          doc.number.isEmpty
              ? w.t(
                  'Unnumbered receipt · ${receiptDay(doc.time)}',
                  'Дугааргүй падаан · ${receiptDay(doc.time)}',
                )
              : doc.number,
          line.name.isEmpty ? line.productId : line.name,
          if (line.ref.isNotEmpty) 'REF ${line.ref}',
          if (line.variant.isNotEmpty) line.variant,
          change.describe(w),
        ].join(' · '),
      );
    }
    if (changes.isNotEmpty) {
      throw _CountIssue.wrap(changes.keys.first, _noReceipt);
    }
    if (!edit) return;
    if (doc.isNegativeStock) {
      // POS openings are not purchase invoices. Only the reviewed fields
      // may change. Never use the observed balance as a receipt quantity.
      final line = doc.lines.single;
      final net = num.parse(fields['net-0']!);
      final target = ReceiptLineEdit(
        quantity: 0,
        cost: line.unitCost!,
        lot: fields['lot-0']!,
        expiry: _invoiceDay(fields['expiry-0']!),
        net: net,
        gross: num.parse(fields['gross-0']!),
      );
      _edits[doc.remoteId] = (
        doc,
        ReceiptRevision(doc.number, doc.time, [target]),
      );
      reviewLines.add(
        w.t(
          'POS opening · The count sets the balance. Units received stay at 0.',
          'POS-ийн эхний үлдэгдэл · Тооллогоор үлдэгдлийг тохируулна. Анхны орлого 0 хэвээр үлдэнэ.',
        ),
      );
      if (line.unitCost == 0 && net > 0) {
        reviewLines.add(
          w.t(
            'With no recorded unit cost, the server uses the net price of ${receiptDecimal(net)} MNT.',
            'Нэгжийн өртөг бүртгээгүй тул сервер НӨАТ-гүй үнэ болох ${receiptDecimal(net)} ₮-ийг ашиглана.',
          ),
        );
      }
      return;
    }
    try {
      final revision = ReceiptRevision.parse(doc, fields, forCount: true);
      revision.payload(doc, source.scope, forCount: true);
      for (final (index, line) in doc.lines.indexed) {
        final net = revision.lines[index].net!;
        if (line.unitCost == 0 && net > 0) {
          reviewLines.add(
            w.t(
              '${line.name} · The server replaces zero unit cost with the net price of ${receiptDecimal(net)} MNT.',
              '${line.name} · Өртөг 0 тул сервер НӨАТ-гүй үнэ ${receiptDecimal(net)} ₮-ийг ашиглана.',
            ),
          );
        }
      }
      _edits[doc.remoteId] = (doc, revision);
    } on ReceiptEditError catch (error) {
      throw WarehouseApiException(error.en, error.mn);
    }
  }

  // Compare by stock ID because the server can regroup or reorder lines.
  // Verify unrelated lines too, including the original received quantity.
  bool _matches(
    WarehouseInvoice before,
    ReceiptRevision target,
    WarehouseInvoice after,
  ) {
    if (after.number != before.number ||
        receiptDay(after.time) != receiptDay(before.time) ||
        after.lines.length != before.lines.length) {
      return false;
    }
    final current = {for (final line in after.lines) line.stockId: line};
    for (final (i, old) in before.lines.indexed) {
      final line = current[old.stockId];
      final expected = target.lines[i];
      if (line == null ||
          line.productId != old.productId ||
          line.variantId != old.variantId ||
          line.warehouseId != old.warehouseId ||
          line.includeInStockReport != old.includeInStockReport ||
          line.originalQuantity != expected.quantity ||
          (line.unitCost != expected.cost &&
              !(expected.cost == 0 && line.unitCost == expected.net)) ||
          line.netUnitPrice != expected.net ||
          line.grossUnitPrice != expected.gross ||
          line.lot != expected.lot ||
          receiptDay(line.expiry) != receiptDay(expected.expiry)) {
        return false;
      }
    }
    return true;
  }

  Future<void> apply() async {
    if (_edits.isNotEmpty) await _applyReceipts();
    await _CountShelfMove.apply(source, _moves, _checkScope);
  }

  Future<void> _applyReceipts() async {
    final book = await _freshBook(_edits.keys.toSet());
    final headers = {
      for (final doc in book.incoming(source.branch)) doc.remoteId: doc,
    };
    for (final (before, revision) in _edits.values) {
      try {
        await _applyOne(book, headers[before.remoteId], before, revision);
      } on WarehouseApiException catch (reason) {
        throw _CountIssue.wrap(_editedStock[before.remoteId]!, reason);
      }
    }
  }

  Future<void> _applyOne(
    InvoiceBook book,
    WarehouseInvoice? header,
    WarehouseInvoice before,
    ReceiptRevision revision,
  ) async {
    if (header == null) throw _noReceipt;
    final latest = await _read(book, header, approved: true);
    if (_matches(before, revision, latest)) return;
    if (receiptVersion(before) != receiptVersion(latest)) {
      if (before.isNegativeStock) throw _changed;
      // The server may return the same stock lines in a different order.
      // Bind edits to the original indexes only after matching every ID.
      final original = ReceiptRevision.parse(
        before,
        ReceiptRevision.fields(before),
        forCount: true,
      );
      if (!_matches(before, original, latest)) throw _changed;
    }
    _checkScope();
    if (before.isNegativeStock) {
      final update = revision.lines.single;
      await source.api.correctCountOpening(
        source.scope,
        latest,
        lot: update.lot,
        expiry: receiptDay(update.expiry),
        net: update.net!,
        gross: update.gross!,
      );
    } else {
      await source.api.saveReceipt(
        source.scope,
        revision.payload(before, source.scope, forCount: true),
        countReceipt: before,
      );
    }
    _checkScope();
    try {
      final saved = await _read(book, latest, approved: true);
      if (!_matches(before, revision, saved)) throw _unconfirmed;
    } on InvoiceSignInExpired {
      rethrow;
    } on Exception {
      throw _unconfirmed;
    }
  }
}
