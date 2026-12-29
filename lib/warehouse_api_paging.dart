part of 'warehouse_api.dart';

extension WarehouseLotLookup on WarehouseApi {
  /// Variant barcodes are unique across the shared catalogue. A branch's
  /// stock list can omit variants that have no balance or belong elsewhere.
  Future<bool> lotNumberInUse(String value, {String? exceptVariantId}) async {
    final code = _required(value);
    final rows = await _list(
      '/product/variant/list',
      query: {...WarehouseApi._all, 'barcode': code},
    );
    // Older servers ignore the filter and return the entire directory.
    final key = code.toLowerCase();
    for (final row in rows) {
      if (exceptVariantId != null &&
          _catalogId(row, const [
                'product_variant_id',
                'variant_id',
                'variantId',
                'productVariantId',
                'id',
              ]) ==
              exceptVariantId) {
        continue;
      }
      if (const [
        'barcode',
        'barCode',
        'bar_code',
      ].any((field) => _text(row[field]).toLowerCase() == key)) {
        return true;
      }
    }
    return false;
  }
}

/// Catalog references can be shared. Documents require a verified owner. A
/// legacy stock response is sometimes entirely unlabelled, but mixed ledgers
/// cannot assign their anonymous rows to the requested branch.
enum _Ownership { reference, document, stock, detail }

extension _Pagination on WarehouseApi {
  Future<List<WarehouseApiRow>> _list(
    String path, {
    String? branch,
    Map<String, String> query = const {},
    _Ownership ownership = _Ownership.reference,
    String? strictReceipt,
  }) async {
    // Some admin versions use shared catalogue views without a branch_id
    // column. Their paginator responds with HTTP 200 and items:null. Retry
    // shared directories only, keeping branch checks on every returned row.
    const shared = {
      '/product/list',
      '/product/variant/list',
      '/partner/list',
      '/ref-data/ref/list',
    };
    var uri = _uri(path, branch: branch, query: query);
    final params = {...uri.queryParameters};
    int? priorCount;
    var zeroBased = false;
    Future<List<WarehouseApiRow>?> collect({bool restart = false}) async {
      final all = <WarehouseApiRow>[];
      final seen = <String>{};
      int? total, last;
      var allScoped = true;
      for (var current = 1; current <= 10000; current++) {
        final requested = zeroBased ? current - 1 : current;
        final target = current == 1 && !restart
            ? uri
            : uri.replace(queryParameters: {...params, 'page': '$requested'});
        var data = await _request(
          http.Request('GET', target),
          seconds: path.startsWith('/warehouse/counts') ? 60 : 30,
        );
        if (current == 1 &&
            !restart &&
            branch != null &&
            shared.contains(path) &&
            data.containsKey('items') &&
            data['items'] == null &&
            data['total'] == 0 &&
            !data.containsKey('errors') &&
            _matches(data, branch)) {
          uri = _uri(path, query: query);
          params.remove('branch_id');
          data = await _request(http.Request('GET', uri));
        }
        final page = WarehouseListPage(
          data,
          branch: branch,
          api: this,
          strictReceipt: strictReceipt,
        );
        // A capped Go result starts at page 0. A one-based restart would
        // discard the first set of lots when opening a large receipt.
        if (!restart && current == 1 && page.number == 0) zeroBased = true;
        allScoped &= page.scoped;
        // The shared Go paginator can encode an empty search as a nil slice.
        if (path == '/product/variant/list' &&
            branch == null &&
            params.containsKey('barcode') &&
            current == 1 &&
            !restart &&
            data.containsKey('items') &&
            data['items'] == null &&
            data['total'] == 0 &&
            !data.containsKey('errors') &&
            !page.more) {
          return [];
        }
        final rows = _rows(page.rows);
        // Some unpaginated responses send a zeroed pager with real rows.
        final unpaged =
            !restart &&
            current == 1 &&
            (page.number == 0 || page.number == null && page.last == 0);
        final count = unpaged && page.total == 0 && rows.isNotEmpty
            ? null
            : page.total;
        // Go retains the default page count even when all rows arrived.
        final complete =
            page.number == 0 &&
            unpaged &&
            params['no_paginate'] == '1' &&
            count == rows.length &&
            count != 0;
        final end = complete || current == 1 && page.last == 0
            ? null
            : page.last;
        total ??= count ?? (restart && end == null ? priorCount : null);
        if (!restart) priorCount = total;
        last ??= end;
        if ((!unpaged && page.number != null && page.number != requested) ||
            (count != null && count != total) ||
            (end != null && end != last)) {
          return null;
        }
        final size = all.length + rows.length;
        final more =
            (last != null && current < last) ||
            (total != null && size < total) ||
            page.more;
        if ((current > 1 || more) &&
            (rows.isEmpty || !seen.add(jsonEncode(rows)))) {
          return null;
        }
        if (strictReceipt != null && branch != null) {
          // Filtering is suitable for browsing, but an editor must see every
          // row. A partial or foreign response must fail as a whole.
          for (final row in rows) {
            final checked = _checkReceipt(row, branch, strictReceipt);
            all.add({
              ...checked,
              if (page.scoped ||
                  _matches(checked, branch, allowUnscoped: false))
                'branch_id': branch,
              if (page.receiptScoped) 'in_invoice_id': strictReceipt,
            });
          }
        } else {
          all.addAll(rows);
        }
        if (total != null && size > total) return null;
        if (!more) {
          if (restart &&
              (size < (priorCount ?? 0) ||
                  current == 1 && total == null && last == null)) {
            return null;
          }
          if (branch == null || strictReceipt != null) return all;
          final visible = path == '/in-invoice/list'
              ? all.map(_receiptOwner).whereType<WarehouseApiRow>().toList()
              : all;
          final foreign =
              (ownership == _Ownership.detail ||
                  ownership == _Ownership.stock) &&
              visible.any((r) => !_matches(r, branch));
          if (ownership == _Ownership.detail && foreign) throw _wrongBranch;
          final unscoped = switch (ownership) {
            _Ownership.reference || _Ownership.detail => true,
            _Ownership.document => allScoped,
            _Ownership.stock =>
              !foreign &&
                  (allScoped ||
                      !visible.any(
                        (r) => _matches(r, branch, allowUnscoped: false),
                      )),
          };
          return [
            for (final row in visible)
              if (_matches(row, branch, allowUnscoped: unscoped) &&
                  (path != '/product/variant/list' ||
                      row['product'] is! Map ||
                      _matches(row['product'], branch)))
                _scopedRow(row, branch),
          ];
        }
        if (unpaged || (last != null && current >= last) || total == size) {
          return null;
        }
      }
      return null;
    }

    final first = await collect();
    if (first != null) return first;
    // The service can cap a no_paginate response. Restart in paginated mode
    // from its first page, without retaining rows from the incomplete pass.
    if ((path.endsWith('/list') || path == '/order/get-available-stocks') &&
        params.remove('no_paginate') == '1') {
      final retry = await collect(restart: true);
      if (retry != null) return retry;
    }
    throw const WarehouseApiException(
      'The server returned an incomplete list. Refresh and try again.',
      'Жагсаалт дутуу ирлээ. Шинэчилж дахин оролдоно уу.',
    );
  }

  WarehouseApiRow _checkReceipt(
    WarehouseApiRow row,
    String branch,
    String invoiceId,
  ) {
    final owned = _receiptOwner(row);
    for (final key in const [
      'receiving_branch_id',
      'receivingBranchId',
      'destination_branch_id',
      'destinationBranchId',
      'to_branch_id',
      'toBranchId',
      'target_branch_id',
    ]) {
      final owner = _text(row[key]);
      if (owner.isNotEmpty && owner != branch) throw _wrongBranch;
    }
    if (owned == null ||
        incompleteReceipt(owned) ||
        receiptLinks(owned).any((id) => id != invoiceId)) {
      throw _malformed;
    }
    WarehouseApiRow? result;
    for (final entry in owned.entries) {
      final v = entry.value;
      if (v is WarehouseApiRow) {
        final child = _checkReceipt(v, branch, invoiceId);
        if (!identical(child, v)) (result ??= Map.of(owned))[entry.key] = child;
      } else if (v is List && v.isNotEmpty) {
        (result ??= Map.of(owned))[entry.key] = [
          for (final child in v)
            if (child is WarehouseApiRow)
              _checkReceipt(child, branch, invoiceId)
            else
              child,
        ];
      }
    }
    final checked = result ?? owned;
    if (!_matches(checked, branch)) throw _wrongBranch;
    return checked;
  }

  // A linked order identifies the sending branch. Keep the link but do not
  // expose its embedded records as part of the receiving branch's data.
  WarehouseApiRow? _receiptOwner(WarehouseApiRow row) {
    const keys = [
      'source_order',
      'sourceOrder',
      'order',
      'out_invoice',
      'outInvoice',
    ];
    final linked = [
      for (final key in keys)
        if (row[key] is Map) row[key] as Map,
    ];
    final orders = {
      for (final key in [
        'source_order_id',
        'out_order_id',
        'order_id',
        'sourceOrderId',
        'outOrderId',
        'orderId',
        'out_invoice_id',
        'outInvoiceId',
      ])
        _text(row[key]),
      for (final doc in linked) _text(doc['id']),
    }..removeAll({'', 'null'});
    final sources = {
      for (final key in [
        'source_branch_id',
        'from_branch_id',
        'sourceBranchId',
        'fromBranchId',
        'sender_branch_id',
        'sending_branch_id',
      ])
        _text(row[key]),
      for (final key in [
        'source_branch',
        'from_branch',
        'sourceBranch',
        'fromBranch',
      ])
        if (row[key] is Map) _text(row[key]['id']),
      for (final doc in linked) ...[
        _text(doc['branch_id']),
        _text(doc['branchId']),
        if (doc['branch'] is Map) _text(doc['branch']['id']),
      ],
    }..removeAll({'', 'null'});
    if (orders.length > 1 || sources.length > 1) return null;
    if (orders.isEmpty) return row;
    return {
      for (final entry in row.entries)
        if (!keys.contains(entry.key)) entry.key: entry.value,
      'source_order_id': orders.single,
      if (sources.isNotEmpty) 'source_branch_id': sources.single,
    };
  }

  WarehouseApiRow _scopedRow(WarehouseApiRow row, String branch) {
    // The common case is a flat server row. Avoid copying every field of
    // every stock and variant when no nested branch has to be filtered.
    if (!row.values.any((value) => value is Map || value is List)) return row;
    WarehouseApiRow? result;
    for (final entry in row.entries) {
      final value = entry.value;
      if (value is WarehouseApiRow) {
        if (_matches(value, branch)) {
          final child = _scopedRow(value, branch);
          if (!identical(child, value)) {
            (result ??= Map.of(row))[entry.key] = child;
          }
        } else {
          (result ??= Map.of(row)).remove(entry.key);
        }
      } else if (value is List && value.isNotEmpty) {
        (result ??= Map.of(row))[entry.key] = [
          for (final child in value)
            if (child is! WarehouseApiRow)
              child
            else if (_matches(child, branch))
              _scopedRow(child, branch),
        ];
      }
    }
    return result ?? row;
  }

  // An old server can omit the branch on the shelf and warehouse reference
  // while identifying it on related stock or movement rows.
  WarehouseApiRow _safeLocationData(WarehouseApiRow data, String branch) {
    final byWarehouse = <String, Set<bool>>{};
    final byLocation = <(String, String), Set<bool>>{};
    String warehouse(WarehouseApiRow row) =>
        _text(row['warehouse_id'] ?? row['warehouseId']);
    String location(WarehouseApiRow row) =>
        _text(row['location_id'] ?? row['locationId']);
    final records = {
      for (final key in ['locations', 'rows', 'history'])
        key: _rows(data[key] ?? []),
    };
    for (final group in records.entries) {
      for (final row in group.value) {
        final owned = _matches(row, branch, allowUnscoped: false);
        if (!owned && _matches(row, branch)) continue;
        final w = warehouse(row);
        final l = group.key == 'locations' ? _text(row['id']) : location(row);
        if (w.isEmpty) continue;
        (byWarehouse[w] ??= {}).add(owned);
        if (l.isNotEmpty) (byLocation[(w, l)] ??= {}).add(owned);
      }
    }
    bool foreignOnly(Set<bool>? members) =>
        members?.contains(false) == true && !members!.contains(true);
    final warehouseIds = <String>{};
    final warehouses = <WarehouseApiRow>[];
    for (final row in _rows(data['warehouses'])) {
      if (!_warehouseMatches(row, branch)) continue;
      final id = _text(row['id'] ?? row['warehouse_id'] ?? row['warehouseId']);
      if (id.isEmpty ||
          (!_matches(row, branch, allowUnscoped: false) &&
              foreignOnly(byWarehouse[id])) ||
          !warehouseIds.add(id)) {
        continue;
      }
      warehouses.add({
        ..._scopedRow(row, branch),
        'id': id,
        'name': row['name'] ?? id,
      });
    }
    Iterable<WarehouseApiRow> scoped(String key) sync* {
      for (final row in records[key]!) {
        final w = warehouse(row);
        final l = key == 'locations' ? _text(row['id']) : location(row);
        if (!warehouseIds.contains(w) || !_matches(row, branch)) continue;
        if (!_matches(row, branch, allowUnscoped: false)) {
          final membership = byLocation[(w, l)];
          if (foreignOnly(membership)) continue;
          if (key != 'locations' &&
              byWarehouse[w]?.contains(false) == true &&
              (membership?.contains(true) != true ||
                  membership!.contains(false))) {
            continue;
          }
        }
        yield {
          ..._scopedRow(row, branch),
          'warehouse_id': w,
          if (key == 'rows') ...{
            'location_id': l.isEmpty ? null : l,
            'qty': row['qty'] ?? row['quantity'],
          },
          if (key == 'history')
            'movement_id': row['movement_id'] ?? row['movementId'] ?? row['id'],
          if (key != 'locations') ...{
            'stock_id': row['stock_id'] ?? row['stockId'] ?? row['stockID'],
            'product':
                row['product'] ?? row['product_name'] ?? row['productName'],
            'warehouse':
                row['warehouse'] ??
                row['warehouse_name'] ??
                row['warehouseName'],
          },
        };
      }
    }

    return {
      'warehouses': warehouses,
      for (final key in records.keys)
        if (key == 'rows' || data[key] is List) key: scoped(key).toList(),
    };
  }
}

/// Shared pagination metadata for invoice history, receipt lines and stock.
/// The history reader validates [sections] against its own branch directory.
class WarehouseListPage {
  WarehouseListPage(
    WarehouseApiRow body, {
    String? branch,
    WarehouseApi? api,
    String? strictReceipt,
  }) {
    Object? value = body;
    while (value is Map) {
      final source = value;
      final meta = source['meta'];
      for (final (section, pagination) in [
        (source, false),
        (meta, false),
        (source['pagination'], true),
        (source['paginate'], true),
        (source['paginator'], true),
        (source['page_info'] ?? source['pageInfo'], true),
        if (meta is Map) ...[
          (meta['pagination'], true),
          (meta['paginate'], true),
          (meta['paginator'], true),
          (meta['page_info'] ?? meta['pageInfo'], true),
        ],
      ]) {
        if (section is! WarehouseApiRow) continue;
        sections.add(section);
        if (strictReceipt != null) {
          final ids = receiptLinks(section);
          if (incompleteReceipt(section) ||
              ids.any((id) => id != strictReceipt)) {
            throw _malformed;
          }
          receiptScoped |= ids.isNotEmpty;
        }
        if (branch != null) {
          if (api == null || !api._matches(section, branch)) throw _wrongBranch;
          scoped |= api._matches(section, branch, allowUnscoped: false);
        }
        int? integer(Object? raw) => int.tryParse('$raw');
        final current = integer(
          section['current_page'] ??
              section['currentPage'] ??
              section['page_number'] ??
              section['pageNumber'] ??
              section['page'],
        );
        number ??= current;
        last ??= integer(
          section['last_page'] ??
              section['lastPage'] ??
              section['total_pages'] ??
              section['totalPages'] ??
              section['page_count'] ??
              section['pageCount'] ??
              (pagination ? section['pages'] : null),
        );
        // On invoices a bare "total" can be a monetary amount. Only a
        // pagination object or accompanying page size makes it a row count.
        final size = integer(
          section['per_page'] ??
              section['perPage'] ??
              section['page_size'] ??
              section['pageSize'] ??
              section['limit'] ??
              (pagination || current != null ? section['size'] : null),
        );
        total ??= integer(
          section['total_rows'] ??
              section['totalRows'] ??
              section['total_count'] ??
              section['totalCount'] ??
              section['total_items'] ??
              section['totalItems'] ??
              section['total_records'] ??
              section['totalRecords'] ??
              (pagination || (size ?? 0) > 0 ? section['total'] : null),
        );
        final next =
            section['next_page'] ??
            section['nextPage'] ??
            section['next_page_url'] ??
            section['nextPageUrl'];
        more |=
            const [
              'has_more',
              'hasMore',
              'has_next',
              'hasNext',
              'has_next_page',
              'hasNextPage',
            ].any((key) {
              final flag = section[key];
              return flag == true || flag == 1 || flag == '1' || flag == 'true';
            }) ||
            (integer(next) ?? 0) > (current ?? 0) ||
            (next is String && next.contains('page='));
      }
      value =
          source['items'] ??
          source['data'] ??
          source['rows'] ??
          source['list'] ??
          (strictReceipt == null
              ? null
              : (source['stock_details'] ??
                    source['stockDetails'] ??
                    source['lines'])) ??
          source['variants'] ??
          source['records'] ??
          source['results'];
    }
    if (value is List) rows = value;
  }

  final sections = <WarehouseApiRow>[];
  List<dynamic>? rows;
  int? number, total, last;
  bool more = false, scoped = false, receiptScoped = false;
}
