part of 'main.dart';

/// The forms validate a detached preview. Only server IDs, never IDs assigned
/// while building that preview, may appear in an Oyudent write.
class ConnectedActions {
  ConnectedActions(this.source);
  final ConnectedStock source;

  String _code(String group, String label, {bool optional = false}) {
    if (optional && label.trim().isEmpty) return '';
    final code = source.code(group, label);
    if (code.isEmpty) {
      throw WarehouseApiException(
        'Choose a registered $group from the list. $label',
        'Жагсаалтаас бүртгэлтэй утга сонгоно уу. $label',
      );
    }
    return code;
  }

  Future<String> _generateBarcode(
    String supplierCode,
    String categoryCode,
    Set<String> reserved,
  ) async {
    final code = await source.api.generateBarcode(
      source.scope,
      supplierCode: supplierCode,
      categoryCode: categoryCode,
    );
    if (code.length > 100 || !Barcode128.supports(code)) {
      throw const WarehouseApiException(
        'The generated barcode is invalid. Enter a barcode manually.',
        'Үүсгэсэн баркод буруу байна. Баркодоо гараар оруулна уу.',
      );
    }
    if (!reserved.add(code.toLowerCase())) {
      throw const WarehouseApiException(
        'The generated barcode is already in use. Enter a different barcode.',
        'Үүсгэсэн баркод бүртгэлтэй байна. Өөр баркод оруулна уу.',
      );
    }
    return code;
  }

  Future<List<(String, String)>> saveCatalog(
    List<Variant> variants, {
    required Set<int> automaticBarcodes,
    Product? existing,
    Variant? editing,
  }) async {
    final api = source.api;
    final scope = source.scope;
    final product = variants.first.product;
    var productId = existing == null ? '' : source.productId(existing);
    final variantId = editing == null ? '' : source.variantId(editing);
    if ((existing != null && productId.isEmpty) ||
        (editing != null &&
            (variantId.isEmpty ||
                existing != editing.product ||
                variants.length != 1))) {
      throw _refreshNeeded;
    }
    final codesNeeded = existing == null || automaticBarcodes.isNotEmpty;
    final supplier = codesNeeded
        ? _code('manufacturer', product.manufacturer)
        : '';
    final category = codesNeeded ? _code('category', product.category) : '';
    final country = existing == null
        ? _code('country', product.country, optional: true)
        : '';
    // Validate every tab and image before creating the parent product.
    final fields = <WarehouseApiRow>[];
    final images = <List<List<int>>>[];
    for (final v in variants) {
      fields.add({
        if (editing != null) 'id': variantId,
        'name': v.label,
        // Missing or non-unique source references can have a display-only
        // fallback. Preserve the server's value unless the user changes it.
        if (editing == null || editing.ref != v.ref) 'refNumber': v.ref,
        'barCode': v.barcode,
        'includeInStockReport': v.includeHealth,
        'weight': v.weight,
        'sizeCode': _code('size', v.size, optional: true),
        'colorCode': _code('color', v.color, optional: true),
        'unitCode': _code('unit', v.unit, optional: true),
      });
      images.add([
        for (final photo in v.photos)
          if (!(editing?.photos.contains(photo) ?? false)) base64Decode(photo),
      ]);
    }
    final reserved = {
      for (final v in source.book.variants) ...[
        v.ref.toLowerCase(),
        v.barcode.toLowerCase(),
      ],
      for (final (index, v) in variants.indexed) ...[
        v.ref.toLowerCase(),
        if (!automaticBarcodes.contains(index)) v.barcode.toLowerCase(),
      ],
    };
    for (final index in automaticBarcodes) {
      fields[index]['barCode'] = await _generateBarcode(
        supplier,
        category,
        reserved,
      );
    }
    final saved = <(String, String)>[];
    try {
      if (existing == null) {
        final en = product.descriptionEn, mn = product.descriptionMn;
        productId = await api.saveProduct(scope, {
          'name': product.name,
          'mnName': product.mongolianName,
          'code': product.code,
          'description': mn.isEmpty
              ? en
              : en.isEmpty
              ? mn
              : 'MN: $mn\n\nEN: $en',
          'categoryCode': category,
          'supplierCode': supplier,
          'countryCode': country,
        });
      }
      for (final (i, fieldsForVariant) in fields.indexed) {
        final id = await api.saveVariant(scope, {
          ...fieldsForVariant,
          'productId': productId,
        });
        saved.add((productId, id));
        for (final (n, bytes) in images[i].indexed) {
          await api.uploadImage(
            scope,
            productId: productId,
            variantId: id,
            filename: 'variant-${n + 1}.jpg',
            bytes: bytes,
          );
        }
      }
    } catch (_) {
      if (saved.isNotEmpty || (existing == null && productId.isNotEmpty)) {
        throw WarehouseApiException(
          'Partially saved. Check the product, ${saved.length} saved variants and their photos before continuing.',
          'Зарим мэдээлэл хадгалагдлаа. Бараа болон хадгалсан ${saved.length} хувилбар, зургийг шалгана уу.',
          uncertain: true,
        );
      }
      rethrow;
    }
    return saved;
  }

  /// Group the reviewed lines by variant, MNT prices and expiry, then merge
  /// lots within each warehouse, retaining shelf assignments.
  Future<String> receive(StockBook preview, WarehouseInvoice invoice) async {
    if (invoice.to != source.branch || invoice.transfer) throw _refreshNeeded;
    final items = <String, WarehouseApiRow>{};
    final lotGroups = <String, String>{};
    final byId = {for (final v in source.book.variants) v.id: v};
    for (final (index, line) in invoice.lines.indexed) {
      final local = preview.item(line.itemId).spec;
      final variant = byId[local.id];
      if (variant == null || variant.ref != line.ref) throw _refreshNeeded;
      final productId = source.productId(variant.product);
      final variantId = source.variantId(variant);
      final warehouse = source.warehouseIdForShelf(line.shelf);
      final location = source.locationId(line.shelf);
      if (productId.isEmpty ||
          variantId.isEmpty ||
          warehouse.isEmpty ||
          location.isEmpty) {
        throw WarehouseApiException(
          'Choose a registered variant and shelf on line ${index + 1}.',
          '${index + 1}-р мөрөнд бүртгэлтэй хувилбар, тавиур сонгоно уу.',
        );
      }
      final item = {
        'product_id': productId,
        'product_variant_id': variantId,
        'unit_cost': line.price,
        'net_unit_price': local.salePrice,
        'gross_unit_price': withVat(local.salePrice),
        'expiration_date': line.expiry?.toIso8601String().split('T').first,
      };
      final key = jsonEncode(item);
      final lot = jsonEncode([
        productId,
        variantId,
        warehouse,
        line.lot,
        item['expiration_date'],
      ]);
      if (lotGroups.putIfAbsent(lot, () => key) != key) {
        throw const WarehouseApiException(
          'Use one cost and sale price per lot and warehouse.',
          'Нэг агуулахад ижил цувралын өртөг, зарах үнэ ижил байх ёстой.',
        );
      }
      final group = items.putIfAbsent(
        key,
        () => {...item, 'lines': <WarehouseApiRow>[]},
      );
      final lines = group['lines'] as List<WarehouseApiRow>;
      final match = lines
          .where(
            (row) =>
                row['warehouse_id'] == warehouse &&
                row['batch_number'] == line.lot,
          )
          .firstOrNull;
      final row =
          match ??
          {
            'warehouse_id': warehouse,
            'batch_number': line.lot,
            'include_in_stock_report': local.includeHealth,
            'quantity': 0,
            'placements': <WarehouseApiRow>[],
          };
      if (match == null) lines.add(row);
      row['quantity'] = (row['quantity'] as int) + line.quantity;
      (row['placements'] as List<WarehouseApiRow>).add({
        'location_id': location,
        'quantity': line.quantity.toString(),
      });
    }
    final saved = await source.api.saveReceipt(source.scope, {
      'invoice_number': invoice.number,
      'in_invoice_date': invoice.time.toIso8601String().split('T').first,
      'list': items.values.toList(),
    });
    // Older servers only acknowledge a successful post. Keep that success
    // distinct from an ID we can subsequently verify against the list.
    final data = saved['data'];
    final raw = data is Map
        ? data['in_invoice_id'] ?? data['inInvoiceId'] ?? data['id']
        : saved['in_invoice_id'] ?? saved['inInvoiceId'] ?? saved['id'];
    return raw is String || raw is num ? raw.toString().trim() : '';
  }

  /// Returns the order number the server assigned.
  Future<String> transfer(
    Iterable<({Item item, int quantity, int price})> lines, {
    required String requestId,
    required DateTime day,
    required String note,
  }) async {
    final to = source.branch == Branch.oyudent
        ? Branch.centech
        : Branch.oyudent;
    final buyers = {
      for (final row in await source.api.companies())
        if (directorySite('${row['name']}') == to) '${row['id']}',
    };
    if (buyers.length != 1) {
      throw WarehouseApiException(
        buyers.isEmpty ? 'The receiving company is not in the customer list.' : 'Several customers match the receiving company. Create this transfer in POS.',
        buyers.isEmpty ? 'Хүлээн авах компани харилцагчийн жагсаалтад алга.' : 'Хүлээн авах компани давхар бүртгэлтэй байна. Шилжүүлгийг ПОС дээр хийнэ үү.',
      );
    }
    final items = <String, WarehouseApiRow>{};
    var total = 0;
    for (final line in lines) {
      final row = source.stockData(line.item);
      String id(String key) => '${row[key] ?? ''}'.trim();
      final product = source.productId(line.item.product);
      final variant = source.variantId(line.item.spec);
      final warehouse = source.warehouseIdForItem(line.item);
      final receipt = id('in_invoice_id').isEmpty
          ? id('inInvoiceId')
          : id('in_invoice_id');
      if ([product, variant, warehouse, receipt].any((v) => v.isEmpty)) {
        throw _refreshNeeded;
      }
      total += line.price * line.quantity;
      // One lot can sit on several shelves. The order knows only the lot.
      final item = items.putIfAbsent(
        jsonEncode([product, variant, warehouse, receipt, line.price]),
        () => {
          'productId': product,
          'variantId': variant,
          'warehouseId': warehouse,
          'inInvoiceId': receipt,
          'netUnitPrice': line.price,
          'grossUnitPrice': line.price,
          'quantity': 0,
          'discount': 0,
          'tax': 0,
          'note': '',
        },
      );
      item['quantity'] = (item['quantity'] as int) + line.quantity;
    }
    final date = day.toIso8601String().split('T').first;
    return source.api.createTransfer(source.scope, {
      'requestId': requestId,
      'id': '',
      'invoiceNumber': '',
      'branchId': source.scope,
      'companyId': buyers.single,
      'isVat': false,
      'tax': 0,
      'discount': 0,
      'invoiceDate': date,
      'dueDate': date,
      'total': total,
      'note': note.trim(),
      'items': items.values.toList(),
    });
  }
}

const _refreshNeeded = WarehouseApiException(
  'Refresh this branch and check your selections before submitting.',
  'Илгээхээс өмнө салбарын мэдээллийг шинэчилж, сонголтоо шалгана уу.',
);

Future<T> _savingOnline<T>(
  BuildContext context,
  Workspace w,
  Future<T> Function(ConnectedStock) action, {
  String? progressMessage,
}) async {
  final source = w.remote;
  if (source == null ||
      source.branch != w.branch ||
      w.onlineBusy ||
      w.sending ||
      w.onlineError.isNotEmpty ||
      !w.connected) {
    throw _refreshNeeded;
  }
  final nav = Navigator.of(context);
  final progress = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            gap(16),
            Expanded(
              child: Text(
                progressMessage ??
                    w.t(
                      'Saving to ${w.branchName}…',
                      '${w.branchName} салбарт хадгалж байна…',
                    ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
  unawaited(nav.push(progress));
  w.sending = true;
  try {
    return await action(source);
  } finally {
    w.sending = false;
    if (nav.mounted && progress.isActive) nav.removeRoute(progress);
  }
}

String _submissionError(Workspace w, Object error) =>
    error is WarehouseApiException
    ? error.message(w.mn)
    : w.t(
        'Could not confirm the save. Check the record before retrying.',
        'Хадгалалт баталгаажаагүй. Дахин илгээхийн өмнө шалгана уу.',
      );
