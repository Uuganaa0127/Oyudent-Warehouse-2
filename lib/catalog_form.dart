part of 'main.dart';

/// Draft values outlive the active tab. Stock isn't touched until all variants
/// pass validation, including the ones that are not currently visible.
class _Fields {
  final _fields = <String, TextEditingController>{};
  TextEditingController field(String key, [String initial = '']) =>
      _fields.putIfAbsent(key, () => TextEditingController(text: initial));
  String get(String key) => _fields[key]?.text.trim() ?? '';
  Map<String, String> get values => {
    for (final entry in _fields.entries)
      if (entry.value.text.isNotEmpty) entry.key: entry.value.text,
  };

  void restore(Map fields) {
    for (final entry in fields.entries) {
      if (entry.key is String && entry.value is String) {
        field(entry.key).text = entry.value;
      }
    }
  }

  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
  }
}

class _VariantDraft extends _Fields {
  _VariantDraft([VariantInput? initial]) {
    if (initial == null) return;
    field('variant', initial.label);
    field('ref', initial.ref);
    field('barcode', initial.barcode);
    field('size', initial.size);
    field('color', initial.color);
    field('weight', initial.weight);
    field('unit', initial.unit);
    includeHealth = initial.includeHealth;
    photos.addAll(initial.photos);
  }
  final photos = <String>[];
  bool includeHealth = false;
  bool generatedLot = false;
  int retainedPrice = 0;

  _VariantDraft.fromDraft(Map data) {
    restore(data['fields']);
    includeHealth = data['health'] == true;
    generatedLot = data['generatedLot'] == true;
    if (data['photos'] is List) {
      photos.addAll((data['photos'] as List).whereType<String>());
    }
  }

  Map<String, dynamic> snapshot() => {
    'fields': values,
    'health': includeHealth,
    if (generatedLot) 'generatedLot': true,
    'photos': photos.toList(),
  };

  VariantInput toInput(String ref, [String barcode = '']) => VariantInput(
    label: get('variant'),
    ref: ref,
    barcode: barcode,
    salePrice: retainedPrice,
    includeHealth: includeHealth,
    size: get('size'),
    color: get('color'),
    weight: get('weight'),
    unit: get('unit'),
    photos: photos,
  );
}

/// All manually entered identifiers across the open tabs take precedence over
/// automatic codes. Use the same routine for preview and save.
List<VariantInput> _catalogInputs(StockBook book, List<_VariantDraft> drafts) {
  final reserved = {
    for (final d in drafts) ...[d.get('ref'), d.get('barcode')],
  };
  final result = <VariantInput>[];
  for (final d in drafts) {
    final ref = d.get('ref').isEmpty ? book.nextRef(reserved) : d.get('ref');
    final barcode = d.get('barcode').isEmpty
        ? book.nextBarcode(reserved)
        : d.get('barcode');
    reserved
      ..add(ref)
      ..add(barcode);
    result.add(d.toInput(ref, barcode));
  }
  return result;
}

class _CatalogDialog extends StatefulWidget {
  const _CatalogDialog(
    this.w, {
    this.product,
    this.request,
    this.editing,
    this.initialName = '',
    this.initialManufacturer = '',
    this.lockManufacturer = false,
    this.initialMnName = '',
    this.initialEn = '',
    this.initialMn = '',
    this.initialVariant,
    this.additionalVariants = const [],
    this.draftSource = '',
  });
  final Workspace w;
  final Product? product;
  final ProductRequest? request;
  final Variant? editing;
  final String initialName,
      initialManufacturer,
      initialMnName,
      initialEn,
      initialMn;
  final VariantInput? initialVariant;
  final List<VariantInput> additionalVariants;
  final String draftSource;
  final bool lockManufacturer;
  @override
  State<_CatalogDialog> createState() => _CatalogDialogState();
}

class _CatalogDialogState extends State<_CatalogDialog> {
  var info = _Fields();
  final _options = <String, List<CatalogOption>>{};
  final area = ScrollController();
  final variantsKey = GlobalKey();
  final drafts = <_VariantDraft>[];
  late final String draftKey;
  bool resumed = false;
  int index = 0;
  bool busy = false, extra = false, submitted = false;
  String category = StockBook.categories.first;
  String? error;
  Product? existing;
  _VariantDraft get current => drafts[index];
  Workspace get w => widget.w;
  bool get newProduct => existing == null;
  bool get brandLocked =>
      widget.lockManufacturer && widget.initialManufacturer.trim().isNotEmpty;
  String get selectedBrand => brandLocked
      ? widget.initialManufacturer.trim()
      : info.get('manufacturer');
  bool fitsBrand(Product? product) =>
      product == null ||
      !brandLocked ||
      sameBrand(product.manufacturer, selectedBrand);
  String t(String en, String mn) => w.t(en, mn);
  @override
  void initState() {
    super.initState();
    final seed = widget.initialVariant;
    final scope = switch (widget) {
      _CatalogDialog(editing: final v?) => 'edit:${v.id}',
      _CatalogDialog(request: final r?) => 'request:${r.id}',
      _ when seed != null =>
        'invoice:${jsonEncode([widget.draftSource, widget.product?.id, widget.initialName, widget.initialManufacturer, seed.ref, seed.label])}',
      _CatalogDialog(product: final p?) => 'add:${p.id}',
      _CatalogDialog(draftSource: 'count') => 'count-new',
      _ => 'new',
    };
    // Pre-filled invoice and AI drafts already include the brand in their
    // existing key. Keep those keys so unfinished registrations still reopen.
    // A blank form from a receipt must never reuse a standalone product draft.
    final contextKey = brandLocked && !scope.startsWith('invoice:')
        ? 'brand:${jsonEncode([brandKey(widget.initialManufacturer), widget.draftSource])}:'
        : '';
    draftKey = 'catalog:${w.branch.name}:$contextKey$scope';
    final data = w.drafts[draftKey];
    if (data is Map && _restore(data)) {
      resumed = true;
    } else {
      _prefill();
    }
  }

  void _prefill() {
    existing = widget.editing?.product ?? widget.product;
    category = w.categories.firstOrNull ?? '';
    final request = widget.request;
    final first = _VariantDraft(
      widget.editing?.catalogInput ?? widget.initialVariant,
    );
    info.field('name', request?.name ?? widget.initialName);
    info.field('manufacturer', widget.initialManufacturer.trim());
    info.field('mnName', widget.initialMnName);
    info.field('en', widget.initialEn);
    info.field('mn', widget.initialMn);
    extra = widget.initialEn.isNotEmpty || widget.initialMn.isNotEmpty;
    if (request != null) {
      first.photos.addAll(request.photos);
    }
    drafts.add(first);
    drafts.addAll(widget.additionalVariants.map(_VariantDraft.new));
  }

  bool _restore(Map data) {
    final tabs = data['variants'];
    if (data['info'] is! Map ||
        tabs is! List ||
        tabs.isEmpty ||
        tabs.any((tab) => tab is! Map || tab['fields'] is! Map) ||
        (widget.editing != null && tabs.length != 1)) {
      return false;
    }
    final productId = data['product'];
    existing = widget.editing?.product ?? widget.product;
    if (productId != null && existing == null) {
      // A new registration may have been switched to "Use existing product".
      existing = w.book.products.where((p) => p.id == productId).firstOrNull;
    }
    if (existing?.id != productId || !fitsBrand(existing)) return false;
    info.restore(data['info']);
    if (brandLocked) info.field('manufacturer').text = selectedBrand;
    category = w.categories.contains(data['category'])
        ? data['category']
        : (w.categories.firstOrNull ?? '');
    extra = data['extra'] == true;
    drafts.addAll(tabs.map((tab) => _VariantDraft.fromDraft(tab)));
    final active = data['active'];
    if (active is int && active >= 0 && active < drafts.length) index = active;
    return true;
  }

  void _saveDraft() {
    w.saveDraft(draftKey, {
      'product': existing?.id,
      'info': info.values,
      'category': category,
      'extra': extra,
      'variants': [for (final d in drafts) d.snapshot()],
      'active': index,
    });
  }

  void _change(VoidCallback apply) {
    setState(apply);
    _saveDraft();
  }

  void _discardDraft() {
    FocusScope.of(context).unfocus();
    final old = [info, ...drafts];
    setState(() {
      info = _Fields();
      drafts.clear();
      resumed = extra = false;
      index = 0;
      error = null;
      _prefill();
    });
    w.saveDraft(draftKey, null);
    w.flushDrafts();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final fields in old) {
        fields.dispose();
      }
    });
  }

  @override
  void dispose() {
    area.dispose();
    info.dispose();
    for (final draft in drafts) {
      draft.dispose();
    }
    super.dispose();
  }

  void select(int next) {
    FocusScope.of(context).unfocus();
    _change(() {
      index = next;
      error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final anchor = variantsKey.currentContext;
      if (anchor != null) {
        Scrollable.ensureVisible(
          anchor,
          duration: const Duration(milliseconds: 180),
          alignment: 0,
        );
      }
    });
  }

  void remove() {
    if (drafts.length <= 1 || busy) return;
    final old = drafts.removeAt(index);
    select(math.max(0, index - 1));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old.dispose();
    });
  }

  Product? get duplicate => newProduct
      ? w.book.catalogProduct(info.get('name'), category, selectedBrand)
      : null;

  Future<void> _generateIdentifier(String field) async {
    if (busy || submitted) return;
    final draft = current;
    final inputs = _catalogInputs(w.book, drafts);
    // Reserve sibling previews as well as manual values so generating a code
    // on any tab keeps the others stable. The first tap accepts its hint.
    final reserved = <String>{
      for (final (i, input) in inputs.indexed) ...[
        if (i != index || field != 'ref' || draft.get(field).isNotEmpty)
          input.ref.toLowerCase(),
        if (i != index || field != 'barcode' || draft.get(field).isNotEmpty)
          input.barcode.toLowerCase(),
      ],
    };
    final source = w.remote;
    try {
      final String code;
      if (field == 'ref') {
        code = w.book.nextRef(reserved);
      } else if (!w.connected) {
        code = w.book.nextBarcode(reserved);
      } else {
        final brand = existing?.manufacturer ?? selectedBrand;
        final group = existing?.category ?? category;
        if (brand.isEmpty || group.isEmpty) {
          setState(
            () => error = t(
              'Select a brand and category to generate a lot number.',
              'Цувралын дугаар үүсгэхийн тулд брэнд, ангиллаа сонгоно уу.',
            ),
          );
          return;
        }
        setState(() => busy = true);
        code = await _savingOnline(
          context,
          w,
          (stock) {
            final actions = ConnectedActions(stock);
            return actions._generateBarcode(
              actions._code('manufacturer', brand),
              actions._code('category', group),
              {
                ...reserved,
                for (final item in stock.book.items)
                  item.lot.trim().toLowerCase(),
                for (final variant in stock.book.variants) ...[
                  variant.ref.toLowerCase(),
                  variant.barcode.toLowerCase(),
                ],
              },
            );
          },
          progressMessage: t(
            'Checking lot number…',
            'Цувралын дугаарыг шалгаж байна…',
          ),
        );
        if (!mounted || w.remote != source) return;
      }
      _change(() {
        if (field == 'barcode') draft.generatedLot = true;
        draft.field(field).value = TextEditingValue(
          text: code,
          selection: TextSelection.collapsed(offset: code.length),
        );
        error = null;
      });
    } on InvoiceSignInExpired {
      if (source == w.remote) w.signOut();
    } catch (e) {
      if (!mounted || source != w.remote) return;
      setState(
        () => error = e is WarehouseApiException
            ? e.message(w.mn)
            : t(
                'Could not generate a code. Enter it manually or try again.',
                'Код үүсгэж чадсангүй. Гараар оруулах эсвэл дахин оролдоно уу.',
              ),
      );
    } finally {
      if (mounted && busy) setState(() => busy = false);
    }
  }

  Future<void> submit() async {
    if (busy || submitted) return;
    if (!fitsBrand(existing)) {
      setState(
        () => error = t(
          'Return to the invoice and select a product from $selectedBrand.',
          'Падаан руу буцаж $selectedBrand брэндийн бараа сонгоно уу.',
        ),
      );
      return;
    }
    if (newProduct && info.get('name').isEmpty) {
      setState(
        () =>
            error = t('Enter the product name.', 'Барааны нэрийг оруулна уу.'),
      );
      area.animateTo(
        0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
      return;
    }
    if (duplicate != null) {
      setState(
        () => error = t(
          'Already registered. Choose “Use existing product” to add these variants.',
          'Бараа бүртгэлтэй байна. Хувилбараа нэмэхийн тулд “Бүртгэлтэй барааг сонгох” дээр дарна уу.',
        ),
      );
      area.animateTo(
        0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
      return;
    }
    // A single edit validates atomically on the existing object. Multi-tab
    // creation needs a copy to allow a later invalid tab to roll back.
    final editing = widget.editing;
    final copy = editing == null || w.connected
        ? w.book.catalogPreview(editing: editing)
        : w.book;
    Product? p = existing == null
        ? null
        : copy.products.firstWhere((it) => it.id == existing!.id);
    if (editing != null) drafts.first.retainedPrice = editing.salePrice;
    final inputs = _catalogInputs(w.book, drafts);
    final created = <Variant>[];
    var active = 0;
    try {
      for (; active < drafts.length; active++) {
        final v = inputs[active];
        final Variant spec;
        if (editing != null) {
          spec = copy.updateCatalogVariant(
            spec: w.connected
                ? copy.variants.singleWhere((v) => v.id == editing.id)
                : editing,
            input: v,
          );
        } else if (p == null) {
          spec = copy.registerCatalog(
            name: info.get('name'),
            category: category,
            manufacturer: selectedBrand,
            country: info.get('country'),
            mongolianName: info.get('mnName'),
            descriptionEn: info.get('en'),
            descriptionMn: info.get('mn'),
            first: v,
          );
          p = spec.product;
        } else {
          spec = copy.addCatalogVariant(product: p, input: v);
        }
        created.add(spec);
      }
    } on ArgumentError catch (e) {
      select(active);
      setState(() {
        error = switch (e.message) {
          StockBook.duplicateRef => t(
            'REF ${inputs[active].ref} is already used. Enter another REF or select Auto.',
            '${inputs[active].ref} REF бүртгэлтэй. Өөр REF оруулах эсвэл Авто сонгоно уу.',
          ),
          StockBook.duplicateBarcode => t(
            'Lot number ${inputs[active].barcode} is already used. Enter another or select Auto.',
            'Цувралын ${inputs[active].barcode} дугаар бүртгэлтэй. Өөр дугаар оруулах эсвэл Авто сонгоно уу.',
          ),
          StockBook.invalidBarcode => t(
            'Use only Latin letters, numbers, spaces and standard keyboard symbols for a lot number.',
            'Цувралын дугаарт латин үсэг, тоо, зай болон стандарт тэмдэгт ашиглана уу.',
          ),
          _ => t(
            'Check the variant details.',
            'Хувилбарын мэдээллийг шалгана уу.',
          ),
        };
      });
      return;
    }
    if (w.connected) {
      setState(() => busy = true);
      try {
        final saved = await _savingOnline(context, w, (source) async {
          final ids = await ConnectedActions(source).saveCatalog(
            created,
            automaticBarcodes: {
              for (final (i, d) in drafts.indexed)
                if (d.get('barcode').isEmpty) i,
            },
            generatedBarcodes: {
              for (final (i, d) in drafts.indexed)
                if (d.generatedLot && d.get('barcode').isNotEmpty) i,
            },
            existing: existing,
            editing: editing,
          );
          submitted = true;
          if (!mounted || source != w.remote) return <Variant>[];
          _completeDraft();
          await w.refreshOnline();
          final next = w.remote;
          if (next == null || w.onlineError.isNotEmpty) return <Variant>[];
          // The summary list can omit newly registered, zero-stock variants.
          // Read only the affected product before returning to the receipt.
          final affected = ids.map((id) => id.$1).toSet();
          for (final p in next.book.products) {
            if (!affected.contains(next.productId(p)) ||
                !next.needsVariantsFor(p)) {
              continue;
            }
            try {
              await w.ensureVariants(p);
            } catch (_) {
              // The server already confirmed the save. Show the refresh notice.
              return <Variant>[];
            }
            if (next != w.remote) return <Variant>[];
          }
          final byId = {
            for (final v in next.book.variants)
              (next.productId(v.product), next.variantId(v)): v,
          };
          return [
            for (final id in ids)
              if (byId[id] != null) byId[id]!,
          ];
        });
        if (!mounted) return;
        if (saved.length != created.length) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                t(
                  'Saved to Oyudent. Refresh the catalog to see the changes.',
                  'Оюудентэд хадгаллаа. Барааны жагсаалтыг шинэчилнэ үү.',
                ),
              ),
            ),
          );
          Navigator.pop(context);
        } else {
          _warehouseSuccess(context, t('Product saved.', 'Барааг хадгаллаа.'));
          Navigator.pop(context, saved);
        }
      } on InvoiceSignInExpired {
        w.signOut();
      } catch (e) {
        if (!mounted) return;
        if (e is WarehouseApiException && e.uncertain) {
          submitted = true;
          unawaited(w.refreshOnline());
        }
        setState(() {
          busy = false;
          error = _submissionError(w, e);
        });
      }
      return;
    }
    w.book = copy;
    _completeDraft();
    Navigator.pop(context, created);
  }

  void _completeDraft() {
    final request = widget.request;
    if (request != null) {
      w.closeRequest(request, 'registered');
    }
    w.saveDraft(draftKey, null);
    w.commit();
    if (request != null) unawaited(w.syncInbox());
  }

  Widget field(
    _Fields data,
    String id,
    String title, {
    String? hint,
    int? digits,
    int lines = 1,
    Widget? trailing,
    bool scan = false,
    bool watch = false,
    ValueChanged<String>? onChanged,
  }) {
    final controller = data.field(id);
    final limit = digits ?? (lines > 1 ? 1800 : 100);
    void changed(String value) {
      onChanged?.call(value);
      _saveDraft();
      if (watch || error != null) setState(() => error = null);
    }

    return TextField(
      key: ValueKey('add-$id'),
      controller: controller,
      style: txt(14),
      keyboardType: digits != null
          ? TextInputType.number
          : lines > 1
          ? TextInputType.multiline
          : TextInputType.text,
      textInputAction: lines > 1
          ? TextInputAction.newline
          : TextInputAction.next,
      onChanged: changed,
      inputFormatters: [
        if (digits != null) FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(limit),
      ],
      maxLines: lines,
      decoration: InputDecoration(
        labelText: title,
        alignLabelWithHint: lines > 1,
        hintText: hint,
        floatingLabelBehavior: hint != null
            ? FloatingLabelBehavior.always
            : FloatingLabelBehavior.auto,
        prefixIcon: scan
            ? ProductScanButton(
                key: ValueKey('scan-$id'),
                w: w,
                enabled: !busy && !submitted,
                onCode: (code) {
                  // A truncated scan could identify a different product.
                  if (code.characters.length > limit) {
                    setState(
                      () => error = t(
                        '$title cannot exceed $limit characters.',
                        '$title $limit тэмдэгтээс хэтрэхгүй байх ёстой.',
                      ),
                    );
                    return;
                  }
                  controller.value = TextEditingValue(
                    text: code,
                    selection: TextSelection.collapsed(offset: code.length),
                  );
                  changed(code);
                },
              )
            : null,
        suffixIcon: trailing,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 13,
          vertical: 15,
        ),
      ),
    );
  }

  Widget dropdown(_Fields data, String id, String title, String hint) {
    final controller = data.field(id);
    final options = _options.putIfAbsent(id, () => w.choices(id)).toList();
    final known = {for (final o in options) choiceKey(id, o.value)};
    // Make choices from sibling variants available before the product is saved.
    for (final other in [info, ...drafts]) {
      final value = other.get(id);
      if (value.isNotEmpty && known.add(choiceKey(id, value))) {
        options.insert(0, CatalogOption(value));
      }
    }
    return _CatalogPicker(
      key: ValueKey('add-$id'),
      id: id,
      title: title,
      hint: hint,
      options: options,
      allowCustom: !w.connected || id == 'weight',
      value: controller.text,
      mn: w.mn,
      onChoose: (value) => _change(() {
        controller.text = value;
        error = null;
      }),
    );
  }

  Widget two(Widget a, Widget b) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(child: a),
      gap(12),
      Expanded(child: b),
    ],
  );
  Widget subtitle(IconData icon, String title) => Row(
    children: [
      Icon(icon, color: indigo, size: 20),
      gap(8),
      Expanded(child: label(title, size: 16, weight: FontWeight.w700)),
    ],
  );
  Widget productForm() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      subtitle(
        Icons.inventory_2_outlined,
        t('Product details', 'Барааны мэдээлэл'),
      ),
      gap(19),
      field(info, 'name', t('Product name *', 'Барааны нэр *'), watch: true),
      if (duplicate != null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            icon: const Icon(Icons.link_rounded, size: 17),
            onPressed: busy
                ? null
                : () {
                    _change(() {
                      existing = duplicate;
                      error = null;
                    });
                  },
            label: Text(t('Use existing product', 'Бүртгэлтэй барааг сонгох')),
          ),
        ),
      gap(15),
      _CatalogPicker(
        key: const ValueKey('add-category'),
        id: 'category',
        title: t('Category', 'Ангилал'),
        hint: t('Choose a category', 'Ангилал сонгох'),
        options: _options.putIfAbsent(
          'category',
          () => [
            for (final item in w.choices('category'))
              if (w.connected)
                item
              else
                CatalogOption(
                  item.value,
                  mn: w.category(item.value),
                  aliases: w.refs.parent(item.value, w.branch),
                ),
          ],
        ),
        value: category,
        mn: w.mn,
        allowCustom: false,
        onChoose: (value) => _change(() {
          category = value;
          error = null;
        }),
      ),
      gap(15),
      if (brandLocked)
        InputDecorator(
          key: const ValueKey('add-manufacturer'),
          decoration: InputDecoration(
            labelText: t('Brand', 'Брэнд'),
            suffixIcon: Icon(
              Icons.lock_outline_rounded,
              size: 17,
              color: muted,
            ),
          ),
          child: label(selectedBrand, lines: 2),
        )
      else
        dropdown(
          info,
          'manufacturer',
          t('Brand / manufacturer', 'Брэнд / үйлдвэрлэгч'),
          t('Select brand', 'Брэнд сонгох'),
        ),
      gap(15),
      dropdown(
        info,
        'country',
        t('Country', 'Улс'),
        t('Select country', 'Улс сонгох'),
      ),
      gap(15),
      field(info, 'mnName', t('Mongolian name', 'Монгол нэр')),
      gap(12),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () => setState(() => extra = !extra),
          icon: Icon(extra ? Icons.expand_less : Icons.expand_more, size: 20),
          label: Text(t('Descriptions', 'Тайлбар')),
        ),
      ),
      if (extra) ...[
        gap(8),
        field(info, 'en', t('English description', 'Англи тайлбар'), lines: 2),
        gap(15),
        field(
          info,
          'mn',
          t('Mongolian description', 'Монгол тайлбар'),
          lines: 2,
        ),
      ],
      gap(12),
      Container(
        decoration: BoxDecoration(color: paper, borderRadius: radius(11)),
        padding: const EdgeInsets.all(15),
        child: Text(
          t(
            'Register each variant once. Enter lot, shelf and cost when receiving or counting stock.',
            'Хувилбар бүрийг нэг удаа бүртгэнэ. Цуврал, тавиур, өртгийг орлого авах эсвэл тоолох үед оруулна.',
          ),
          style: txt(13, FontWeight.w400, muted),
        ),
      ),
    ],
  );

  Widget variantFields() {
    final d = current;
    final generated = d.get('ref').isEmpty;
    final preview = _catalogInputs(w.book, drafts)[index];
    final auto = t('Auto', 'Авто');
    return Column(
      key: variantsKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.request != null) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: soft, borderRadius: radius(11)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                label(
                  t(
                    'From stock count · ${w.branchName}',
                    'Тооллогын хүсэлт · ${w.branchName}',
                  ),
                  weight: FontWeight.w700,
                  color: indigo,
                  lines: 2,
                ),
                if (widget.request!.note.isNotEmpty) ...[
                  gap(4),
                  Text(widget.request!.note, style: txt(13)),
                ],
              ],
            ),
          ),
          gap(10),
        ],
        if (widget.editing == null)
          Row(
            children: [
              Expanded(
                child: subtitle(
                  Icons.layers_outlined,
                  t('Variants', 'Хувилбарууд'),
                ),
              ),
              TextButton.icon(
                key: const ValueKey('new-variant-tab'),
                onPressed: busy
                    ? null
                    : () {
                        drafts.add(_VariantDraft());
                        select(drafts.length - 1);
                      },
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(t('Add variant', 'Хувилбар нэмэх')),
              ),
            ],
          ),
        if (drafts.length > 1) ...[
          gap(6),
          Wrap(
            spacing: 7,
            runSpacing: 6,
            children: [
              for (int n = 0; n < drafts.length; n++)
                Material(
                  color: n == index ? indigo : paper,
                  borderRadius: radius(8),
                  child: InkWell(
                    key: ValueKey('tab-$n'),
                    onTap: busy ? null : () => select(n),
                    borderRadius: radius(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 9,
                      ),
                      child: label(
                        t('Variant ${n + 1}', 'Хувилбар ${n + 1}'),
                        color: n == index ? white : muted,
                        size: 13,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          gap(6),
        ],
        KeyedSubtree(
          key: ObjectKey(d),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              gap(9),
              field(
                d,
                'variant',
                t('Variant name', 'Хувилбарын нэр'),
                hint: d.toInput('').displayLabel,
                watch: true,
              ),
              gap(16),
              field(
                d,
                'ref',
                t('REF number', 'REF дугаар'),
                hint: preview.ref,
                scan: true,
                watch: true,
                trailing: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: TextButton.icon(
                    key: const ValueKey('auto-ref'),
                    icon: const Icon(Icons.auto_awesome_outlined, size: 15),
                    onPressed: busy || submitted
                        ? null
                        : () => _generateIdentifier('ref'),
                    label: Text(auto),
                  ),
                ),
              ),
              gap(6),
              Text(
                generated
                    ? t(
                        'Auto-generated when saved',
                        'Хадгалахад автоматаар үүснэ',
                      )
                    : t(
                        'Your reference will be used.',
                        'Оруулсан REF дугаарыг ашиглана.',
                      ),
                style: txt(12, FontWeight.w400, muted),
              ),
              gap(16),
              two(
                dropdown(d, 'size', t('Size', 'Хэмжээ'), t('Select', 'Сонгох')),
                dropdown(
                  d,
                  'color',
                  t('Color / shade', 'Өнгө'),
                  t('Select', 'Сонгох'),
                ),
              ),
              gap(16),
              two(
                dropdown(
                  d,
                  'weight',
                  t('Weight / volume', 'Жин / эзлэхүүн'),
                  t('Select', 'Сонгох'),
                ),
                dropdown(d, 'unit', t('Unit', 'Нэгж'), t('Select', 'Сонгох')),
              ),
              gap(15),
              field(
                d,
                'barcode',
                w.barcodeLotLabel,
                hint: w.connected
                    ? t('Generate on save', 'Хадгалахад үүснэ')
                    : preview.barcode,
                scan: true,
                watch: true,
                onChanged: (_) => d.generatedLot = false,
                trailing: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: TextButton.icon(
                    key: const ValueKey('auto-barcode'),
                    icon: const Icon(Icons.auto_awesome_outlined, size: 15),
                    onPressed: busy || submitted
                        ? null
                        : () => _generateIdentifier('barcode'),
                    label: Text(auto),
                  ),
                ),
              ),
              gap(6),
              Text(
                t(
                  'Leave blank to generate a unique lot number. The QR label uses the same number.',
                  'Хоосон үлдээвэл давхцахгүй цувралын дугаар үүснэ. QR шошгонд энэ дугаарыг ашиглана.',
                ),
                style: txt(12, FontWeight.w400, muted),
              ),
              if (widget.editing != null &&
                  preview.barcode != widget.editing!.barcode) ...[
                gap(6),
                Text(
                  t(
                    'Print new lot labels after saving this change.',
                    'Хадгалсны дараа цувралын шинэ шошго хэвлэнэ үү.',
                  ),
                  style: txt(12, FontWeight.w500, amber),
                ),
              ],
              gap(16),
              CheckboxListTile(
                key: const ValueKey('include-health'),
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(
                  t(
                    'Include in reports to health organizations',
                    'Эрүүл мэндийн байгууллагад илгээх тайланд оруулах',
                  ),
                  style: txt(13),
                ),
                value: d.includeHealth,
                onChanged: (v) => _change(() => d.includeHealth = v ?? false),
              ),
              gap(8),
              _Photos(
                w: w,
                pictures: d.photos,
                onChanged: _saveDraft,
                busyChanged: (v) => setState(() => busy = v),
              ),

              if (drafts.length > 1)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: busy ? null : remove,
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 17,
                      color: red,
                    ),
                    label: Text(
                      t('Remove this variant', 'Энэ хувилбарыг хасах'),
                      style: txt(13, FontWeight.w500, red),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget body(bool split) {
    if (!newProduct) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: paper, borderRadius: radius(11)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label(
                  existing!.name,
                  weight: FontWeight.w700,
                  lines: 3,
                  size: 16,
                ),
                gap(4),
                label(
                  [
                    existing!.manufacturer,
                    w.category(existing!.category),
                  ].where((s) => s.isNotEmpty).join('  ·  '),
                  color: muted,
                  size: 13,
                  lines: 2,
                ),
                if (widget.editing != null) ...[
                  gap(8),
                  Text(
                    t(
                      'Changes apply to all branches. Previously saved invoices retain their original details.',
                      'Өөрчлөлт бүх салбарт үйлчилнэ. Өмнө хадгалсан падааны мэдээлэл хэвээр үлдэнэ.',
                    ),
                    style: txt(12, FontWeight.w400, muted),
                  ),
                ],
                if (widget.product == null && widget.editing == null)
                  TextButton(
                    onPressed: () => _change(() => existing = null),
                    child: Text(
                      t('Back to new product', 'Шинэ бараа руу буцах'),
                    ),
                  ),
              ],
            ),
          ),
          gap(12),
          variantFields(),
        ],
      );
    }
    if (!split) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          productForm(),
          gap(16),
          Divider(height: 1, color: line),
          gap(12),
          variantFields(),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(flex: 43, child: productForm()),
        gap(24),
        Expanded(
          flex: 57,
          child: Container(
            padding: const EdgeInsets.only(left: 24),
            decoration: BoxDecoration(
              border: Border(left: BorderSide(color: line)),
            ),
            child: variantFields(),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final dims = MediaQuery.sizeOf(context);
    final split = dims.width >= 810 && newProduct;
    final mobile = dims.width < 550;
    final padding = mobile ? 16.0 : 23.0;
    final title = widget.editing != null
        ? t('Edit variant', 'Хувилбар засах')
        : newProduct
        ? t('Register product', 'Бараа бүртгэх')
        : t('Add variant', 'Хувилбар нэмэх');
    final save = widget.editing != null
        ? t('Save changes', 'Хадгалах')
        : newProduct
        ? t('Save product', 'Бараа хадгалах')
        : drafts.length == 1
        ? t('Save variant', 'Хувилбар хадгалах')
        : t('Save variants', 'Хувилбарууд хадгалах');
    return PopScope<List<Variant>>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) w.flushDrafts();
      },
      child: Dialog(
        insetPadding: EdgeInsets.all(mobile ? 8 : 24),
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: split ? 880 : 540,
            maxHeight: 840,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(padding, 11, 10, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: label(
                        title,
                        size: 20,
                        weight: FontWeight.w700,
                        lines: 2,
                      ),
                    ),
                    if (!mobile) badge(w.branchName, indigo),
                    gap(6),
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      tooltip: MaterialLocalizations.of(context)
                          .closeButtonTooltip,
                      icon: Icon(Icons.close_rounded, color: muted),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: line),
              Flexible(
                child: SingleChildScrollView(
                  controller: area,
                  padding: EdgeInsets.all(padding),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (resumed) ...[
                        Container(
                          decoration: BoxDecoration(
                            color: soft,
                            borderRadius: radius(10),
                          ),
                          padding: const EdgeInsets.only(left: 11, right: 4),
                          child: Row(
                            children: [
                              Icon(
                                Icons.restore_rounded,
                                size: 18,
                                color: indigo,
                              ),
                              gap(7),
                              Expanded(
                                child: label(
                                  t('Local draft restored', 'Ноорог сэргээлээ'),
                                  size: 13,
                                  color: indigo,
                                  lines: 2,
                                ),
                              ),
                              TextButton(
                                key: const ValueKey('discard-catalog-draft'),
                                onPressed: busy ? null : _discardDraft,
                                child: Text(
                                  t('Discard draft', 'Ноорог устгах'),
                                ),
                              ),
                            ],
                          ),
                        ),
                        gap(14),
                      ],
                      KeyedSubtree(key: ObjectKey(info), child: body(split)),
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: line),
              if (error != null)
                Padding(
                  padding: EdgeInsets.fromLTRB(padding, 10, padding, 0),
                  child: Text(error!, style: txt(13, FontWeight.w500, red)),
                ),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: padding,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    if (!mobile && widget.editing == null)
                      label(
                        t(
                          '${drafts.length} ${drafts.length == 1 ? "variant" : "variants"}',
                          '${drafts.length} хувилбар',
                        ),
                        color: muted,
                        size: 13,
                      ),
                    if (!mobile) const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text(t('Cancel', 'Болих')),
                    ),
                    gap(10),
                    Flexible(
                      flex: mobile ? 1 : 0,
                      fit: mobile ? FlexFit.tight : FlexFit.loose,
                      child: FilledButton(
                        key: const ValueKey('save-product'),
                        onPressed: busy || submitted ? null : submit,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(save),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

extension _CatalogActions on _HomeState {
  Future<void> addProduct({ProductRequest? request}) =>
      _showEditor(request: request);
  Future<void> addVariant(Product p) => _showEditor(product: p);

  Future<void> editProduct(Product product) async {
    final session = w.session;
    final branch = w.branch;
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ProductEditor(w, product),
    );
    if (saved != true ||
        !mounted ||
        w.session != session ||
        w.branch != branch) {
      return;
    }
    final updated = w.book.products
        .where((p) => p.id == product.id)
        .singleOrNull;
    if (updated == null || w.onlineError.isNotEmpty) {
      tell(
        t(
          'Product saved. Refresh the catalog to see the changes.',
          'Барааг хадгаллаа. Жагсаалтыг шинэчилж өөрчлөлтийг харна уу.',
        ),
      );
      return;
    }
    update(() {
      if (catalogBrand.isNotEmpty &&
          !sameBrand(catalogBrand, updated.manufacturer)) {
        catalogBrand = '';
      }
      if (query.isNotEmpty) {
        query = updated.name;
        search.text = query;
      }
      openProduct = updated.id;
    });
    _warehouseSuccess(context, t('Product updated.', 'Барааг шинэчиллээ.'));
  }

  Future<void> editVariant(Variant spec) async {
    final beforeRef = spec.ref;
    final beforeBarcode = spec.barcode;
    final rows = await showDialog<List<Variant>>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _CatalogDialog(w, editing: spec),
    );
    if (rows == null || !mounted) return;
    final saved = rows.single;
    // Leave the user on the page where they started. If they located the row
    // by its old code, keep it visible after a rename.
    final needle = query.trim().toLowerCase();
    if (needle.isNotEmpty &&
        (needle == beforeRef.toLowerCase() ||
            needle == beforeBarcode.toLowerCase())) {
      update(() {
        query = needle == beforeRef.toLowerCase() ? saved.ref : saved.barcode;
        search.text = query;
        openProduct = saved.product.id;
      });
    }
    tell('${t("Variant updated", "Хувилбар шинэчлэгдлээ")}  ·  ${saved.ref}');
  }

  Future<void> _showEditor({Product? product, ProductRequest? request}) async {
    final rows = await showDialog<List<Variant>>(
      context: context,
      barrierDismissible: false,
      builder: (c) => _CatalogDialog(
        w,
        product: product,
        request: request,
        initialManufacturer: product == null && request == null
            ? catalogBrand
            : '',
        lockManufacturer:
            product == null && request == null && catalogBrand.isNotEmpty,
        draftSource: 'catalog',
      ),
    );
    if (rows == null || !mounted) return;
    final first = rows.first;
    final previousBrand = catalogBrand;
    go(_Page.products);
    update(() {
      search.text = first.product.name;
      query = search.text;
      openProduct = first.product.id;
      if (sameBrand(previousBrand, first.product.manufacturer)) {
        catalogBrand = previousBrand;
      }
    });
    final refs = rows.map((i) => i.ref).join(', ');
    tell('${t("Saved", "Хадгаллаа")}  ·  $refs');
  }
}
