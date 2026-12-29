part of 'main.dart';

/// Warehouse 1.7.3 returned both a relative image path and nested image lists.
/// Only the two known HTTPS origins are eligible for anonymous thumbnails.
Uri? catalogImageUri(Object? value, [int depth = 0]) {
  if (depth > 5) return null;
  if (value is List || value is Map) {
    final children = value is List
        ? value
        : [
            for (final field in [
              'images',
              'image',
              'image_path',
              'main_image',
              if (depth > 0) ...['url', 'image_url', 'imageUrl', 'path', 'src'],
            ])
              (value as Map)[field],
          ];
    for (final child in children) {
      final uri = catalogImageUri(child, depth + 1);
      if (uri != null) return uri;
    }
    return null;
  }
  if (value is! String || value.trim().isEmpty) return null;
  final parsed = Uri.tryParse(value.trim());
  if (parsed == null ||
      parsed.path.isEmpty ||
      parsed.hasQuery ||
      parsed.hasFragment ||
      parsed.userInfo.isNotEmpty) {
    return null;
  }
  final uri = Uri.https('admin.oyudent.com').resolveUri(parsed);
  if (uri.scheme != 'https' ||
      uri.port != 443 ||
      !const {'admin.oyudent.com', 'api.oyudent.com'}.contains(uri.host)) {
    return null;
  }
  return uri;
}

class _CatalogThumbnail extends StatefulWidget {
  _CatalogThumbnail(this.source, this.url, this.size, this.fallback)
    : super(key: ValueKey((source, url)));
  final ConnectedStock source;
  final Uri url;
  final double size;
  final Widget fallback;

  @override
  State<_CatalogThumbnail> createState() => _CatalogThumbnailState();
}

class _CatalogThumbnailState extends State<_CatalogThumbnail> {
  static final cache = Expando<Map<Uri, Future<Uint8List?>>>();
  ScrollPosition? scrolling;
  Uint8List? bytes;
  bool requested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (requested) return;
    scrolling?.removeListener(check);
    scrolling = Scrollable.maybeOf(context)?.position;
    scrolling?.addListener(check);
    WidgetsBinding.instance.addPostFrameCallback((_) => check());
  }

  @override
  void dispose() {
    scrolling?.removeListener(check);
    super.dispose();
  }

  // Skip rows in the scroll cache until they approach the viewport.
  void check() async {
    if (!mounted || requested) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final top = box.localToGlobal(Offset.zero).dy;
    if (top < -150 || top > MediaQuery.sizeOf(context).height + 150) return;
    requested = true;
    scrolling?.removeListener(check);
    final images = cache[widget.source] ??= {};
    if (images.length >= 64) images.remove(images.keys.first);
    final data = await images.putIfAbsent(widget.url, () => load(widget.url));
    if (mounted && data != null) setState(() => bytes = data);
  }

  static Future<Uint8List?> load(Uri uri) async {
    const limit = 5 * 1024 * 1024, timeout = Duration(seconds: 10);
    final client = http.Client();
    ui.Codec? decoder;
    ui.Image? image;
    try {
      final request = http.Request('GET', uri)..followRedirects = false;
      final response = await client.send(request).timeout(timeout);
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > limit ||
          !(response.headers['content-type'] ?? '').startsWith('image/')) {
        return null;
      }
      var count = 0;
      final stream = http.ByteStream(
        response.stream.map((chunk) {
          count += chunk.length;
          if (count > limit) throw const FormatException();
          return chunk;
        }),
      );
      final body = await stream.toBytes().timeout(timeout);
      decoder = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(body),
        getTargetSize: (width, height) {
          if (width * height > 80000000) throw const FormatException();
          return width >= height
              ? ui.TargetImageSize(width: math.min(112, width))
              : ui.TargetImageSize(height: math.min(112, height));
        },
      );
      image = (await decoder.getNextFrame()).image;
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } catch (_) {
      return null;
    } finally {
      client.close();
      image?.dispose();
      decoder?.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => bytes == null
      ? widget.fallback
      : ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: Image.memory(
            bytes!,
            width: widget.size,
            height: widget.size,
            fit: BoxFit.contain,
          ),
        );
}

// ExpansionTile mounts this only after a user opens the product. Do not
// request missing variants for every search result or every scroll event.
class _LoadProductVariants extends StatefulWidget {
  const _LoadProductVariants(this.w, this.product);
  final Workspace w;
  final Product product;

  @override
  State<_LoadProductVariants> createState() => _LoadProductVariantsState();
}

class _LoadProductVariantsState extends State<_LoadProductVariants> {
  late Future<void> request = widget.w.ensureVariants(widget.product);

  @override
  Widget build(BuildContext context) {
    final w = widget.w;
    return FutureBuilder<void>(
      future: request,
      builder: (_, snapshot) {
        if (snapshot.hasError) {
          final error = snapshot.error;
          return Column(
            children: [
              Text(
                error is WarehouseApiException
                    ? error.message(w.mn)
                    : w.t(
                        'Could not load variants.',
                        'Хувилбаруудыг татаж чадсангүй.',
                      ),
              ),
              TextButton.icon(
                onPressed: () => setState(() {
                  request = w.ensureVariants(widget.product);
                }),
                icon: const Icon(Icons.refresh),
                label: Text(w.t('Retry', 'Дахин оролдох')),
              ),
            ],
          );
        }
        return const LinearProgressIndicator();
      },
    );
  }
}

// A variant may span shelves and several received batches. Use its catalog
// number only when the selected branch has no recorded lot for that variant.
Set<String> _catalogLots(Variant variant, Iterable<Item> holdings) {
  final codes = {
    for (final item in holdings)
      if (item.lot.trim().isNotEmpty) item.lot.trim(),
  };
  if (codes.isEmpty && variant.barcode.trim().isNotEmpty) {
    codes.add(variant.barcode.trim());
  }
  return codes;
}

extension _FullCatalog on _HomeState {
  Widget _catalogPhoto(
    List<Variant> specs,
    Map<String, List<Item>> lots, {
    required bool product,
    Product? parent,
  }) {
    final first = specs.firstOrNull;
    final owner = parent ?? first!.product;
    final size = product ? 40.0 : 42.0;
    if (first != null && first.photos.isNotEmpty) {
      return _Photo(first.photos.first, size: size);
    }
    final fallback = tileIcon(
      product ? Icons.inventory_2_outlined : Icons.add_a_photo_outlined,
      indigo,
    );
    final source = w.remote;
    if (source == null) return fallback;
    Uri? url = product ? catalogImageUri(source.productData(owner)) : null;
    for (final spec in specs) {
      if (url != null) break;
      url = catalogImageUri(source.variantData(spec));
      for (final row in lots[spec.id] ?? const <Item>[]) {
        if (url != null) break;
        url = catalogImageUri(source.stockData(row));
      }
    }
    url ??= catalogImageUri(source.productData(owner));
    return url == null
        ? fallback
        : _CatalogThumbnail(source, url, size, fallback);
  }

  Widget catalogBrandFilter() => _BrandFilter(
    w,
    'catalog-brand',
    catalogBrand,
    w.choices('manufacturer').map((o) => o.value),
    (v) => update(() {
      catalogBrand = v;
      openProduct = null;
    }),
  );
  Widget catalogHeader(double width) {
    final compact = width < 620;
    final count = w.pendingProducts.length;
    final requests = OutlinedButton(
      key: const ValueKey('product-requests'),
      onPressed: _showRequests,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.inbox_outlined, size: 19),
            gap(7),
            Text(
              compact
                  ? t('Requests', 'Хүсэлт')
                  : t('Product requests', 'Барааны хүсэлт'),
            ),
            gap(7),
            badge('$count', count == 0 ? muted : indigo),
          ],
        ),
      ),
    );
    final create = primary(
      t('Add product', 'Бараа нэмэх'),
      Icons.add_rounded,
      addProduct,
    );
    final title = pageTitle(section);
    if (compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label(title, size: 25, weight: FontWeight.w700),
          gap(12),
          Row(
            children: [
              Expanded(child: requests),
              gap(9),
              Expanded(child: create),
            ],
          ),
        ],
      );
    }
    return titleRow(
      title,
      Row(
        mainAxisSize: MainAxisSize.min,
        children: [requests, gap(10), create],
      ),
    );
  }

  /// The catalog is shared between branches. Only stock, lots and requests
  /// on this page are scoped to the selected branch.
  Widget allProducts(double width) {
    String mnName(Product p) =>
        (w.remote?.catalogMongolianName(p) ?? p.mongolianName).trim();
    final words = _searchWords(query);
    final selectedBrand = brandKey(catalogBrand);
    final holdings = <String, List<Item>>{};
    for (final i in w.items) {
      (holdings[i.spec.id] ??= []).add(i);
    }
    final specsByProduct = <Product, List<Variant>>{};
    for (final spec in w.book.variants) {
      (specsByProduct[spec.product] ??= []).add(spec);
    }
    // An entry can be valid even if /product/list omitted its variants.
    final rows = <Product, List<Variant>>{};
    for (final p in w.book.products) {
      if (selectedBrand.isNotEmpty &&
          brandKey(p.manufacturer) != selectedBrand) {
        continue;
      }
      final variants = specsByProduct[p] ?? const <Variant>[];
      if (words.isEmpty) {
        rows[p] = variants;
        continue;
      }
      final title = [
        p.name,
        mnName(p),
        p.manufacturer,
        p.code,
        p.category,
      ].join(' ').toLowerCase();
      if (words.every(title.contains)) {
        rows[p] = variants;
        continue;
      }
      for (final v in variants) {
        final text = [
          title,
          v.ref,
          v.barcode,
          v.label,
          v.color,
          v.size,
          v.weight,
          v.unit,
          for (final i in holdings[v.id] ?? const <Item>[])
            '${i.lot} ${i.shelf}',
        ].join(' ').toLowerCase();
        if (words.every(text.contains)) (rows[p] ??= []).add(v);
      }
    }
    final header = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        catalogHeader(width),
        gap(7),
        Text(
          t(
            'Every registered variant, including products awaiting their first receipt. Stock is shown for ${w.branchName}.',
            'Орлого аваагүй хувилбаруудыг багтаасан бүртгэлтэй бүх бараа. ${w.branchName} салбарын үлдэгдлийг харуулна.',
          ),
          style: txt(13, FontWeight.w400, muted),
        ),
        gap(18),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          runSpacing: 10,
          children: [
            label(
              t('${rows.length} products', '${rows.length} бараа'),
              size: 13,
              color: muted,
              weight: FontWeight.w700,
            ),
            SizedBox(
              width: width < 570 ? width : 235,
              child: catalogBrandFilter(),
            ),
          ],
        ),
        if (rows.isEmpty)
          empty(
            t('No matching products', 'Тохирох бараа олдсонгүй'),
            reset: () => go(_Page.products),
          ),
      ],
    );
    return catalogRows(width, header, rows.entries, (entry) {
      final p = entry.key;
      final specs = entry.value;
      final needsVariants = w.remote?.needsVariantsFor(p) == true;
      final available = w.remote?.stockAvailable != false;
      final mn = mnName(p);
      final showMnFirst = w.mn && mn.isNotEmpty;
      final secondary = showMnFirst ? p.name : mn;
      final compact = width < 720;
      final codes = <String>{
        for (final variant in specs)
          ..._catalogLots(
            variant,
            available ? holdings[variant.id] ?? const [] : const [],
          ),
      };
      final lotText = codes.isEmpty
          ? '—'
          : [
              codes.take(3).join(', '),
              if (codes.length > 3) '+${codes.length - 3}',
            ].join('  ');
      final lotSummary = Tooltip(
        message: codes.join(', '),
        child: Text(
          compact ? '${w.barcodeLotLabel}  $lotText' : lotText,
          key: ValueKey('catalog-lots-${p.id}'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: txt(13, FontWeight.w700, codes.isEmpty ? muted : teal),
        ),
      );
      final editLabel = t('Edit product', 'Бараа засах');
      final editKey = ValueKey('edit-product-${p.id}');
      final qty = specs.fold<int>(
        0,
        (s, v) =>
            s + (holdings[v.id] ?? <Item>[]).fold<int>(0, (a, i) => a + i.qty),
      );
      return Padding(
        key: ValueKey((p, words.isNotEmpty)),
        padding: const EdgeInsets.only(top: 10),
        child: Panel(
          ExpansionTile(
            key: ValueKey('catalog-${p.id}'),
            initiallyExpanded:
                openProduct == p.id || (words.isNotEmpty && !needsVariants),
            tilePadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 3,
            ),
            shape: const Border(),
            leading: width < 445
                ? null
                : _catalogPhoto(specs, holdings, product: true, parent: p),
            title: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label(
                        showMnFirst ? mn : p.name,
                        weight: FontWeight.w700,
                        lines: 2,
                        size: 15,
                      ),
                      if (secondary.isNotEmpty && mn != p.name) ...[
                        gap(2),
                        label(secondary, size: 14, lines: 2),
                      ],
                      if (!compact) gap(4),
                      label(
                        [
                          p.manufacturer,
                          w.category(p.category),
                          if (needsVariants && specs.isEmpty)
                            t(
                              'Open to load variants',
                              'Хувилбаруудыг татахын тулд нээнэ үү',
                            )
                          else
                            t(
                              specs.length == 1
                                  ? '1 variant'
                                  : '${specs.length} variants',
                              '${specs.length} хувилбар',
                            ),
                          if (available) t('$qty in stock', 'Үлдэгдэл $qty'),
                        ].where((s) => s.isNotEmpty).join('  ·  '),
                        color: muted,
                        size: 12,
                        lines: 2,
                      ),
                    ],
                  ),
                ),
                gap(10),
                if (compact)
                  IconButton(
                    key: editKey,
                    tooltip: editLabel,
                    onPressed: () => editProduct(p),
                    icon: Icon(Icons.edit_outlined, size: 19, color: indigo),
                  )
                else ...[
                  SizedBox(
                    width: math.min(310, width * .27),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        label(w.barcodeLotLabel, color: muted, size: 12),
                        gap(3),
                        lotSummary,
                      ],
                    ),
                  ),
                  gap(10),
                  TextButton.icon(
                    key: editKey,
                    onPressed: () => editProduct(p),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(editLabel),
                  ),
                ],
              ],
            ),
            subtitle: compact
                ? Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: lotSummary,
                  )
                : null,
            children: [
              Divider(height: 1, color: line),
              if (needsVariants)
                _LoadProductVariants(w, p)
              else
                TextButton.icon(
                  key: ValueKey('variant-ADD-${p.id}'),
                  onPressed: () => addVariant(p),
                  icon: const Icon(Icons.add_rounded),
                  label: Text(t('Add variant', 'Хувилбар нэмэх')),
                ),
              WarehousePages(
                w: w,
                id: 'catalog-variants-${p.id}',
                rows: specs,
                resetKey: (p.id, query),
                builder: (page) => Column(
                  children: [
                    for (final v in page)
                      _catalogVariant(v, holdings[v.id] ?? [], width),
                  ],
                ),
              ),
            ],
          ),
          pad: 4,
        ),
      );
    });
  }

  Widget _catalogVariant(Variant v, List<Item> lots, double width) {
    final quantity = lots.fold<int>(0, (s, i) => s + i.qty);
    final available = w.remote?.stockAvailable != false;
    final numbers = _catalogLots(v, available ? lots : const []);
    final codes = numbers.isEmpty ? '—' : numbers.join(', ');
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: line)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              IconButton(
                key: ValueKey('catalog-photos-${v.id}'),
                tooltip: t('Manage photos', 'Зураг засах'),
                onPressed: () => editVariantPhotos(v),
                icon: _catalogPhoto([v], {v.id: lots}, product: false),
              ),
              gap(8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    label(
                      v.label == 'Standard' ? t('Standard', 'Үндсэн') : v.label,
                      weight: FontWeight.w700,
                      lines: 2,
                    ),
                    gap(4),
                    SelectableText(
                      'REF ${v.ref}   ·   ${w.barcodeLotLabel}  $codes',
                      style: txt(13, FontWeight.w500, muted),
                    ),
                    gap(4),
                    label(
                      !available
                          ? t(
                              'Stock unavailable',
                              'Үлдэгдэл түр харагдахгүй байна',
                            )
                          : lots.isEmpty
                          ? t(
                              'No stock recorded at ${w.branchName}',
                              '${w.branchName} салбарт үлдэгдэл бүртгэгдээгүй',
                            )
                          : lots.map((l) => l.shelf).toSet().join(' · '),
                      color: muted,
                      size: 12,
                      lines: 2,
                    ),
                  ],
                ),
              ),
              gap(6),
              if (available)
                badge(nf.format(quantity), quantity > 0 ? teal : muted),
            ],
          ),
          gap(7),
          CheckboxListTile(
            key: ValueKey('health-${v.id}'),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(
              t(
                'Include in health organization reports',
                'Эрүүл мэндийн байгууллагад илгээх тайланд оруулах',
              ),
              style: txt(13),
            ),
            value: v.includeHealth,
            onChanged: w.connected
                ? null
                : (value) {
                    w.book.setHealth(v, value == true);
                    w.commit();
                  },
          ),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                key: ValueKey('edit-variant-${v.id}'),
                onPressed: () => editVariant(v),
                icon: const Icon(Icons.edit_outlined, size: 17),
                label: Text(t('Edit variant', 'Хувилбар засах')),
              ),
              TextButton.icon(
                key: ValueKey('label-${v.id}'),
                onPressed: () => showBarcodeLabel(context, w, v),
                icon: const Icon(Icons.print_outlined, size: 17),
                label: Text(
                  t('Lot number / QR label', 'Цувралын дугаар / QR хэвлэх'),
                ),
              ),
              TextButton.icon(
                key: ValueKey('receive-${v.id}'),
                onPressed: () => receiveVariant(v),
                icon: const Icon(Icons.move_to_inbox_outlined, size: 17),
                label: Text(t('Receive', 'Орлого авах')),
              ),
              TextButton.icon(
                key: ValueKey('count-${v.id}'),
                onPressed: () => go(_Page.count, _Filter.all, null, v.id),
                icon: const Icon(Icons.fact_check_outlined, size: 17),
                label: Text(t('Count', 'Тоолох')),
              ),
              if (lots.isNotEmpty)
                TextButton.icon(
                  key: ValueKey('stock-${v.id}'),
                  onPressed: () {
                    go(_Page.inventory);
                    search.text = v.ref;
                    searchFor(v.ref);
                  },
                  icon: const Icon(Icons.shelves, size: 17),
                  label: Text(t('View lots', 'Цуврал харах')),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> receiveVariant(Variant variant) async {
    final result = await showDialog<WarehouseInvoice>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _ReceiptForm(w, variant: variant),
    );
    if (!mounted || result == null) return;
    go(_Page.receipts);
    tell('${t("Receipt saved", "Орлого хадгаллаа")}  ·  ${result.number}');
  }

  Widget _requestList(List<ProductRequest> entries, BuildContext picker) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          label(
            '${w.branchName}  ·  ${t("From stock count", "Тооллогын хүсэлт")}',
            weight: FontWeight.w700,
            color: indigo,
          ),
          gap(8),
          if (entries.isEmpty)
            Text(
              t('No pending registration requests.', 'Бүртгэх хүсэлт алга.'),
              style: txt(14, FontWeight.w400, muted),
            ),
          WarehousePages(
            w: w,
            id: 'registration-requests',
            rows: entries,
            resetKey: w.branch,
            builder: (page) => Column(
              children: [
                for (final request in page) ...[
                  if (page.first != request) Divider(height: 12, color: line),
                  InkWell(
                    key: ValueKey('request-${request.id}'),
                    borderRadius: radius(8),
                    onTap: () => Navigator.pop(picker, request),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      child: Row(
                        children: [
                          if (request.photos.isNotEmpty)
                            _Photo(request.photos.first, size: 50)
                          else
                            tileIcon(Icons.markunread_mailbox_outlined, indigo),
                          gap(12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                label(
                                  request.name.isEmpty
                                      ? t(
                                          'Unregistered product',
                                          'Бүртгэлгүй бараа',
                                        )
                                      : request.name,
                                  weight: FontWeight.w700,
                                  lines: 2,
                                ),
                                gap(3),
                                label(
                                  [
                                    date(request.time),
                                    request.note,
                                  ].where((v) => v.isNotEmpty).join(' · '),
                                  size: 12,
                                  color: muted,
                                  lines: 2,
                                ),
                              ],
                            ),
                          ),
                          gap(4),
                          label(
                            t('Register', 'Бүртгэх'),
                            size: 13,
                            color: indigo,
                            weight: FontWeight.w700,
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            color: indigo,
                            size: 18,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      );

  Future<void> _showRequests() async {
    final entries = w.pendingProducts;
    final choice = await showDialog<ProductRequest>(
      context: context,
      builder: (c) => _Sheet(
        title: t('Registration requests', 'Бүртгүүлэх хүсэлт'),
        child: _requestList(entries, c),
      ),
    );
    if (mounted && choice != null && choice.branch == w.branch) {
      await addProduct(request: choice);
    }
  }
}
