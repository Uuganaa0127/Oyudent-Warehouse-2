part of 'main.dart';

/// Public catalogue discovery and local translation are separate actions.
/// Only explicit approval adds an example to translation memory.
class _BrandAssistant extends StatefulWidget {
  const _BrandAssistant(this.w);
  final Workspace w;
  @override
  State<_BrandAssistant> createState() => _BrandAssistantState();
}

class _BrandAssistantState extends State<_BrandAssistant> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  final fields = _Fields();
  final area = ScrollController();
  static const names = [
    'brand',
    'agent',
    'query',
    'url',
    'title',
    'ref',
    'size',
    'weight',
    'source',
    'en',
    'mn',
    'mnName',
  ];
  bool? runtimeReady;
  _ResearchView view = _ResearchView.find;
  final List<Map<String, dynamic>> queue = [];
  final chosenUrls = <String>{};
  String? activeId;
  bool approved = false, stopBatch = false, batching = false;
  void rebuild(VoidCallback run) {
    if (mounted) setState(run);
  }

  void clearReview() {
    loading = true;
    activeId = null;
    approved = false;
    for (final key in [
      'ref',
      'title',
      'source',
      'size',
      'weight',
      'mn',
      'en',
      'mnName',
      'brand',
    ]) {
      put(key, '');
    }
    generated = null;
    photos = [];
    selected.clear();
    origin = sourceBrand = '';
    restored = false;
    loading = false;
  }

  Future<BrandTranslation> requestTranslation(BrandProduct p) =>
      translateBrandProduct(
        p,
        model: w.productModel,
        approved: w.translations,
        terms: w.languageTerms,
        useAI: w.productAI,
      );

  Future<void> addPictures() async {
    await run(t('Preparing photos…', 'Зураг бэлтгэж байна…'), () async {
      final additions = await w.pick();
      for (final bytes in additions) {
        if (!mounted || photos.length >= StockBook.maxPhotos) break;
        final photo = await preparePhoto(bytes);
        if (!mounted) return;
        if (!photos.contains(photo)) {
          selected.add(photos.length);
          photos.add(photo);
        }
      }
      changed();
    });
  }

  Future<void> checkRuntime() async {
    if (!brandSearchAvailable) return;
    final ready = await hasBrandRuntime();
    if (mounted) setState(() => runtimeReady = ready);
  }

  Future<void> setup() async {
    await run(
      t('Downloading and verifying Node.js…', 'Node.js татаж, шалгаж байна…'),
      () async {
        await installBrandRuntime();
        await checkRuntime();
        if (runtimeReady == true) {
          feedback(t('Web search is ready.', 'Вэб хайлт бэлэн боллоо.'));
        } else {
          feedback(
            t(
              'Check your Node.js installation.',
              'Node.js суулгалтаа шалгана уу.',
            ),
            error: true,
          );
        }
      },
    );
  }

  String get draftKey => 'brand:${w.branch.name}';
  String value(String key) => fields.get(key);
  void put(String key, String value) => fields.field(key).text = value;
  bool reviewing = false,
      restored = false,
      loading = false,
      noticeError = false,
      saved = false;
  String busy = '', notice = '', origin = '', sourceBrand = '';
  String nextCatalogue = '', language = 'auto';
  Map<String, dynamic>? generated;
  List<BrandLink> results = [];
  List<String> photos = [];
  final selected = <int>{};
  bool get idle => busy.isEmpty;

  @override
  void initState() {
    super.initState();
    unawaited(checkRuntime());
    final existing = w.drafts[queueKey];
    if (existing is Map) {
      queue.addAll(
        (existing['products'] as List? ?? []).whereType<Map<String, dynamic>>(),
      );
    }
    final data = w.drafts[draftKey];

    if (data is Map) {
      restored = true;
      activeId = data['activeId'];
      approved = data['approved'] == true;
      if (data['view'] == 'queue') view = _ResearchView.queue;
      language = data['language'] ?? 'auto';
      results = [
        for (final row in (data['results'] as List? ?? []))
          BrandLink(
            title: row['title'],
            url: row['url'],
            snippet: row['snippet'] ?? '',
          ),
      ];
      nextCatalogue = data['nextCatalogue'] ?? '';
      chosenUrls.addAll((data['chosenUrls'] as List? ?? []).cast<String>());
      fields.restore(data['fields']);
      reviewing = data['reviewing'] == true;
      photos = (data['photos'] as List).cast<String>();
      selected.addAll((data['selected'] as List).cast<int>());
      origin = data['origin'] ?? '';
      sourceBrand = data['sourceBrand'] ?? '';
      if (data['generated'] is Map) {
        generated = Map<String, dynamic>.from(data['generated']);
      }
    }
    for (final name in names) {
      fields.field(name).addListener(changed);
    }
  }

  void changed() {
    if (loading || saved || !mounted) return;
    w.saveDraft(
      draftKey,
      fields.values.isEmpty && photos.isEmpty
          ? null
          : {
              'fields': fields.values,
              'activeId': activeId,
              'approved': approved,
              'view': view.name,
              'language': language,
              'chosenUrls': chosenUrls.toList(),
              'nextCatalogue': nextCatalogue,
              'results': [
                for (final r in results)
                  {'url': r.url, 'title': r.title, 'snippet': r.snippet},
              ],
              'reviewing': reviewing,
              'photos': photos.toList(),
              'selected': selected.toList(),
              'origin': origin,
              'sourceBrand': sourceBrand,
              'generated': generated,
            },
    );
  }

  @override
  void dispose() {
    w.flushDrafts();
    fields.dispose();
    area.dispose();
    super.dispose();
  }

  void feedback(String text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      notice = text;
      noticeError = error;
    });
  }

  Future<void> run(String action, Future<void> Function() task) async {
    if (!idle) return;
    setState(() {
      busy = action;
      notice = '';
      noticeError = false;
    });
    try {
      await task();
    } on FormatException catch (e) {
      feedback(e.message, error: true);
    } catch (_) {
      feedback(
        t(
          'The action failed. Check the source and try again.',
          'Үйлдэл амжилтгүй боллоо. Эх сурвалжаа шалгана уу.',
        ),
        error: true,
      );
    } finally {
      if (mounted) setState(() => busy = '');
    }
  }

  Future<void> discard() async {
    if (!await _confirmDiscard(context, w) || !mounted) return;
    loading = true;
    setState(() {
      for (final key in names) {
        put(key, '');
      }
      selected.clear();
      photos = [];
      results = [];
      nextCatalogue = '';
      generated = null;
      activeId = null;
      approved = false;
      chosenUrls.clear();
      origin = sourceBrand = notice = '';
      restored = reviewing = false;
    });
    loading = false;
    changed();
  }

  Future<void> search({bool more = false}) async {
    if (value('query').isEmpty && value('url').isEmpty && !more) {
      feedback(
        t(
          'Enter a name, REF or catalogue link.',
          'Нэр, REF эсвэл каталогийн холбоос оруулна уу.',
        ),
        error: true,
      );
      return;
    }
    if (!more &&
        RegExp(r'^https?://', caseSensitive: false).hasMatch(value('query'))) {
      return inspect(value('query'));
    }
    await run(t('Searching catalogues…', 'Каталогоос хайж байна…'), () async {
      if (!more) {
        results = [];
        nextCatalogue = '';
      }
      if (!more) chosenUrls.clear();
      final manufacturer = inferredBrand;
      final page = await searchBrandCatalogue(
        manufacturer,
        query: manufacturer.isEmpty ? value('query') : '',
        catalogUrl: more ? nextCatalogue : value('url'),
        language: language,
      );
      if (!mounted) return;
      nextCatalogue = page.nextUrl;
      results = {
        for (final item in [...results, ...page.items]) item.url: item,
      }.values.toList();
      changed();
      if (page.warning.isNotEmpty) {
        feedback(page.warning);
      } else if (page.items.isEmpty) {
        feedback(
          t(
            'No matches. Try another product or paste its page link.',
            'Олдсонгүй. Барааны холбоос оруулах эсвэл өөр нэрээр хайна уу.',
          ),
          error: true,
        );
      }
    });
  }

  void review(BrandProduct product) {
    loading = true;
    setState(() {
      activeId = null;
      approved = false;
      origin = product.url;
      generated = null;
      // Manufacturer snippets often contain the distributor or website name.
      // Preserve an explicit choice until the user selects a different brand.
      sourceBrand = product.brand.trim();
      if (value('brand').isEmpty) put('brand', sourceBrand);
      put('title', product.title);
      put('ref', product.ref);
      put('source', product.source);
      put('size', product.size);
      put('weight', product.weight);
      put('mn', '');
      put('mnName', '');
      put('en', '');
      photos = product.photos.take(StockBook.maxPhotos).toList();
      selected.clear();
      if (photos.isNotEmpty) selected.add(0);
      reviewing = true;
      notice = '';
    });
    loading = false;
    changed();
    if (area.hasClients) area.jumpTo(0);
  }

  Future<void> inspect(String url) async {
    if (url.isEmpty) {
      feedback(
        t(
          'Paste a public product page link.',
          'Барааны хуудасны холбоос оруулна уу.',
        ),
        error: true,
      );
      return;
    }
    await run(
      t('Reading product and photos…', 'Бараа, зураг уншиж байна…'),
      () async {
        final product = await readBrandProduct(
          url,
          brand: inferredBrand,
          preparePhoto: preparePhoto,
        );
        if (!mounted) return;
        put('brand', inferredBrand);
        review(product);
        if (product.source.isNotEmpty &&
            (w.productAI || w.translations.isNotEmpty)) {
          try {
            final tr = await requestTranslation(this.product);
            if (!mounted) return;
            applyTranslation(tr);
          } on FormatException catch (e) {
            if (w.productAI) feedback(e.message, error: true);
          }
        }
      },
    );
  }

  BrandProduct get product => BrandProduct(
    brand: value('brand'),
    title: value('title'),
    ref: value('ref'),
    size: value('size'),
    weight: value('weight'),
    url: origin,
    source: value('source'),
    photos: [for (final i in selected) photos[i]],
  );

  Future<void> translate() async {
    if (value('source').isEmpty || value('title').isEmpty) {
      feedback(
        t(
          'Enter the product name and verified source text first.',
          'Барааны нэр, баталгаатай эх текст оруулна уу.',
        ),
        error: true,
      );
      return;
    }
    if (['en', 'mn', 'mnName'].any((k) => value(k).isNotEmpty)) {
      final replace = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(
            t('Replace this translation?', 'Одоогийн орчуулгыг солих уу?'),
          ),
          content: Text(
            t(
              'Your edits will be replaced if a translation is available.',
              'Шинэ орчуулга олдвол таны засварыг солино.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(t('Cancel', 'Болих')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(t('Replace', 'Солих')),
            ),
          ],
        ),
      );
      if (replace != true || !mounted) return;
    }
    await run(
      t(
        'Looking up approved examples and translating…',
        'Баталсан жишээнээс хайж орчуулж байна…',
      ),
      () async {
        final result = await requestTranslation(product);
        if (!mounted) return;
        applyTranslation(result);
        feedback(
          '${result.source}  ·  ${t('Check names, amounts and warnings.', 'Нэр, хэмжээ, анхааруулгыг шалгана уу.')}',
        );
      },
    );
  }

  void applyTranslation(BrandTranslation result) {
    loading = true;
    put('en', result.en);
    put('mn', result.mn);
    put('mnName', result.mnName);
    approved = false;
    generated = {'en': result.en, 'mn': result.mn, 'mnName': result.mnName};
    loading = false;
    changed();
  }

  void approve() {
    if ([
      'title',
      'source',
      'en',
      'mn',
      'mnName',
    ].any((k) => value(k).isEmpty)) {
      feedback(
        t(
          'Complete the product name, source and all three translation fields.',
          'Барааны нэр, эх текст болон орчуулгын гурван талбарыг бөглөнө үү.',
        ),
        error: true,
      );
      return;
    }
    final data = product.approval(
      en: value('en'),
      mn: value('mn'),
      mnName: value('mnName'),
    );
    if (!RegExp('[А-Яа-яЁёӨөҮү]').hasMatch(value('mn')) ||
        !RegExp('[A-Za-z]').hasMatch(value('en'))) {
      feedback(
        t(
          'Check both English and Mongolian descriptions.',
          'Англи болон монгол тайлбарыг шалгана уу.',
        ),
        error: true,
      );
      return;
    }
    approveBrandTranslation(w.translations, data, generated: generated);
    generated = null;
    approved = true;
    changed();
    if (activeId != null) storeCurrent();
    w.commit();
    feedback(
      t(
        'Approved. Matching descriptions will reuse your correction.',
        'Баталлаа. Ижил тайлбарт таны засварыг ашиглана.',
      ),
    );
  }

  Future<void> importLanguage() async {
    await run(t('Reviewing language file…', 'Орчуулгын файл шалгаж байна…'), () async {
      final contents = await pickBrandLanguage();
      if (contents == null || !mounted) return;
      final snapshot = jsonEncode([w.translations, w.languageTerms]);
      final preview = await previewBrandLanguage(
        contents,
        w.translations,
        w.languageTerms,
      );
      if (!mounted) return;
      if (preview.empty) {
        feedback(
          t(
            'No new translations or terms to import.',
            'Нэмэх шинэ орчуулга, нэр томьёо алга.',
          ),
        );
        return;
      }
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(t('Review language file', 'Орчуулгын файл шалгах')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t(
                    '${preview.records.length} translations · ${preview.corrections} corrections · ${preview.terms.length} terms · ${preview.skipped} skipped',
                    '${preview.records.length} орчуулга · ${preview.corrections} засвар · ${preview.terms.length} нэр томьёо · ${preview.skipped} алгассан',
                  ),
                ),
                for (final row in preview.records.take(3)) ...[
                  const Divider(),
                  Text('${row['title']} · ${row['mnName']}'),
                  Text(row['en'], maxLines: 3, overflow: TextOverflow.ellipsis),
                  Text(row['mn'], maxLines: 3, overflow: TextOverflow.ellipsis),
                ],
                for (final term in preview.terms.take(3))
                  Text('${term['en']} → ${term['mn']}'),
                gap(10),
                Text(
                  t(
                    'Only import a trusted file. Your products and stock stay unchanged.',
                    'Зөвхөн итгэмжлэгдсэн файл оруулна уу. Бараа болон үлдэгдэл өөрчлөгдөхгүй.',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: Text(t('Cancel', 'Болих')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: Text(t('Import', 'Оруулах')),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      if (snapshot != jsonEncode([w.translations, w.languageTerms])) {
        feedback(
          t(
            'Translations changed during review. Choose the file again.',
            'Орчуулга өөрчлөгдлөө. Файлаа дахин сонгоно уу.',
          ),
          error: true,
        );
        return;
      }
      w.translations.addAll(preview.records);
      w.languageTerms.addAll(preview.terms);
      w.commit();
      feedback(
        t(
          'Imported ${preview.records.length} translations and ${preview.terms.length} terms.',
          '${preview.records.length} орчуулга, ${preview.terms.length} нэр томьёо орууллаа.',
        ),
      );
    });
  }

  Future<void> exportLanguage() async {
    await run(t('Saving language file…', 'Орчуулга хадгалж байна…'), () async {
      final file = await exportBrandLanguage(w.translations, w.languageTerms);
      feedback(
        '${t("Language file saved", "Орчуулгын файл хадгаллаа")} · $file',
      );
    });
  }

  Future<void> exportTraining() async {
    await run(t('Exporting approved examples…', 'Баталсан жишээ гаргаж байна…'), () async {
      final folder = await exportBrandTraining(w.translations);
      feedback(
        '${t('Saved training data', 'Сургалтын өгөгдөл хадгаллаа')}  ·  $folder',
      );
    });
  }

  Future<void> register() async {
    final p = product;
    if (p.title.isEmpty) {
      feedback(
        t('Enter the product name.', 'Барааны нэр оруулна уу.'),
        error: true,
      );
      return;
    }
    final existing = w.book.variants
        .where(
          (v) => p.ref.isNotEmpty && v.ref.toLowerCase() == p.ref.toLowerCase(),
        )
        .firstOrNull;
    if (existing != null) {
      feedback(
        t(
          'REF ${p.ref} already belongs to ${existing.product.name} · ${existing.label}. Check the variant.',
          'REF ${p.ref} нь ${existing.product.name} · ${existing.label} дээр бүртгэлтэй байна.',
        ),
        error: true,
      );
      return;
    }
    final added = await showDialog<List<Variant>>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _CatalogDialog(
        w,
        initialManufacturer: p.brand,
        lockManufacturer: false,
        initialName: p.title,
        initialMnName: value('mnName'),
        initialEn: value('en'),
        initialMn: value('mn'),
        initialVariant: VariantInput(
          ref: p.ref,
          size: p.size,
          weight: p.weight,
          photos: p.photos,
        ),
        draftSource: 'brand:$origin',
      ),
    );
    if (!mounted || added == null || added.isEmpty) return;
    final fromQueue = activeId != null;
    queue.removeWhere((r) => r['id'] == activeId);
    persistQueue();
    if (fromQueue && queue.isNotEmpty) {
      setState(() {
        clearReview();
        reviewing = false;
        view = _ResearchView.queue;
        notice = t('Product registered', 'Бараа бүртгэлээ');
      });
      changed();
      return;
    }
    saved = true;
    w.saveDraft(draftKey, null);
    w.flushDrafts();
    Navigator.pop(context, added.first.ref);
  }

  void chooseBrand(String brand) {
    if (!idle) return;
    approved = false;
    setState(() {
      if (!sameBrand(value('brand'), brand)) {
        results = [];
        nextCatalogue = '';
      }
      notice = '';
      put('brand', brand);
    });
  }

  Widget brandPicker() {
    final options = w.choices('manufacturer').toList();
    for (final name in [value('brand'), if (reviewing) sourceBrand]) {
      if (name.isNotEmpty && !options.any((o) => sameBrand(o.value, name))) {
        options.insert(0, CatalogOption(name));
      }
    }
    return AbsorbPointer(
      absorbing: !idle,
      child: _CatalogPicker(
        key: const ValueKey('brand-brand'),
        id: 'manufacturer',
        title: t('Brand', 'Брэнд'),
        hint: t('Select or add a brand', 'Брэнд сонгох эсвэл нэмэх'),
        options: options,
        value: value('brand'),
        mn: w.mn,
        onChoose: chooseBrand,
      ),
    );
  }

  Widget brandMismatch() => Container(
    key: const ValueKey('brand-mismatch'),
    padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
    decoration: BoxDecoration(
      color: amber.withValues(alpha: .08),
      borderRadius: radius(10),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          t(
            'The source lists “$sourceBrand”. Your selected brand “${value('brand')}” will be used for registration.',
            'Эх сурвалжид “$sourceBrand” гэж байна. Таны сонгосон “${value('brand')}” брэндээр бүртгэнэ.',
          ),
          style: txt(13, FontWeight.w500, amber),
        ),
        TextButton.icon(
          key: const ValueKey('brand-use-source'),
          onPressed: idle ? () => chooseBrand(sourceBrand) : null,
          icon: const Icon(Icons.swap_horiz_rounded, size: 18),
          label: Text(t('Use source brand', 'Эхийн брэндийг сонгох')),
        ),
      ],
    ),
  );

  Widget input(String key, String caption, {int lines = 1, String? hint}) =>
      TextField(
        key: ValueKey('brand-$key'),
        controller: fields.field(key),
        enabled: idle,
        onChanged: (_) {
          if (reviewing && approved) {
            approved = false;
            changed();
          }
        },
        style: txt(14),
        minLines: lines,
        maxLines: lines == 1 ? 1 : 5,
        decoration: InputDecoration(
          prefixIcon: key == 'query' || key == 'agent'
              ? ProductScanButton(
                  w: w,
                  enabled: idle,
                  key: ValueKey('brand-scan-$key'),
                  onCode: (code) =>
                      setState(() => fields.field(key).text = code),
                )
              : null,
          labelText: caption,
          hintText: hint,
          alignLabelWithHint: lines > 1,
        ),
      );
  Widget pair(Widget left, Widget right) => LayoutBuilder(
    builder: (_, b) => b.maxWidth < 480
        ? Column(children: [left, gap(14), right])
        : Row(
            children: [
              Expanded(child: left),
              gap(12),
              Expanded(child: right),
            ],
          ),
  );
  Widget learningPanel() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      label(
        t('Language & learning', 'Орчуулга ба сургалт'),
        size: 18,
        weight: FontWeight.w700,
        lines: 2,
      ),
      gap(6),
      Text(
        t(
          'Approve a translation to reuse it for matching text. Review changes or teach the translator new terms here.',
          'Баталсан орчуулгыг ижил эхэд дахин ашиглана. Энд засвараа хянаж, нэр томьёо нэмж болно.',
        ),
        style: txt(13, FontWeight.w400, muted),
      ),
      gap(12),
      if (brandSearchAvailable)
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('brand-language-import'),
              onPressed: idle && runtimeReady != false ? importLanguage : null,
              icon: const Icon(Icons.file_upload_outlined, size: 18),
              label: Text(t('Import language', 'Орчуулга оруулах')),
            ),
            OutlinedButton.icon(
              key: const ValueKey('brand-language-export'),
              onPressed:
                  idle &&
                      runtimeReady != false &&
                      (w.translations.isNotEmpty || w.languageTerms.isNotEmpty)
                  ? exportLanguage
                  : null,
              icon: const Icon(Icons.file_download_outlined, size: 18),
              label: Text(t('Export language', 'Орчуулга гаргах')),
            ),
            TextButton.icon(
              onPressed: idle && w.translations.isNotEmpty
                  ? exportTraining
                  : null,
              icon: const Icon(Icons.school_outlined, size: 18),
              label: Text(
                t('Export training data', 'Сургалтын өгөгдөл гаргах'),
              ),
            ),
          ],
        ),
      gap(14),
      BrandLearning(w, onReview: (row) => openRecord(row, memory: true)),
    ],
  );

  String get inferredBrand {
    final q = value('query').trim().toLowerCase();
    if (q.isEmpty) return '';
    for (final name in [
      'Renfert',
      'Medesy',
      'VITA',
      ...w.choices('manufacturer').map((o) => o.value),
    ]) {
      if (name.toLowerCase() == q) return name;
    }
    return '';
  }

  Widget modelTools() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (canDownloadWeights)
        _AiSetupPanel(
          w,
          disabled: !idle,
          changed: () {
            if (mounted) setState(() {});
          },
        ),
      gap(8),
      ListenableBuilder(
        listenable: w,
        builder: (context, _) => KeyedSubtree(
          key: ObjectKey(w.engine),
          child: BrandModelControls(
            key: const ValueKey('product-model-controls'),
            mn: w.mn,
            enabled: w.productAI,
            model: w.productModel,
            disabled: !idle,
            onChanged: (enabled, model) {
              setState(() {
                w.productAI = enabled;
                w.productModel = model;
              });
              w.commit();
            },
          ),
        ),
      ),
      gap(14),
      Panel(
        pad: 14,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                tileIcon(Icons.translate_rounded, teal, size: 32),
                gap(10),
                Expanded(
                  child: label(
                    t('Translation memory', 'Орчуулгын сан'),
                    weight: FontWeight.w700,
                    lines: 2,
                  ),
                ),
              ],
            ),
            gap(12),
            Text(
              t(
                '${w.translations.length} approved · ${w.languageTerms.length} terms',
                '${w.translations.length} баталсан · ${w.languageTerms.length} нэр томьёо',
              ),
              style: txt(13, FontWeight.w500, muted),
            ),
            if (view != _ResearchView.learning || reviewing)
              TextButton(
                onPressed: idle
                    ? () => openSection(_ResearchView.learning)
                    : null,
                child: Text(t('Manage language', 'Орчуулгын сан нээх')),
              ),
          ],
        ),
      ),
      if (!reviewing && view == _ResearchView.find && warehouseAiAvailable) ...[
        gap(14),
        _AiEntry(w),
      ],
    ],
  );

  List<Widget> findPanel() => [
    label(t('Find products', 'Бараа хайх'), size: 19, weight: FontWeight.w700),
    gap(6),
    Text(
      t(
        'Search by product, REF or manufacturer. Paste a supplier link to read a page directly.',
        'Бараа, REF эсвэл үйлдвэрлэгчээр хайна уу. Нийлүүлэгчийн холбоосоос шууд уншиж болно.',
      ),
      style: txt(13, FontWeight.w400, muted),
    ),
    gap(18),
    input(
      'query',
      t('Product, REF or brand', 'Бараа, REF эсвэл брэнд'),
      hint: 'VITA VM 9',
    ),
    gap(8),
    Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        for (final name in ['Renfert', 'Medesy', 'VITA'])
          ActionChip(
            label: Text(name),
            onPressed: idle
                ? () {
                    setState(() {
                      put('query', name);
                      put('url', '');
                      results = [];
                      chosenUrls.clear();
                      nextCatalogue = '';
                    });
                    if (brandSearchAvailable && runtimeReady != false) {
                      unawaited(search());
                    }
                  }
                : null,
          ),
      ],
    ),
    gap(14),
    input(
      'url',
      t('Catalogue or product link', 'Каталог эсвэл барааны холбоос'),
      hint: 'https://…',
    ),
    gap(14),
    if (brandSearchAvailable) ...[
      if (runtimeReady == false) ...[
        Text(
          t(
            'Install the local search runtime to read websites.',
            'Вэб хайлтад шаардлагатай програмыг суулгана уу.',
          ),
          style: txt(13),
        ),
        OutlinedButton.icon(
          onPressed: idle ? setup : null,
          icon: const Icon(Icons.download_rounded),
          label: Text(t('Set up web search', 'Вэб хайлт тохируулах')),
        ),
      ],
      Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          FilledButton.icon(
            key: const ValueKey('brand-search'),
            onPressed: idle && runtimeReady != false ? search : null,
            icon: const Icon(Icons.travel_explore, size: 18),
            label: Text(t('Search catalogue', 'Каталог хайх')),
          ),
          OutlinedButton.icon(
            key: const ValueKey('brand-read'),
            onPressed: idle && runtimeReady != false
                ? () => inspect(value('url'))
                : null,
            icon: const Icon(Icons.link_rounded, size: 18),
            label: Text(t('Read product link', 'Барааны холбоос унших')),
          ),
          FilterChip(
            label: Text(t('Chinese search · 中文', 'Хятад хайлт · 中文')),
            selected: language == 'zh',
            onSelected: idle
                ? (yes) => setState(() {
                    language = yes ? 'zh' : 'auto';
                    results = [];
                    nextCatalogue = '';
                    chosenUrls.clear();
                  })
                : null,
          ),
        ],
      ),
      gap(10),
      ExpansionTile(
        key: const ValueKey('agent-panel'),
        tilePadding: EdgeInsets.zero,
        leading: const Icon(Icons.playlist_add_outlined, color: indigo),
        title: Text(
          t('Import several products', 'Олон бараа оруулах'),
          style: txt(14, FontWeight.w600),
        ),
        children: [
          input(
            'agent',
            t(
              'One product name or link per line',
              'Нэг мөрөнд нэг бараа эсвэл холбоос',
            ),
            lines: 4,
          ),
          gap(10),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              key: const ValueKey('agent-run'),
              onPressed: idle && runtimeReady != false ? runAgent : null,
              icon: const Icon(Icons.play_arrow_rounded),
              label: Text(t('Run agent', 'Ажиллуулах')),
            ),
          ),
          gap(12),
        ],
      ),
    ] else
      Text(
        t(
          'Use the Windows app for website search and local models. You can enter details and reuse approved translations here.',
          'Вэб хайлт болон дотоод AI загварт Windows програм ашиглана уу. Энд барааны мэдээлэл оруулж, баталсан орчуулга ашиглах боломжтой.',
        ),
        style: txt(13, FontWeight.w500, muted),
      ),
    gap(10),
    Wrap(
      spacing: 12,
      runSpacing: 6,
      children: [
        OutlinedButton.icon(
          key: const ValueKey('brand-manual'),
          onPressed: idle
              ? () {
                  final brand = inferredBrand;
                  put('brand', brand);
                  review(
                    BrandProduct(
                      brand: brand,
                      title: brand.isEmpty ? value('query') : '',
                      url: value('url'),
                    ),
                  );
                }
              : null,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: Text(t('New product draft', 'Барааны шинэ ноорог')),
        ),
        if (value('title').isNotEmpty ||
            value('source').isNotEmpty ||
            photos.isNotEmpty)
          TextButton.icon(
            onPressed: idle
                ? () {
                    setState(() {
                      reviewing = true;
                      notice = '';
                    });
                    changed();
                    if (area.hasClients) area.jumpTo(0);
                  }
                : null,
            icon: const Icon(Icons.history_rounded, size: 18),
            label: Text(t('Resume review', 'Шалгаж үргэлжлүүлэх')),
          ),
      ],
    ),
    if (results.isNotEmpty) ...[
      const Divider(height: 30),
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          label(
            t(
              'Product pages · ${results.length}',
              'Барааны хуудас · ${results.length}',
            ),
            weight: FontWeight.w700,
          ),
          TextButton(
            onPressed: idle
                ? () => setState(() {
                    if (chosenUrls.length == results.length) {
                      chosenUrls.clear();
                    } else {
                      chosenUrls.addAll(results.map((r) => r.url));
                    }
                  })
                : null,
            child: Text(
              chosenUrls.length == results.length
                  ? t('Clear selection', 'Сонголт арилгах')
                  : t('Select all', 'Бүгдийг сонгох'),
            ),
          ),
          FilledButton.icon(
            onPressed: idle && chosenUrls.isNotEmpty
                ? () => batchRead(chosenUrls)
                : null,
            icon: const Icon(Icons.playlist_add_check),
            label: Text(
              t(
                'Prepare ${chosenUrls.length}',
                'Бэлтгэх · ${chosenUrls.length}',
              ),
            ),
          ),
        ],
      ),
      gap(10),
      WarehousePages(
        w: w,
        id: 'brand-results',
        rows: results,
        resetKey: value('query'),
        builder: (page) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final item in page) ...[
              Panel(
                pad: 10,
                onTap: idle ? () => inspect(item.url) : null,
                Row(
                  children: [
                    Checkbox(
                      value: chosenUrls.contains(item.url),
                      onChanged: idle
                          ? (checked) => setState(() {
                              if (checked == true) {
                                chosenUrls.add(item.url);
                              } else {
                                chosenUrls.remove(item.url);
                              }
                            })
                          : null,
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          label(item.title, weight: FontWeight.w600, lines: 2),
                          gap(4),
                          label(item.url, size: 12, color: indigo, lines: 2),
                          if (item.snippet.isNotEmpty)
                            label(
                              item.snippet,
                              size: 12,
                              color: muted,
                              lines: 2,
                            ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right_rounded, color: muted),
                  ],
                ),
              ),
              gap(8),
            ],
          ],
        ),
      ),
    ],
    if (nextCatalogue.isNotEmpty)
      OutlinedButton.icon(
        onPressed: idle ? () => search(more: true) : null,
        icon: const Icon(Icons.expand_more_rounded),
        label: Text(t('More catalogue results', 'Каталог үргэлжлүүлэх')),
      ),
  ];

  List<Widget> detailPanel() => [
    if (origin.isNotEmpty) ...[
      SelectableText(origin, style: txt(12, FontWeight.w500, indigo)),
      gap(14),
    ],
    pair(brandPicker(), input('ref', 'REF')),
    if (sourceBrand.isNotEmpty &&
        value('brand').isNotEmpty &&
        !sameBrand(sourceBrand, value('brand'))) ...[
      gap(10),
      brandMismatch(),
    ],
    gap(14),
    input('title', t('Product name', 'Барааны нэр')),
    gap(14),
    pair(
      input('size', t('Size', 'Хэмжээ')),
      input('weight', t('Weight', 'Жин')),
    ),
    gap(14),
    input('source', t('Source description', 'Эх тайлбар'), lines: 3),
    gap(14),
    if (photos.length < StockBook.maxPhotos)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          key: const ValueKey('ai-add-photos'),
          onPressed: idle ? addPictures : null,
          icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
          label: Text(t('Add product photos', 'Барааны зураг нэмэх')),
        ),
      ),
    if (photos.isNotEmpty) ...[
      label(
        t('Choose product photos', 'Барааны зураг сонгох'),
        weight: FontWeight.w700,
      ),
      gap(10),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final (i, picture) in photos.indexed)
            Semantics(
              selected: selected.contains(i),
              label: t('Product photo ${i + 1}', 'Барааны зураг ${i + 1}'),
              button: true,
              child: InkWell(
                key: ValueKey('web-photo-$i'),
                onTap: !idle
                    ? null
                    : () {
                        setState(() {
                          if (!selected.remove(i)) selected.add(i);
                        });
                        changed();
                      },
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    borderRadius: radius(10),
                    border: Border.all(
                      width: 2,
                      color: selected.contains(i) ? indigo : line,
                    ),
                  ),
                  child: Stack(
                    children: [
                      _Photo(picture, size: 102),
                      if (selected.contains(i))
                        const Positioned(
                          right: 2,
                          top: 2,
                          child: Icon(
                            Icons.check_circle_rounded,
                            color: indigo,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ] else
      Text(
        t(
          'No web photos selected. You can add your own in the product form.',
          'Вэб зураг алга. Бүртгэлийн маягтад зураг оруулж болно.',
        ),
        style: txt(13, FontWeight.w400, muted),
      ),
    const Divider(height: 30),
    Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 8,
      children: [
        label(
          t('English & Mongolian', 'Англи, монгол орчуулга'),
          weight: FontWeight.w700,
          size: 16,
          lines: 2,
        ),
        OutlinedButton.icon(
          key: const ValueKey('brand-translate'),
          onPressed: idle ? translate : null,
          icon: const Icon(Icons.translate_outlined, size: 18),
          label: Text(
            w.productAI
                ? t('Translate locally', 'Дотоод AI орчуулга')
                : t('Reuse translation', 'Орчуулга хайх'),
          ),
        ),
      ],
    ),
    if (!w.productAI) ...[
      gap(8),
      Text(
        t(
          'Local AI is off. Use an approved translation or enter your own.',
          'Дотоод AI унтраалттай. Өмнөх орчуулга ашиглах эсвэл гараар оруулна уу.',
        ),
        style: txt(12, FontWeight.w400, muted),
      ),
    ],
    gap(14),
    input('mnName', t('Mongolian product name', 'Барааны монгол нэр')),
    gap(14),
    pair(
      input('en', t('English description', 'Англи тайлбар'), lines: 3),
      input('mn', t('Mongolian description', 'Монгол тайлбар'), lines: 3),
    ),
    gap(12),
    Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        key: const ValueKey('brand-approve'),
        onPressed: idle ? approve : null,
        icon: const Icon(Icons.check_rounded, size: 18),
        label: Text(t('Approve translation', 'Орчуулга батлах')),
      ),
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final small = MediaQuery.sizeOf(context).width < 590;
    final inset = small ? 12.0 : 22.0;
    Widget tab(_ResearchView which, IconData icon, String text, String key) {
      final active = which == view && !reviewing;
      return TextButton.icon(
        key: ValueKey(key),
        style: TextButton.styleFrom(
          foregroundColor: active ? indigo : muted,
          backgroundColor: active ? soft : Colors.transparent,
          minimumSize: const Size(0, 38),
          padding: EdgeInsets.symmetric(horizontal: small ? 9 : 14),
          shape: RoundedRectangleBorder(borderRadius: radius(10)),
        ),
        icon: Icon(icon, size: 17),
        label: Text(text, style: TextStyle(fontSize: small ? 12 : 14)),
        onPressed: idle ? () => openSection(which) : null,
      );
    }

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (restored && reviewing) _RestoredNotice(w, idle ? discard : null),
        if (reviewing)
          ...detailPanel()
        else if (view == _ResearchView.find)
          ...findPanel()
        else if (view == _ResearchView.queue)
          queueView()
        else
          learningPanel(),
      ],
    );
    return Dialog(
      key: const ValueKey('warehouse-ai'),
      insetPadding: EdgeInsets.all(small ? 6 : 22),
      clipBehavior: Clip.antiAlias,
      backgroundColor: white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1140, maxHeight: 900),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(
                inset,
                small ? 8 : 15,
                10,
                small ? 5 : 10,
              ),
              child: Row(
                children: [
                  tileIcon(
                    Icons.auto_awesome_rounded,
                    indigo,
                    size: small ? 32 : 40,
                  ),
                  gap(10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        label(
                          'Warehouse AI',
                          weight: FontWeight.w800,
                          size: small ? 17 : 20,
                        ),
                        label(
                          reviewing
                              ? t('Review product', 'Бараа шалгах')
                              : t('Product registration', 'Бараа бүртгэх'),
                          color: muted,
                          size: 12,
                        ),
                      ],
                    ),
                  ),
                  if (!small) badge(w.branchName, indigo),
                  IconButton(
                    tooltip: t('Close', 'Хаах'),
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
              child: Wrap(
                spacing: 5,
                runSpacing: 4,
                children: [
                  tab(
                    _ResearchView.find,
                    Icons.travel_explore_rounded,
                    small
                        ? t('Find', 'Хайх')
                        : t('Find products', 'Бараа хайх'),
                    'brand-discovery',
                  ),
                  tab(
                    _ResearchView.queue,
                    Icons.inventory_2_outlined,
                    t('Drafts · ${queue.length}', 'Ноорог · ${queue.length}'),
                    'ai-drafts',
                  ),
                  tab(
                    _ResearchView.learning,
                    Icons.school_outlined,
                    t('Learning', 'Сургалт'),
                    'ai-learning',
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: line),
            Expanded(
              child: LayoutBuilder(
                builder: (context, box) {
                  final wide = box.maxWidth >= 865;
                  return SingleChildScrollView(
                    controller: area,
                    padding: EdgeInsets.all(inset),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: content),
                              gap(24),
                              SizedBox(width: 318, child: modelTools()),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (!reviewing && view == _ResearchView.find) ...[
                                modelTools(),
                                gap(18),
                              ],
                              content,
                              if (reviewing || view != _ResearchView.find) ...[
                                gap(16),
                                modelTools(),
                              ],
                            ],
                          ),
                  );
                },
              ),
            ),
            if (!idle) const LinearProgressIndicator(minHeight: 2),
            if (!idle || notice.isNotEmpty)
              Container(
                padding: EdgeInsets.symmetric(horizontal: inset, vertical: 8),
                color: paper,
                constraints: const BoxConstraints(maxHeight: 96),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        child: SelectableText(
                          !idle ? busy : notice,
                          style: txt(
                            13,
                            FontWeight.w500,
                            noticeError ? red : teal,
                          ),
                        ),
                      ),
                    ),
                    if (!idle && batching)
                      TextButton(
                        onPressed: stopBatch
                            ? null
                            : () => setState(() => stopBatch = true),
                        child: Text(t('Stop', 'Зогсоох')),
                      ),
                  ],
                ),
              ),
            if (reviewing) ...[
              const Divider(height: 1),
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: inset,
                  vertical: small ? 5 : 12,
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  runSpacing: 4,
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton.icon(
                      key: const ValueKey('ai-save-draft'),
                      onPressed: idle
                          ? () => openSection(_ResearchView.queue)
                          : null,
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: Text(t('Save draft', 'Ноорог хадгалах')),
                    ),
                    if (brandSearchAvailable)
                      TextButton.icon(
                        onPressed: idle && value('title').isNotEmpty
                            ? () => exportProducts([_reviewRow])
                            : null,
                        icon: const Icon(Icons.download_rounded, size: 18),
                        label: Text(t('Export', 'Гаргах')),
                      ),
                    FilledButton.icon(
                      key: const ValueKey('brand-register'),
                      onPressed: idle ? register : null,
                      icon: const Icon(Icons.add, size: 18),
                      label: Text(t('Review registration', 'Бүртгэл шалгах')),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
