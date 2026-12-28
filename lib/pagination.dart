part of 'main.dart';

/// Filter the complete collection before passing rows here. Lists keep their
/// own lazy builders, selection and draft state independent of the page.
class WarehousePages<T> extends StatefulWidget {
  const WarehousePages({
    super.key,
    required this.w,
    required this.id,
    required this.rows,
    required this.resetKey,
    required this.builder,
    this.bounded = false,
    this.followAppends = false,
    this.scrollController,
  });

  final Workspace w;
  final String id;
  final List<T> rows;
  final Object? resetKey;
  final Widget Function(List<T> rows) builder;
  final bool bounded, followAppends;
  final ScrollController? scrollController;

  @override
  State<WarehousePages<T>> createState() => _WarehousePagesState<T>();
}

class _WarehousePagesState<T> extends State<WarehousePages<T>> {
  int start = 0, size = 25;
  late Object branch;

  @override
  void initState() {
    super.initState();
    branch = widget.w.branch;
  }

  @override
  void didUpdateWidget(WarehousePages<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id ||
        widget.resetKey != oldWidget.resetKey ||
        branch != widget.w.branch) {
      branch = widget.w.branch;
      start = 0;
    } else if (widget.followAppends &&
        widget.rows.length > oldWidget.rows.length) {
      start = (widget.rows.length - 1) ~/ size * size;
    }
    start = math.min(start, math.max(0, widget.rows.length - 1) ~/ size * size);
  }

  void change(int offset, int newSize) {
    setState(() {
      size = newSize;
      start = offset ~/ size * size;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final scroll = widget.scrollController;
      if (scroll != null && scroll.hasClients) scroll.jumpTo(0);
      if (!widget.bounded) Scrollable.ensureVisible(context);
    });
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final paged = rows.length > math.min(25, size);
    if (!paged && !widget.bounded) return widget.builder(rows);
    final end = math.min(start + size, rows.length);
    final body = widget.builder(rows.sublist(start, end));
    final controls = _PageControls(
      id: widget.id,
      t: widget.w.t,
      start: start,
      size: size,
      total: rows.length,
      onChange: change,
    );
    if (widget.bounded) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (paged) controls,
          Expanded(child: body),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        controls,
        body,
        if (end - start >= 10)
          _PageControls(
            id: '${widget.id}-bottom',
            t: widget.w.t,
            start: start,
            size: size,
            total: rows.length,
            onChange: change,
          ),
      ],
    );
  }
}

class _PageControls extends StatelessWidget {
  const _PageControls({
    required this.id,
    required this.t,
    required this.start,
    required this.size,
    required this.total,
    required this.onChange,
  });

  final String id;
  final String Function(String, String) t;
  final int start, size, total;
  final void Function(int offset, int newSize) onChange;
  int get pages => (total + size - 1) ~/ size;
  int get page => start ~/ size + 1;

  Future<void> jump(BuildContext context) async {
    String value = '';
    final target = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, update) {
          final n = int.tryParse(value) ?? 0;
          final valid = n > 0 && n <= pages;
          void submit() {
            if (valid) Navigator.pop(ctx, n);
          }

          return AlertDialog(
            title: Text(t('Go to page', 'Хуудас руу очих')),
            content: TextField(
              key: ValueKey('page-$id-input'),
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                hintText: '1 – $pages',
                errorText: value.isNotEmpty && !valid ? '1 – $pages' : null,
              ),
              onChanged: (s) => update(() => value = s),
              onSubmitted: (_) => submit(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(t('Cancel', 'Болих')),
              ),
              FilledButton(
                onPressed: valid ? submit : null,
                child: Text(t('Go', 'Очих')),
              ),
            ],
          );
        },
      ),
    );
    if (target != null && context.mounted && context.widget is _PageControls) {
      final current = context.widget as _PageControls;
      if (current.id != id || current.total != total || current.size != size) {
        return;
      }
      current.onChange((target - 1) * size, size);
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget button(String name, String hint, IconData icon, int target) =>
        IconButton(
          key: ValueKey('page-$id-$name'),
          tooltip: hint,
          iconSize: 20,
          color: indigo,
          constraints: const BoxConstraints.tightFor(width: 36, height: 36),
          padding: EdgeInsets.zero,
          onPressed: target < 1 || target > pages || target == page
              ? null
              : () => onChange((target - 1) * size, size),
          icon: Icon(icon),
        );
    final range = '${start + 1}–${math.min(start + size, total)} / $total';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
      child: Wrap(
        alignment: WrapAlignment.center,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(range, style: txt(13, FontWeight.w600, ink)),
              gap(8),
              PopupMenuButton<int>(
                key: ValueKey('page-$id-size'),
                tooltip: t('Rows per page', 'Хуудас дахь мөрийн тоо'),
                initialValue: size,
                onSelected: (value) => onChange(start, value),
                itemBuilder: (_) => [
                  for (final n in const [10, 25, 50, 100])
                    PopupMenuItem(
                      value: n,
                      child: Text(t('$n per page', '$n мөр')),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 8,
                    horizontal: 4,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('$size', style: txt(13, FontWeight.w600, indigo)),
                      const Icon(
                        Icons.arrow_drop_down,
                        size: 18,
                        color: indigo,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                button(
                  'first',
                  t('First page', 'Эхний хуудас'),
                  Icons.first_page,
                  1,
                ),
                button(
                  'prev',
                  t('Previous page', 'Өмнөх хуудас'),
                  Icons.chevron_left,
                  page - 1,
                ),
                Tooltip(
                  message: t('Go to page', 'Хуудас руу очих'),
                  child: TextButton(
                    key: ValueKey('page-$id-jump'),
                    onPressed: pages > 1 ? () => jump(context) : null,
                    child: Text('$page / $pages'),
                  ),
                ),
                button(
                  'next',
                  t('Next page', 'Дараагийн хуудас'),
                  Icons.chevron_right,
                  page + 1,
                ),
                button(
                  'last',
                  t('Last page', 'Сүүлийн хуудас'),
                  Icons.last_page,
                  pages,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
