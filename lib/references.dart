part of 'main.dart';

/// Reference edits are scoped to a branch. A retired suggestion cannot rewrite
/// historical product, lot or invoice values.
class References {
  final Map<String, Map<String, String>> added = {};
  final Map<String, Set<String>> hidden = {};
  References();
  factory References.fromJson(Map<String, dynamic> json) {
    final data = References();
    for (final entry in (json['added'] as Map? ?? {}).entries) {
      data.added[entry.key] = Map<String, String>.from(entry.value);
    }
    for (final entry in (json['hidden'] as Map? ?? {}).entries) {
      data.hidden[entry.key] = Set<String>.from(entry.value);
    }
    return data;
  }
  Map<String, dynamic> toJson() => {
    'added': added,
    'hidden': hidden.map((k, v) => MapEntry(k, v.toList())),
  };
  String key(String group, Branch branch) => '${branch.name}/$group';
  String parent(String name, Branch branch) =>
      added[key('category', branch)]?[name] ?? '';
  List<CatalogOption> options(String group, Branch branch, StockBook stock) {
    final id = key(group, branch);
    final values = switch (group) {
      'category' => [
        for (final name in {
          ...StockBook.categories,
          ...stock.products.map((p) => p.category),
        })
          CatalogOption(name),
      ],
      'parent' => [
        const CatalogOption('Clinical', mn: 'Эмнэлэг'),
        const CatalogOption('Laboratory', mn: 'Лаборатори'),
      ],
      _ => catalogOptions(group, stock),
    };
    final known = <String>{};
    return [
      for (final o in [
        for (final name in added[id]?.keys ?? const <String>[])
          CatalogOption(name),
        ...values,
      ])
        if (!(hidden[id]?.contains(o.value) ?? false) &&
            known.add(choiceKey(group, o.value)))
          o,
    ];
  }

  void change(Branch b, String field, String? old, String name, String parent) {
    final id = key(field, b);
    final extra = added.putIfAbsent(id, () => {});
    final mask = hidden.putIfAbsent(id, () => {});
    if (old != null) {
      extra.remove(old);
      mask.add(old);
      if (field == 'parent') {
        added[key('category', b)]?.updateAll((k, p) => p == old ? name : p);
      }
    }
    if (name.isNotEmpty) {
      mask.remove(name);
      extra[name] = parent;
    }
  }
}

class _ReferencesPage extends StatefulWidget {
  const _ReferencesPage({super.key, required this.w});
  final Workspace w;
  @override
  State<_ReferencesPage> createState() => _ReferencesState();
}

/// The editor works on directory rows, not on product picker suggestions.
/// Labels are non-unique and may change, so never recover a row ID from a label.
class _DirectoryValue {
  _DirectoryValue(this.row);
  final WarehouseApiRow row;

  String read(String keys) {
    for (final key in keys.split(' ')) {
      final v = row[key];
      if (v is String || v is num) {
        final text = v.toString().trim();
        if (text.isNotEmpty && text != 'null') return text;
      }
    }
    return '';
  }

  static final uuid = RegExp(
    r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
    caseSensitive: false,
  );
  String get shortDate {
    final d = DateTime.tryParse(created);
    if (d == null || d.year <= 1) return '';
    return created.split(RegExp(r'[T ]')).first;
  }

  String get id => read('id');
  String get code => read('code');
  String get name =>
      read('name mn_name mnName english_name englishName en_name title');
  String get parent =>
      read('additional parent_category_code parentCategoryCode');
  String get parentName => read('additional_name additionalName');
  String get created => read('created_at createdAt');

  bool matches(String query, DateTimeRange? range) {
    if (range != null) {
      final date = DateTime.tryParse(created);
      if (date == null ||
          date.isBefore(range.start) ||
          !date.isBefore(range.end.add(const Duration(days: 1)))) {
        return false;
      }
    }
    if (query.isEmpty) return true;
    return [
      name,
      code,
      id,
      parent,
      parentName,
      created,
      read('mn_name mnName'),
      read('english_name englishName en_name'),
    ].join(' ').toLowerCase().contains(query);
  }
}

class _ReferencesState extends State<_ReferencesPage> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  static const serverGroups = {
    'country': 'COUNTRY',
    'parent': 'PRODUCT_PARENT_CATEGORY',
    'category': 'PRODUCT_CATEGORY',
    'manufacturer': 'PRODUCT_MANUFACTURER',
    'color': 'PRODUCT_COLOR',
    'size': 'PRODUCT_SIZE',
    'unit': 'PRODUCT_UNIT',
  };
  String field = 'manufacturer', query = '';
  int revision = 0, request = 0;
  ConnectedStock? source;
  DateTimeRange? dates;
  List<_DirectoryValue> rows = const [];
  String? problem;
  bool loading = false;
  Map<String, String> get groups => {
    if (!w.connected)
      'manufacturer': t('Brand / manufacturer', 'Брэнд / үйлдвэрлэгч'),
    'country': t('Country', 'Улс'),
    'parent': t('Parent category', 'Том ангилал'),
    'category': t('Category', 'Ангилал'),
    if (w.connected)
      'manufacturer': t('Brand / manufacturer', 'Брэнд / үйлдвэрлэгч'),
    'color': t('Color / shade', 'Өнгө'),
    'size': t('Size', 'Хэмжээ'),
    if (!w.connected) 'weight': t('Weight / volume', 'Жин / эзлэхүүн'),
    'unit': t('Unit', 'Нэгж'),
  };

  @override
  void initState() {
    super.initState();
    if (w.connected) {
      field = 'country';
      unawaited(load());
    }
  }

  @override
  void didUpdateWidget(_ReferencesPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (w.remote != source) unawaited(load());
  }

  void resetSearch() {
    revision++;
    query = '';
    dates = null;
  }

  Future<void> load() async {
    final current = source = w.remote;
    final version = ++request;
    setState(() {
      rows = const [];
      loading = current != null;
      problem = null;
    });
    if (current == null) return;
    bool active() => mounted && request == version && w.remote == current;
    try {
      final records = await current.api.referenceList(
        current.scope,
        serverGroups[field]!,
      );
      if (!active()) return;
      rows = current
          .directoryRows(field, records)
          .map(_DirectoryValue.new)
          .toList();
    } on InvoiceSignInExpired {
      if (active()) w.signOut();
    } catch (e) {
      if (!active()) return;
      problem = e is WarehouseApiException
          ? e.message(w.mn)
          : t(
              'Could not load reference data.',
              'Туслах утгыг татаж чадсангүй.',
            );
    } finally {
      if (active()) setState(() => loading = false);
    }
  }

  Future<void> filterDates() async {
    final current = field;
    final range = await showDateRangePicker(
      context: context,
      calendarDelegate: const _WarehouseCalendar(),
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      initialDateRange: dates,
    );
    if (!mounted || current != field || range == null) return;
    setState(() {
      dates = range;
    });
  }

  Future<void> edit({String? local, _DirectoryValue? original}) async {
    final current = w.remote;
    final group = field;
    final old = original?.name ?? local;
    final isCategory = field == 'category';
    String name = old ?? '';
    String parent = current != null
        ? original?.parent ?? ''
        : w.refs.parent(old ?? '', w.branch);
    List<CatalogOption> parents = const [];
    if (isCategory) {
      if (current == null) {
        parents = w.choices('parent');
      } else {
        try {
          final options = await current.api.refs(
            current.scope,
            'PRODUCT_PARENT_CATEGORY',
          );
          if (!mounted || group != field || current != w.remote) return;
          final seen = <String>{};
          parents = [
            for (final row in options.map(_DirectoryValue.new))
              if (row.code.isNotEmpty && seen.add(row.code))
                CatalogOption(
                  row.code,
                  en: row.name.isEmpty ? row.code : '${row.name} · ${row.code}',
                  mn: row.name.isEmpty ? row.code : '${row.name} · ${row.code}',
                  aliases: row.name,
                ),
          ];
        } on InvoiceSignInExpired {
          if (mounted && current == w.remote) w.signOut();
          return;
        } catch (e) {
          if (mounted && current == w.remote) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  e is WarehouseApiException
                      ? e.message(w.mn)
                      : t(
                          'Could not load parent categories.',
                          'Том ангиллыг татаж чадсангүй.',
                        ),
                ),
              ),
            );
          }
          return;
        }
      }
    }
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, refresh) => _Sheet(
          title: groups[field]!,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                key: const ValueKey('reference-name'),
                initialValue: name,
                autofocus: true,
                decoration: InputDecoration(
                  labelText: t('Name', 'Нэр'),
                  errorText: error,
                ),
                onChanged: (s) {
                  name = s.trim();
                },
              ),
              if (isCategory) ...[
                gap(14),
                _CatalogPicker(
                  key: const ValueKey('reference-parent'),
                  id: 'parent',
                  title: groups['parent']!,
                  hint: t('Choose a parent', 'Том ангилал сонгох'),
                  value: parent,
                  mn: w.mn,
                  allowCustom: false,
                  options: [
                    const CatalogOption('', en: 'None', mn: 'Байхгүй'),
                    ...parents,
                    if (parent.isNotEmpty &&
                        !parents.any((p) => p.value == parent))
                      CatalogOption(parent),
                  ],
                  onChoose: (v) => refresh(() => parent = v),
                ),
              ],
              if (local != null) ...[
                gap(10),
                label(
                  t(
                    'Existing products keep their recorded values.',
                    'Бүртгэлтэй барааны утга хэвээр үлдэнэ.',
                  ),
                  color: muted,
                  size: 13,
                  lines: 2,
                ),
              ],
              gap(16),
              FilledButton(
                key: const ValueKey('save-reference'),
                onPressed: () async {
                  if (name.isEmpty) {
                    refresh(
                      () => error = t('Enter a name.', 'Нэр оруулна уу.'),
                    );
                    return;
                  }
                  if (current == null) {
                    if (w
                        .choices(field)
                        .any((o) => o.value != old && isExactChoice(o, name))) {
                      refresh(
                        () => error = t(
                          'Enter a new, unique name.',
                          'Давхцахгүй шинэ нэр оруулна уу.',
                        ),
                      );
                      return;
                    }
                  } else {
                    if (group != field || current != w.remote) return;
                    if (original != null && original.id.isEmpty) return;
                    try {
                      await _savingOnline(c, w, (source) async {
                        await source.api.saveReference(source.scope, {
                          'id': original?.row['id'] ?? '',
                          'name': name,
                          'parentCode': serverGroups[group],
                          'additional': isCategory
                              ? parent
                              : original?.row['additional'] ?? '',
                        });
                      });
                    } on InvoiceSignInExpired {
                      if (c.mounted) Navigator.pop(c);
                      if (mounted && current == w.remote) w.signOut();
                      return;
                    } catch (e) {
                      if (c.mounted) {
                        refresh(() => error = _submissionError(w, e));
                      }
                      return;
                    }
                  }
                  if (c.mounted) Navigator.pop(c, true);
                },
                child: Text(t('Save', 'Хадгалах')),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved != true || !mounted || current != w.remote || group != field) {
      return;
    }
    setState(resetSearch);
    if (current != null) {
      await w.refreshOnline();
      if (mounted && current == w.remote) await load();
    } else {
      w.refs.change(w.branch, field, old, name, parent);
      w.commit();
    }
  }

  Future<void> remove(
    String name, {
    String? local,
    _DirectoryValue? row,
  }) async {
    final current = source;
    final group = field;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t('Remove “$name”?', '“$name” устгах уу?')),
        content: Text(
          current == null
              ? t(
                  'This removes the option from ${w.branchName} lists. Saved product records are unchanged.',
                  '${w.branchName} салбарын жагсаалтаас хасна. Хадгалсан барааны утга өөрчлөгдөхгүй.',
                )
              : t(
                  'Delete this reference from ${w.branchName}?',
                  '${w.branchName} салбарын туслах утгыг устгах уу?',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(t('Cancel', 'Болих')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(t('Remove', 'Хасах')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || current != w.remote || group != field) return;
    if (current != null) {
      if (row == null || row.id.isEmpty) return;
      final sent = await _saveToServer(
        context,
        w,
        (api, branch) => api.deleteReference(branch, row.id),
      );
      if (sent && mounted && current == w.remote) await load();
    } else {
      w.refs.change(w.branch, field, local, '', '');
      w.commit();
    }
  }

  Widget item(
    String name,
    Iterable<String> details, {
    String? local,
    _DirectoryValue? row,
    bool canRemove = true,
  }) {
    final editable = !w.connected || row != null && row.id.isNotEmpty;
    final subtitle = details
        .where(
          (d) => d.isNotEmpty && d != name && !_DirectoryValue.uuid.hasMatch(d),
        )
        .toSet()
        .join(' · ');
    return Row(
      children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: txt(14, FontWeight.w600)),
                if (subtitle.isNotEmpty)
                  Text(subtitle, style: txt(12, FontWeight.w400, muted)),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: t('Edit', 'Засах'),
          icon: const Icon(Icons.edit_outlined, size: 18, color: indigo),
          onPressed: editable ? () => edit(local: local, original: row) : null,
        ),
        IconButton(
          tooltip: t('Remove', 'Хасах'),
          icon: const Icon(Icons.delete_outline, size: 18, color: muted),
          onPressed: editable && canRemove
              ? () => remove(name, local: local, row: row)
              : null,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final local = w.connected ? const <CatalogOption>[] : w.choices(field);
    final filtered = searchOptions(local, query);
    final records = rows.where((r) => r.matches(query, dates)).toList();
    final size = w.connected ? records.length : filtered.length;
    final range = dates;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            label(
              t('Reference data', 'Туслах утга'),
              size: 26,
              weight: FontWeight.w800,
            ),
            if (!loading && problem == null)
              primary(
                t('Add value', 'Утга нэмэх'),
                Icons.add_rounded,
                () => edit(),
              ),
          ],
        ),
        gap(16),
        Wrap(
          spacing: 7,
          runSpacing: 8,
          children: [
            for (final g in groups.entries)
              ChoiceChip(
                key: ValueKey('reference-group-${g.key}'),
                label: Text(g.value),
                selected: g.key == field,
                selectedColor: soft,
                showCheckmark: false,
                backgroundColor: white,
                labelStyle: txt(
                  13,
                  FontWeight.w600,
                  g.key == field ? indigo : muted,
                ),
                onSelected: (_) {
                  if (g.key == field) return;
                  setState(() {
                    field = g.key;
                    resetSearch();
                  });
                  if (w.connected) unawaited(load());
                },
              ),
          ],
        ),
        gap(14),
        Panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: ValueKey((field, revision)),
                      onChanged: (v) => setState(() {
                        query = v.toLowerCase().trim();
                      }),
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.search_rounded),
                        hintText: t(
                          'Search ${groups[field]!.toLowerCase()}',
                          '${groups[field]} хайх',
                        ),
                      ),
                    ),
                  ),
                  if (w.connected) ...[
                    IconButton(
                      key: const ValueKey('reference-dates'),
                      tooltip: t('Created date', 'Үүсгэсэн огноо'),
                      onPressed: filterDates,
                      icon: const Icon(Icons.date_range_outlined),
                    ),
                    IconButton(
                      key: const ValueKey('reference-reload'),
                      tooltip: t('Reload group', 'Жагсаалтыг шинэчлэх'),
                      onPressed: loading ? null : load,
                      icon: const Icon(Icons.refresh_rounded),
                    ),
                  ],
                ],
              ),
              if (range != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: InputChip(
                    label: Text('${date(range.start)} – ${date(range.end)}'),
                    onDeleted: () => setState(() {
                      dates = null;
                    }),
                  ),
                ),
              gap(16),
              if (loading)
                const LinearProgressIndicator()
              else if (problem != null) ...[
                Text(problem!),
                TextButton(
                  onPressed: load,
                  child: Text(t('Retry', 'Дахин оролдох')),
                ),
              ] else ...[
                label(
                  '${w.branchName}   /   ${groups[field]}   ·   $size',
                  size: 13,
                  color: muted,
                  lines: 2,
                ),
                gap(8),
                if (size == 0)
                  Text(t('No matching values.', 'Тохирох утга олдсонгүй.')),
                if (w.connected)
                  WarehousePages(
                    w: w,
                    id: 'refs-$field',
                    rows: records,
                    resetKey: (field, query, dates),
                    builder: (page) => Column(
                      children: [
                        for (final row in page) ...[
                          const Divider(height: 1, color: line),
                          item(
                            row.name.isNotEmpty
                                ? row.name
                                : (row.code.isNotEmpty ? row.code : row.id),
                            [
                              row.parentName,
                              if (row.parentName != row.parent) row.parent,
                              row.code,
                              if (row.row['origin'] == 'supplier')
                                t('Supplier', 'Нийлүүлэгч'),
                              if (row.row['origin'] == 'product')
                                t('From catalog', 'Барааны бүртгэлээс'),
                              row.shortDate,
                            ],
                            row: row,
                          ),
                        ],
                      ],
                    ),
                  ),
                if (!w.connected)
                  WarehousePages(
                    w: w,
                    id: 'refs-$field',
                    rows: filtered,
                    resetKey: (field, query),
                    builder: (page) => Column(
                      children: [
                        for (final option in page) ...[
                          const Divider(height: 1, color: line),
                          item(
                            field == 'category'
                                ? w.category(option.value)
                                : option.title(w.mn),
                            [
                              if (field == 'category')
                                w.refs.parent(option.value, w.branch),
                              if (option.mn != option.en) option.title(!w.mn),
                            ],
                            local: option.value,
                            canRemove: field != 'category' || local.length > 1,
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ],
          ),
          pad: 15,
        ),
      ],
    );
  }
}
