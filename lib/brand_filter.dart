part of 'main.dart';

/// Search works on the selected brand only. Each page owns its own filter.
class _BrandFilter extends StatelessWidget {
  const _BrandFilter(this.w, this.id, this.value, this.choices, this.onChanged);
  final Workspace w;
  final String id, value;
  final Iterable<String> choices;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) {
    final brands = <String, String>{};
    for (final name in choices.where((s) => s.trim().isNotEmpty)) {
      brands.putIfAbsent(brandKey(name), () => name.trim());
    }
    final list = brands.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return _CatalogPicker(
      key: ValueKey(id),
      id: id,
      title: w.t('Brand', 'Брэнд'),
      hint: w.t('All brands', 'Бүх брэнд'),
      value: value,
      mn: w.mn,
      allowCustom: false,
      options: [for (final s in list) CatalogOption(s)],
      onChoose: onChanged,
    );
  }
}

Widget _searchWithBrand(Widget search, Widget filter) => LayoutBuilder(
  builder: (_, b) => b.maxWidth < 570
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [filter, gap(12), search],
        )
      : Row(
          children: [
            Expanded(child: search),
            gap(12),
            SizedBox(width: 235, child: filter),
          ],
        ),
);
