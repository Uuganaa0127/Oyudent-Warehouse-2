part of 'main.dart';

enum _LanguageView { approved, corrections, glossary }

/// Language memory and its revision trail stay on the current device.
class BrandLearning extends StatefulWidget {
  const BrandLearning(this.w, {super.key, required this.onReview});
  final Workspace w;
  final void Function(Map<String, dynamic>) onReview;

  @override
  State<BrandLearning> createState() => _BrandLearningState();
}

class _BrandLearningState extends State<BrandLearning> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  final search = TextEditingController();
  var view = _LanguageView.approved;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  String normalized(String text) =>
      text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  Future<void> editTerm([Map<String, dynamic>? term]) async {
    final form = GlobalKey<FormState>();
    var en = (term?['en'] ?? '').toString();
    var mn = (term?['mn'] ?? '').toString();
    final saved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(
          term == null
              ? t('Add term', 'Нэр томьёо нэмэх')
              : t('Edit term', 'Нэр томьёо засах'),
        ),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const ValueKey('glossary-en'),
                initialValue: en,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(labelText: t('English', 'Англи')),
                onChanged: (v) => en = v,
                validator: (v) {
                  final key = normalized(v ?? '');
                  if (!RegExp('[a-z]').hasMatch(key)) {
                    return t(
                      'Enter an English term.',
                      'Англи нэр томьёо оруулна уу.',
                    );
                  }
                  if (w.languageTerms.any(
                    (row) => row != term && normalized(row['en'] ?? '') == key,
                  )) {
                    return t(
                      'This term already exists.',
                      'Энэ нэр томьёо бүртгэлтэй.',
                    );
                  }
                  return null;
                },
              ),
              gap(14),
              TextFormField(
                key: const ValueKey('glossary-mn'),
                initialValue: mn,
                decoration: InputDecoration(
                  labelText: t('Mongolian', 'Монгол'),
                ),
                onChanged: (v) => mn = v,
                validator: (v) => RegExp('[А-Яа-яЁёӨөҮү]').hasMatch(v ?? '')
                    ? null
                    : t(
                        'Enter the Mongolian translation.',
                        'Монгол орчуулгыг оруулна уу.',
                      ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('Cancel', 'Болих')),
          ),
          FilledButton(
            key: const ValueKey('glossary-save'),
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(dialog, true);
            },
            child: Text(t('Save', 'Хадгалах')),
          ),
        ],
      ),
    );
    if (!mounted || saved != true) return;
    final entry = {...?term, 'en': en.trim(), 'mn': mn.trim()};
    if (term == null) {
      w.languageTerms.insert(0, entry);
    } else {
      final index = w.languageTerms.indexOf(term);
      if (index < 0) return;
      w.languageTerms[index] = entry;
    }
    search.clear();
    w.commit();
  }

  String fieldTitle(String field) => switch (field) {
    'mnName' => t('Mongolian name', 'Монгол нэр'),
    'mn' => t('Mongolian description', 'Монгол тайлбар'),
    _ => t('English description', 'Англи тайлбар'),
  };

  Iterable<Map> changes(Map revision) =>
      (revision['changes'] as List? ?? const []).whereType<Map>().where(
        (change) =>
            const {'en', 'mn', 'mnName'}.contains(change['field']) &&
            change['before'] is String &&
            (change['before'] as String).trim().isNotEmpty &&
            change['after'] is String,
      );

  Future<void> restore(
    Map<String, dynamic> row,
    Map<String, String> previous,
  ) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(
          t('Approve earlier wording?', 'Өмнөх орчуулгыг батлах уу?'),
        ),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${row['brand']} · ${row['title']}',
              style: txt(15, FontWeight.w700),
            ),
            gap(10),
            Text(
              t(
                'This adds a new correction and keeps the full history.',
                'Шинэ засвар нэмж, өмнөх түүхийг хэвээр үлдээнэ.',
              ),
              style: txt(13, FontWeight.w400, muted),
            ),
            for (final entry in previous.entries) ...[
              gap(12),
              Text(fieldTitle(entry.key), style: txt(13, FontWeight.w700)),
              Text(entry.value),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text(t('Cancel', 'Болих')),
          ),
          FilledButton(
            key: const ValueKey('learning-approve-restore'),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(t('Approve', 'Батлах')),
          ),
        ],
      ),
    );
    if (!mounted || approved != true || !w.translations.contains(row)) return;
    approveBrandTranslation(w.translations, {
      ...row,
      ...previous,
      'approved': DateTime.now().toUtc().toIso8601String(),
    });
    w.commit();
  }

  Widget entry(Map<String, dynamic> row, Map? revision) {
    final glossary = view == _LanguageView.glossary;
    final earlier = <String, String>{
      if (revision != null)
        for (final change in changes(revision))
          if (change['before'] != row[change['field']])
            change['field']: change['before'],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1, color: line),
        ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: Text(
            glossary ? row['en'] : '${row['brand']} · ${row['title']}',
            style: txt(14, FontWeight.w700),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            glossary
                ? row['mn']
                : [
                    if ((row['ref'] ?? '').isNotEmpty) row['ref'],
                    row['mnName'],
                  ].join(' · '),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Icon(
            glossary ? Icons.edit_outlined : Icons.chevron_right,
            size: 20,
            color: indigo,
          ),
          onTap: () => glossary ? editTerm(row) : widget.onReview(row),
        ),
        if (revision != null) ...[
          label(
            '${t('Revision', 'Засвар')} ${revision['revision']} · ${date(DateTime.tryParse(revision['date'] ?? ''))}',
            color: indigo,
            size: 12,
          ),
          for (final change in changes(revision)) ...[
            gap(8),
            Text(fieldTitle(change['field']), style: txt(12, FontWeight.w700)),
            Text(
              '${t('Before', 'Өмнөх')} · ${change['before']}',
              style: txt(13, FontWeight.w400, muted),
            ),
            Text(
              '${t('After', 'Зассан')} · ${change['after']}',
              style: txt(13),
            ),
          ],
          if (earlier.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                icon: const Icon(Icons.history, size: 17),
                onPressed: () => restore(row, earlier),
                label: Text(
                  t('Restore previous text', 'Өмнөх текстийг сэргээх'),
                ),
              ),
            ),
          gap(8),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: w,
    builder: (context, _) {
      final records = w.translations.where(
        (row) =>
            row['approved'] == true ||
            DateTime.tryParse('${row['approved']}') != null,
      );
      final words = normalized(search.text).split(' ');
      final heading = switch (view) {
        _LanguageView.approved => t(
          'Approved translations',
          'Баталсан орчуулга',
        ),
        _LanguageView.corrections => t('Correction history', 'Засварын түүх'),
        _LanguageView.glossary => t('Glossary terms', 'Нэр томьёо'),
      };
      final results = <(Map<String, dynamic>, Map?)>[];
      for (final row
          in view == _LanguageView.glossary ? w.languageTerms : records) {
        final text = [
          for (final key in [
            'title',
            'brand',
            'ref',
            'source',
            'en',
            'mnName',
            'mn',
          ])
            row[key] ?? '',
        ].join(' ');
        if (view != _LanguageView.corrections) {
          if (words.every(normalized(text).contains)) results.add((row, null));
          continue;
        }
        for (final rev
            in (row['corrections'] as List? ?? const []).whereType<Map>()) {
          if (rev['approved'] != true) continue;
          final details = changes(rev)
              .map((c) => '${c['before']} ${c['after']}')
              .join(' ');
          final match = normalized('$text ${rev['date']} $details');
          if (words.every(match.contains)) results.add((row, rev));
        }
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final option in _LanguageView.values)
                ChoiceChip(
                  key: ValueKey('learning-${option.name}'),
                  selected: view == option,
                  showCheckmark: false,
                  label: Text(switch (option) {
                    _LanguageView.approved => t('Approved', 'Баталсан'),
                    _LanguageView.corrections => t(
                      'Corrections',
                      'Засварын түүх',
                    ),
                    _LanguageView.glossary => t('Glossary', 'Нэр томьёо'),
                  }),
                  onSelected: (_) => setState(() {
                    if (view != option) search.clear();
                    view = option;
                  }),
                ),
            ],
          ),
          gap(10),
          TextField(
            key: const ValueKey('learning-search'),
            controller: search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: t('Search', 'Хайх'),
              prefixIcon: view == _LanguageView.glossary
                  ? const Icon(Icons.search_rounded)
                  : ProductScanButton(
                      w: w,
                      key: const ValueKey('learning-scan'),
                      onCode: (code) => setState(() => search.text = code),
                    ),
              suffixIcon: search.text.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () => setState(() {
                        search.clear();
                      }),
                      icon: const Icon(Icons.close_rounded),
                    ),
            ),
          ),
          gap(10),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              label(
                '$heading · ${results.length}',
                weight: FontWeight.w700,
                lines: 2,
              ),
              if (view == _LanguageView.glossary)
                TextButton.icon(
                  key: const ValueKey('glossary-add'),
                  onPressed: () => editTerm(),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(t('Add term', 'Нэр томьёо нэмэх')),
                ),
            ],
          ),
          gap(8),
          if (results.isEmpty)
            Text(
              search.text.isNotEmpty
                  ? t('No matches.', 'Илэрц олдсонгүй.')
                  : switch (view) {
                      _LanguageView.approved => t(
                        'Approved product translations will appear here.',
                        'Баталсан барааны орчуулга энд харагдана.',
                      ),
                      _LanguageView.corrections => t(
                        'No corrections yet.',
                        'Засвар хийгээгүй байна.',
                      ),
                      _LanguageView.glossary => t(
                        'Add an English term and its Mongolian translation.',
                        'Англи нэр томьёо болон монгол орчуулгыг нэмнэ үү.',
                      ),
                    },
              style: txt(13, FontWeight.w400, muted),
            ),
          WarehousePages(
            w: w,
            id: 'learning',
            rows: results,
            resetKey: (search.text, view),
            builder: (page) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (row, revision) in page) entry(row, revision),
              ],
            ),
          ),
        ],
      );
    },
  );
}
