part of 'invoices.dart';

// Read-only adapter for the admin API used by Oyudent-Warehouse. Branch IDs
// belong to the authenticated account; they must never be inferred from order.
class _InvoiceApi {
  _InvoiceApi(String baseUrl, String token, this.client)
    : root = Uri.parse(baseUrl.trim().replaceFirst(RegExp(r'/+$'), '')),
      bearer = token.trim().replaceFirst(
        RegExp(r'^Bearer\s+', caseSensitive: false),
        '',
      ) {
    if (root.host.isEmpty ||
        root.userInfo.isNotEmpty ||
        root.hasQuery ||
        root.hasFragment ||
        !(root.scheme == 'https' ||
            (root.scheme == 'http' &&
                const ['localhost', '127.0.0.1', '::1'].contains(root.host)))) {
      throw ArgumentError('Enter an HTTPS API base URL.');
    }
    if (bearer.isEmpty || bearer.contains(RegExp(r'[\r\n]'))) {
      throw ArgumentError('Enter a bearer token.');
    }
  }

  final Uri root;
  final String bearer;
  final http.Client client;
  final _branches = <String, Branch>{};
  late final List<ConnectedBranch> _choices;
  final _multiple = <Branch>{};
  bool partial = false;

  Future<_Row> _get(String path, Map<String, String> query) async {
    final uri = Uri.parse('$root$path')
        .replace(queryParameters: query.isEmpty ? null : query);
    final request = http.Request('GET', uri)
      ..followRedirects = false
      ..headers.addAll({
        'Accept': 'application/json',
        'Authorization': 'Bearer $bearer',
      });
    final response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 25));
    if (response.statusCode == 401) throw InvoiceSignInExpired();
    if (response.statusCode != 200) {
      throw FormatException(
        'Invoice API returned HTTP ${response.statusCode}.',
      );
    }
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    if (body is List) return {'data': body};
    if (body is! _Row ||
        (body['status'] != null && body['status'] != 'success')) {
      throw const FormatException('Unexpected invoice API response.');
    }
    return body;
  }

  Future<List<_Row>> _list(
    String path, {
    String? branch,
    bool ordered = false,
  }) async {
    final query = {
      'branch_id': ?branch,
      if (ordered) 'sort': '-created_at,-id',
    };
    final result = <_Row>[];
    String? previous;
    var unpaged = path != '/branch/ref';
    for (int page = 1; page <= 200;) {
      final response = await _get(path, {
        ...query,
        if (unpaged)
          'no_paginate': '1'
        else if (path != '/branch/ref' || page > 1)
          'page': '$page',
      });
      final data = _map(response['data']);
      final source = <_Row>[response, data];
      final meta = [
        for (final r in source) ...[
          r,
          _map(r['meta']),
          _map(r['pagination']),
          _map(r['paginate']),
          _map(_map(r['meta'])['pagination']),
        ],
      ];
      final raw = [
        for (final d in source)
          for (final k in [
            'data',
            'items',
            'rows',
            'list',
            'records',
            'results',
          ])
            d[k],
      ].whereType<List>().firstOrNull;
      if (raw == null) {
        throw const FormatException('Missing invoice result list.');
      }
      if (response['partial'] == true) partial = true;
      final owner = _read(meta, 'branch_id branchId branchID');
      if (branch != null && owner.isNotEmpty && owner != branch) {
        throw const FormatException('Unexpected branch in invoice response.');
      }
      final rows = raw.whereType<_Row>().toList();
      final last = int.tryParse(
        _read(
          meta,
          'last_page lastPage total_pages totalPages page_count pageCount',
        ),
      );
      final total =
          int.tryParse(
            _read(
              meta,
              'total_rows total_count totalCount total_items total_records',
            ),
          ) ??
          int.tryParse(
            _read([
              for (final section in source) ...[
                _map(section['pagination']),
                _map(section['paginate']),
                _map(_map(section['meta'])['pagination']),
              ],
              for (final section in meta)
                if (section.containsKey('per_page') ||
                    section.containsKey('page_size'))
                  section,
            ], 'total'),
          );
      final more =
          (last != null && page < last) ||
          (total != null && result.length + rows.length < total) ||
          meta.any(
            (m) =>
                m['has_more'] == true ||
                m['hasMore'] == true ||
                _read([m], 'next_page_url nextPageUrl').isNotEmpty,
          );
      if (more && unpaged) {
        unpaged = false;
        continue;
      }
      if (more || page > 1) {
        final fingerprint = jsonEncode(rows);
        if (previous == fingerprint || rows.isEmpty) break;
        previous = fingerprint;
      }
      for (final row in rows) {
        result.add(owner.isEmpty ? row : {'branch_id': owner, ...row});
      }
      if (!more) return result;
      page++;
    }
    partial = true;
    return result;
  }

  Future<List<_Row>> _optional(
    String path, {
    String? branch,
    bool ordered = false,
  }) async {
    try {
      return await _list(path, branch: branch, ordered: ordered);
    } on InvoiceSignInExpired {
      rethrow;
    } on Exception {
      partial = true;
      return [];
    }
  }

  static const _source =
      'source_branch_id sender_branch_id sending_branch_id from_branch_id sourceBranchId fromBranchId';
  static const _target =
      'destination_branch_id target_branch_id receiver_branch_id to_branch_id receiving_branch_id destinationBranchId toBranchId receivingBranchId';
  static const _owner = 'branch_id branchId branchID';
  Branch? _scope(_Row r, {required bool outgoing, bool other = false}) {
    final sender = outgoing != other;
    final sources = [
      r,
      if (outgoing) _map(r['order']),
      if (!outgoing && !other) _map(r['in_invoice']),
    ];
    final keys = [if (!other) _owner, sender ? _source : _target].join(' ');
    final names = [
      if (!other) 'branch_name branchName',
      sender ? 'source_branch_name sender_branch_name from_branch_name' : 'destination_branch_name receiver_branch_name to_branch_name receiving_branch_name',
    ].join(' ');
    final nested = [
      if (!other) 'branch',
      if (sender) ...[
        'source_branch',
        'from_branch',
      ] else ...[
        'destination_branch',
        'receiving_branch',
        'to_branch',
      ],
    ];
    final ids = <String>{}, labels = <String>{};
    for (final source in sources) {
      for (final key in keys.split(' ')) {
        final id = _text(source[key]);
        if (id.isNotEmpty) ids.add(id);
      }
      for (final key in names.split(' ')) {
        final name = _text(source[key]);
        if (name.isNotEmpty) labels.add(name);
      }
      for (final key in nested) {
        final obj = _map(source[key]);
        final id = directoryId(obj);
        if (id.isNotEmpty) ids.add(id);
        final label = _text(obj['name'] ?? source[key]);
        if (label.isNotEmpty) labels.add(label);
      }
    }
    if (ids.length > 1) return null;
    final id = ids.singleOrNull;
    if (id != null && !_branches.containsKey(id)) return null;
    final matches = <Branch>{if (id != null) _branches[id]!};
    for (final label in labels) {
      final exact = _choices
          .where((option) => option.matchesLabel(label))
          .toList();
      if (exact.isNotEmpty) {
        if (id != null && exact.any((option) => option.id == id)) continue;
        final owner = exact.singleOrNull;
        if (owner == null || _branches[owner.id] != owner.branch) return null;
        matches.add(owner.branch);
        continue;
      }
      final site = directorySite(label);
      if (site != null) {
        if (id == null && _multiple.contains(site)) return null;
        matches.add(site);
      }
    }
    return matches.singleOrNull;
  }

  bool _lineAt(_Row row, Branch branch, String id, bool outgoing) {
    final linked = outgoing
        ? _read([row], 'order_id orderId out_invoice_id outInvoiceId')
        : _receiptId(row);
    if (linked.isNotEmpty && linked != id) return false;
    final owner = _read([row], '$_owner branch_name branchName');
    if (owner.isEmpty && row['branch'] == null) return true;
    return _scope(row, outgoing: outgoing) == branch;
  }

  Future<List<WarehouseInvoice>> load({Map<Branch, String>? branchIds}) async {
    final selected = branchIds == null
        ? null
        : Map<Branch, String>.of(branchIds);
    _choices = connectedBranches(await _list('/branch/ref'));
    for (final company in Branch.values) {
      final options = _choices.where((b) => b.branch == company).toList();
      if (options.length > 1) _multiple.add(company);
      if (selected != null) {
        final id = selected[company];
        if (id == null) continue;
        if (!options.any((b) => b.id == id)) {
          throw const FormatException(
            'The selected warehouse branch is no longer available.',
          );
        }
        _branches[id] = company;
      } else if (options.length == 1) {
        _branches[options.single.id] = company;
      }
    }
    if (_branches.isEmpty) {
      throw const FormatException('Select an authorized warehouse branch.');
    }
    partial |= _branches.length < 2;
    final receipts = <(Branch, String), WarehouseInvoice>{};
    final orders = <(Branch, String), _Row>{};
    final blocked = <(Branch, String)>{};
    final linked = <(Branch, String), List<WarehouseInvoice>>{};
    final reportLines = <(Branch, String), List<_Row>>{};
    int loaded = 0;
    for (final entry in _branches.entries) {
      final branch = entry.value;
      final id = entry.key;
      for (final outgoing in [false, true]) {
        final List<_Row> docs;
        try {
          docs = await _list(
            outgoing ? '/order/list' : '/in-invoice/list',
            branch: id,
            ordered: true,
          );
          loaded++;
        } on InvoiceSignInExpired {
          rethrow;
        } on Exception {
          partial = true;
          continue;
        }
        final details = <String, List<_Row>>{};
        if (!outgoing && docs.isNotEmpty) {
          for (final row in await _optional(
            '/in-invoice/stock-detail/list',
            branch: id,
          )) {
            final receipt = _receiptId(row);
            if (receipt.isEmpty || !_lineAt(row, branch, receipt, false)) {
              continue;
            }
            (details[receipt] ??= []).add(row);
          }
        }
        for (final doc in docs) {
          final owner = _scope(doc, outgoing: outgoing);
          if (owner != branch) {
            if (owner == null) partial = true;
            continue;
          }
          final key = _read(
            [doc],
            outgoing
                ? 'id order_id orderId out_invoice_id outInvoiceId'
                : 'id in_invoice_id inInvoiceId invoice_id',
          );
          if (key.isEmpty) {
            partial = true;
            continue;
          }
          if (_inactive(doc)) {
            if (outgoing) blocked.add((branch, key));
            continue;
          }
          if (outgoing) {
            orders[(branch, key)] = doc;
            continue;
          }
          final sender = _scope(doc, outgoing: false, other: true);
          final originId = _read(
            [doc],
            'source_order_id out_order_id sourceOrderId outOrderId order_id orderId out_invoice_id outInvoiceId',
          );
          final rows =
              details[key] ??
              _embedded(doc)
                  .where((r) => _lineAt(r, branch, key, false))
                  .toList();
          final receipt = _invoice(
            doc,
            key,
            rows,
            branch,
            sender == branch ? null : sender,
            false,
          );
          receipts[(branch, key)] = receipt;
          if (originId.isNotEmpty && sender != null && sender != branch) {
            (linked[(sender, originId)] ??= []).add(receipt);
          }
        }
      }
    }
    if (loaded == 0) {
      throw const FormatException('No invoice list could be loaded.');
    }

    if (_branches.length == 2) {
      final report = await _optional('/order/internal-transfer/list');
      for (final r in report) {
        final from = _scope(r, outgoing: true);
        final to = _scope(r, outgoing: true, other: true);
        final direct = _read([
          r,
        ], 'order_id orderId out_invoice_id outInvoiceId');
        final id = direct.isEmpty ? _text(_map(r['order'])['id']) : direct;
        if (from == null || to == null || from == to || id.isEmpty) continue;
        final key = (from, id);
        if (_inactive(r)) {
          blocked.add(key);
          continue;
        }
        final existing = orders[key];
        orders[key] = {...r, ...?existing, 'order_id': id};
        final rows = _embedded(r);
        final saved = reportLines[key] ??= [];
        for (final line in rows.isEmpty ? [r] : rows) {
          final lineId = _read([
            line,
          ], 'order_item_id orderItemId source_order_item_id line_id');
          if (lineId.isNotEmpty &&
              saved.any(
                (old) =>
                    _read(
                      [old],
                      'order_item_id orderItemId source_order_item_id line_id',
                    ) ==
                    lineId,
              )) {
            continue;
          }
          saved.add(line);
        }
      }
    }

    final transfers = <WarehouseInvoice>[];
    for (final entry in orders.entries) {
      final key = entry.key;
      if (blocked.contains(key)) continue;
      final (from, id) = key;
      var doc = entry.value;
      final buyer = _read([doc], 'company_name companyName');
      final company = _site(
        buyer.isEmpty ? _read([_map(doc['company'])], 'name') : buyer,
        strict: true,
      );
      final explicit = _scope(doc, outgoing: true, other: true);
      final matches = linked[key] ?? [];
      final destinations = <Branch>{
        ?explicit,
        ?company,
        for (final rec in matches) rec.to,
      };
      final target = destinations.singleOrNull;
      // Billing company names cannot identify a destination among multiple
      // branches of that company. Require a selected ID or a linked receipt.
      if (explicit == null && matches.isEmpty && _multiple.contains(target)) {
        continue;
      }
      if (target == null ||
          target == from ||
          !_branches.containsValue(target)) {
        continue;
      }
      if (_read([doc], _target).isNotEmpty && explicit == null) continue;
      if (_scope(doc, outgoing: true) != from) continue;
      if (buyer.isNotEmpty && company == null && explicit == null) continue;
      List<_Row> lines = _embedded(doc);
      if (lines.isEmpty && id != '.' && id != '..') {
        try {
          final ownerId = _branches.entries
              .singleWhere((e) => e.value == from)
              .key;
          final reply = await _get('/order/detail/${Uri.encodeComponent(id)}', {
            'branch_id': ownerId,
          });
          final detail = _map(reply['data']);
          final detailId = _read([detail], 'id order_id orderId');
          final merged = {...doc, ...detail};
          if (detailId.isNotEmpty && detailId != id ||
              _scope(merged, outgoing: true) != from ||
              _inactive(merged) ||
              _read([merged], _target).isNotEmpty &&
                  _scope(merged, outgoing: true, other: true) != target) {
            partial = true;
            continue;
          }
          doc = merged;
          lines = _embedded(doc);
        } on InvoiceSignInExpired {
          rethrow;
        } on Exception {
          partial = true;
        }
      }
      if (lines.isEmpty) lines = reportLines[key] ?? [];
      lines = lines.where((r) => _lineAt(r, from, id, true)).toList();
      final invoice = _invoice(
        doc,
        id,
        lines,
        target,
        from,
        true,
        fallback: [for (final receipt in matches) ...receipt.lines],
      );
      transfers.add(invoice);
    }
    return [...receipts.values, ...transfers];
  }
}

_Row _map(Object? v) => v is _Row ? v : const {};
String _text(Object? raw) {
  if (raw is! String && raw is! num) return '';
  final s = raw.toString().trim();
  return const [
        '-',
        '—',
        'null',
        '00000000-0000-0000-0000-000000000000',
      ].contains(s)
      ? ''
      : s;
}

String _read(List<_Row> maps, String keys) {
  for (final map in maps) {
    for (final field in keys.split(' ')) {
      final text = _text(map[field]);
      if (text.isNotEmpty) return text;
    }
  }
  return '';
}

Branch? _site(String name, {bool strict = false}) {
  final key = name
      .toLowerCase()
      .replaceAll(RegExp(r'''[\s.\-,'"'“”()]+'''), '')
      .replaceFirst(RegExp(r'(ххк|llc|ltd)$'), '');
  final words = strict
      ? [key]
      : name.toLowerCase().split(RegExp(r'[^a-zа-яёөү0-9]+'));
  final o = words.any(const {'oyudent', 'оюудент', 'оюдент'}.contains);
  final c = words.any(
    const {
      'centech',
      'сэнтех',
      'сентех',
      'сентеч',
      'сэнтеч',
      'центех',
      'сентек',
      'сэнтек',
      'центеч',
    }.contains,
  );
  return o == c ? null : (o ? Branch.oyudent : Branch.centech);
}

String _receiptId(_Row r) {
  final id = _read([r], 'in_invoice_id inInvoiceId invoice_id invoiceId');
  return id.isNotEmpty
      ? id
      : _read([_map(r['in_invoice']), _map(r['invoice'])], 'id');
}

List<_Row> _embedded(_Row doc) {
  final list =
      doc['items'] ??
      doc['lines'] ??
      doc['products'] ??
      _map(doc['order'])['items'];
  return list is List ? list.whereType<_Row>().toList() : [];
}

String _state(_Row doc) => _read(
  [doc],
  'status_code statusCode order_status_code status',
).toUpperCase().replaceFirst(RegExp(r'^ORDER_STATUS_'), '');
bool _inactive(_Row doc) => const {
  'DRAFT',
  'CANCELLED',
  'CANCELED',
  'REJECTED',
  'VOID',
  'RETURNED',
  'FAILED_DELIVERY',
}.contains(_state(doc));

int? _money(String value) {
  return mntValue(value)?.round();
}

bool _mntCurrency(_Row record) {
  final code = _read([
    record,
    _map(record['currency']),
  ], 'currency_code currencyCode currency').toUpperCase();
  final nested = _read([
    _map(record['currency']),
  ], 'code iso_code').toUpperCase();
  return const {
    '',
    'MNT',
    '496',
    '₮',
    'ТӨГРӨГ',
  }.contains(code.isEmpty ? nested : code);
}

WarehouseInvoice _invoice(
  _Row doc,
  String id,
  List<_Row> rows,
  Branch to,
  Branch? from,
  bool outgoing, {
  List<InvoiceLine> fallback = const [],
}) {
  final printed = outgoing
      ? 'out_invoice_number outInvoiceNumber order_invoice_number out_invoice_no'
      : 'in_invoice_number inInvoiceNumber in_invoice_no in_invoice_num';
  final number = _read(
    [
      doc,
      _map(doc[outgoing ? 'order' : 'in_invoice']),
      _map(doc['invoice']),
      if (!outgoing) ...rows,
    ],
    '$printed invoice_number invoiceNumber invoice_no invoiceNo invoice_num number no',
  );
  final date = DateTime.tryParse(
    _read([doc, ...rows], 'invoice_date in_invoice_date created_at'),
  );
  final localCurrency = _mntCurrency(doc);
  final lines = rows
      .map((r) => _parseLine(r, outgoing, localCurrency))
      .whereType<InvoiceLine>()
      .toList();
  final fallbackUsed = lines.isEmpty && fallback.isNotEmpty;
  if (fallbackUsed) lines.addAll(fallback);
  final status = _state(doc);
  final total = outgoing && localCurrency
      ? _money(
          _read(
            [doc],
            'total_gross_amount gross_amount_after total_gross total_amount totalGrossAmount',
          ),
        )
      : null;
  return WarehouseInvoice(
    id: 'api-${outgoing ? 'order' : 'receipt'}-${(outgoing ? from! : to).name}-$id',
    number: number,
    supplier: outgoing
        ? _branchName(from!)
        : _read([
            doc,
            ...rows,
          ], 'manufacturer_name brand_name supplier_name company_name'),
    status: status.isEmpty ? (outgoing ? 'Transfer' : 'Received') : status,
    note: _text(doc['note']),
    time: date?.toLocal() ?? DateTime(1970),
    missingDate: date == null,
    from: from,
    to: to,
    lines: lines,
    remote: true,
    total: total,
    partial:
        number.isEmpty ||
        date == null ||
        lines.isEmpty ||
        fallbackUsed ||
        lines.length != rows.length ||
        lines.any((l) => l.partial),
    showIncoming: !outgoing,
    showTransfer: outgoing,
  );
}

InvoiceLine? _parseLine(_Row r, bool outgoing, bool headerMnt) {
  final inMnt = headerMnt && _mntCurrency(r);
  final v = _map(r['variant'] ?? r['product_variant'] ?? r['productVariant']);
  final p = _map(r['product'] ?? v['product']);
  final sources = [r, v, p];
  String field(String keys) => _read(sources, keys);
  String attr(String key) {
    final s = field('${key}_name ${key}Name $key');
    return s.isEmpty
        ? _read([for (final obj in sources) _map(obj[key])], 'name')
        : s;
  }

  final q = num.tryParse(
    _read(
      [r],
      outgoing ? 'quantity qty order_quantity orderQuantity' : 'first_quantity firstQuantity received_quantity receivedQuantity quantity qty',
    ),
  );
  if (q == null || !q.isFinite || q < 0 || q != q.truncate()) return null;
  final quantity = q.toInt();
  final gross = outgoing && inMnt
      ? _money(
          _read([
            r,
          ], 'gross_line_after gross_line_total grossLineAfter grossLineTotal'),
        )
      : null;
  final price = !inMnt
      ? null
      : _money(_read([r], outgoing ? 'gross_unit_price' : 'unit_cost')) ??
            (gross != null && quantity != 0
                ? (gross / quantity).round()
                : null);
  final name = field(
    'product_display_name product_name productName product_mn_name',
  );
  final variant = field('variant_name variantName');
  final attrs = [
    attr('size'),
    attr('color'),
  ].where((s) => s.isNotEmpty).join(' · ');
  final note = _text(r['note']);
  final lot = RegExp(r'\[Падааны лот: ([^\r\n\]]+)\]').firstMatch(note)?[1];
  final expiry =
      RegExp(r'\[Падааны дуусах огноо: (\d{4}-\d{2}-\d{2})\]')
          .firstMatch(note)?[1] ??
      _read([
        r,
      ], 'expiration_date expirationDate expiry_date expiryDate expiry');
  return InvoiceLine(
    itemId: '',
    name: name.isNotEmpty ? name : _read([p, r], 'display_name name mn_name'),
    brand: field('manufacturer_name brand_name supplier_name'),
    variant: variant.isNotEmpty
        ? variant
        : (_text(v['name']).isNotEmpty ? _text(v['name']) : attrs),
    ref: field(
      'ref_number refNumber reference ref sku variant_sku product_code variant_code',
    ),
    lot:
        lot ??
        field('batch_number lot_number lot_no batchNumber lotNumber lotNo'),
    shelf: field('shelf_label'),
    unit: attr('unit'),
    barcode: field('barcode barCode'),
    expiry: DateTime.tryParse(expiry.split('T').first),
    quantity: quantity,
    price: price ?? 0,
    priceUnavailable: price == null,
    total: gross,
    partial:
        price == null ||
        (!outgoing &&
            _read(
              [r],
              'first_quantity firstQuantity received_quantity receivedQuantity',
            ).isEmpty),
  );
}
