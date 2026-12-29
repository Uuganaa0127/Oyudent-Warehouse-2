part of 'main.dart';

// Keep the fields written by the Go product handler separate from variants,
// images, prices and per-branch stock. An unrelated sale must not block an edit.
typedef _ProductValues = ({
  String id,
  String name,
  String mnName,
  String code,
  String description,
  String categoryCode,
  String supplierCode,
});

_ProductValues _productValues(WarehouseApiRow row) {
  final value = _DirectoryValue(row);
  return (
    id: value.id,
    name: value.read('name'),
    mnName: value.read('mnName mn_name'),
    code: value.code,
    description: value.read('description'),
    categoryCode: value.read('categoryCode category_code'),
    supplierCode: value.read('supplierCode supplier_code'),
  );
}

class _ProductEditor extends StatefulWidget {
  const _ProductEditor(this.w, this.product);
  final Workspace w;
  final Product product;

  @override
  State<_ProductEditor> createState() => _ProductEditorState();
}

class _ProductEditorState extends State<_ProductEditor> {
  Workspace get w => widget.w;
  Product get product => widget.product;
  late final book = w.book;
  late final session = w.session;
  late final branch = w.branch;
  late final source = w.remote;
  final fields = _Fields();
  _ProductValues? original, awaiting;
  String category = '', manufacturer = '', error = '';
  bool loading = false, busy = false, stale = false;

  String t(String en, String mn) => w.t(en, mn);
  bool get active =>
      mounted &&
      session == w.session &&
      w.branch == branch &&
      w.remote == source &&
      w.book == book &&
      book.products.contains(product);

  @override
  void initState() {
    super.initState();
    // Capture the identity before the first network call.
    if (!active) {
      error = _refreshNeeded.message(w.mn);
    } else if (session != null) {
      unawaited(load());
    } else {
      fields.restore({
        'name': product.name,
        'mnName': product.mongolianName,
        'en': product.descriptionEn,
        'mn': product.descriptionMn,
        'country': product.country,
        'category': product.category,
        'manufacturer': product.manufacturer,
      });
    }
  }

  @override
  void dispose() {
    fields.dispose();
    super.dispose();
  }

  Future<WarehouseApiRow> read() async {
    final remote = source;
    if (remote == null ||
        !active ||
        remote.scope != w.branchIds[branch] ||
        remote.productId(product).isEmpty) {
      throw _refreshNeeded;
    }
    final detail = await remote.api.product(
      remote.scope,
      remote.productId(product),
    );
    final values = _productValues(detail);
    if (!active ||
        values.id != product.id ||
        values.name.isEmpty ||
        incompleteReceipt(detail)) {
      throw _refreshNeeded;
    }
    return detail;
  }

  String failure(Object cause) {
    if (cause is WarehouseApiException) {
      if (cause.statusCode == 403) {
        return t(
          'Your account cannot access this product action. Check your product permissions.',
          'Энэ үйлдлийг хийх эрх хүрэхгүй байна. Барааны эрхээ шалгана уу.',
        );
      }
      return cause.message(w.mn);
    }
    return t(
      'Could not load the product. Check the connection and try again.',
      'Барааны мэдээлэл татагдсангүй. Холболтоо шалгаад дахин оролдоно уу.',
    );
  }

  void expired() {
    if (session == w.session) w.signOut();
    if (mounted) Navigator.pop(context);
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = '';
      original = null;
    });
    try {
      final detail = await read();
      if (!mounted) return;
      final values = _productValues(detail);
      final info = _DirectoryValue(detail);
      String labelFor(String group, String code, String display) {
        if (code.isEmpty) return '';
        return w
                .choices(group)
                .where((o) => source!.code(group, o.value) == code)
                .firstOrNull
                ?.value ??
            (display.isEmpty ? code : display);
      }

      category = labelFor(
        'category',
        values.categoryCode,
        info.read('categoryName category_name'),
      );
      manufacturer = labelFor(
        'manufacturer',
        values.supplierCode,
        info.read('supplierName supplier_name'),
      );
      fields.restore({
        'name': values.name,
        'mnName': values.mnName,
        'description': values.description,
        'category': category,
        'manufacturer': manufacturer,
      });
      original = values;
      stale = false;
    } on InvoiceSignInExpired {
      expired();
    } catch (e) {
      if (mounted) error = failure(e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  _ProductValues? proposed() {
    final before = original!;
    final supplier = fields.get('manufacturer');
    final group = fields.get('category');
    final next = (
      id: before.id,
      code: before.code,
      name: fields.get('name'),
      mnName: fields.get('mnName'),
      description: fields.get('description'),
      categoryCode: group == category
          ? before.categoryCode
          : source!.code('category', group),
      supplierCode: supplier == manufacturer
          ? before.supplierCode
          : source!.code('manufacturer', supplier),
    );
    if (next.categoryCode.isEmpty || next.supplierCode.isEmpty) {
      setState(
        () => error = t(
          'Choose a registered category and brand.',
          'Бүртгэлтэй ангилал, брэнд сонгоно уу.',
        ),
      );
      return null;
    }
    if (book.products.any(
      (p) =>
          p.id != next.id &&
          p.name.trim().toLowerCase() == next.name.toLowerCase(),
    )) {
      setState(
        () => error = t(
          'Another product already uses this name.',
          'Энэ нэрээр өөр бараа бүртгэлтэй байна.',
        ),
      );
      return null;
    }
    // Go uses GORM Updates(struct), which skips empty string fields.
    if (next.mnName.isEmpty && before.mnName.isNotEmpty ||
        next.description.isEmpty && before.description.isNotEmpty) {
      setState(
        () => error = t(
          'The server can replace an existing Mongolian name or description, but cannot clear it.',
          'Бүртгэлтэй монгол нэр эсвэл тайлбарыг өөрчилж болно. Сервер хоосон утга хадгалахгүй.',
        ),
      );
      return null;
    }
    if (next == before) {
      setState(
        () => error = t('No changes to save.', 'Өөрчлөлт оруулаагүй байна.'),
      );
      return null;
    }
    return next;
  }

  Future<void> save() async {
    if (busy || loading || !active) return;
    if (fields.get('name').isEmpty || fields.get('category').isEmpty) {
      setState(
        () => error = t(
          'Enter a product name and select a category.',
          'Барааны нэр оруулж, ангилал сонгоно уу.',
        ),
      );
      return;
    }
    if (session == null) {
      try {
        book.updateCatalogProduct(
          product: product,
          name: fields.get('name'),
          category: fields.get('category'),
          manufacturer: fields.get('manufacturer'),
          mongolianName: fields.get('mnName'),
          descriptionEn: fields.get('en'),
          descriptionMn: fields.get('mn'),
          country: fields.get('country'),
        );
        w.commit();
        Navigator.pop(context, true);
      } on ArgumentError {
        setState(
          () => error = t(
            'Another product already uses this name, brand and category.',
            'Энэ нэр, брэнд, ангилалтай бараа бүртгэлтэй байна.',
          ),
        );
      }
      return;
    }

    final next = awaiting ?? proposed();
    if (next == null) return;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      await _savingOnline(
        context,
        w,
        (live) async {
          if (live != source || !active) throw _refreshNeeded;
          if (awaiting == null) {
            if (_productValues(await read()) != original) {
              stale = true;
              throw const WarehouseApiException(
                'The product changed on the server. Reload the latest details before editing.',
                'Сервер дээрх барааны мэдээлэл өөрчлөгдсөн байна. Дахин татаж шалгана уу.',
              );
            }
            awaiting = next;
            try {
              await live.api.saveProduct(live.scope, {
                'id': next.id,
                'name': next.name,
                'mnName': next.mnName,
                'code': next.code,
                'description': next.description,
                'categoryCode': next.categoryCode,
                'supplierCode': next.supplierCode,
              });
            } on WarehouseApiException catch (e) {
              if (!e.uncertain) {
                awaiting = null;
                rethrow;
              }
              // A lost reply may follow a successful save. Read back once.
            }
          }
          if (_productValues(await read()) != next) throw _refreshNeeded;
        },
        progressMessage: t(
          'Checking product details…',
          'Барааны мэдээллийг шалгаж байна…',
        ),
      );
      if (!active) return;
      await w.refreshOnline();
      if (mounted) Navigator.pop(context, true);
    } on InvoiceSignInExpired {
      expired();
    } catch (e) {
      if (mounted) {
        error = awaiting != null
            ? t(
                'Product update unverified. Check the server again without resending.',
                'Барааны шинэчлэлт баталгаажаагүй. Дахин илгээлгүй серверээс шалгана уу.',
              )
            : failure(e);
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget input(String id, String caption, {bool multiline = false}) =>
      TextField(
        key: ValueKey('edit-product-$id'),
        controller: fields.field(id),
        minLines: multiline ? 3 : 1,
        maxLines: multiline ? 6 : 1,
        textInputAction: multiline
            ? TextInputAction.newline
            : TextInputAction.next,
        decoration: InputDecoration(
          labelText: caption,
          alignLabelWithHint: multiline,
        ),
        onChanged: (_) {
          if (error.isNotEmpty) setState(() => error = '');
        },
      );

  Widget picker(String id, String caption) => _CatalogPicker(
    key: ValueKey('edit-product-$id'),
    id: id,
    title: caption,
    hint: t('Select', 'Сонгох'),
    options: w.choices(id),
    value: fields.get(id),
    mn: w.mn,
    allowCustom: session == null && id != 'category',
    onChoose: (value) => setState(() {
      fields.field(id).text = value;
      error = '';
    }),
  );

  @override
  Widget build(BuildContext context) {
    final retry = session != null && (original == null || stale);
    return PopScope(
      canPop: !busy,
      child: AlertDialog(
        insetPadding: const EdgeInsets.all(12),
        scrollable: true,
        title: Text(t('Edit product', 'Бараа засах')),
        content: SizedBox(
          width: 480,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (loading)
                const LinearProgressIndicator()
              else if (original != null || session == null)
                AbsorbPointer(
                  absorbing: busy || stale || awaiting != null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        t(
                          'Shared across branches. Variants, lots and stock stay unchanged.',
                          'Бүх салбарт шинэчлэгдэнэ. Хувилбар, цуврал, үлдэгдэл өөрчлөгдөхгүй.',
                        ),
                        style: txt(13, FontWeight.w500, muted),
                      ),
                      gap(18),
                      input('name', t('Product name *', 'Барааны нэр *')),
                      gap(15),
                      input('mnName', t('Mongolian name', 'Монгол нэр')),
                      gap(15),
                      picker('category', t('Category *', 'Ангилал *')),
                      gap(15),
                      picker(
                        'manufacturer',
                        t('Brand / manufacturer', 'Брэнд / үйлдвэрлэгч'),
                      ),
                      gap(15),
                      if (session != null)
                        input(
                          'description',
                          t('Description', 'Тайлбар'),
                          multiline: true,
                        )
                      else ...[
                        picker('country', t('Country', 'Улс')),
                        gap(15),
                        input(
                          'en',
                          t('English description', 'Англи тайлбар'),
                          multiline: true,
                        ),
                        gap(15),
                        input(
                          'mn',
                          t('Mongolian description', 'Монгол тайлбар'),
                          multiline: true,
                        ),
                      ],
                    ],
                  ),
                ),
              if (error.isNotEmpty) ...[
                gap(12),
                Text(error, style: txt(13, FontWeight.w600, red)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: busy ? null : () => Navigator.pop(context),
            child: Text(t('Cancel', 'Болих')),
          ),
          if (!loading && active)
            FilledButton(
              key: const ValueKey('edit-product-save'),
              onPressed: busy
                  ? null
                  : retry
                  ? load
                  : save,
              child: Text(
                retry
                    ? t('Reload details', 'Дахин татах')
                    : awaiting != null
                    ? t('Check again', 'Дахин шалгах')
                    : t('Save changes', 'Хадгалах'),
              ),
            ),
        ],
      ),
    );
  }
}
