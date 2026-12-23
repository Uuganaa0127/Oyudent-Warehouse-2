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

class _ReferencesState extends State<_ReferencesPage> {
  Workspace get w => widget.w;
  String t(String en, String mn) => w.t(en, mn);
  String field = 'manufacturer', query = '';
  static const serverGroups = {
    'manufacturer': 'PRODUCT_MANUFACTURER',
    'country': 'COUNTRY',
    'parent': 'PRODUCT_PARENT_CATEGORY',
    'category': 'PRODUCT_CATEGORY',
    'color': 'PRODUCT_COLOR',
    'size': 'PRODUCT_SIZE',
    'unit': 'PRODUCT_UNIT',
  };
  String referenceId(String label) =>
      w.remote?.referenceData(field, label)?['id']?.toString().trim() ?? '';
  bool editable(String label) => !w.connected || referenceId(label).isNotEmpty;
  int count = 25;
  Map<String, String> get groups => {
    'manufacturer': t('Brand / manufacturer', 'Брэнд / үйлдвэрлэгч'),
    'country': t('Country', 'Улс'),
    'parent': t('Parent category', 'Том ангилал'),
    'category': t('Category', 'Ангилал'),
    'color': t('Color / shade', 'Өнгө'),
    'size': t('Size', 'Хэмжээ'),
    'weight': t('Weight / volume', 'Жин / эзлэхүүн'),
    'unit': t('Unit', 'Нэгж'),
  };
  List<CatalogOption> get choices =>
      w.remote?.editorChoices(field) ?? w.choices(field);
  String display(CatalogOption o) =>
      !w.connected && field == 'category' ? w.category(o.value) : o.title(w.mn);

  Future<void> edit([String? old]) async {
    final original = old == null ? null : w.remote?.referenceData(field, old);
    String name = original?['name']?.toString() ?? old ?? '';
    String parent = w.refs.parent(old ?? '', w.branch);
    final parents = field == 'category'
        ? w.choices('parent')
        : const <CatalogOption>[];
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
              if (field == 'category') ...[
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
              if (old != null) ...[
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
                onPressed: () {
                  if (name.isEmpty ||
                      choices.any(
                        (o) => o.value != old && isExactChoice(o, name),
                      )) {
                    refresh(
                      () => error = t(
                        'Enter a new, unique name.',
                        'Давхцахгүй шинэ нэр оруулна уу.',
                      ),
                    );
                    return;
                  }
                  Navigator.pop(c, true);
                },
                child: Text(t('Save', 'Хадгалах')),
              ),
            ],
          ),
        ),
      ),
    );
    if (saved == true && mounted) {
      if (w.connected) {
        final current = w.remote!;
        final id = old == null ? '' : referenceId(old);
        final group = serverGroups[field];
        if (group == null || old != null && id.isEmpty) return;
        final extra =
            field != 'category' || parent == w.refs.parent(old ?? '', w.branch)
            ? (original?['additional'] ?? '')
            : current.code('parent', parent);
        final sent = await _saveToServer(context, w, (api, branch) async {
          await api.saveReference(branch, {
            'id': id,
            'name': name,
            'parentCode': group,
            'additional': extra,
          });
        });
        if (!mounted || !sent) return;
      } else {
        w.refs.change(w.branch, field, old, name, parent);
      }
      setState(() {
        query = '';
        count = 25;
        revision++;
      });
      w.commit();
    }
  }

  int revision = 0;
  Future<void> remove(CatalogOption o) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t('Remove “${display(o)}”?', '“${display(o)}” устгах уу?')),
        content: Text(
          t(
            'This removes the option from ${w.branchName} lists. Saved product records are unchanged.',
            '${w.branchName} салбарын жагсаалтаас хасна. Хадгалсан барааны утга өөрчлөгдөхгүй.',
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
    if (ok == true && mounted) {
      if (w.connected) {
        final id = referenceId(o.value);
        if (id.isNotEmpty) {
          await _saveToServer(
            context,
            w,
            (api, branch) => api.deleteReference(branch, id),
          );
        }
        return;
      }
      w.refs.change(w.branch, field, o.value, '', '');
      w.commit();
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = choices;
    final filtered = searchOptions(all, query);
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
            if (!w.connected || serverGroups.containsKey(field))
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
                onSelected: (_) => setState(() {
                  field = g.key;
                  count = 25;
                  query = '';
                }),
              ),
          ],
        ),
        gap(14),
        Panel(
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                key: ValueKey((field, revision)),
                onChanged: (v) => setState(() {
                  query = v;
                  count = 25;
                }),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded),
                  hintText: t(
                    'Search ${groups[field]!.toLowerCase()}',
                    '${groups[field]} хайх',
                  ),
                ),
              ),
              gap(16),
              label(
                '${w.branchName}   /   ${groups[field]}   ·   ${filtered.length}',
                size: 13,
                color: muted,
              ),
              gap(8),
              for (final option in filtered.take(count)) ...[
                const Divider(height: 1, color: line),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          label(display(option), lines: 2),
                          if (field == 'category' &&
                              w.refs.parent(option.value, w.branch).isNotEmpty)
                            label(
                              w.refs.parent(option.value, w.branch),
                              color: muted,
                              size: 12,
                            ),
                          if (option.mn != option.en)
                            label(option.title(!w.mn), size: 12, color: muted),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: t('Edit', 'Засах'),
                      icon: const Icon(
                        Icons.edit_outlined,
                        size: 18,
                        color: indigo,
                      ),
                      onPressed: editable(option.value)
                          ? () => edit(option.value)
                          : null,
                    ),
                    IconButton(
                      tooltip: t('Remove', 'Хасах'),
                      icon: const Icon(
                        Icons.delete_outline,
                        size: 18,
                        color: muted,
                      ),
                      onPressed:
                          !editable(option.value) ||
                              field == 'category' && all.length <= 1
                          ? null
                          : () => remove(option),
                    ),
                  ],
                ),
              ],
              if (filtered.length > count)
                TextButton(
                  onPressed: () => setState(() => count += 25),
                  child: Text(t('Show more', 'Цааш үзэх')),
                ),
            ],
          ),
          pad: 15,
        ),
      ],
    );
  }
}
