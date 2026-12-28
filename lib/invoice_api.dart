part of 'invoices.dart';

class _InvoiceHttpError implements Exception {
  const _InvoiceHttpError(this.status);
  final int status;
}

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
  final incompleteReceipts = <String>{};
  final inactiveReceipts = <(String, String)>{};
  final receiptHttpErrors = <String, int>{};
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
      throw _InvoiceHttpError(response.statusCode);
    }
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    if (body is List) return {'data': body};
    if (body is! _Row ||
        body['success'] == false ||
        (body['error'] != null &&
            body['error'] != false &&
            body['error'] != '') ||
        (body['status'] != null && body['status'] != 'success')) {
      throw const FormatException('Unexpected invoice API response.');
    }
    return body;
  }

  Future<List<_Row>> _list(
    String path, {
    String? branch,
    Map<String, String> filters = const {},
    bool ordered = false,
  }) async {
    final query = {
      ...filters,
      'branch_id': ?branch,
      if (ordered) 'sort': '-created_at,-id',
    };
    final result = <_Row>[];
    final seen = <String>{};
    var zeroBased = false;
    var unpaged = path != '/branch/ref';
    var useDefaultFirstPage = path == '/branch/ref';
    int? total, last;
    // If the endpoint caps no_paginate, start again at its actual first page.
    // Never follow a server-supplied URL with the account token.
    for (int page = 1; page <= 10000;) {
      final requested = zeroBased ? page - 1 : page;
      final _Row response;
      try {
        response = await _get(path, {
          ...query,
          if (unpaged)
            'no_paginate': '1'
          else if (!useDefaultFirstPage || page > 1)
            'page': '$requested',
        });
      } on _InvoiceHttpError catch (error) {
        // A large unpaged response may exceed the gateway's size or time
        // limit. Ask for the service's default first page just once.
        if (!unpaged || !const {413, 504}.contains(error.status)) rethrow;
        unpaged = false;
        useDefaultFirstPage = true;
        continue;
      }
      final payload = WarehouseListPage(response);
      final raw = payload.rows;
      if (raw == null || raw.any((row) => row is! _Row)) {
        throw const FormatException('Missing invoice result list.');
      }
      final owners = {
        for (final section in payload.sections) ...[
          for (final key in _owner.split(' ')) _text(section[key]),
          _text(_map(section['branch'])['id']),
        ],
      }..remove('');
      if (owners.length > 1 ||
          (branch != null && owners.isNotEmpty && !owners.contains(branch))) {
        throw const FormatException('Unexpected branch in invoice response.');
      }
      final owner = owners.singleOrNull;
      final rows = raw.cast<_Row>();
      final count = unpaged && payload.total == 0 && rows.isNotEmpty
          ? null
          : payload.total;
      final pages = payload.last == 0 ? null : payload.last;
      final truncated = payload.sections.any(incompleteReceipt);
      if (page == 1 && payload.number == 0) zeroBased = true;
      if (unpaged) {
        // Go retains its default total_pages even when all rows arrived.
        if (truncated ||
            payload.more ||
            (count != null && rows.length != count) ||
            (count == null && (pages ?? 1) > 1)) {
          total = count;
          if (count == null) last = pages;
          unpaged = false;
          continue;
        }
      } else {
        total ??= count;
        last ??= pages;
        if ((payload.number != null &&
                payload.number != (zeroBased ? page - 1 : page)) ||
            (count != null && count != total) ||
            (pages != null && pages != last)) {
          break;
        }
      }
      final size = result.length + rows.length;
      final more =
          !unpaged &&
          ((last != null && page < last) ||
              (total != null && size < total) ||
              payload.more);
      if ((more || page > 1) && (rows.isEmpty || !seen.add(jsonEncode(rows)))) {
        break;
      }
      for (final row in rows) {
        result.add(owner == null ? row : {'branch_id': owner, ...row});
      }
      if (truncated || (total != null && size > total)) break;
      if (!more) return result;
      if ((last != null && page >= last) || total == size) break;
      page++;
    }
    partial = true;
    if (path == '/in-invoice/list' && branch != null) {
      incompleteReceipts.add(branch);
    }
    return result;
  }

  Future<List<_Row>> _optional(
    String path, {
    String? branch,
    Map<String, String> filters = const {},
    bool ordered = false,
  }) async {
    try {
      return await _list(
        path,
        filters: filters,
        branch: branch,
        ordered: ordered,
      );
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
      if (!outgoing && !other)
        for (final key in [...receiptDocuments, 'warehouse']) _map(r[key]),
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
    if (!outgoing && receiptLinks(row).any((owner) => owner != id)) {
      return false;
    }
    final linked = outgoing
        ? _read([row], 'order_id orderId out_invoice_id outInvoiceId')
        : _receiptId(row);
    if (linked.isNotEmpty && linked != id) return false;
    final ownership = [
      row,
      if (!outgoing)
        for (final key in [...receiptDocuments, 'warehouse']) _map(row[key]),
    ];
    final owner = _read(ownership, '$_owner branch_name branchName $_target');
    if (owner.isEmpty && !ownership.any((r) => r['branch'] != null)) {
      return true;
    }
    return _scope(row, outgoing: outgoing) == branch;
  }

  Future<List<WarehouseInvoice>> load({
    Map<Branch, String>? branchIds,
    Map<Branch, StockBook> catalogs = const {},
  }) async {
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
    // An account can legitimately expose just one authorized branch.
    partial |= _multiple.any((company) => !_branches.containsValue(company));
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
        } on Exception catch (error) {
          partial = true;
          if (!outgoing) {
            incompleteReceipts.add(id);
            if (error is _InvoiceHttpError) {
              receiptHttpErrors[id] = error.status;
            }
          }
          continue;
        }
        final details = <String, List<_Row>>{};
        if (!outgoing && docs.isNotEmpty) {
          for (final row in _receiptRows(
            await _optional('/in-invoice/stock-detail/list', branch: id),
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
            if (owner == null) {
              partial = true;
              if (!outgoing) incompleteReceipts.add(id);
            }
            continue;
          }
          final directKey = _read(
            [doc],
            outgoing ? 'id order_id orderId out_invoice_id outInvoiceId' : 'id in_invoice_id inInvoiceId inInvoiceID invoice_id invoiceId invoiceID',
          );
          final key = outgoing || directKey.isNotEmpty
              ? directKey
              : _receiptId(doc);
          if (key.isEmpty ||
              (!outgoing && receiptLinks(doc).any((link) => link != key))) {
            partial = true;
            if (!outgoing) incompleteReceipts.add(id);
            continue;
          }
          if (_inactive(doc) || (!outgoing && _state(doc) == 'RETURNED')) {
            if (outgoing) blocked.add((branch, key));
            if (!outgoing) inactiveReceipts.add((id, key));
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
              _receiptRows(_embedded(doc))
                  .where((r) => _lineAt(r, branch, key, false))
                  .toList();
          final receipt = _invoice(
            doc,
            key,
            rows,
            branch,
            sender == branch ? null : sender,
            false,
            catalog: catalogs[branch],
            branchId: id,
          );
          if (receipts.containsKey((branch, key))) {
            partial = true;
            incompleteReceipts.add(id);
          }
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
      String name(Branch branch) =>
          _choices.singleWhere((b) => _branches[b.id] == branch).name;
      final report = await _optional(
        '/order/internal-transfer/list',
        filters: {
          'entity_a_name': name(Branch.centech),
          'entity_b_name': name(Branch.oyudent),
        },
      );
      final recovered = <(Branch, String)>{};
      for (final r in report) {
        final from = _scope(r, outgoing: true);
        final to =
            _scope(r, outgoing: true, other: true) ??
            (_read([r], _target).isEmpty
                ? _site(_read([r], 'company_name companyName'), strict: true)
                : null);
        final direct = _read([
          r,
        ], 'order_id orderId out_invoice_id outInvoiceId');
        final id = direct.isEmpty ? _text(_map(r['order'])['id']) : direct;
        if (from == null || id.isEmpty || id == '.' || id == '..') continue;
        // Older reports could fail mid-row on nonnumeric variant weights.
        // Resolve only via the original order, never by guessing the other branch.
        if (to == null &&
            r.containsKey('direction_label') &&
            _read([r], _target).isEmpty &&
            recovered.add((from, id))) {
          try {
            final owner = _branches.entries
                .singleWhere((e) => e.value == from)
                .key;
            final reply = await _get(
              '/order/detail/${Uri.encodeComponent(id)}',
              {'branch_id': owner},
            );
            final detail = _map(reply['data']);
            if (_text(detail['id']) == id &&
                _scope(detail, outgoing: true) == from &&
                _inactive(detail)) {
              blocked.add((from, id));
              continue;
            }
            if (_text(detail['id']) == id &&
                _scope(detail, outgoing: true) == from &&
                !_inactive(detail) &&
                _site(_text(detail['company_name']), strict: true) != null) {
              orders[(from, id)] = detail;
            } else {
              partial = true;
            }
          } on InvoiceSignInExpired {
            rethrow;
          } on Exception {
            partial = true;
          }
        }
        if (to == null || from == to) continue;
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
          if (_inactive(merged)) continue;
          if (detailId.isNotEmpty && detailId != id ||
              _scope(merged, outgoing: true) != from ||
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
        branchId: _branches.entries.singleWhere((e) => e.value == from).key,
        catalog: catalogs[from],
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
  return receiptLinks(r).singleOrNull ?? '';
}

List<_Row> _embedded(_Row doc) {
  for (final source in [
    doc,
    for (final key in [...receiptDocuments, 'order']) _map(doc[key]),
  ]) {
    for (final key in _groups) {
      final list = _unwrap(source[key]);
      if (list is List && list.isNotEmpty) {
        return list.whereType<_Row>().toList();
      }
    }
  }
  return [];
}

const _groups = [
  'lines',
  'items',
  'list',
  'stock_details',
  'stockDetails',
  'stocks',
  'products',
  'details',
  'invoice_items',
  'invoiceItems',
];

Object? _unwrap(Object? value) {
  while (value is Map) {
    value = value['data'] ?? value['rows'] ?? value['items'] ?? value['list'];
  }
  return value;
}

/// Legacy replies use flat stock rows. The grouped form repeats the common
/// product, variant and prices once, followed by one line per warehouse lot.
List<_Row> _receiptRows(List<_Row> rows, {bool strict = false}) {
  const invalid = FormatException('Ambiguous receipt rows.');
  final result = <_Row>[];
  void visit(_Row row, int depth) {
    if (depth > 5) throw invalid;
    for (final key in _groups) {
      final values = _unwrap(row[key]);
      if (values is! List || values.isEmpty) continue;
      final common = Map.of(row)
        ..removeWhere((name, _) => _groups.contains(name) || name == 'id');
      for (final value in values) {
        if (value is! _Row) {
          if (strict) throw invalid;
          continue;
        }
        if (strict) {
          for (final field in [
            'product_id productId',
            'variant_id product_variant_id productVariantId variantId',
            'stock_id stockId stockID',
            'warehouse_id warehouseId',
          ]) {
            final before = _read([common], field);
            final after = _read([value], field);
            if (before.isNotEmpty && after.isNotEmpty && before != after) {
              throw invalid;
            }
          }
        }
        visit({...common, ...value}, depth + 1);
      }
      return;
    }
    result.add(row);
  }

  for (final row in rows) {
    visit(row, 0);
  }
  if (strict) {
    final hasLink = result.any((r) => receiptLinks(r).isNotEmpty);
    for (final line in result) {
      if (receiptLinks(line).isEmpty &&
          (hasLink || _read([line], 'branch_id branchId branchID').isEmpty)) {
        throw invalid;
      }
    }
  }
  return result;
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
  String branchId = '',
  WarehouseInvoice? previous,
  StockBook? catalog,
}) {
  final printed = outgoing
      ? 'out_invoice_number outInvoiceNumber order_invoice_number out_invoice_no'
      : 'in_invoice_number inInvoiceNumber in_invoice_no inInvoiceNo in_invoice_num inInvoiceNum';
  final headers = [
    doc,
    if (outgoing) _map(doc['order']),
    for (final key in receiptDocuments) _map(doc[key]),
    if (!outgoing) ...rows,
    for (final row in rows)
      for (final key in receiptDocuments) _map(row[key]),
  ];
  final headingFields =
      '$printed invoice_number invoiceNumber invoice_no invoiceNo invoice_num invoiceNum';
  final headings = {
    for (final source in headers) _read([source], headingFields),
  }..remove('');
  if (previous != null && headings.length > 1) {
    throw const FormatException('Conflicting receipt numbers.');
  }
  final heading =
      headings.firstOrNull ??
      _read([
        doc,
        for (final source in [doc, ...rows])
          for (final key in receiptDocuments) _map(source[key]),
        if (outgoing) _map(doc['order']),
      ], 'number no');
  final number = heading.isNotEmpty ? heading : previous?.number ?? '';
  final internal =
      !outgoing &&
      from == null &&
      WarehouseInvoice.isNegativeStockNumber(number);
  final day = _read(
    headers,
    'invoice_date in_invoice_date invoiceDate inInvoiceDate',
  );
  final date = day.isNotEmpty && !(internal && day.startsWith('0001-'))
      ? _day(day)
      : previous != null && !previous.missingDate
      ? previous.time
      : DateTime.tryParse(_read([doc], 'created_at createdAt'))?.toLocal();
  final localCurrency = (previous?._mnt ?? true) && _mntCurrency(doc);
  final lines = <InvoiceLine>[];
  final products = <String, Product>{};
  final variants = <(String, String), Variant>{};
  if (catalog != null) {
    for (final product in catalog.products) {
      products[product.id] = product;
    }
    for (final spec in catalog.variants) {
      variants[(spec.product.id, spec.id)] = spec;
    }
  }
  var skipped = false;
  for (final r in rows) {
    final line = _parseLine(
      r,
      outgoing,
      localCurrency,
      internal: internal,
      detail: previous != null,
      products: products,
      variants: variants,
    );
    if (line == null) {
      if (previous != null) throw const FormatException('Invalid receipt row.');
      skipped = true;
    } else if (internal || outgoing || line.originalQuantity != 0) {
      lines.add(line);
    }
  }
  final fallbackUsed = lines.isEmpty && fallback.isNotEmpty;
  if (fallbackUsed) lines.addAll(fallback);
  final status = previous?.status ?? _state(doc);
  final total = outgoing && localCurrency
      ? _money(
          _read(
            [doc],
            'total_gross_amount gross_amount_after total_gross total_amount totalGrossAmount',
          ),
        )
      : null;
  final supplier = _read(
    headers,
    'manufacturer_name manufacturerName brand_name brandName supplier_name supplierName company_name companyName',
  );
  final brands = lines.map((l) => l.brand).where((s) => s.isNotEmpty).toSet();
  final sourceLinked =
      !outgoing &&
      ((previous?._sourceLinked ?? false) ||
          _read(
            headers,
            'source_order_id sourceOrderId out_order_id outOrderId order_id orderId out_invoice_id outInvoiceId source_branch_id sourceBranchId from_branch_id fromBranchId',
          ).isNotEmpty ||
          _text(_map(doc['order'])['id']).isNotEmpty);
  return WarehouseInvoice(
    id: 'api-${outgoing ? 'order' : 'receipt'}-${(outgoing ? from! : to).name}-$id',
    remoteId: id,
    branchId: branchId,
    detailsLoaded: previous != null,
    inferredDate: day.isEmpty && (previous?._inferredDate ?? true),
    sourceLinked: sourceLinked,
    mnt: localCurrency,
    number: number,
    supplier: outgoing
        ? _branchName(from!)
        : [
            supplier,
            previous?.supplier ?? '',
            ...brands,
          ].firstWhere((s) => s.isNotEmpty, orElse: () => ''),
    status: status.isEmpty ? (outgoing ? 'Transfer' : 'Received') : status,
    note: previous?.note ?? _text(doc['note']),
    time: date ?? DateTime(1970),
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
        skipped ||
        lines.any((l) => l.partial),
    showIncoming: !outgoing,
    showTransfer: outgoing,
  );
}

DateTime? _day(String raw) {
  final day = raw.split(RegExp('[T ]')).first;
  final parsed = DateTime.tryParse(day);
  if (parsed == null ||
      parsed.year <= 1 ||
      parsed.toIso8601String().split('T').first != day) {
    return null;
  }
  return parsed;
}

num? _amount(String text) {
  final n = mntValue(text);
  return n != null && n >= 0 ? n : null;
}

InvoiceLine? _parseLine(
  _Row r,
  bool outgoing,
  bool headerMnt, {
  required bool detail,
  required bool internal,
  required Map<String, Product> products,
  required Map<(String, String), Variant> variants,
}) {
  final stock = _map(r['stock']);
  final v = _map(
    r['variant'] ??
        r['product_variant'] ??
        r['productVariant'] ??
        stock['variant'] ??
        stock['product_variant'] ??
        stock['productVariant'],
  );
  final p = _map(r['product'] ?? v['product'] ?? stock['product']);
  final records = [r, stock];
  final sources = [...records, v, p];
  final inMnt = headerMnt && records.every(_mntCurrency);
  String field(String keys) => _read(sources, keys);
  String attr(String key) {
    final s = field('${key}_name ${key}Name $key');
    return s.isEmpty
        ? _read([
            for (final obj in sources) _map(obj[key]),
          ], 'name mn_name mnName label code')
        : s;
  }

  String identity(List<_Row> rows, String keys, Iterable<_Row> nested) {
    final ids = {
      for (final row in rows)
        for (final key in keys.split(' ')) _text(row[key]),
      for (final row in nested) _text(row['id']),
    }..remove('');
    if (ids.length > 1 && detail) {
      throw const FormatException('Conflicting line IDs.');
    }
    return ids.singleOrNull ?? '';
  }

  final productId = identity(
    [...records, v],
    'product_id productId productID',
    [p],
  );
  final variantId = identity(
    records,
    'product_variant_id productVariantId productVariantID variant_id variantId variantID',
    [v],
  );
  final warehouseId = identity(
    records,
    'warehouse_id warehouseId warehouseID',
    [for (final row in records) _map(row['warehouse'])],
  );
  var stockId = identity(records, 'stock_id stockId stockID', [stock]);
  if (detail &&
      stockId.isEmpty &&
      _read([r], 'location_id locationId movement_id movementId').isEmpty) {
    stockId = _text(r['id']);
  }

  final original = outgoing
      ? null
      : _amount(_read(records, 'first_quantity firstQuantity'));
  // A POS placeholder starts at zero. "quantity" is a signed balance,
  // never a supplier delivery even if the opening quantity is missing.
  final current = internal ? num.tryParse(_read(records, 'quantity')) : null;
  final q =
      original ??
      (internal
          ? 0
          : _amount(
              _read(
                records,
                outgoing
                    ? 'quantity qty order_quantity orderQuantity'
                    : 'received_quantity receivedQuantity quantity qty',
              ),
            ));
  if (q == null && !detail) return null;
  final quantity = q?.truncate() ?? 0;
  final gross = outgoing && inMnt
      ? _money(
          _read(
            records,
            'gross_line_after gross_line_total grossLineAfter grossLineTotal price',
          ),
        )
      : null;
  num? money(String keys) => inMnt ? _amount(_read(records, keys)) : null;
  final cost = money(
    outgoing
        ? 'gross_unit_price grossUnitPrice unit_price unitPrice'
        : 'unit_cost unitCost',
  );
  final netPrice = money('net_unit_price netUnitPrice');
  final grossPrice = money('gross_unit_price grossUnitPrice');
  bool malformedPrice(String keys) => records.any(
    (record) => keys
        .split(' ')
        .any(
          (key) =>
              record[key] != null &&
              record[key].toString().trim().isNotEmpty &&
              _amount(_text(record[key])) == null,
        ),
  );
  final price =
      cost?.round() ??
      (gross != null && quantity != 0 ? (gross / quantity).round() : null);
  final product = products[productId];
  final spec =
      variants[(productId, variantId)] ??
      variants[(productId, '$productId/$variantId')];
  String first(Iterable<String> values) =>
      values.firstWhere((s) => s.isNotEmpty, orElse: () => '');
  final name = first([
    field(
      'product_display_name productDisplayName product_name productName product_mn_name productMnName',
    ),
    _read([p, r], 'display_name displayName name mn_name mnName'),
    _text(r['product']),
    product?.name ?? '',
  ]);
  final variant = first([
    field('variant_name variantName variant_label variantLabel'),
    _read([v], 'name label display_name displayName'),
    _text(r['variant']),
    [
      attr('size'),
      attr('color'),
      attr('weight'),
    ].where((s) => s.isNotEmpty).join(' · '),
    spec?.label ?? '',
  ]);
  final note = _text(r['note']);
  final lot = RegExp(r'\[Падааны лот: ([^\r\n\]]+)\]').firstMatch(note)?[1];
  final expiry =
      (outgoing
          ? RegExp(r'\[Падааны дуусах огноо: (\d{4}-\d{2}-\d{2})\]')
                .firstMatch(note)
                ?.group(1)
          : null) ??
      _read(
        records,
        'expiration_date expirationDate expiry_date expiryDate expiry',
      );
  final date = _day(expiry);
  final flag =
      r['include_in_stock_report'] ??
      r['includeInStockReport'] ??
      stock['include_in_stock_report'] ??
      stock['includeInStockReport'];
  final include = switch (flag) {
    true || 'true' || 1 || '1' => true,
    false || 'false' || 0 || '0' => false,
    _ => null,
  };
  return InvoiceLine(
    itemId: '',
    stockId: stockId,
    productId: productId,
    variantId: variantId,
    warehouseId: warehouseId,
    originalQuantity: outgoing ? q : original,
    stockBalance: current?.isFinite == true ? current : null,
    unitCost: cost,
    netUnitPrice: netPrice,
    grossUnitPrice: grossPrice,
    includeInStockReport: include,
    name: name,
    brand: first([
      field(
        'manufacturer_name manufacturerName brand_name brandName supplier_name supplierName partner_name partnerName',
      ),
      attr('manufacturer'),
      attr('brand'),
      attr('supplier'),
      attr('partner'),
      product?.manufacturer ?? '',
    ]),
    variant: variant,
    ref: first([
      field(
        'ref_number refNumber reference ref sku variant_sku variantSku variant_code variantCode product_code productCode',
      ),
      _read([v], 'code'),
      spec?.ref ?? '',
      _text(p['code']),
      product?.code ?? '',
    ]),
    lot:
        (outgoing ? lot : null) ??
        _read(
          records,
          'batch_number lot_number lot_no batchNumber lotNumber lotNo lot',
        ),
    shelf: first([
      field(
        'shelf_label shelfLabel shelf_code shelfCode location_code locationCode shelf',
      ),
      _read([_map(r['location']), _map(r['shelf'])], 'code name label'),
    ]),
    unit: first([attr('unit'), spec?.unit ?? '']),
    barcode: first([field('barcode barCode bar_code'), spec?.barcode ?? '']),
    expiry: date,
    quantity: quantity,
    price: price ?? 0,
    priceUnavailable: price == null,
    total: gross ?? (cost == null || q == null ? null : (cost * q).round()),
    partial: internal
        ? current?.isFinite != true
        : price == null ||
              q == null ||
              (!outgoing &&
                  (original == null ||
                      malformedPrice(
                        'net_unit_price netUnitPrice gross_unit_price grossUnitPrice',
                      ) ||
                      (expiry.isNotEmpty &&
                          date == null &&
                          !expiry.startsWith('0001-') &&
                          !expiry.startsWith('0000-')) ||
                      (flag != null && include == null))),
  );
}
