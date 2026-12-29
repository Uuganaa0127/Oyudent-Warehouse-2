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
    Set<String> reserved, {
    String? preferred,
  }) async {
    final api = source.api;
    Future<bool> available(String code) async =>
        reserved.add(code.toLowerCase()) && !await api.lotNumberInUse(code);
    if (preferred != null && await available(preferred)) return preferred;
    String seed = '';
    for (var attempt = 0; attempt < 2; attempt++) {
      seed = await api.generateBarcode(
        source.scope,
        supplierCode: supplierCode,
        categoryCode: categoryCode,
      );
      if (seed.length > 50 || !Barcode128.supports(seed)) {
        throw const WarehouseApiException(
          'The generated lot number is invalid. Enter a lot number manually.',
          'Үүсгэсэн цувралын дугаар буруу байна. Дугаараа гараар оруулна уу.',
        );
      }
      if (await available(seed)) return seed;
    }
    // Some installations keep returning the same sequence value. Keep its
    // supplier prefix, stay within varchar(50), and check each new candidate.
    final random = math.Random.secure();
    final prefix = seed.substring(0, math.min(42, seed.length));
    for (var attempt = 0; attempt < 3; attempt++) {
      final suffix = random.nextInt(100000000).toString().padLeft(8, '0');
      final candidate = '$prefix$suffix';
      if (await available(candidate)) return candidate;
    }
    throw const DuplicateLotNumber();
  }

  Future<List<(String, String)>> saveCatalog(
    List<Variant> variants, {
    required Set<int> automaticBarcodes,
    Set<int> generatedBarcodes = const {},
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
    // Keep numbers already shown on another tab ahead of blank fields.
    final automatic = {...generatedBarcodes, ...automaticBarcodes};
    final codesNeeded = existing == null || automatic.isNotEmpty;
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
      for (final item in source.book.items) item.lot.trim().toLowerCase(),
      for (final v in source.book.variants) ...[
        v.ref.toLowerCase(),
        v.barcode.toLowerCase(),
      ],
      for (final (index, v) in variants.indexed) ...[
        v.ref.toLowerCase(),
        if (!automatic.contains(index)) v.barcode.toLowerCase(),
      ],
    };
    // Validate typed values before creating the parent. Never substitute an
    // automatic lot for a manufacturer's number entered by the operator.
    for (final (i, v) in variants.indexed) {
      if (automatic.contains(i) || v.barcode == editing?.barcode) continue;
      if (v.barcode.length > 50) {
        throw const WarehouseApiException(
          'Use at most 50 characters for a lot number.',
          'Цувралын дугаар 50 хүртэл тэмдэгттэй байна.',
        );
      }
      if (await api.lotNumberInUse(
        v.barcode,
        exceptVariantId: editing == null ? null : variantId,
      )) {
        throw const DuplicateLotNumber();
      }
    }
    for (final index in automatic) {
      fields[index]['barCode'] = await _generateBarcode(
        supplier,
        category,
        reserved,
        preferred: generatedBarcodes.contains(index)
            ? variants[index].barcode
            : null,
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
        Future<String> saveVariant() => api.saveVariant(scope, {
          ...fieldsForVariant,
          'productId': productId,
        });
        String id;
        try {
          id = await saveVariant();
        } on DuplicateLotNumber {
          if (!automatic.contains(i)) rethrow;
          // Another workstation claimed the number between lookup and POST.
          // Retry only this confirmed, rejected variant. Never repeat a parent.
          fieldsForVariant['barCode'] = await _generateBarcode(
            supplier,
            category,
            reserved,
          );
          id = await saveVariant();
        }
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

  Future<String> receive(StockBook preview, WarehouseInvoice invoice) async =>
      (await _receive(preview, invoice)).id;

  /// A lot can span multiple shelves. Allocate its unit cost only after
  /// combining the line totals so a one-tögrög rounding remainder is kept.
  Future<_PostedReceipt> _receive(
    StockBook preview,
    WarehouseInvoice invoice,
  ) async {
    if (invoice.to != source.branch || invoice.transfer) throw _refreshNeeded;
    final lots = <_LotKey, _PostedLot>{};
    final byId = {for (final v in source.book.variants) v.id: v};
    for (final (index, line) in invoice.lines.indexed) {
      final balance = preview.item(line.itemId);
      final local = balance.spec;
      final net = line.netUnitPrice ?? balance.lotSaleNet ?? local.salePrice;
      final gross =
          line.grossUnitPrice ?? (net * (100 + vatPercent) / 100).round();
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
      final key = (productId, variantId, warehouse, line.lot);
      final lot = lots.putIfAbsent(
        key,
        () => _PostedLot(
          net,
          gross,
          receiptDay(line.expiry),
          local.includeHealth,
        ),
      );
      if (lot.net != net ||
          lot.gross != gross ||
          lot.expiry != receiptDay(line.expiry)) {
        throw const WarehouseApiException(
          'Use the same selling price and expiry on every shelf of this lot.',
          'Цувралын бүх тавиур дээр ижил зарах үнэ, дуусах хугацаа оруулна уу.',
        );
      }
      lot.quantity += line.quantity;
      lot.costTotal += line.unitCost == null
          ? line.total
          : line.unitCost! * line.quantity;
      lot.placements.update(
        location,
        (qty) => qty + line.quantity,
        ifAbsent: () => line.quantity,
      );
    }
    final items = <String, WarehouseApiRow>{};
    for (final entry in lots.entries) {
      final (product, variant, warehouse, batch) = entry.key;
      final lot = entry.value;
      final item = {
        'product_id': product,
        'product_variant_id': variant,
        'net_unit_price': lot.net,
        'gross_unit_price': lot.gross,
        'unit_cost': lot.unitCost,
        'expiration_date': lot.expiry.isEmpty ? null : lot.expiry,
      };
      final group = items.putIfAbsent(
        jsonEncode(item),
        () => {...item, 'lines': <WarehouseApiRow>[]},
      );
      (group['lines'] as List<WarehouseApiRow>).add({
        'warehouse_id': warehouse,
        'batch_number': batch,
        'include_in_stock_report': lot.include,
        'quantity': lot.quantity,
        'placements': [
          for (final place in lot.placements.entries)
            {'location_id': place.key, 'quantity': place.value.toString()},
        ],
      });
    }
    final saved = await source.api.saveReceipt(source.scope, {
      'invoice_number': invoice.number,
      'in_invoice_date': receiptDay(invoice.time),
      'list': items.values.toList(),
    });
    return _PostedReceipt(saved['id'], receiptDay(invoice.time), lots);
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
      final stock = source.stockId(line.item);
      if ([product, variant, warehouse, receipt, stock].any((v) => v.isEmpty)) {
        throw _refreshNeeded;
      }
      final lot = TransferLot(
        stockId: stock,
        receiptId: receipt,
        batch: line.item.lot.trim(),
        expiry: receiptDay(line.item.expiry),
      );
      final marker = lot.note;
      if (TransferLot.parse(marker) == null) {
        throw const WarehouseApiException(
          'The lot details are missing or too long for the order. Check the source receipt.',
          'Цувралын мэдээлэл дутуу эсвэл хэт урт байна. Орлогын падааныг шалгана уу.',
        );
      }
      total += line.price * line.quantity;
      // Several shelves may share a stock ID. A receipt can contain many lots.
      final item = items.putIfAbsent(
        jsonEncode([product, variant, warehouse, marker, line.price]),
        () => {
          'productId': product,
          'variantId': variant,
          'warehouseId': warehouse,
          ...lot.fields,
          'netUnitPrice': line.price,
          'grossUnitPrice': line.price,
          'quantity': 0,
          'discount': 0,
          'tax': 0,
          'note': marker,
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
