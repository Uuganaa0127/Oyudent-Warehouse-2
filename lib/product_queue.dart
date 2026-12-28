part of 'main.dart';

enum _ResearchView { find, queue, learning }

extension _ProductQueue on _BrandAssistantState {
  String get queueKey => 'research:${w.branch.name}';

  Map<String, dynamic> _rowFor(BrandProduct p) => {
    'title': p.title,
    'brand': p.brand,
    'ref': p.ref,
    'url': p.url,
    'source': p.source,
    'size': p.size,
    'weight': p.weight,
    'photos': p.photos,
    'mnName': '',
    'mn': '',
    'en': '',
  };

  Map<String, dynamic> get _reviewRow => {
    ..._rowFor(product),
    for (final name in ['en', 'mn', 'mnName']) name: value(name),
    if (generated != null) 'generated': generated,
    if (sourceBrand.isNotEmpty) 'sourceBrand': sourceBrand,
    'reviewed': approved,
  };

  void persistQueue() {
    w.saveDraft(queueKey, queue.isEmpty ? null : {'products': queue.toList()});
  }

  void storeCurrent() {
    if (!reviewing || value('title').isEmpty) return;
    final row = _reviewRow;
    final index = queue.indexWhere((r) => r['id'] == activeId);
    activeId ??= DateTime.now().microsecondsSinceEpoch.toString();
    row['id'] = activeId;
    if (index < 0) {
      queue.insert(0, row);
    } else {
      queue[index] = row;
    }
    persistQueue();
  }

  void openRecord(Map<String, dynamic> row, {bool memory = false}) {
    if (reviewing) storeCurrent();
    put('brand', row['brand'] ?? '');
    review(
      BrandProduct(
        title: row['title'] ?? '',
        brand: row['sourceBrand'] ?? row['brand'] ?? '',
        ref: row['ref'] ?? '',
        size: row['size'] ?? row['dimensions'] ?? '',
        weight: row['weight'] ?? row['packaging'] ?? '',
        url: row['url'] ?? '',
        source: row['source'] ?? '',
        photos: (row['photos'] as List? ?? []).cast<String>(),
      ),
    );
    loading = true;
    for (final key in ['en', 'mn', 'mnName']) {
      put(key, row[key] ?? '');
    }
    selected.addAll(photos.asMap().keys);
    activeId = memory ? null : row['id'];
    approved = memory || row['reviewed'] == true;
    generated = row['generated'] is Map
        ? Map<String, dynamic>.from(row['generated'])
        : null;
    loading = false;
    changed();
    rebuild(() {});
  }

  void openSection(_ResearchView next) {
    if (!idle) return;
    if (reviewing) storeCurrent();
    rebuild(() {
      view = next;
      reviewing = false;
      notice = '';
    });
    changed();
    if (area.hasClients) area.jumpTo(0);
  }

  Future<void> batchRead(Iterable<String> choices) async {
    final missing = choices
        .toSet()
        .where((u) => !queue.any((r) => r['url'] == u))
        .toList();
    if (missing.isEmpty) {
      feedback(
        t(
          'These products are already in the review queue.',
          'Бараанууд шалгах жагсаалтад аль хэдийн байна.',
        ),
      );
      return;
    }
    stopBatch = false;
    batching = true;
    await run(t('Preparing products…', 'Бараа бэлтгэж байна…'), () async {
      var done = 0, unread = 0, noTranslation = 0;
      for (final (i, url) in missing.indexed) {
        if (!mounted || stopBatch) break;
        rebuild(
          () => busy = t(
            'Reading product ${i + 1} of ${missing.length}…',
            'Бараа уншиж байна · ${i + 1}/${missing.length}',
          ),
        );
        try {
          final p = await readBrandProduct(
            url,
            brand: inferredBrand,
            preparePhoto: preparePhoto,
          );
          if (!mounted) return;
          final row = _rowFor(p)..['id'] = url;
          queue.add(row);
          chosenUrls.remove(url);
          persistQueue();
          done++;
          if (p.source.isNotEmpty && !stopBatch) {
            try {
              final tr = await requestTranslation(p);
              if (!mounted) return;
              row.addAll({
                'en': tr.en,
                'mn': tr.mn,
                'mnName': tr.mnName,
                'generated': {'en': tr.en, 'mn': tr.mn, 'mnName': tr.mnName},
              });
            } on FormatException {
              noTranslation++;
            }
            persistQueue();
          }
        } on FormatException {
          unread++;
        }
      }
      if (!mounted) return;
      rebuild(() {
        if (done > 0) view = _ResearchView.queue;
      });
      changed();
      feedback(
        t(
          '$done ready for review · $unread unreadable · $noTranslation need translation',
          '$done шалгахад бэлэн · $unread уншаагүй · $noTranslation орчуулах шаардлагатай',
        ),
        error: unread > 0,
      );
      if (area.hasClients) area.jumpTo(0);
    });
    batching = false;
  }

  Future<void> runAgent() async {
    final terms = value('agent')
        .split(RegExp(r'[\r\n]+'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toSet();
    if (terms.isEmpty) {
      feedback(
        t(
          'Enter a product link or name on each line.',
          'Мөр бүрт барааны холбоос эсвэл нэр оруулна уу.',
        ),
        error: true,
      );
      return;
    }
    final links = terms
        .where((s) => RegExp(r'^https?://', caseSensitive: false).hasMatch(s))
        .toSet();
    final queries = terms.difference(links);
    if (queries.isNotEmpty) {
      await run(
        t('Finding supplier links…', 'Нийлүүлэгчийн холбоос хайж байна…'),
        () async {
          final found = <String, BrandLink>{};
          var skipped = 0;
          for (final query in queries) {
            if (!mounted) return;
            try {
              final page = await searchBrandCatalogue(
                '',
                query: query,
                language: language,
              );
              for (final link in page.items.take(5)) {
                found[link.url] = link;
              }
            } on FormatException {
              skipped++;
            }
          }
          if (!mounted) return;
          rebuild(() {
            results = found.values.toList();
            nextCatalogue = '';
            chosenUrls.clear();
          });
          changed();
          feedback(
            t(
              'Choose matching product pages below. $skipped searches failed.',
              'Тохирох хуудсыг сонгоно уу. $skipped хайлт амжилтгүй.',
            ),
            error: skipped > 0,
          );
        },
      );
    }
    if (links.isNotEmpty && mounted) await batchRead(links);
  }

  Future<void> exportProducts(List<Map<String, dynamic>> rows) async {
    await run(t('Exporting products…', 'Бараа гаргаж байна…'), () async {
      final file = await exportProductResearch(rows);
      feedback(t('Products saved · $file', 'Бараа хадгаллаа · $file'));
    });
  }

  Widget queueView() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          label(
            t('Product drafts', 'Барааны ноорог'),
            weight: FontWeight.w700,
            size: 18,
          ),
          if (queue.isNotEmpty && brandSearchAvailable)
            OutlinedButton.icon(
              onPressed: idle ? () => exportProducts(queue) : null,
              icon: const Icon(Icons.file_download_outlined, size: 18),
              label: Text(t('Export products', 'Бараа гаргах')),
            ),
        ],
      ),
      gap(12),
      if (queue.isEmpty)
        Panel(
          Column(
            children: [
              tileIcon(Icons.inventory_2_outlined, indigo),
              gap(12),
              Text(
                t(
                  'Select catalogue results to prepare photos, descriptions and translations here.',
                  'Каталогоос бараагаа сонгоод зураг, тайлбар, орчуулгыг энд бэлтгэнэ.',
                ),
                textAlign: TextAlign.center,
              ),
              gap(10),
              TextButton(
                onPressed: () => openSection(_ResearchView.find),
                child: Text(t('Find products', 'Бараа хайх')),
              ),
            ],
          ),
        ),
      WarehousePages(
        w: w,
        id: 'queue',
        rows: queue,
        resetKey: w.branch,
        builder: (page) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final row in page) ...[
              Panel(
                pad: 12,
                onTap: idle ? () => openRecord(row) : null,
                Row(
                  children: [
                    if ((row['photos'] as List? ?? []).isNotEmpty)
                      _Photo(row['photos'][0], size: 54)
                    else
                      tileIcon(Icons.inventory_2_outlined, indigo),
                    gap(12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          label(
                            row['title'] ?? '',
                            lines: 2,
                            weight: FontWeight.w700,
                          ),
                          gap(4),
                          Text(
                            [row['brand'], row['ref'], row['mnName']]
                                .whereType<String>()
                                .where((v) => v.isNotEmpty)
                                .join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: txt(12, FontWeight.w400, muted),
                          ),
                          if (row['reviewed'] == true)
                            label(
                              t('Translation approved', 'Орчуулга батлагдсан'),
                              size: 12,
                              color: teal,
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: t('Remove draft', 'Ноорог хасах'),
                      onPressed: !idle
                          ? null
                          : () async {
                              if (!await _confirmDiscard(context, w) ||
                                  !mounted) {
                                return;
                              }
                              rebuild(() {
                                queue.remove(row);
                                if (activeId == row['id']) {
                                  activeId = null;
                                  clearReview();
                                }
                              });
                              persistQueue();
                              changed();
                            },
                      icon: const Icon(Icons.close_rounded, size: 18),
                    ),
                  ],
                ),
              ),
              gap(10),
            ],
          ],
        ),
      ),
      if (warehouseAiAvailable) _AiEntry(w),
    ],
  );
}
