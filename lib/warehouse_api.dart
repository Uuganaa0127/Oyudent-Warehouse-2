import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:http/http.dart' as http;

import 'invoices.dart'
    show InvoiceBook, InvoiceSignInExpired, WarehouseInvoice, transferReceiptId;
import 'receipt_links.dart';
import 'warehouse_api_branches.dart';

part 'warehouse_api_paging.dart';

typedef WarehouseApiRow = Map<String, dynamic>;

Object? _decodeResponse(List<int> bytes) => jsonDecode(utf8.decode(bytes));

/// Product detail and list replies both use the receiving service's nested
/// envelopes. Pass only a product already filtered to the selected branch.
Iterable<WarehouseApiRow> catalogVariantRows(WarehouseApiRow product) {
  Object? value =
      product['variants'] ??
      product['product_variants'] ??
      product['productVariants'];
  while (value is Map) {
    value =
        value['variants'] ??
        value['items'] ??
        value['rows'] ??
        value['data'] ??
        value['list'];
  }
  return value is List ? value.whereType<WarehouseApiRow>() : const [];
}

/// No upstream error text is displayed. It can contain HTML, credentials,
/// customer data or database diagnostics.
class WarehouseApiException implements Exception {
  const WarehouseApiException(
    this._en,
    this._mn, {
    this.statusCode,
    this.uncertain = false,
  });

  final String _en, _mn;
  final int? statusCode;

  /// Check the server before retrying a write whose outcome was lost.
  final bool uncertain;

  String message(bool mn) => mn ? _mn : _en;

  @override
  String toString() => _en;
}

class DuplicateLotNumber extends WarehouseApiException {
  const DuplicateLotNumber({super.statusCode})
    : super(
        'This lot number is already used. Enter another or select Auto.',
        'Цувралын дугаар бүртгэлтэй байна. Өөр дугаар оруулах эсвэл Авто сонгоно уу.',
      );
}

// The Go variant handler rejects this specific conflict before its write
// transaction. A generic 409, timeout or unconfirmed save is never retryable.
bool _duplicateLotResponse(http.Response response) {
  final code = response.statusCode;
  if (!const {200, 400, 409, 422}.contains(code)) return false;
  try {
    final data = _decodeResponse(response.bodyBytes);
    if (data is! WarehouseApiRow ||
        data['status'] == 'success' ||
        data['success'] == true) {
      return false;
    }
    return (code >= 400 ||
            const {'error', 'failed', 'fail'}.contains(data['status']) ||
            data['success'] == false ||
            data['error'] is String) &&
        ['message', 'msg', 'error'].any(
          (key) => _text(data[key]).toLowerCase() == 'barcode already exists',
        );
  } on FormatException {
    return false;
  }
}

const _invalid = WarehouseApiException(
  'Check the selected branch and required fields.',
  'Сонгосон салбар болон шаардлагатай талбаруудыг шалгана уу.',
);
const _malformed = WarehouseApiException(
  'Unexpected Oyudent response. Refresh and try again.',
  'Оюудентийн хариуг уншиж чадсангүй. Шинэчилж дахин оролдоно уу.',
);
const _wrongBranch = WarehouseApiException(
  'The response belongs to a different branch.',
  'Хариуны салбар сонгосон салбартай таарахгүй байна.',
);
const _uncertain = WarehouseApiException(
  'Save unconfirmed. Refresh and check the record before retrying.',
  'Хадгалалт баталгаажаагүй. Дахин илгээхийн өмнө шинэчилж шалгана уу.',
  uncertain: true,
);

String _text(Object? value) =>
    value is String || value is num ? value.toString().trim() : '';
String _required(Object? value) {
  final text = _text(value);
  if (text.isEmpty || text == 'null' || text.contains(RegExp(r'[\x00-\x1f]'))) {
    throw _invalid;
  }
  return text;
}

String _segment(String value) {
  final id = _required(value);
  if (id == '.' || id == '..' || id.contains(RegExp(r'[/\\%]'))) throw _invalid;
  return Uri.encodeComponent(id);
}

List<WarehouseApiRow> _rows(Object? value) {
  if (value is! List || value.any((item) => item is! WarehouseApiRow)) {
    throw _malformed;
  }
  return value.cast<WarehouseApiRow>();
}

/// Client for the authenticated Oyudent admin service. A client belongs to one
/// signed-in session. Injected HTTP clients remain owned by the caller.
class WarehouseApi {
  WarehouseApi(
    String token, {
    this._client,
    Map<String, String> branchNames = const {},
  }) : _token = token.trim().replaceFirst(
         RegExp(r'^Bearer\s+', caseSensitive: false),
         '',
       ),
       _names = {
         for (final entry in branchNames.entries)
           entry.key: {entry.value.toLowerCase().trim()},
       } {
    if (_token.isEmpty || _token.contains(RegExp(r'[\s\x00-\x1f]'))) {
      throw InvoiceSignInExpired();
    }
  }

  final String _token;
  final http.Client? _client;
  final Map<String, Set<String>> _names;
  static const referenceGroups = {
    'COUNTRY',
    'PRODUCT_PARENT_CATEGORY',
    'PRODUCT_CATEGORY',
    'PRODUCT_MANUFACTURER',
    'PRODUCT_COLOR',
    'PRODUCT_SIZE',
    'PRODUCT_UNIT',
  };
  static const _all = {'no_paginate': '1'};
  static const _newest = {..._all, 'sort': '-created_at,-id'};
  static String get _root => InvoiceBook.defaultBaseUrl;
  bool get _server => Uri.parse(_root).path == '/warehouse-api';

  Uri _uri(
    String path, {
    String? branch,
    Map<String, String> query = const {},
  }) {
    final params = {
      ...query,
      if (branch != null) 'branch_id': _required(branch),
    };
    return Uri.parse('$_root$path')
        .replace(queryParameters: params.isEmpty ? null : params);
  }

  Future<WarehouseApiRow> _request(
    http.BaseRequest request, {
    bool auth = true,
    bool write = false,
    int seconds = 30,
  }) async {
    request
      ..followRedirects = false
      ..headers.addAll({
        if (auth) 'Authorization': 'Bearer $_token',
        'Accept': 'application/json',
      });
    final client = _client ?? http.Client();
    final http.Response response;
    try {
      response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(Duration(seconds: seconds));
    } on TimeoutException {
      if (write) throw _uncertain;
      throw const WarehouseApiException(
        'Oyudent took too long to respond. Try again.',
        'Оюудентийн хариу хүлээх хугацаа дууслаа. Дахин оролдоно уу.',
      );
    } on http.ClientException {
      if (write) throw _uncertain;
      throw const WarehouseApiException(
        'No response from Oyudent. Check the connection to the warehouse server.',
        'Оюудентээс хариу ирсэнгүй. Агуулахын серверийн холболтыг шалгана уу.',
      );
    } finally {
      if (_client == null) client.close();
    }
    final code = response.statusCode;
    if (auth && code == 401) throw InvoiceSignInExpired();
    if (write &&
        request.url.path.endsWith('/product/variant/') &&
        _duplicateLotResponse(response)) {
      throw DuplicateLotNumber(statusCode: code);
    }
    if (code == 403 && request.url.path.endsWith('/warehouse/counts')) {
      throw const WarehouseApiException(
        'Check your branch access and stock count permission.',
        'Салбарын харьяалал болон тооллого илгээх эрхээ шалгана уу.',
        statusCode: 403,
      );
    }
    if (code == 422 && request.url.path.endsWith('/warehouse/counts')) {
      throw const WarehouseApiException(
        'Check all shelf quantities against the lot total.',
        'Тавиур бүрийн тоо болон лотын нийлбэрийг шалгана уу.',
        statusCode: 422,
      );
    }
    if (code == 403) {
      throw const WarehouseApiException(
        'You do not have permission for this action.',
        'Энэ үйлдлийг хийх эрх хүрэхгүй байна.',
        statusCode: 403,
      );
    }
    if (code == 409 && request.url.path.contains('/warehouse/counts')) {
      throw const WarehouseApiException(
        'Stock changed or the report was already reviewed. Refresh before recounting.',
        'Үлдэгдэл өөрчлөгдсөн эсвэл тайланг шийдвэрлэсэн байна. Шинэчилж шалгана уу.',
        statusCode: 409,
      );
    }
    if (code == 409 && request.url.path.endsWith('/layout')) {
      throw const WarehouseApiException(
        'The warehouse layout changed. Refresh and review your draft.',
        'Зураглал өөрчлөгдсөн байна. Шинэчилж нооргоо шалгана уу.',
        statusCode: 409,
      );
    }
    if (code == 409 && request.url.path.contains('/order/')) {
      // The server checked the lot and balance and wrote nothing.
      String reason = '';
      try {
        final body = _decodeResponse(response.bodyBytes);
        final errors = body is Map ? body['errors'] : null;
        if (errors is List && errors.isNotEmpty) reason = '${errors.first}';
      } catch (_) {}
      if (reason.isNotEmpty) {
        throw WarehouseApiException(
          'The server refused this order. No stock moved: $reason',
          reason,
          statusCode: 409,
        );
      }
    }
    if (code == 409) {
      throw const WarehouseApiException(
        'Conflicting record. Refresh and check for duplicates.',
        'Мэдээлэл давхардсан байна. Шинэчилж шалгана уу.',
        statusCode: 409,
      );
    }
    if (write &&
        (code == 202 ||
            code == 408 ||
            code >= 500 ||
            (code >= 300 && code < 400))) {
      throw _uncertain;
    }
    if (code < 200 || code >= 300) {
      throw WarehouseApiException(
        'Oyudent rejected the request (HTTP $code).',
        'Оюудент хүсэлтийг хүлээн авсангүй (HTTP $code).',
        statusCode: code,
      );
    }
    if (code == 204 && request.method == 'DELETE') return {'status': 'success'};
    final Object? decoded;
    try {
      final bytes = response.bodyBytes;
      decoded = !kIsWeb && bytes.length >= 256 * 1024
          ? await compute(_decodeResponse, bytes, debugLabel: 'Warehouse JSON')
          : _decodeResponse(bytes);
    } on FormatException {
      throw write ? _uncertain : _malformed;
    }
    final body = decoded is WarehouseApiRow
        ? decoded
        : <String, dynamic>{'data': decoded};
    if (body['status'] != null && body['status'] != 'success' ||
        body['success'] == false ||
        body['error'] != null &&
            body['error'] != false &&
            body['error'] != '') {
      throw WarehouseApiException(
        'Oyudent rejected the request. Check the selected data.',
        'Оюудент хүсэлтийг зөвшөөрсөнгүй. Мэдээллээ шалгана уу.',
        statusCode: code,
      );
    }
    if (write &&
        body['status'] != 'success' &&
        body['success'] != true &&
        (body['data'] == null || body['data'] == false || body['data'] == '')) {
      throw _uncertain;
    }
    return body;
  }

  Future<WarehouseApiRow> _post(
    String path,
    String? branch,
    Object payload, {
    int seconds = 45,
  }) {
    if (branch != null) _verify(payload, branch);
    return _request(
      http.Request('POST', _uri(path, branch: branch))
        ..headers['Content-Type'] = 'application/json'
        ..bodyBytes = utf8.encode(jsonEncode(payload)),
      write: true,
      seconds: seconds,
    );
  }

  // These spelling variants appear in the branch directory and older reports.
  // A site label can resolve a branch only when the directory match is unique.
  String? _site(String label) => directorySite(label)?.name;

  bool _warehouseMatches(WarehouseApiRow row, String branch) {
    if (!_matches(row, branch)) return false;
    if (_matches(row, branch, allowUnscoped: false)) return true;
    final owner = _site(_text(row['name'])) ?? _site(_text(row['code']));
    final sites = _names[branch]?.map(_site).whereType<String>().toSet();
    return owner == null ||
        sites == null ||
        sites.isEmpty ||
        sites.contains(owner);
  }

  /// Ownership is independent of supplier, buyer and delivery addresses.
  bool _matches(Map row, String branch, {bool allowUnscoped = true}) {
    // Go's stock, location and catalogue lists normally use just branch_id.
    // Avoid allocating sets for those rows. Any other ownership field goes
    // through the full conflict checks below, even with a matching ID.
    if (row['branchId'] == null &&
        row['branchID'] == null &&
        row['branch'] == null &&
        row['branch_name'] == null &&
        row['branchName'] == null &&
        row['in_invoice'] is! Map &&
        row['inInvoice'] is! Map &&
        row['invoice'] is! Map &&
        row['order'] is! Map &&
        row['out_invoice'] is! Map &&
        row['outInvoice'] is! Map &&
        row['warehouse'] is! Map) {
      final id = _text(row['branch_id']);
      return id.isEmpty || id == 'null' ? allowUnscoped : id == branch;
    }
    final ids = <String>{}, labels = <String>{};
    void add(Set<String> target, Object? raw) {
      final value = _text(raw);
      if (value.isNotEmpty && value != 'null') target.add(value);
    }

    for (final source in [
      row,
      for (final key in [
        'in_invoice',
        'inInvoice',
        'invoice',
        'order',
        'out_invoice',
        'outInvoice',
        'warehouse',
      ])
        if (row[key] is Map) row[key] as Map,
    ]) {
      final nested = source['branch'];
      for (final owner in [source, if (nested is Map) nested]) {
        for (final key in ['branch_id', 'branchId', 'branchID']) {
          add(ids, owner[key]);
        }
        add(labels, owner['branch_name']);
        add(labels, owner['branchName']);
      }
      if (nested is Map) {
        add(ids, nested['id']);
        add(labels, nested['name']);
      } else {
        add(labels, nested);
      }
    }
    if (ids.any((id) => id != branch)) return false;
    for (final label in labels) {
      if (label == branch) continue;
      final matches = _names.entries
          .where((e) => e.key == label || e.value.contains(label.toLowerCase()))
          .toList();
      if (matches.any((e) => e.key == branch) &&
          (ids.isNotEmpty || matches.length == 1)) {
        continue;
      }
      if (matches.isNotEmpty) return false;
      final site = _site(label);
      if (site != null) {
        final sites = _names.entries
            .where((entry) => entry.value.any((value) => _site(value) == site))
            .toList();
        if (sites.any((e) => e.key == branch) &&
            (ids.isNotEmpty || sites.length == 1)) {
          continue;
        }
        if (_names.isNotEmpty) return false;
      }
      if (ids.isEmpty) {
        return false;
      }
    }
    return ids.isNotEmpty || labels.isNotEmpty || allowUnscoped;
  }

  void _verify(Object? value, String branch) {
    if (value is Map) {
      if (!_matches(value, branch)) throw _wrongBranch;
      for (final child in value.values) {
        _verify(child, branch);
      }
    } else if (value is List) {
      for (final child in value) {
        _verify(child, branch);
      }
    }
  }

  Future<WarehouseApiRow> _detail(Uri uri, String branch) async {
    final response = await _request(http.Request('GET', uri));
    final data = response['data'];
    if (data is! WarehouseApiRow) throw _malformed;
    if (!_matches(response, branch) || !_matches(data, branch)) {
      throw _wrongBranch;
    }
    return data;
  }

  Future<List<WarehouseApiRow>> _branches(
    String path,
    Map<String, String> query,
  ) async {
    final rows = await _list(path, query: query);
    // A refresh replaces the prior login's authorized labels. Duplicate names
    // only resolve on their own when exactly one server ID owns the name.
    if (path == '/branch/ref') _names.clear();
    for (final row in rows) {
      final id = directoryId(row);
      if (id.isEmpty) continue;
      (_names[id] ??= {}).addAll(
        directoryLabels(row).map((name) => name.toLowerCase()),
      );
    }
    return rows;
  }

  Future<List<WarehouseApiRow>> branches() => _branches('/branch/ref', {});
  Future<List<WarehouseApiRow>> branchList() => _branches('/branch/list', _all);
  Future<List<WarehouseApiRow>> companies() => _list('/company/ref');

  Future<String> companyNameByRegister(String registerNumber) async {
    final uri = _server
        ? _uri('/company/check-info')
        : Uri.https('admin.oyudent.com', '/api/company/check-info');
    final body = await _request(
      http.Request('POST', uri)
        ..headers['Content-Type'] = 'application/json'
        ..bodyBytes = utf8.encode(
          jsonEncode({'regNo': _required(registerNumber)}),
        ),
      auth: false,
      seconds: 20,
    );
    final result = body['result'];
    final data = result is Map ? result['data'] : null;
    if (data is! Map) throw _malformed;
    final name = _text(data['name']);
    if (data['found'] == false || name.isEmpty) {
      throw const WarehouseApiException(
        'Company not found.',
        'Байгууллага олдсонгүй.',
      );
    }
    return name;
  }

  Future<List<WarehouseApiRow>> partners(String branch) =>
      _list('/partner/list', branch: branch, query: _all);

  String _group(String value) {
    if (!referenceGroups.contains(value)) throw _invalid;
    return value;
  }

  Future<List<WarehouseApiRow>> refs(String branch, String group) =>
      _list('/ref-data/${_group(group)}', branch: branch);
  Future<List<WarehouseApiRow>> referenceList(String branch, String group) =>
      _list(
        '/ref-data/ref/list',
        branch: branch,
        query: {..._all, 'parent_code': _group(group)},
      );

  Future<WarehouseApiRow> saveReference(String branch, WarehouseApiRow fields) {
    _verify(fields, branch);
    return _post('/ref-data/save/ref', branch, {
      'id': fields['id'] ?? '',
      'parentCode': _group(_required(fields['parentCode'])),
      'name': _required(fields['name']),
      'additional': fields['additional'] ?? '',
    });
  }

  Future<void> deleteReference(String branch, String id) async {
    await _request(
      http.Request(
        'DELETE',
        _uri('/ref-data/delete/${_segment(id)}', branch: branch),
      ),
      write: true,
    );
  }

  Future<List<WarehouseApiRow>> products(String branch) async {
    try {
      final rows = await _list('/product/list', branch: branch, query: _newest);
      if (rows.isNotEmpty) return rows;
    } on WarehouseApiException catch (error) {
      if (!const {400, 403, 404, 405, 422}.contains(error.statusCode)) rethrow;
    }
    return productRefs(branch);
  }

  Future<List<WarehouseApiRow>> productRefs(String branch) =>
      _list('/product/ref', branch: branch);

  Future<WarehouseApiRow> product(String branch, String productId) async {
    final data = await _detail(
      _uri('/product/${_segment(productId)}', branch: branch),
      branch,
    );
    final id = _catalogId(data, const ['id', 'product_id', 'productId']);
    if (id != productId) throw _malformed;
    final scoped = _scopedRow(data, branch);
    return {
      ...scoped,
      'id': id,
      if (scoped['variants'] != null ||
          scoped['product_variants'] != null ||
          scoped['productVariants'] != null)
        'variants': _variants(catalogVariantRows(scoped), id),
    };
  }

  String _catalogId(WarehouseApiRow row, List<String> keys) {
    for (final key in keys) {
      final id = _text(row[key]);
      if (id.isNotEmpty && id != 'null') return id;
    }
    return '';
  }

  // Both callers have already scoped the list and any embedded records.
  List<WarehouseApiRow> _variants(
    Iterable<WarehouseApiRow> rows,
    String? productId,
  ) {
    final result = <WarehouseApiRow>[];
    final seen = <(String, String)>{};
    for (final row in rows) {
      final id = _catalogId(row, const [
        'product_variant_id',
        'variant_id',
        'variantId',
        'productVariantId',
        'id',
      ]);
      var parent = _catalogId(row, const ['product_id', 'productId']);
      final product = row['product'];
      if (product is WarehouseApiRow) {
        final linked = _catalogId(product, const [
          'product_id',
          'productId',
          'id',
        ]);
        if (parent.isNotEmpty && linked.isNotEmpty && parent != linked) {
          continue;
        }
        if (parent.isEmpty) parent = linked;
      }
      final owner = parent.isEmpty ? productId ?? '' : parent;
      if (id.isEmpty ||
          owner.isEmpty ||
          (productId != null && owner != productId) ||
          !seen.add((owner, id))) {
        continue;
      }
      result.add({...row, 'id': id, 'product_id': owner});
    }
    return result;
  }

  Future<List<WarehouseApiRow>> variants(
    String branch, {
    String? productId,
  }) async {
    try {
      final rows = await _list(
        '/product/variant/list',
        branch: branch,
        query: {
          ..._all,
          if (productId != null) 'product_id': _required(productId),
        },
      );
      final variants = _variants(rows, productId);
      if (variants.isNotEmpty || productId == null) return variants;
    } on WarehouseApiException catch (error) {
      if (productId == null ||
          !const {400, 403, 404, 405, 422}.contains(error.statusCode)) {
        rethrow;
      }
    }
    final data = await product(branch, productId);
    return _rows(data['variants']);
  }

  /// Never submit server-provided stock balances as editable catalog metadata.
  WarehouseApiRow _metadata(WarehouseApiRow fields) => Map.of(fields)
    ..removeWhere(
      (key, _) => const {
        'variants',
        'warehouseStock',
        'warehouse_stock',
        'warehouseStocks',
        'stocks',
        'stockQuantity',
        'stock_quantity',
      }.contains(key),
    );

  String _savedId(WarehouseApiRow response, String original) {
    final data = response['data'];
    final id = _text(data is Map ? data['id'] : data);
    if (original.isNotEmpty) {
      if (id.isNotEmpty && id != original) throw _uncertain;
      return original;
    }
    if (id.isEmpty || id == 'null') throw _uncertain;
    return id;
  }

  Future<String> saveProduct(String branch, WarehouseApiRow fields) async {
    final id = _text(fields['id']);
    final response = await _post('/product/', branch, {
      if (id.isEmpty) ...{
        'countryCode': '',
        'isShowLanding': false,
        'isPopular': false,
        'onSale': false,
        'orderMinimum': 0,
        'quantityMinimum': 0,
        'stockQuantity': 0,
        'endDate': null,
      },
      ..._metadata(fields),
      'id': id,
      'name': _required(fields['name']),
      'mnName': _text(fields['mnName']),
      'code': _text(fields['code']),
      'description': _text(fields['description']),
      'categoryCode': _required(fields['categoryCode']),
      'supplierCode': _required(fields['supplierCode']),
    });
    return _savedId(response, id);
  }

  Future<String> saveVariant(String branch, WarehouseApiRow fields) async {
    final id = _text(fields['id']);
    final response = await _post('/product/variant/', branch, {
      ..._metadata(fields),
      'productId': _required(fields['productId']),
      'id': id,
      'barCode': _required(fields['barCode']),
      for (final key in ['weight', 'colorCode', 'sizeCode', 'unitCode'])
        key: fields[key] ?? '',
      if (id.isEmpty) 'warehouseStock': [],
    });
    return _savedId(response, id);
  }

  Future<String> generateBarcode(
    String branch, {
    required String supplierCode,
    required String categoryCode,
  }) async {
    final response = await _post('/product/variant/barcode/generate', branch, {
      'supplierCode': _required(supplierCode),
      'categoryCode': _required(categoryCode),
    });
    final data = response['data'];
    final code = _text(data is Map ? data['barcode'] ?? data['barCode'] : data);
    if (code.isEmpty) throw _malformed;
    return code;
  }

  String _file(String filename, List<int> bytes) {
    if (bytes.isEmpty) throw _invalid;
    return _required(filename.split(RegExp(r'[/\\]')).last);
  }

  Future<WarehouseApiRow> uploadImage(
    String branch, {
    required String productId,
    String? variantId,
    required String filename,
    required List<int> bytes,
  }) {
    final variant = _text(variantId).isNotEmpty;
    final path = variant ? '/product/variant/image' : '/product/image';
    final name = _file(filename, bytes);
    final mime = switch (name.split('.').last.toLowerCase()) {
      'jpeg' || 'jpg' => 'jpeg',
      'png' => 'png',
      'webp' => 'webp',
      _ => throw _invalid,
    };
    final request = http.MultipartRequest('POST', _uri(path, branch: branch))
      ..fields['productId'] = _required(productId)
      ..files.add(
        http.MultipartFile.fromBytes(
          'image',
          bytes,
          filename: name,
          contentType: http.MediaType('image', mime),
        ),
      );
    if (variant) request.fields['productVariantId'] = _required(variantId);
    return _request(request, write: true, seconds: 45);
  }

  Future<WarehouseApiRow> importExcel(
    String branch, {
    required String filename,
    required List<int> bytes,
    String? imagesName,
    List<int>? images,
    bool dryRun = true,
    bool upsert = false,
  }) {
    final request =
        http.MultipartRequest('POST', _uri('/product/excel', branch: branch))
          ..fields.addAll({
            'branch_id': branch,
            'upsert': '$upsert',
            'dry_run': '$dryRun',
          })
          ..files.add(
            http.MultipartFile.fromBytes(
              'file',
              bytes,
              filename: _file(filename, bytes),
            ),
          );
    if (images != null) {
      request.files.add(
        http.MultipartFile.fromBytes(
          'images_zip',
          images,
          filename: _file(imagesName ?? 'images.zip', images),
        ),
      );
    }
    return _request(request, write: !dryRun, seconds: 120);
  }

  Future<List<WarehouseApiRow>> warehouses(String branch) async {
    final rows = await _list('/warehouse/ref/list', branch: branch);
    return rows.where((row) => _warehouseMatches(row, branch)).toList();
  }

  Future<List<WarehouseApiRow>> locations(String branch) async =>
      _rows((await locationData(branch))['locations']);

  Future<WarehouseApiRow> locationData(String branch) async {
    final data = await _detail(
      _uri('/warehouse/locations', branch: branch),
      branch,
    );
    return _safeLocationData(data, branch);
  }

  Future<WarehouseApiRow> saveWarehouse(
    String branch, {
    required String name,
    String address = '',
  }) => _post('/warehouse/', branch, {
    'id': '',
    'code': '',
    'name': _required(name),
    'address': address.trim(),
  });

  Future<WarehouseApiRow> saveLocation(String branch, WarehouseApiRow fields) {
    _verify(fields, branch);
    switch (fields['kind']) {
      case 'save':
        return _post('/warehouse/locations', branch, {
          'kind': 'save',
          'warehouse_id': _required(fields['warehouse_id']),
          'code': _required(fields['code']),
          if (_text(fields['id']).isNotEmpty) 'id': fields['id'],
        });
      case 'move':
        _positive(fields['quantity']);
        return _post('/warehouse/locations', branch, {
          'kind': 'move',
          'stock_id': _required(fields['stock_id']),
          'from_id': fields['from_id'],
          'to_id': fields['to_id'],
          'quantity': fields['quantity'],
          'expected': fields['expected'],
        });
      default:
        throw _invalid;
    }
  }

  /// Removes one empty address and its place on the shared map.
  Future<void> deleteLocation(String branch, String id) async {
    try {
      await _request(
        http.Request(
          'DELETE',
          _uri('/warehouse/locations/${_segment(id)}', branch: branch),
        ),
        write: true,
      );
    } on WarehouseApiException catch (e) {
      throw switch (e.statusCode) {
        404 || 405 => const WarehouseApiException(
          'This server cannot delete shelf addresses.',
          'Энэ серверээс тавиурыг устгах боломжгүй.',
          statusCode: 404,
        ),
        409 => const WarehouseApiException(
          'The shelf still holds stock or is in an open count. Refresh and move its lots first.',
          'Тавиур үлдэгдэлтэй эсвэл хүлээгдэж буй тооллогод орсон байна. Шинэчилж, барааг нь эхлээд шилжүүлнэ үү.',
          statusCode: 409,
        ),
        _ => e,
      };
    }
  }

  Future<List<WarehouseApiRow>> _inbox(String path, String branch) async {
    final data = (await _request(
      http.Request('GET', _uri(path, branch: branch)),
    ))['data'];
    if (data is! Map) {
      throw const WarehouseApiException(
        'This server has no shared inbox.',
        'Энэ серверт дундын жагсаалт алга.',
        statusCode: 404,
      );
    }
    return _rows(data['items']);
  }

  Future<List<WarehouseApiRow>> incoming(String branch) =>
      _inbox('/warehouse/incoming', branch);

  /// Returns the saved version. Version 0 creates the invoice.
  Future<int> saveIncoming(
    String branch, {
    required String id,
    required String number,
    required String supplier,
    required int version,
    required WarehouseApiRow payload,
  }) async {
    final data = (await _post('/warehouse/incoming', branch, {
      'id': _required(id),
      'number': _required(number),
      'supplier': supplier.trim(),
      'version': version,
      'payload': payload,
    }))['data'];
    if (data is! Map || data['version'] is! int) throw _uncertain;
    return data['version'] as int;
  }

  Future<void> closeIncoming(String branch, String id, String status) => _post(
    '/warehouse/incoming/${_segment(id)}/close',
    branch,
    {'status': status},
  );

  Future<List<WarehouseApiRow>> productRequests(String branch) =>
      _inbox('/warehouse/product-requests', branch);

  Future<WarehouseApiRow> productRequest(String branch, String id) async {
    final data = (await _request(
      http.Request(
        'GET',
        _uri('/warehouse/product-requests/${_segment(id)}', branch: branch),
      ),
    ))['data'];
    if (data is! WarehouseApiRow || data['id'] != id) throw _malformed;
    return data;
  }

  Future<void> saveProductRequest(
    String branch, {
    required String id,
    required String name,
    required String note,
    required List<String> photos,
  }) => _post('/warehouse/product-requests', branch, {
    'id': _required(id),
    'name': name,
    'note': note,
    'photos': photos,
  }, seconds: 90);

  Future<void> resolveProductRequest(String branch, String id, String status) =>
      _post('/warehouse/product-requests/${_segment(id)}/resolve', branch, {
        'status': status,
      });

  /// Creates a pending order for the sister company. Repeating the same
  /// requestId returns the first order. Stock moves when the order is shipped.
  Future<String> createTransfer(String branch, WarehouseApiRow payload) async {
    if (_required(payload['branchId']) != _required(branch) ||
        _rows(payload['items']).isEmpty) {
      throw _invalid;
    }
    _required(payload['companyId']);
    final id = _required(payload['requestId']);
    final data = (await _post('/order/', null, payload))['data'];
    final number = data is Map ? _text(data['invoiceNumber']) : '';
    if (data is! Map || _text(data['id']) != id || number.isEmpty) {
      throw _uncertain;
    }
    return number;
  }

  Future<void> saveLayout(
    String branch,
    String warehouse,
    int version,
    WarehouseApiRow layout,
  ) async {
    final result = await _request(
      http.Request(
          'PUT',
          _uri('/warehouse/${_segment(warehouse)}/layout', branch: branch),
        )
        ..headers['Content-Type'] = 'application/json'
        ..bodyBytes = utf8.encode(
          jsonEncode({'version': version, 'layout': layout}),
        ),
      write: true,
    );
    final data = result['data'];
    if (data is! Map || data['version'] != version + 1) throw _uncertain;
  }

  Future<List<WarehouseApiRow>> stocks(String branch) async {
    final rows = await _list(
      '/order/get-available-stocks',
      branch: branch,
      query: {..._all, 'only_received': '1'},
      ownership: _Ownership.stock,
    );
    final result = <WarehouseApiRow>[];
    for (final row in rows) {
      final stockId = row['stock_id'] ?? row['stockId'] ?? row['stockID'];
      final qty = row['quantity'] ?? row['qty'];
      final invoice =
          row['in_invoice_id'] ?? row['inInvoiceId'] ?? row['invoice_id'];
      // Go serializes a missing invoice UUID on catalogue-only rows as all zeros.
      if (_text(invoice) == '00000000-0000-0000-0000-000000000000' &&
          num.tryParse(_text(qty)) == 0) {
        continue;
      }
      if (_text(stockId).isEmpty &&
          _text(invoice).isEmpty &&
          num.tryParse(_text(qty)) == 0) {
        continue;
      }
      result.add({
        ...row,
        'branch_id': branch,
        'stock_id': ?stockId,
        'quantity': ?qty,
        if (row['variant_id'] == null && row['product_variant_id'] != null)
          'variant_id': row['product_variant_id'],
        for (final pair in const {
          'product_id': 'productId',
          'variant_id': 'variantId',
          'warehouse_id': 'warehouseId',
          'warehouse_name': 'warehouseName',
          'barcode': 'barCode',
          'product_name': 'productName',
          'expiration_date': 'expirationDate',
        }.entries)
          if (row[pair.key] == null && row[pair.value] != null)
            pair.key: row[pair.value],
      });
    }
    return result;
  }

  /// Join line quantities to their order status before counting a sale.
  /// Called on demand, never during normal branch startup.
  Future<List<WarehouseApiRow>> salesLines(String branch) => _list(
    '/order/item/list',
    branch: branch,
    query: _all,
    ownership: _Ownership.document,
  );

  Future<List<WarehouseApiRow>> orders(String branch, {String? status}) =>
      _list(
        '/order/list',
        branch: branch,
        query: {
          ..._newest,
          if (status != null) 'status_code': _required(status),
        },
        ownership: _Ownership.document,
      );
  Future<List<WarehouseApiRow>> internalTransfers({
    required String centech,
    required String oyudent,
  }) => _list(
    '/order/internal-transfer/list',
    query: {
      ..._all,
      'entity_a_name': _required(centech),
      'entity_b_name': _required(oyudent),
    },
  );

  Future<WarehouseApiRow> orderDetails(String branch, String id) async {
    final data = await _detail(
      _uri('/order/detail/${_segment(id)}', branch: branch),
      branch,
    );
    final returned = _text(data['id'] ?? data['order_id'] ?? data['orderId']);
    if (returned.isNotEmpty && returned != id) throw _malformed;
    _verify(data, branch);
    final items = _rows(data['items'] ?? data['lines'] ?? data['products']);
    return {...data, 'items': items};
  }

  /// POS updates use the existing order ID and the sending branch.
  Future<void> updateReturnedTransfer(
    String branch,
    String id,
    WarehouseApiRow payload,
  ) async {
    if (_required(payload['id']) != _required(id) ||
        _required(payload['branchId']) != _required(branch) ||
        _rows(payload['items']).isEmpty) {
      throw _invalid;
    }
    _required(payload['companyId']);
    final response = await _post('/order/', null, payload);
    _confirmOrder(response, id);
  }

  /// This is the POS stock transaction. The server assigns the dispatch
  /// timestamp and issues the stock. The goods stay in transit until
  /// [receiveTransfer]. Older servers create the TR- receipt here instead.
  Future<void> shipTransfer(String id) async {
    if (transferReceiptId(id) == null) throw _invalid;
    final response = await _post('/order/${_segment(id)}/ship', null, const {});
    _confirmOrder(response, id);
  }

  /// Adds the counted units to the destination. Repeating [requestId] returns
  /// the saved result without adding stock again.
  Future<void> receiveTransfer(
    String id, {
    required String requestId,
    required String receiver,
    required List<WarehouseApiRow> lines,
  }) async {
    if (transferReceiptId(id) == null || lines.isEmpty) throw _invalid;
    final response = await _post('/order/${_segment(id)}/receive', null, {
      'requestId': _required(requestId),
      'receiver': receiver,
      'lines': lines,
    });
    final data = response['data'];
    if (response['status'] != 'success' ||
        data is! Map ||
        !const {'RECEIVED', 'DIFFERENT'}.contains(data['state'])) {
      throw _uncertain;
    }
  }

  void _confirmOrder(WarehouseApiRow response, String id) {
    final data = response['data'];
    // Go returns the saved order ID as data. Older responses
    // may use a named field. Every returned ID must identify this order.
    final savedIds = {
      if (data is String || data is num) _text(data),
      if (data is Map && data['id'] != null) _text(data['id']),
      if (data is Map && data['order_id'] != null) _text(data['order_id']),
      if (response['id'] != null) _text(response['id']),
      if (response['order_id'] != null) _text(response['order_id']),
    };
    if ((response['status'] != 'success' && response['success'] != true) ||
        savedIds.singleOrNull != id) {
      throw _uncertain;
    }
  }

  Future<List<WarehouseApiRow>> receipts(String branch) => _list(
    '/in-invoice/list',
    branch: branch,
    query: _newest,
    ownership: _Ownership.document,
  );
  Future<List<WarehouseApiRow>> stockDetails(
    String branch, {
    String? invoiceId,
    bool requireComplete = false,
  }) async {
    if (requireComplete && invoiceId == null) throw _invalid;
    final rows = await _list(
      '/in-invoice/stock-detail/list',
      branch: branch,
      query: {
        ..._all,
        if (invoiceId != null) 'in_invoice_id': _required(invoiceId),
      },
      ownership: invoiceId == null ? _Ownership.document : _Ownership.stock,
      strictReceipt: requireComplete ? invoiceId : null,
    );
    if (invoiceId == null || requireComplete) return rows;
    return rows.where((row) {
      final ids = receiptLinks(row);
      return ids.isEmpty || ids.singleOrNull == invoiceId;
    }).toList();
  }

  void _positive(Object? raw, {bool allowZero = false}) {
    final n = num.tryParse(_text(raw));
    if (n == null || !n.isFinite || n < 0 || (n == 0 && !allowZero)) {
      throw _invalid;
    }
  }

  /// Receipt items are grouped by product, variant, price and expiration date.
  /// Warehouse, lot and quantity are per line. Replay an existing stock_id
  /// only when editing the corresponding invoice.
  Future<WarehouseApiRow> saveReceipt(
    String branch,
    WarehouseApiRow fields, {
    WarehouseInvoice? countReceipt,
  }) async {
    _verify(fields, branch);
    final date = _required(fields['in_invoice_date']);
    final parsed = DateTime.tryParse(date);
    if (parsed == null || parsed.toIso8601String().split('T').first != date) {
      throw _invalid;
    }
    final items = <WarehouseApiRow>[];
    final stockIds = <String>{};
    for (final item in _rows(fields['list'])) {
      _required(item['product_id']);
      _required(item['product_variant_id']);
      for (final key in ['unit_cost', 'net_unit_price', 'gross_unit_price']) {
        _positive(item[key], allowZero: true);
      }
      final lines = _rows(item['lines']);
      if (lines.isEmpty) throw _invalid;
      for (final line in lines) {
        _required(line['warehouse_id']);
        _positive(line['quantity']);
        if (line['stock_id'] != null &&
            !stockIds.add(_required(line['stock_id']))) {
          throw _invalid;
        }
      }
      final expiry = _text(item['expiration_date']);
      items.add({
        ...item,
        'branch_id': _required(branch),
        if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(expiry))
          'expiration_date': '$expiry 00:00',
      });
    }
    if (items.isEmpty) throw _invalid;
    if (countReceipt != null) {
      final byId = {for (final line in countReceipt.lines) line.stockId: line};
      if (countReceipt.branchId != branch ||
          countReceipt.remoteId != fields['id'] ||
          fields['invoice_number'] != countReceipt.number ||
          date != countReceipt.time.toIso8601String().split('T').first ||
          byId.length != stockIds.length) {
        throw _invalid;
      }
      for (final item in items) {
        for (final row in _rows(item['lines'])) {
          final line = byId[row['stock_id']];
          if (line == null ||
              line.productId != item['product_id'] ||
              line.variantId != item['product_variant_id'] ||
              line.warehouseId != row['warehouse_id'] ||
              line.originalQuantity != row['quantity']) {
            throw _invalid;
          }
        }
      }
    }
    final preserveBlank =
        countReceipt != null &&
        countReceipt.canCorrectUnnumberedReceipt &&
        fields['invoice_number'] == '';
    return _postReceipt({
      if (_text(fields['id']).isNotEmpty) 'id': fields['id'],
      'branchId': _required(branch),
      'invoice_number': preserveBlank
          ? ''
          : _required(fields['invoice_number']),
      'in_invoice_date': date,
      'list': items,
    });
  }

  /// Update only an existing POS opening after a verified count decision.
  /// Go adjusts stock by (quantity - first_quantity). Both must stay zero.
  /// Omit the invoice date so a missing date stays missing.
  Future<void> correctCountOpening(
    String branch,
    WarehouseInvoice opening, {
    required String lot,
    required String expiry,
    required num net,
    required num gross,
  }) async {
    if (!opening.canCorrectCountOpening || opening.branchId != branch) {
      throw _invalid;
    }
    final line = opening.lines.single;
    if (expiry.isNotEmpty) {
      final date = DateTime.tryParse(expiry);
      if (date == null ||
          date.year <= 1 ||
          date.toIso8601String().split('T').first != expiry) {
        throw _invalid;
      }
    }
    _positive(net, allowZero: true);
    _positive(gross, allowZero: true);
    await _postReceipt({
      'id': _required(opening.remoteId),
      'branchId': _required(branch),
      'invoice_number': opening.number,
      'list': [
        {
          'branch_id': branch,
          'product_id': _required(line.productId),
          'product_variant_id': _required(line.variantId),
          'unit_cost': line.unitCost,
          'net_unit_price': net,
          'gross_unit_price': gross,
          'expiration_date': expiry.isEmpty ? null : '$expiry 00:00',
          'lines': [
            {
              'warehouse_id': _required(line.warehouseId),
              'stock_id': _required(line.stockId),
              'quantity': 0,
              'batch_number': _required(lot),
              'include_in_stock_report': line.includeInStockReport,
            },
          ],
        },
      ],
    });
  }

  Future<WarehouseApiRow> _postReceipt(WarehouseApiRow fields) async {
    final result = await _post('/in-invoice/', null, fields);
    final data = result['data'];
    if (result['status'] != 'success' || data == false) throw _uncertain;
    // Go returns a scalar UUID. Older proxies return named fields or just
    // acknowledge the write. Never accept conflicting identities on edits.
    final ids = {
      if (data is String || data is num) _text(data),
      for (final row in [result, if (data is Map) data])
        for (final key in const ['in_invoice_id', 'inInvoiceId', 'id'])
          _text(row[key]),
    }..removeAll({'', 'null', 'true'});
    final expected = _text(fields['id']);
    if (ids.length > 1 ||
        ids.contains('false') ||
        (ids.isNotEmpty && expected.isNotEmpty && ids.single != expected)) {
      throw _uncertain;
    }
    return {...result, 'id': ids.singleOrNull ?? ''};
  }

  Future<List<WarehouseApiRow>> counts(String branch, {String? id}) =>
      _counts('/warehouse/counts', branch, id);
  Future<List<WarehouseApiRow>> reviewCounts(String branch, {String? id}) =>
      _counts('/warehouse/counts/review', branch, id);

  Future<List<WarehouseApiRow>> _counts(
    String path,
    String branch,
    String? id,
  ) async {
    final rows = await _list(
      path,
      branch: branch,
      query: {if (id != null) 'id': _required(id)},
      ownership: id != null
          ? _Ownership.detail
          : path.endsWith('/review')
          ? _Ownership.document
          : _Ownership.reference,
    );
    if (id != null &&
        rows.any(
          (r) => r['report_id'] != null && _text(r['report_id']) != id,
        )) {
      throw _malformed;
    }
    return rows;
  }

  Future<WarehouseApiRow> submitCount(
    String branch,
    List<WarehouseApiRow> rows,
  ) async {
    if (rows.isEmpty) throw _invalid;
    _verify(rows, branch);
    final at = DateTime.now().toUtc().toIso8601String();
    final body = <WarehouseApiRow>[];
    for (final row in rows) {
      _positive(row['counted'], allowZero: true);
      _positive(row['expected'], allowZero: true);
      body.add({
        'stock_id': _required(row['stock_id']),
        if (row.containsKey('location_id')) 'location_id': row['location_id'],
        if (row['placements'] != null) 'placements': row['placements'],
        if (row['note'] != null) 'note': _required(row['note']),
        'expected': row['expected'],
        'counted': row['counted'],
        if (row['expiration_date'] != null)
          'expiration_date': row['expiration_date'],
        'at': row['at'] ?? at,
      });
    }
    final result = await _post('/warehouse/counts', branch, body, seconds: 60);
    final data = result['data'];
    if (data is! Map || _text(data['id']).isEmpty) throw _uncertain;
    return result;
  }

  Future<void> decideCount(
    String branch,
    String id, {
    required bool approve,
    String reason = '',
  }) async {
    final result = await _post('/warehouse/counts/decision', branch, {
      'id': int.tryParse(_required(id)) ?? id,
      'action': approve ? 'approved' : 'rejected',
      'reason': reason.trim(),
    });
    if (result['data'] != true) throw _uncertain;
  }

  void _requireServer() {
    if (!_server) {
      throw const WarehouseApiException(
        'This feature requires the warehouse server.',
        'Энэ үйлдэлд агуулахын сервер шаардлагатай.',
      );
    }
  }

  /// The server's SQLite archive predates count approvals. An archived report
  /// never posts stock and must not be submitted as a /warehouse/counts row.
  Future<List<WarehouseApiRow>> archivedCounts(
    String branch, {
    String? id,
  }) async {
    _requireServer();
    return _counts('/counts', branch, id);
  }

  Future<WarehouseApiRow> archiveCount(
    String branch,
    List<WarehouseApiRow> rows,
  ) async {
    _requireServer();
    if (rows.isEmpty || rows.length > 50000) throw _invalid;
    const textKeys = ['product', 'detail', 'at', 'key'];
    for (final row in rows) {
      final expected = row['expected'], counted = row['counted'];
      if (row.length != 6 ||
          textKeys.any(
            (k) => row[k] is! String || (row[k] as String).length > 4096,
          ) ||
          expected is! num ||
          !expected.isFinite ||
          counted is! int ||
          counted < 0 ||
          counted > 9007199254740991) {
        throw _invalid;
      }
    }
    final result = await _post('/counts', branch, rows, seconds: 60);
    final data = result['data'];
    if (data is! Map || _text(data['id']).isEmpty) throw _uncertain;
    return result;
  }

  /// The warehouse inbox is implemented by the optional warehouse server.
  /// Its payloads (which may contain photos) must never reach the admin API.
  Future<WarehouseApiRow> boxRequests(
    String branch, {
    String? id,
    WarehouseApiRow? payload,
  }) async {
    _requireServer();
    final uri = _uri(
      '/box-requests',
      branch: branch,
      query: {if (id != null) 'id': _required(id)},
    );
    final request = http.Request(payload == null ? 'GET' : 'POST', uri);
    if (payload != null) {
      _verify(payload, branch);
      request.headers['Content-Type'] = 'application/json';
      request.bodyBytes = utf8.encode(
        jsonEncode({
          ...payload,
          if (payload['action'] == 'submit') 'branch': branch,
        }),
      );
    }
    final response = await _request(
      request,
      write: payload != null,
      seconds: 95,
    );
    final data = response['data'];
    if (data is! WarehouseApiRow) throw _malformed;
    if (!_matches(data, branch)) throw _wrongBranch;
    if (id != null && data['id'] != null && _text(data['id']) != id) {
      throw _malformed;
    }
    return _scopedRow(data, branch);
  }
}
