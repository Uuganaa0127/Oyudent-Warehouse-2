import 'dart:convert';

import 'package:crypto/crypto.dart' show sha1;

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:http/http.dart' as http;

import 'stock.dart';
import 'money.dart';
import 'receipt_links.dart';
import 'transfer_lot.dart';
import 'warehouse_api.dart'
    show WarehouseApi, WarehouseApiException, WarehouseListPage;
import 'warehouse_api_branches.dart';

part 'invoice_api.dart';
part 'transfer_tracking.dart';
part 'transfer_dispatch.dart';

typedef _Row = Map<String, dynamic>;

String _branchName(Branch branch) =>
    branch == Branch.oyudent ? 'Oyudent' : 'Centech';
final _spaces = RegExp(r'\s+');
String _key(String text) => text.trim().toLowerCase().replaceAll(_spaces, ' ');

/// An invoice is a historical snapshot. Later catalog edits do not alter it.
class InvoiceLine {
  final String itemId, name, brand, variant, ref, lot, shelf, unit, barcode;
  final String sourceShelf;
  // Branch-scoped receipt IDs only, never inferred from catalog labels.
  final String stockId, productId, variantId, warehouseId;
  final num? originalQuantity, unitCost, netUnitPrice, grossUnitPrice;

  /// Signed server balance of a POS opening lot, separate from units received.
  final num? stockBalance;
  final bool? includeInStockReport;
  final DateTime? expiry;
  final int quantity, price;
  final int? _total;
  final bool partial;
  final bool priceUnavailable;
  int get total => _total ?? quantity * price;

  // A shared charge can leave a fraction of a tögrög per unit. Use the
  // allocated line total for the API and keep stock's integer price separate.
  num get receiptUnitCost =>
      unitCost ??
      (quantity > 0 && total != quantity * price ? total / quantity : price);

  const InvoiceLine({
    required this.itemId,
    required this.name,
    required this.brand,
    required this.variant,
    required this.ref,
    required this.lot,
    required this.shelf,
    required this.unit,
    this.sourceShelf = '',
    this.stockId = '',
    this.productId = '',
    this.variantId = '',
    this.warehouseId = '',
    this.originalQuantity,
    this.stockBalance,
    this.unitCost,
    this.netUnitPrice,
    this.grossUnitPrice,
    this.includeInStockReport,
    this.barcode = '',
    required this.quantity,
    required this.price,
    this.expiry,
    this.partial = false,
    this.priceUnavailable = false,
    this._total,
  });

  factory InvoiceLine._movement(
    StockBook stock,
    Movement movement, {
    int? unitPrice,
    ({int net, int gross})? sale,
    int? lineTotal,
    String sourceShelf = '',
  }) {
    final item = stock.item(movement.itemId);
    return InvoiceLine(
      itemId: item.id,
      name: item.name,
      brand: item.product.manufacturer,
      variant: item.variant,
      ref: item.ref,
      lot: item.lot,
      shelf: item.shelf,
      sourceShelf: sourceShelf,
      unit: item.spec.unit,
      barcode: item.spec.barcode,
      expiry: item.expiry,
      quantity: movement.delta.abs(),
      price: unitPrice ?? item.price,
      netUnitPrice: sale?.net,
      grossUnitPrice: sale?.gross,
      total: lineTotal,
    );
  }

  String get search => [
    name,
    brand,
    variant,
    ref,
    lot,
    shelf,
    sourceShelf,
    unit,
    barcode,
  ].join(' ');

  Map<String, dynamic> toJson() => {
    'itemId': itemId,
    'name': name,
    'brand': brand,
    'variant': variant,
    'ref': ref,
    'lot': lot,
    'shelf': shelf,
    if (sourceShelf.isNotEmpty) 'sourceShelf': sourceShelf,
    'unit': unit,
    'barcode': barcode,
    'expiry': expiry?.toIso8601String(),
    'quantity': quantity,
    'price': price,
    if (netUnitPrice != null) 'netUnitPrice': netUnitPrice,
    if (grossUnitPrice != null) 'grossUnitPrice': grossUnitPrice,
    if (_total != null) 'lineTotal': _total,
  };

  InvoiceLine._load(_Row data)
    : this(
        itemId: data['itemId'],
        name: data['name'],
        brand: data['brand'],
        variant: data['variant'],
        ref: data['ref'],
        lot: data['lot'],
        shelf: data['shelf'],
        sourceShelf: data['sourceShelf'] ?? '',
        unit: data['unit'],
        barcode: data['barcode'] ?? '',
        expiry: DateTime.tryParse(data['expiry'] ?? ''),
        quantity: data['quantity'],
        price: data['price'],
        netUnitPrice: data['netUnitPrice'],
        grossUnitPrice: data['grossUnitPrice'],
        total: data['lineTotal'],
      );
}

class WarehouseInvoice {
  final String id, number, supplier, status, note;
  final String remoteId, branchId;
  final int? _minimumLines;
  final bool detailsLoaded, _mnt, _sourceLinked, _inferredDate;
  final DateTime time;
  final Branch? from;
  final Branch to;
  final List<InvoiceLine> lines;
  final List<String> movementIds;
  final bool remote, partial, missingDate, showIncoming, showTransfer;
  final int? _total;
  int get total =>
      _total ?? lines.fold<int>(0, (sum, line) => sum + line.total);
  num get quantity => lines.fold<num>(
    0,
    (sum, line) => sum + (line.originalQuantity ?? line.quantity),
  );
  bool get transfer => from != null;
  static bool isNegativeStockNumber(String value) =>
      value.trim().toUpperCase().startsWith('NEG-STOCK-');
  late final bool isNegativeStock =
      showIncoming && !transfer && isNegativeStockNumber(number);
  num? get stockBalance {
    if (!isNegativeStock || lines.isEmpty) return null;
    num sum = 0;
    for (final line in lines) {
      final current = line.stockBalance;
      if (current == null) return null;
      sum += current;
    }
    return sum;
  }

  bool get returnedTransfer =>
      remote &&
      transfer &&
      !showIncoming &&
      showTransfer &&
      status == 'RETURNED' &&
      remoteId.isNotEmpty &&
      branchId.isNotEmpty;

  /// Use only the current order's own lines for edits, never report rows or
  /// the receiving branch's linked stock entries.
  WarehouseInvoice resolveReturnedOrder(
    Map<String, dynamic> data,
    StockBook catalog,
  ) {
    if (!returnedTransfer ||
        _state(data) != 'RETURNED' ||
        _text(data['id']) != remoteId ||
        _text(data['branch_id']) != branchId ||
        _site(_text(data['company_name']), strict: true) != to ||
        !_mntCurrency(data) ||
        data['items'] is! List) {
      throw const FormatException('Order is not an editable transfer.');
    }
    final rows = (data['items'] as List).cast<_Row>();
    final result = _invoice(
      data,
      remoteId,
      rows,
      to,
      from,
      true,
      branchId: branchId,
      catalog: _InvoiceCatalog(catalog),
    );
    if (result.partial ||
        result._inferredDate ||
        result.lines.length != rows.length ||
        rows.length < lines.length ||
        (number.isNotEmpty && result.number != number)) {
      throw const FormatException('Refresh this transfer.');
    }
    return result;
  }

  bool get hasInvoiceDate => !missingDate && !_inferredDate;
  bool get linkedToOrder => _sourceLinked;
  final bool generatedTransferReceipt;
  final bool selectedTransferLots, transferLotsSupported;

  /// IN_TRANSIT, RECEIVED or DIFFERENT. Empty when the server posted the
  /// receipt at dispatch or the transfer has not left yet.
  final String transferState;
  bool get inTransit => transferState == 'IN_TRANSIT';

  // The POS creates a single empty opening row when it first sells an
  // unreceived variant. This never makes it an editable supplier receipt.
  static final _posNumber = RegExp(
    r'^NEG-STOCK-[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
    caseSensitive: false,
  );
  bool get canCorrectCountOpening {
    final line = lines.singleOrNull;
    return remote &&
        detailsLoaded &&
        isNegativeStock &&
        _posNumber.hasMatch(number) &&
        !_sourceLinked &&
        !partial &&
        _mnt &&
        remoteId.isNotEmpty &&
        branchId.isNotEmpty &&
        line != null &&
        line.stockId.isNotEmpty &&
        line.productId.isNotEmpty &&
        line.variantId.isNotEmpty &&
        line.warehouseId.isNotEmpty &&
        line.originalQuantity == 0 &&
        line.stockBalance != null &&
        line.unitCost != null &&
        line.netUnitPrice != null &&
        line.grossUnitPrice != null &&
        line.includeInStockReport != null;
  }

  bool get canEditReceipt => !partial && _editableStock;

  /// A reference for comparing incoming unit costs. Never substitute a POS
  /// opening, a transfer or a guessed date for a supplier purchase.
  bool get isPurchaseReference =>
      showIncoming &&
      !transfer &&
      !isNegativeStock &&
      !number.trim().toUpperCase().startsWith('TR-') &&
      !_sourceLinked &&
      _mnt &&
      hasInvoiceDate &&
      !partial;

  // Older imports can have a date and complete stock detail but no printed
  // invoice number. Keep them read-only in the normal receipt editor.
  final bool _missingNumberOnly;
  bool get canCorrectUnnumberedReceipt =>
      _missingNumberOnly &&
      number.isEmpty &&
      _mnt &&
      _editableStock &&
      lines.every((l) => l.netUnitPrice != null && l.grossUnitPrice != null);

  bool get _editableStock =>
      remote &&
      !isNegativeStock &&
      detailsLoaded &&
      showIncoming &&
      !_sourceLinked &&
      hasInvoiceDate &&
      !transfer &&
      remoteId.isNotEmpty &&
      branchId.isNotEmpty &&
      lines.isNotEmpty &&
      lines.map((l) => l.stockId).toSet().length == lines.length &&
      lines.every(
        (l) =>
            l.stockId.isNotEmpty &&
            l.productId.isNotEmpty &&
            l.variantId.isNotEmpty &&
            l.warehouseId.isNotEmpty &&
            (l.originalQuantity ?? 0) > 0 &&
            l.unitCost != null,
      );
  bool get priceUnavailable =>
      remote &&
      (lines.isEmpty && _total == null || lines.any((l) => l.priceUnavailable));

  WarehouseInvoice({
    required this.id,
    required this.number,
    required this.supplier,
    required this.time,
    required this.to,
    this.from,
    required List<InvoiceLine> lines,
    List<String> movementIds = const [],
    this.note = '',
    this.status = 'Received',
    this.remote = false,
    this.remoteId = '',
    this._minimumLines,
    this.branchId = '',
    this.detailsLoaded = false,
    this.generatedTransferReceipt = false,
    this.selectedTransferLots = false,
    this.transferLotsSupported = false,
    this.transferState = '',
    this._mnt = true,
    this._sourceLinked = false,
    this._missingNumberOnly = false,
    this._inferredDate = false,
    this.partial = false,
    this.missingDate = false,
    this._total,
    this.showIncoming = true,
    this.showTransfer = true,
  }) : lines = List.unmodifiable(lines),
       movementIds = List.unmodifiable(movementIds);

  late final String _search = _key(
    [
      number,
      supplier,
      note,
      status,
      _branchName(to),
      if (from != null) _branchName(from!),
      for (final line in lines) line.search,
    ].join(' '),
  );
  bool matches(String query) =>
      query.isEmpty || _matchesTerms(_key(query).split(' '));
  bool _matchesTerms(List<String> terms) => terms.every(_search.contains);

  Map<String, dynamic> toJson() => {
    'id': id,
    'number': number,
    'supplier': supplier,
    'time': time.toIso8601String(),
    'to': to.name,
    'from': from?.name,
    'note': note,
    'status': status,
    'lines': lines.map((l) => l.toJson()).toList(),
    'movementIds': movementIds,
  };

  WarehouseInvoice._load(_Row data)
    : this(
        id: data['id'],
        number: data['number'],
        supplier: data['supplier'],
        time: DateTime.parse(data['time']),
        to: Branch.values.byName(data['to']),
        from: data['from'] == null ? null : Branch.values.byName(data['from']),
        note: data['note'],
        status: data['status'],
        lines: (data['lines'] as List)
            .cast<_Row>()
            .map(InvoiceLine._load)
            .toList(),
        movementIds: (data['movementIds'] as List).cast<String>(),
      );
}

class InvoiceSignInExpired implements Exception {}

class InvoiceBook {
  static String get defaultBaseUrl =>
      kIsWeb && const bool.fromEnvironment('WAREHOUSE_SERVER')
      ? Uri.base.resolve('/warehouse-api').toString()
      : 'https://api.oyudent.com/admin/api/v1';
  static const duplicateReceipt =
      'This manufacturer invoice already exists in this branch.';
  static const duplicateTransfer =
      'This transfer invoice number already exists.';
  final List<WarehouseInvoice> _local = [];
  List<WarehouseInvoice>? _online;
  bool get hasRemote => _online != null;
  bool partial = false;
  bool _listPartial = false;
  bool get listPartial => _listPartial;
  Set<String> _incompleteReceipts = const {};
  Map<String, int> _receiptHttpErrors = const {};
  bool receiptsIncomplete(String site) => _incompleteReceipts.contains(site);
  int? receiptHttpError(String site) => _receiptHttpErrors[site];

  InvoiceBook();

  InvoiceBook.demo(StockBook stock) {
    // Group the original opening movements into local inventory documents.
    // New receipts always use their own printed or movement number.
    final openings = <(Branch, String), List<Movement>>{};
    for (final m in stock.movements.reversed) {
      if (m.type == ActionType.receive && m.note == 'Opening stock') {
        final row = stock.item(m.itemId);
        (openings[(m.branch, row.category)] ??= []).add(m);
      }
    }
    for (final entry in openings.entries) {
      final rows = entry.value;
      final branch = entry.key.$1;
      _local.add(
        WarehouseInvoice(
          id: 'opening-${rows.first.id}',
          number: 'OPEN-${rows.first.id.substring(3)}',
          supplier: 'Opening stock',
          note: entry.key.$2,
          time: rows.last.time,
          to: branch,
          lines: rows.map((m) => InvoiceLine._movement(stock, m)).toList(),
          movementIds: rows.map((m) => m.id).toList(),
        ),
      );
    }
    sync(stock);
  }

  InvoiceBook.fromJson(Map<String, dynamic> data) {
    _local.addAll(
      (data['invoices'] as List).cast<_Row>().map(WarehouseInvoice._load),
    );
  }

  // Never write API results or credentials into an offline demo snapshot.
  Map<String, dynamic> toJson() => {
    'invoices': _local.map((i) => i.toJson()).toList(),
  };

  List<WarehouseInvoice> _filtered(
    bool Function(WarehouseInvoice) keep,
    String query,
  ) {
    final terms = query.isEmpty ? null : _key(query).split(' ');
    final result = (_online ?? _local)
        .where((i) => keep(i) && (terms == null || i._matchesTerms(terms)))
        .toList();
    if (_online == null) result.sort(_newestFirst);
    return result;
  }

  static int _newestFirst(WarehouseInvoice a, WarehouseInvoice b) =>
      b.time.compareTo(a.time);

  List<WarehouseInvoice> incoming(Branch branch, {String query = ''}) =>
      _filtered((i) => i.showIncoming && i.to == branch, query);

  List<WarehouseInvoice> transfers(Branch branch, {String query = ''}) =>
      _filtered(
        (i) =>
            i.showTransfer &&
            i.transfer &&
            (i.to == branch || i.from == branch),
        query,
      );

  Set<String> get _linked => {for (final i in _local) ...i.movementIds};

  /// Pending invoices must also check local history in read-only online mode.
  bool hasReceipt(Branch branch, String number, String supplier) => _local.any(
    (i) =>
        i.to == branch &&
        !i.transfer &&
        _key(i.number) == _key(number) &&
        sameBrand(i.supplier, supplier),
  );

  /// Attach a reviewed invoice to the receipt movements on a draft stock book.
  /// This method never increments stock; the caller commits the draft only on success.
  WarehouseInvoice recordReceipt({
    required StockBook stock,
    required Branch branch,
    required String number,
    required String supplier,
    required Iterable<String> movementIds,
    Map<String, int> unitPrices = const {},
    Map<String, ({int net, int gross})> salePrices = const {},
    Map<String, int> lineTotals = const {},
    String note = '',
    DateTime? time,
  }) {
    if (number.trim().isEmpty) {
      throw ArgumentError('Invoice number is required.');
    }
    if (hasReceipt(branch, number, supplier)) {
      throw ArgumentError(duplicateReceipt);
    }
    final ids = movementIds.toList();
    final selected = ids.toSet();
    for (final entry in salePrices.entries) {
      final sale = entry.value;
      if (!selected.contains(entry.key) ||
          sale.net < 0 ||
          sale.net > StockBook.maxPrice ||
          sale.gross < 0 ||
          sale.gross > withVat(StockBook.maxPrice) ||
          withoutVat(sale.gross) != sale.net) {
        throw ArgumentError('Invalid receipt sale price or movement ID.');
      }
    }
    if (unitPrices.entries.any(
      (entry) =>
          !selected.contains(entry.key) ||
          entry.value < 0 ||
          entry.value > StockBook.maxPrice,
    )) {
      throw ArgumentError('Invalid receipt unit price or movement ID.');
    }
    final linked = _linked;
    final rows = {for (final m in stock.movements) m.id: m};
    if (ids.isEmpty ||
        selected.length != ids.length ||
        ids.any((id) {
          final m = rows[id];
          return m == null ||
              m.type != ActionType.receive ||
              m.delta <= 0 ||
              m.branch != branch ||
              linked.contains(id);
        })) {
      throw ArgumentError(
        'Select new receipt movements belonging to this branch.',
      );
    }
    for (final entry in lineTotals.entries) {
      final qty = rows[entry.key]?.delta;
      if (!selected.contains(entry.key) ||
          qty == null ||
          entry.value < 0 ||
          entry.value > StockBook.maxPrice * qty ||
          (entry.value / qty).round() != unitPrices[entry.key]) {
        throw ArgumentError('Invalid receipt line total.');
      }
    }
    final invoice = WarehouseInvoice(
      id: 'receipt-${ids.first}',
      number: number.trim(),
      supplier: supplier.trim(),
      note: note.trim(),
      time: time ?? rows[ids.last]!.time,
      to: branch,
      lines: [
        for (final id in ids)
          InvoiceLine._movement(
            stock,
            rows[id]!,
            unitPrice: unitPrices[id],
            sale: salePrices[id],
            lineTotal: lineTotals[id],
          ),
      ],
      movementIds: ids,
    );
    _local.add(invoice);
    return invoice;
  }

  // The document number can be changed independently of the movement IDs.
  // If a manual number used a future TR number, skip it for automatic numbering.
  String nextTransferNumber(StockBook stock) {
    var serial = 1001 + stock.movements.length;
    final numbers = {
      for (final i in _local)
        if (i.transfer) _key(i.number),
    };
    while (numbers.contains('tr-$serial')) {
      serial++;
    }
    return 'TR-$serial';
  }

  bool _hasTransferNumber(String number) {
    final key = _key(number);
    return _local.any((i) => i.transfer && _key(i.number) == key);
  }

  /// Prepare an isolated, fully linked transfer for review. The origin and
  /// destination balances, activity and invoice history replace the current
  /// workspace only when the user confirms the complete invoice.
  ({StockBook stock, InvoiceBook invoices, WarehouseInvoice invoice})
  prepareTransfer({
    required StockBook stock,
    required Branch from,
    required Map<String, int> quantities,
    String? number,
    DateTime? invoiceDate,
    Map<String, int> unitPrices = const {},
    String note = '',
    DateTime? now,
  }) {
    if (hasRemote) {
      throw StateError('Return to demo before transferring stock.');
    }
    if (quantities.isEmpty) throw ArgumentError('No items selected.');
    final invoiceNumber = number == null || number.trim().isEmpty
        ? nextTransferNumber(stock)
        : number.trim();
    if (_hasTransferNumber(invoiceNumber)) {
      throw ArgumentError(duplicateTransfer);
    }
    if (unitPrices.entries.any(
      (entry) =>
          !quantities.containsKey(entry.key) ||
          entry.value < 0 ||
          entry.value > StockBook.maxPrice,
    )) {
      throw ArgumentError('Invalid transfer unit price or source item.');
    }
    final draft = StockBook.fromJson(stock.toJson());
    final to = from == Branch.oyudent ? Branch.centech : Branch.oyudent;
    final timestamp = now ?? DateTime.now();
    final before = {for (final m in draft.movements) m.id};
    final lines = <InvoiceLine>[];
    final ids = <String>[];
    final sources = <String, Item>{};
    for (final entry in quantities.entries) {
      final source = draft.item(entry.key);
      if (source.branch != from ||
          entry.value < 1 ||
          entry.value > source.qty) {
        throw ArgumentError('Insufficient stock or wrong branch.');
      }
      sources[entry.key] = source;
      draft.apply(
        itemId: source.id,
        type: ActionType.transfer,
        quantity: entry.value,
        note: note.trim(),
        now: timestamp,
      );
    }
    final added = {
      for (final m in draft.movements)
        if (!before.contains(m.id)) m.id: m,
    };
    final outbound = {
      for (final m in added.values)
        if (m.branch == from && m.id.endsWith('-OUT')) m.itemId: m,
    };
    if (added.length != quantities.length * 2 ||
        outbound.length != quantities.length) {
      throw StateError('Transfer movement IDs conflict.');
    }
    for (final source in sources.values) {
      final out = outbound[source.id]!;
      final stem = out.id.substring(0, out.id.length - 4);
      final incoming = added['$stem-IN'];
      if (incoming == null ||
          incoming.branch != to ||
          incoming.delta != -out.delta) {
        throw StateError('Incomplete transfer.');
      }
      ids.addAll([out.id, incoming.id]);
      lines.add(
        InvoiceLine._movement(
          draft,
          incoming,
          unitPrice: unitPrices[source.id] ?? source.price,
          sourceShelf: source.shelf,
        ),
      );
    }
    final stem = ids.first.substring(0, ids.first.length - 4);
    final invoice = WarehouseInvoice(
      id: 'transfer-$stem',
      number: invoiceNumber,
      supplier: _branchName(from),
      from: from,
      to: to,
      lines: lines,
      movementIds: ids,
      // Backdating the invoice must never backdate the stock movements.
      time: invoiceDate == null
          ? timestamp
          : timestamp.copyWith(
              year: invoiceDate.year,
              month: invoiceDate.month,
              day: invoiceDate.day,
            ),
      status: 'Transferred',
      note: note.trim(),
    );
    final invoices = InvoiceBook.fromJson(toJson());
    invoices._local.add(invoice);
    return (stock: draft, invoices: invoices, invoice: invoice);
  }

  /// Idempotently pair both legs of transfers and capture unlinked receipts.
  void sync(StockBook stock) {
    final linked = _linked;
    final byId = {for (final m in stock.movements) m.id: m};
    for (final m in stock.movements.reversed) {
      if (linked.contains(m.id) || m.delta <= 0) continue;
      if (m.type == ActionType.receive) {
        final item = stock.item(m.itemId);
        _local.add(
          WarehouseInvoice(
            id: 'receipt-${m.id}',
            number: m.id,
            supplier: item.product.manufacturer,
            note: m.note,
            time: m.time,
            to: m.branch,
            lines: [InvoiceLine._movement(stock, m)],
            movementIds: [m.id],
          ),
        );
      } else if (m.type == ActionType.transfer && m.id.endsWith('-IN')) {
        final number = m.id.substring(0, m.id.length - 3);
        final out = byId['$number-OUT'];
        if (out == null ||
            out.type != ActionType.transfer ||
            linked.contains(out.id) ||
            out.delta != -m.delta ||
            out.branch == m.branch ||
            stock.item(out.itemId).spec != stock.item(m.itemId).spec) {
          continue;
        }
        _local.add(
          WarehouseInvoice(
            id: 'transfer-$number',
            number: _hasTransferNumber(number)
                ? nextTransferNumber(stock)
                : number,
            supplier: _branchName(out.branch),
            status: 'Transferred',
            note: m.note,
            time: m.time,
            from: out.branch,
            to: m.branch,
            lines: [
              InvoiceLine._movement(
                stock,
                m,
                sourceShelf: stock.item(out.itemId).shelf,
              ),
            ],
            movementIds: [out.id, m.id],
          ),
        );
      }
    }
  }

  int _request = 0;
  final _opening = <WarehouseInvoice, Future<WarehouseInvoice>>{};
  final _openCatalogs = <(int, String, StockBook), _InvoiceCatalog>{};

  /// Resolve one verified header using the same branch and receipt query as
  /// Warehouse 1.7.3. Never replace cached lines with a filtered/partial reply.
  Future<WarehouseInvoice> loadReceiptDetails(
    WarehouseInvoice invoice, {
    required WarehouseApi api,
    required String branchId,
    StockBook? catalog,
  }) {
    if (!invoice.remote || !invoice.showIncoming) return Future.value(invoice);
    if (branchId.isEmpty ||
        invoice.branchId != branchId ||
        invoice.remoteId.isEmpty ||
        _online?.contains(invoice) != true) {
      return Future.error(const FormatException('Refresh this receipt.'));
    }
    return _opening.putIfAbsent(invoice, () {
      // Only concurrent reads for this branch and refresh share indexes.
      // The next independent open always sees a fresh catalog.
      final lookup = catalog == null
          ? null
          : _openCatalogs.putIfAbsent((
              _request,
              branchId,
              catalog,
            ), () => _InvoiceCatalog(catalog));
      return _resolveReceipt(invoice, api, lookup).whenComplete(() {
        _opening.remove(invoice);
        if (_opening.isEmpty) _openCatalogs.clear();
      });
    });
  }

  Future<WarehouseInvoice> _resolveReceipt(
    WarehouseInvoice invoice,
    WarehouseApi api,
    _InvoiceCatalog? catalog,
  ) async {
    final request = _request;
    final rows = await api.stockDetails(
      invoice.branchId,
      invoiceId: invoice.remoteId,
      requireComplete: true,
    );
    final index = _online?.indexOf(invoice) ?? -1;
    if (request != _request || index < 0 || rows.isEmpty) {
      throw const FormatException('Receipt details unavailable.');
    }
    final expanded = _receiptRows(rows, strict: true);
    final resolved = _invoice(
      {},
      invoice.remoteId,
      expanded,
      invoice.to,
      invoice.from,
      false,
      branchId: invoice.branchId,
      previous: invoice,
      catalog: catalog,
    );
    final stockIds = <String>{};
    for (final line in resolved.lines) {
      if (line.stockId.isNotEmpty && !stockIds.add(line.stockId)) {
        throw const FormatException('Duplicate receipt stock.');
      }
    }
    // A failed or capped detail download cannot shrink a known receipt.
    if (resolved.lines.isEmpty ||
        resolved.lines.length < (invoice._minimumLines ?? 0) ||
        resolved.lines.length < invoice.lines.length ||
        invoice.lines.any(
          (l) => l.stockId.isNotEmpty && !stockIds.contains(l.stockId),
        )) {
      throw const FormatException('Incomplete receipt details.');
    }
    _online![index] = resolved;
    if (resolved.time != invoice.time) _online!.sort(_newestFirst);
    partial = _listPartial || _online!.any((doc) => doc.partial);
    return resolved;
  }

  void showRemoteFrom(InvoiceBook remote) {
    _request++;
    _online = remote._online;
    _listPartial = remote._listPartial;
    _incompleteReceipts = remote._incompleteReceipts;
    _receiptHttpErrors = remote._receiptHttpErrors;
    partial = remote.partial;
  }

  void clearRemote() {
    _request++;
    _online = null;
    _listPartial = false;
    _incompleteReceipts = const {};
    _receiptHttpErrors = const {};
    partial = false;
  }

  /// Explicit, read-only refresh. No stock is posted or adjusted by this code.
  Future<int> refresh({
    required String baseUrl,
    required String token,
    Map<Branch, String>? branchIds,
    List<ConnectedBranch>? verifiedDirectory,
    bool receiptsOnly = false,
    Set<String>? receiptIds,
    Map<Branch, StockBook> catalogs = const {},
    List<WarehouseInvoice> previousReceipts = const [],
    http.Client? client,
  }) async {
    final request = ++_request;
    final transport = client ?? http.Client();
    try {
      final source = _InvoiceApi(baseUrl, token, transport);
      final result = await source.load(
        branchIds: branchIds,
        verifiedDirectory: verifiedDirectory,
        receiptsOnly: receiptsOnly || receiptIds != null,
        receiptIds: receiptIds == null ? null : Set.unmodifiable(receiptIds),
        catalogs: catalogs,
      );
      if (request != _request) return 0;
      _incompleteReceipts = source.incompleteReceipts;
      _receiptHttpErrors = source.receiptHttpErrors;
      // Only the signed-in workspace supplies previous rows, after clearing
      // them on site or session changes. Never revive a cancelled receipt or
      // carry old results across a denied request or a successful empty list.
      if (receiptIds == null &&
          _incompleteReceipts.isNotEmpty &&
          previousReceipts.isNotEmpty) {
        final present = {for (final doc in result) doc.id};
        for (final doc in previousReceipts) {
          final site = doc.branchId;
          if (doc.remote &&
              doc.showIncoming &&
              branchIds?[doc.to] == site &&
              receiptsIncomplete(site) &&
              receiptHttpError(site) != 403 &&
              !source.inactiveReceipts.contains((site, doc.remoteId)) &&
              present.add(doc.id)) {
            result.add(doc);
          }
        }
      }
      // The online snapshot is immutable until a detail open changes a date.
      // Avoid sorting the entire history on every view rebuild and keystroke.
      _online = result..sort(_newestFirst);
      _listPartial = source.partial;
      partial = _listPartial || result.any((doc) => doc.partial);
      return result.length;
    } finally {
      if (client == null) transport.close();
    }
  }
}
