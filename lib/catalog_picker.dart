part of 'main.dart';

/// Keep the search text separate from the saved selection. Dismissing a menu
/// (including Escape or tapping outside) leaves the draft untouched.
class _CatalogPicker extends StatelessWidget {
  const _CatalogPicker({
    super.key,
    required this.id,
    required this.title,
    required this.hint,
    required this.options,
    required this.value,
    required this.mn,
    required this.onChoose,
    this.scanner,
    this.allowCustom = true,
    this.addLabel,
    this.onAddQuery,
  });

  final String id, title, hint, value;
  final List<CatalogOption> options;
  final bool mn;
  final Workspace? scanner;
  final bool allowCustom;
  final ValueChanged<String> onChoose;
  final String? addLabel;
  final ValueChanged<String>? onAddQuery;

  bool isSelected(String candidate) =>
      id == 'manufacturer' ? sameBrand(value, candidate) : value == candidate;

  Future<void> open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final anchor = box.localToGlobal(Offset.zero) & box.size;
    final selection = await showGeneralDialog<({String value, bool add})>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: MediaQuery.sizeOf(context).width < 600
          ? Colors.black26
          : Colors.transparent,
      transitionDuration: const Duration(milliseconds: 120),
      pageBuilder: (_, _, _) => _CatalogMenu(this, anchor),
    );
    if (!context.mounted || selection == null) return;
    if (selection.add) {
      onAddQuery?.call(selection.value);
    } else {
      onChoose(selection.value);
    }
  }

  @override
  Widget build(BuildContext context) {
    final option = options.where((o) => isSelected(o.value)).firstOrNull;
    final display = option?.title(mn) ?? value;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: () => open(context),
        borderRadius: radius(10),
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: title,
            floatingLabelBehavior: FloatingLabelBehavior.always,
            suffixIcon: const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 20,
              color: muted,
            ),
            suffixIconConstraints: const BoxConstraints(minWidth: 36),
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 13,
              vertical: 15,
            ),
          ),
          child: label(
            display.isEmpty ? hint : display,
            weight: display.isEmpty ? FontWeight.w400 : FontWeight.w500,
            color: display.isEmpty ? muted : ink,
          ),
        ),
      ),
    );
  }
}

class _CatalogMenu extends StatefulWidget {
  const _CatalogMenu(this.field, this.anchor);
  final _CatalogPicker field;
  final Rect anchor;

  @override
  State<_CatalogMenu> createState() => _CatalogMenuState();
}

class _CatalogMenuState extends State<_CatalogMenu> {
  _CatalogPicker get field => widget.field;
  String t(String en, String mn) => field.mn ? mn : en;
  final query = TextEditingController();
  final scroll = ScrollController();
  late final focus = FocusNode(onKeyEvent: handleKeys);
  late List<CatalogOption> results = [
    ...field.options.where((o) => field.isSelected(o.value)),
    ...field.options.where((o) => !field.isSelected(o.value)),
  ];
  static const rowHeight = 44.0;
  int active = 0, pageSize = 25, visibleStart = 0;
  int get pageStart =>
      math.min(active, math.max(results.length - 1, 0)) ~/ pageSize * pageSize;
  String get typed => query.text.trim();
  bool get canAdd => field.onAddQuery != null && field.addLabel != null;
  bool get canCreate =>
      !canAdd &&
      field.allowCustom &&
      typed.isNotEmpty &&
      (results.isEmpty || !isExactChoice(results.first, typed));

  @override
  void dispose() {
    focus.dispose();
    query.dispose();
    scroll.dispose();
    super.dispose();
  }

  void filter(String text) {
    setState(() {
      results = searchOptions(field.options, text);
      active = 0;
    });
    if (scroll.hasClients) scroll.jumpTo(0);
  }

  void choose(String value) =>
      Navigator.of(context).pop((value: value, add: false));
  void add() => Navigator.of(context).pop((value: typed, add: true));
  Widget addAction() => TextButton.icon(
    key: ValueKey('add-option-${field.id}'),
    onPressed: add,
    style: TextButton.styleFrom(
      backgroundColor: active == results.length ? soft : null,
      alignment: Alignment.centerLeft,
    ),
    icon: const Icon(Icons.add_rounded, size: 18),
    label: Text(field.addLabel!, maxLines: 1, overflow: TextOverflow.ellipsis),
  );

  KeyEventResult handleKeys(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (event is KeyUpEvent ||
        (key != LogicalKeyboardKey.arrowUp &&
            key != LogicalKeyboardKey.arrowDown)) {
      return KeyEventResult.ignored;
    }
    final count = results.length + (canCreate || canAdd ? 1 : 0);
    if (count == 0) return KeyEventResult.handled;
    setState(
      () => active = (active + (key == LogicalKeyboardKey.arrowDown ? 1 : -1))
          .clamp(0, count - 1),
    );
    // Resolve the viewport after crossing the first or last row of a page.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !scroll.hasClients) return;
      final position = scroll.position;
      final top = (active - visibleStart) * rowHeight;
      final bottom = top + rowHeight - position.viewportDimension;
      final target = top < scroll.offset
          ? top
          : math.max(scroll.offset, bottom);
      scroll.jumpTo(target.clamp(0.0, position.maxScrollExtent));
    });
    return KeyEventResult.handled;
  }

  Widget row(BuildContext context, int index) {
    if (index == results.length && canAdd) return addAction();
    final option = index < results.length ? results[index] : null;
    final selected = option != null && field.isSelected(option.value);
    final text =
        option?.title(field.mn) ?? t('Use “$typed”', '“$typed” сонгох');
    final highlight = active == index;
    return Material(
      color: highlight ? soft : Colors.transparent,
      borderRadius: radius(8),
      child: InkWell(
        key: ValueKey(
          option == null
              ? 'custom-${field.id}'
              : 'option-${field.id}-${option.value}',
        ),
        borderRadius: radius(8),
        onTap: () => choose(option?.value ?? typed),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              if (option == null) ...[
                const Icon(Icons.add_rounded, size: 18, color: indigo),
                gap(8),
              ],
              Expanded(
                child: label(
                  text,
                  color: selected || option == null || highlight ? indigo : ink,
                  weight: highlight || selected
                      ? FontWeight.w700
                      : FontWeight.w500,
                ),
              ),
              if (selected)
                const Icon(Icons.check_rounded, size: 19, color: indigo),
            ],
          ),
        ),
      ),
    );
  }

  Widget menu(double maxHeight) {
    final paged = results.length > math.min(pageSize, 25) && maxHeight >= 300;
    final offset = paged ? pageStart : 0;
    visibleStart = offset;
    final length = paged
        ? math.min(pageSize, results.length - offset)
        : results.length;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Material(
        elevation: 6,
        shadowColor: ink.withValues(alpha: .14),
        color: white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: const BorderSide(color: line),
          borderRadius: radius(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: TextField(
                key: ValueKey('search-${field.id}'),
                autofocus: true,
                focusNode: focus,
                controller: query,
                autocorrect: false,
                textInputAction: TextInputAction.done,
                style: txt(14),
                onChanged: filter,
                onSubmitted: (_) {
                  if (active < results.length) {
                    choose(results[active].value);
                  } else if (canAdd) {
                    add();
                  } else if (canCreate) {
                    choose(typed);
                  }
                },
                decoration: InputDecoration(
                  isDense: true,
                  hintText: t(
                    'Search ${field.title.toLowerCase()}',
                    '${field.title} хайх',
                  ),
                  hintStyle: txt(14, FontWeight.w400, muted),
                  contentPadding: const EdgeInsets.symmetric(vertical: 13),
                  prefixIcon: field.scanner == null
                      ? const Icon(
                          Icons.search_rounded,
                          size: 20,
                          color: indigo,
                        )
                      : ProductScanButton(
                          w: field.scanner!,
                          key: ValueKey('scan-${field.id}'),
                          onCode: (code) {
                            query.text = code;
                            filter(code);
                            focus.requestFocus();
                          },
                        ),
                  suffixIcon: IconButton(
                    tooltip: query.text.isEmpty
                        ? t('Close', 'Хаах')
                        : t('Clear search', 'Хайлтыг арилгах'),
                    icon: const Icon(Icons.close_rounded, size: 17),
                    onPressed: () {
                      if (query.text.isEmpty) {
                        Navigator.pop(context);
                      } else {
                        query.clear();
                        filter('');
                        focus.requestFocus();
                      }
                    },
                  ),
                ),
              ),
            ),
            if (paged)
              _PageControls(
                id: 'picker-${field.id}',
                t: t,
                start: offset,
                size: pageSize,
                total: results.length,
                onChange: (value, newSize) {
                  setState(() {
                    pageSize = newSize;
                    active = value ~/ newSize * newSize;
                  });
                  if (scroll.hasClients) scroll.jumpTo(0);
                  focus.requestFocus();
                },
              ),
            if (results.isEmpty && !canCreate && maxHeight >= 180)
              Padding(
                padding: const EdgeInsets.all(12),
                child: label(
                  t('No results found', 'Илэрц олдсонгүй'),
                  color: muted,
                ),
              ),
            Flexible(
              child: Padding(
                padding: const EdgeInsets.only(left: 6, right: 6, bottom: 6),
                child: Scrollbar(
                  controller: scroll,
                  child: ListView.builder(
                    primary: false,
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    controller: scroll,
                    itemExtent: rowHeight,
                    itemCount:
                        length +
                        ((canCreate || canAdd) && maxHeight < 180 ? 1 : 0),
                    itemBuilder: (c, i) => row(c, i + offset),
                  ),
                ),
              ),
            ),
            if ((canCreate || canAdd) && maxHeight >= 180) ...[
              if (results.isNotEmpty) const Divider(height: 1, color: line),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 3, 6, 6),
                child: SizedBox(
                  height: rowHeight,
                  child: row(context, results.length),
                ),
              ),
            ],
            if (field.value.isNotEmpty &&
                typed.isEmpty &&
                maxHeight >= (canAdd ? 218 : 165)) ...[
              const Divider(height: 1, color: line),
              TextButton.icon(
                key: ValueKey('clear-${field.id}'),
                icon: const Icon(Icons.remove_circle_outline, size: 17),
                label: Text(t('Clear selection', 'Сонголтыг арилгах')),
                onPressed: () => choose(''),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final view = MediaQuery.of(context);
    final screen = view.size;
    final rect = widget.anchor;
    final edge = view.padding.top + 10;
    final base = view.viewInsets.bottom + view.padding.bottom + 10;
    final below = screen.height - base - rect.bottom - 5;
    final above = rect.top - edge - 5;
    final up = below < 270 && above > below;
    final compact =
        screen.width < 600 ||
        view.viewInsets.bottom > 0 ||
        math.max(below, above) < 200;
    final width = math.min(screen.width - 20, math.max(280.0, rect.width));
    return Stack(
      children: [
        if (compact)
          Positioned(
            left: 10,
            right: 10,
            bottom: base,
            child: menu((screen.height - edge - base).clamp(80.0, 458.0)),
          )
        else
          Positioned(
            left: rect.left.clamp(10.0, screen.width - width - 10),
            width: width,
            top: up ? null : rect.bottom + 5,
            bottom: up ? screen.height - rect.top + 5 : null,
            child: menu(math.min(up ? above : below, 340)),
          ),
      ],
    );
  }
}
