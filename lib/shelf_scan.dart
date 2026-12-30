part of 'main.dart';

/// An opaque, local lookup key avoids treating a shelf QR as a lot number.
/// Include stable server IDs because different warehouses can print the same
/// code. Never trust a scanned ID to create or move inventory.
class ShelfLabel {
  ShelfLabel._(this.display, this.code, this.site, this.branch, this._identity);

  final String display, code, site, branch;
  final List<String> _identity;
  static const prefix = 'OYSH1-';
  late final String qr =
      '$prefix${sha256.convert(utf8.encode(jsonEncode(_identity)))}'
          .toUpperCase();

  static List<ShelfLabel> forBranch(Workspace w) {
    final source = w.remote;
    if (w.connected &&
        (source == null ||
            !source.shelvesAvailable ||
            source.branchId != w.branchIds[w.branch])) {
      return [];
    }
    final result = <ShelfLabel>[];
    final company = w.branch == Branch.centech ? 'C' : 'O';
    for (final display in w.shelves) {
      final site = w.locations.warehouseFor(w.branch, display);
      final id = source?.locationId(display) ?? '';
      final owner = source?.warehouseIdForShelf(display) ?? site;
      final code = source?.locationCode(id) ?? display;
      if (w.connected && (id.isEmpty || owner.isEmpty || code.trim().isEmpty)) {
        continue;
      }
      final address = ShelfAddress.parse(code);
      if (address != null && address.prefix != company) continue;
      result.add(
        ShelfLabel._(
          display,
          code,
          site == Locations.main
              ? w.t('Main warehouse', 'Үндсэн агуулах')
              : site,
          w.selectedBranch?.label ?? w.branchName,
          [
            company,
            source?.branchId ?? 'demo',
            owner,
            id,
            Locations._key(code),
          ],
        ),
      );
    }
    return result;
  }
}

/// Build offline and print only after the user opens the browser print dialog.
String shelfLabelDocument((List<ShelfLabel>, bool) input) {
  final (labels, mn) = input;
  final escape = const HtmlEscape().convert;
  final title = mn ? 'Тавиурын QR шошго' : 'Shelf QR labels';
  final print = mn ? 'Хэвлэх / PDF хадгалах' : 'Print / Save PDF';
  final html = StringBuffer('''<!doctype html>
<html lang="${mn ? 'mn' : 'en'}"><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'">
<title>$title</title><style>
@page{size:A4;margin:10mm}
body{margin:0;background:#e9eef5;font:14px Arial,sans-serif}
header,main{max-width:190mm;margin:5mm auto}
button{font:600 14px Arial;background:#2459dc;color:white;border:none;border-radius:6px;padding:12px 20px}
article{box-sizing:border-box;display:inline-flex;align-items:center;vertical-align:top;
width:92mm;min-height:38mm;margin:0 2mm 2mm 0;padding:3mm;gap:3mm;break-inside:avoid;
border:.2mm dashed #65768e;background:white;color:black;overflow-wrap:anywhere}
svg{width:30mm;height:30mm;flex-shrink:0}
p{margin:0;font-size:10pt;line-height:1.25;min-width:0}
strong{display:block;margin:1.5mm 0;font:700 16pt monospace}
@media print{body{background:white}header{display:none}main{margin:0}}
</style></head><body><header><button type="button" onclick="window.print()">$print</button>
 &nbsp; $title · ${labels.length}</header><main>''');
  for (final entry in labels) {
    html.write(
      '<article>${QrLabel(entry.qr).svg}<p>${escape(entry.branch)}'
      '<strong>${escape(entry.code)}</strong>${escape(entry.site)}</p></article>',
    );
  }
  return (html..write('</main></body></html>')).toString();
}

class _ShelfPrint extends StatefulWidget {
  const _ShelfPrint(this.w, this.labels, this.locked);
  final Workspace w;
  final List<ShelfLabel> labels;
  final String? locked;
  @override
  State<_ShelfPrint> createState() => _ShelfPrintState();
}

class _ShelfPrintState extends State<_ShelfPrint> {
  String query = '', message = '';
  bool busy = false;
  final selection = <ShelfLabel>{};
  String t(String en, String mn) => widget.w.t(en, mn);

  @override
  void initState() {
    super.initState();
    if (widget.locked != null) {
      selection.addAll(widget.labels.where((e) => e.qr == widget.locked));
    }
  }

  Future<void> output(bool preview) async {
    if (selection.isEmpty || busy) return;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      final selected = widget.labels.where(selection.contains).toList();
      final html = await compute(shelfLabelDocument, (selected, widget.w.mn));
      if (!mounted) return;
      final ok = await exportLabelDocument(
        'Warehouse-shelves.html',
        html,
        preview: preview,
      );
      if (ok && mounted) Navigator.pop(context);
    } catch (_) {
      message = t(
        'Could not open the label sheet. Try saving it instead.',
        'Шошго нээгдсэнгүй. Файлаар хадгалж үзнэ үү.',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final address = RegExp(r'^[co]-[1-9]\d*(?:-[1-9]\d*){0,2}$')
        .hasMatch(query);
    final visible = widget.labels.where((e) {
      final code = e.code.toLowerCase();
      if (address) return code == query || code.startsWith('$query-');
      return '$code ${e.site.toLowerCase()}'.contains(query);
    }).toList();
    final preview = selection.lastOrNull;
    final all = visible.isNotEmpty && visible.every(selection.contains);
    final enabled = !busy && selection.isNotEmpty;
    return _Sheet(
      title: t('Shelf QR labels', 'Тавиурын QR шошго'),
      maxWidth: 560,
      footer: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (busy) const LinearProgressIndicator(),
          if (message.isNotEmpty)
            Text(message, style: txt(13, FontWeight.w600, red)),
          if (canExportLabel)
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 6,
              children: [
                OutlinedButton(
                  key: const ValueKey('shelf-label-save'),
                  onPressed: enabled ? () => output(false) : null,
                  child: Text(t('Save HTML', 'HTML хадгалах')),
                ),
                FilledButton.icon(
                  key: const ValueKey('shelf-label-print'),
                  icon: const Icon(Icons.print_outlined, size: 19),
                  onPressed: enabled ? () => output(true) : null,
                  label: Text(
                    '${t('Print / PDF', 'Хэвлэх / PDF')} · ${selection.length}',
                  ),
                ),
              ],
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            t(
              'One QR for each selected shelf level. Search by section, code or warehouse.',
              'Сонгосон давхар бүрт нэг QR үүснэ. Хэсэг, код эсвэл агуулахаар хайна уу.',
            ),
            style: txt(13, FontWeight.w500, muted),
          ),
          if (preview != null) ...[
            gap(12),
            Row(
              children: [
                ColoredBox(
                  color: Colors.white,
                  child: CustomPaint(
                    key: const ValueKey('shelf-qr-preview'),
                    size: const Size.square(135),
                    painter: _QrPainter(QrLabel(preview.qr)),
                  ),
                ),
                gap(10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label(
                        preview.code,
                        size: 16,
                        weight: FontWeight.w800,
                        lines: 4,
                      ),
                      gap(4),
                      label(preview.site, color: muted, lines: 4),
                    ],
                  ),
                ),
              ],
            ),
          ],
          gap(12),
          TextField(
            key: const ValueKey('shelf-label-search'),
            enabled: !busy,
            onChanged: (s) => setState(() => query = s.trim().toLowerCase()),
            decoration: InputDecoration(
              labelText: t('Filter labels', 'Шошго шүүх'),
              prefixIcon: const Icon(Icons.search_rounded),
            ),
          ),
          CheckboxListTile(
            key: const ValueKey('shelf-label-all'),
            value: all,
            controlAffinity: ListTileControlAffinity.leading,
            contentPadding: EdgeInsets.zero,
            title: Text(
              '${t('Select filtered', 'Шүүсэн бүгдийг сонгох')} · ${visible.length}',
              style: txt(14, FontWeight.w700),
            ),
            onChanged: busy || visible.isEmpty
                ? null
                : (v) => setState(() {
                    if (v == true) {
                      selection.addAll(visible);
                    } else {
                      selection.removeAll(visible);
                    }
                  }),
          ),
          const Divider(height: 1),
          _countRows(
            widget.w,
            'shelf-labels',
            visible,
            (e) => CheckboxListTile(
              key: ValueKey('shelf-label-${e.display}'),
              value: selection.contains(e),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              title: label(e.code, weight: FontWeight.w700, lines: 2),
              subtitle: label(e.site, color: muted, size: 12, lines: 2),
              onChanged: busy
                  ? null
                  : (v) => setState(() {
                      if (v == true) {
                        selection.add(e);
                      } else {
                        selection.remove(e);
                      }
                    }),
            ),
            resetKey: query,
          ),
        ],
      ),
    );
  }
}

/// Separate navigation and scan state, one shared branch count and approval.
class ShelfScanPage extends StockCountPage {
  const ShelfScanPage({super.key, required super.w});
  @override
  State<StockCountPage> createState() => _ShelfScanState();
}

class _ShelfScanState extends _StockCountState {
  final _portal = OverlayPortalController();
  late final _inputFocus = _readerFocus(search, () => _scan(search.text));
  String? _locked, _notice;
  bool _unseen = false, _active = false;
  Set<String>? _choices;

  // Keep the lookup keys for a connected snapshot. A large warehouse should
  // not have to sort and encode its entire directory on every lot scan.
  Object? _snapshot;
  List<ShelfLabel> _labels = const [];
  List<ShelfLabel> get _directory {
    final key = (w.remote, w.branch, w.branchIds[w.branch], w.mn);
    if (key != _snapshot || !w.connected) {
      _snapshot = key;
      _labels = ShelfLabel.forBranch(w);
    }
    return _labels;
  }

  bool get _ready =>
      !w.connected ||
      (!w.onlineBusy &&
          w.onlineError.isEmpty &&
          w.remote?.stockAvailable == true &&
          w.remote?.shelvesAvailable == true &&
          w.remote?.branchId == w.branchIds[w.branch]);
  bool get _allowed => _ready && pending == null && !w.sending && !finishing;

  @override
  void dispose() {
    _inputFocus.dispose();
    super.dispose();
  }

  void _nextScan() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        _inputFocus.requestFocus();
      }
    });
  }

  void _lock(ShelfLabel? label) {
    setState(() {
      _locked = label?.qr;
      _choices = null;
      _unseen = false;
      _notice = null;
      search.clear();
    });
    _nextScan();
  }

  void _failure(String text) {
    setState(() {
      _choices = null;
      _notice = text;
      search.clear();
    });
    _nextScan();
  }

  ShelfLabel? _current(List<ShelfLabel> labels) => _locked == null
      ? null
      : labels.where((e) => e.qr == _locked).singleOrNull;

  bool _here(Item i, ShelfLabel selected) {
    if (!Locations.same(i.shelf, selected.display)) return false;
    final source = w.remote;
    if (source == null) return !w.connected;
    return source.locationIdForItem(i) == source.locationId(selected.display) &&
        source.warehouseIdForItem(i) ==
            source.warehouseIdForShelf(selected.display);
  }

  Future<void> _count(Item item) async {
    if (!_allowed || _active) return;
    final selected = _current(_directory);
    if (selected == null || !_here(item, selected) || !w.items.contains(item)) {
      _failure(
        t(
          'The shelf changed. Scan it again.',
          'Тавиур өөрчлөгдсөн. Дахин уншуулна уу.',
        ),
      );
      return;
    }
    final line = draft.where((e) => e.itemId == item.id).firstOrNull;
    final existing =
        w.drafts['count:${w.branch.name}:${line?.id ?? item.id}']?['shelf'];
    if ((line != null && line.shelfChanged) ||
        (existing != null && !Locations.same(existing, item.shelf))) {
      _failure(
        t(
          'This lot has a shelf move in progress. Review the draft in Stock count.',
          'Энэ цуврал тавиур солих ноорогтой байна. Тооллого хэсэгт нооргийг шалгана уу.',
        ),
      );
      return;
    }
    _active = true;
    try {
      setState(() {
        _notice = null;
        _choices = null;
        search.clear();
      });
      await open(item.spec, item, line, selected.display);
    } finally {
      _active = false;
      _nextScan();
    }
  }

  Future<void> _scan(String value) async {
    if (!_allowed || _active) return;
    final code = Locations._key(value);
    if (code.isEmpty) return;
    final labels = _directory;
    final tag = code.startsWith(ShelfLabel.prefix);
    if (_locked == null) {
      final hits = labels
          .where(
            (e) => tag
                ? code == e.qr
                : Locations.same(e.code, code) ||
                      Locations.same(e.display, code),
          )
          .toList();
      if (hits.length == 1) {
        _lock(hits.single);
      } else if (hits.isEmpty) {
        _failure(
          t(
            'No matching shelf in this branch. Check the full shelf code and branch.',
            'Энэ салбарт тохирох тавиур алга. Тавиурын бүтэн код, салбараа шалгана уу.',
          ),
        );
      } else {
        _failure(
          t(
            'This code is used in several warehouses. Choose the shelf below.',
            'Ижил код хэд хэдэн агуулахад байна. Доороос тавиураа сонгоно уу.',
          ),
        );
      }
      return;
    }
    final selected = _current(labels);
    if (selected == null ||
        tag ||
        labels.any((e) => Locations.same(e.code, code))) {
      _failure(
        t(
          'Choose Change shelf before scanning another shelf.',
          'Өөр тавиур уншуулахаас өмнө Тавиур солих товчийг дарна уу.',
        ),
      );
      return;
    }
    final items = w.items;
    final lots = items.where((i) => Locations.same(i.lot, code)).toList();
    final matches = lots.isNotEmpty
        ? lots
        : items
              .where(
                (i) =>
                    Locations.same(i.spec.barcode, code) ||
                    Locations.same(i.ref, code),
              )
              .toList();
    final local = matches.where((i) => _here(i, selected)).toList();
    if (local.length == 1) {
      await _count(local.single);
    } else if (local.isNotEmpty) {
      setState(() {
        _choices = local.map((i) => i.id).toSet();
        search.clear();
        _unseen = false;
        _notice = null;
      });
    } else if (matches.isNotEmpty) {
      final shelves = matches.map((i) => shelfLabel(i.shelf)).toSet();
      final other =
          shelves.take(4).join(', ') + (shelves.length > 4 ? ' …' : '');
      _failure(
        t(
          'Wrong shelf · $code is recorded at $other. Check the label or review the location in Stock count.',
          'Тавиур зөрүүтэй · $code нь $other дээр бүртгэлтэй. Шошгоо шалгах эсвэл Тооллого хэсэгт байршлыг нягтална уу.',
        ),
      );
    } else {
      _failure(
        t(
          'Unknown lot or REF. Check the code or select a row below.',
          'Цуврал эсвэл REF олдсонгүй. Кодоо шалгах эсвэл доороос мөр сонгоно уу.',
        ),
      );
    }
  }

  @override
  Future<void> finishCount() async {
    await super.finishCount();
    if (mounted && w.connected && lastInvoice != null && draft.isEmpty) {
      _lock(null);
    }
  }

  void _fullScreen() {
    setState(() {
      if (_portal.isShowing) {
        _portal.hide();
      } else {
        _portal.show();
      }
    });
    _nextScan();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_portal.isShowing,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && _portal.isShowing) _fullScreen();
    },
    child: OverlayPortal(
      controller: _portal,
      overlayChildBuilder: (context) => Positioned.fill(
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): _fullScreen,
          },
          child: FocusScope(
            autofocus: true,
            child: Scaffold(
              body: SafeArea(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1320),
                      child: _contents(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
      // The portal lives in a lazily built page. Keep its host onstage so
      // Flutter retains both the overlay and its accessibility subtree.
      child: _portal.isShowing
          ? SizedBox(height: MediaQuery.sizeOf(context).height)
          : _contents(),
    ),
  );

  Widget _contents() {
    final labels = _directory;
    final selected = _current(labels);
    final mismatch = _locked != null && selected == null;
    final active = _allowed && !mismatch && labels.isNotEmpty;
    final branch = w.selectedBranch?.label ?? w.branchName;
    final entries = {
      for (final e in pending?.entries ?? draft)
        if (e.itemId != null) e.itemId!: e,
    };
    final lots = selected == null
        ? const <Item>[]
        : w.items.where((i) => _here(i, selected)).toList();
    final done = lots.where((i) => entries.containsKey(i.id)).length;
    final visible = lots
        .where(
          (i) =>
              _choices?.contains(i.id) ??
              (!_unseen || !entries.containsKey(i.id)),
        )
        .toList();
    final problem = !_ready
        ? t(
            'Refresh stock and shelves before counting.',
            'Тоолохын өмнө үлдэгдэл, тавиурыг шинэчилнэ үү.',
          )
        : mismatch
        ? t(
            'Shelf changed. Choose Change shelf and scan again.',
            'Тавиур өөрчлөгдсөн. Тавиур солих товчийг дараад дахин уншуулна уу.',
          )
        : labels.isEmpty
        ? t(
            'Add a shelf in Warehouses to start.',
            'Агуулах хэсэгт тавиур нэмнэ үү.',
          )
        : _notice;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          runSpacing: 8,
          spacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                label(
                  t('Shelf scan', 'Тавиур уншуулах'),
                  size: 26,
                  weight: FontWeight.w800,
                  lines: 2,
                ),
                label(branch, size: 14, color: muted),
              ],
            ),
            Wrap(
              runSpacing: 6,
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('shelf-labels-open'),
                  onPressed: labels.isEmpty || w.onlineBusy
                      ? null
                      : () => showDialog<void>(
                          context: context,
                          builder: (_) => _ShelfPrint(w, labels, _locked),
                        ),
                  icon: const Icon(Icons.qr_code_rounded, size: 20),
                  label: Text(t('QR labels', 'QR шошго')),
                ),
                if (w.connected)
                  IconButton.outlined(
                    key: const ValueKey('shelf-refresh'),
                    tooltip: t('Refresh', 'Шинэчлэх'),
                    onPressed: finishing || w.sending || w.onlineBusy
                        ? null
                        : refreshCount,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                IconButton.outlined(
                  key: const ValueKey('shelf-fullscreen'),
                  tooltip: _portal.isShowing
                      ? t('Exit full screen', 'Бүтэн дэлгэцээс гарах')
                      : t('Full screen', 'Бүтэн дэлгэц'),
                  onPressed: _fullScreen,
                  icon: Icon(
                    _portal.isShowing
                        ? Icons.fullscreen_exit_rounded
                        : Icons.fullscreen_rounded,
                    size: 25,
                  ),
                ),
              ],
            ),
          ],
        ),
        gap(16),
        Panel(
          pad: 16,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  tileIcon(
                    _locked == null
                        ? Icons.qr_code_scanner_rounded
                        : Icons.lock_outline_rounded,
                    selected == null ? indigo : teal,
                    size: 44,
                  ),
                  gap(12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        label(
                          selected?.code ??
                              t(
                                'Scan a shelf level',
                                'Тавиурын давхар уншуулах',
                              ),
                          size: 19,
                          weight: FontWeight.w800,
                          lines: 2,
                        ),
                        gap(3),
                        label(
                          selected == null
                              ? t(
                                  'Scan the QR or enter the full address.',
                                  'QR уншуулах эсвэл бүтэн кодоо оруулна уу.',
                                )
                              : '${selected.site} · ${t("Shelf locked", "Тавиур сонгогдсон")}',
                          color: muted,
                          size: 13,
                          lines: 3,
                        ),
                      ],
                    ),
                  ),
                  if (_locked != null)
                    TextButton(
                      key: const ValueKey('shelf-unlock'),
                      onPressed: () => _lock(null),
                      child: Text(t('Change shelf', 'Тавиур солих')),
                    ),
                ],
              ),
              gap(16),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const ValueKey('shelf-scan-input'),
                      controller: search,
                      focusNode: _inputFocus,
                      enabled: active,
                      autofocus: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      textInputAction: TextInputAction.done,
                      onSubmitted: _scan,
                      style: txt(16, FontWeight.w600),
                      decoration: InputDecoration(
                        labelText: _locked == null
                            ? t('Shelf code or QR', 'Тавиурын код эсвэл QR')
                            : t('Scan lot or REF', 'Цуврал эсвэл REF'),
                        suffixIcon: IconButton(
                          key: const ValueKey('shelf-scan-go'),
                          onPressed: active ? () => _scan(search.text) : null,
                          tooltip: t('Use code', 'Код ашиглах'),
                          icon: const Icon(Icons.arrow_forward_rounded),
                        ),
                      ),
                    ),
                  ),
                  gap(9),
                  IconButton.filled(
                    key: const ValueKey('shelf-camera'),
                    tooltip: t('Scan with camera', 'Камераар уншуулах'),
                    style: IconButton.styleFrom(
                      minimumSize: const Size.square(54),
                      shape: RoundedRectangleBorder(borderRadius: radius(12)),
                    ),
                    onPressed: !active
                        ? null
                        : () async {
                            final code = await scanProductCode(
                              context,
                              w,
                              shelf: _locked == null,
                            );
                            if (mounted && code != null) await _scan(code);
                          },
                    icon: const Icon(Icons.qr_code_scanner_rounded, size: 26),
                  ),
                ],
              ),
              if (problem != null) ...[
                gap(10),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    problem,
                    key: const ValueKey('shelf-scan-error'),
                    style: txt(14, FontWeight.w600, red),
                  ),
                ),
              ],
              if (_locked == null && active) ...[
                gap(14),
                _CatalogPicker(
                  key: const ValueKey('shelf-manual'),
                  id: 'shelf-manual',
                  title: t('Or choose a shelf', 'Эсвэл тавиур сонгох'),
                  hint: t(
                    'Search code or warehouse',
                    'Код эсвэл агуулахаар хайх',
                  ),
                  options: [
                    for (final e in labels)
                      CatalogOption(
                        e.display,
                        en: '${e.code} · ${e.site}',
                        mn: '${e.code} · ${e.site}',
                        aliases: e.display,
                      ),
                  ],
                  value: '',
                  allowCustom: false,
                  mn: w.mn,
                  onChoose: (s) =>
                      _lock(labels.firstWhere((e) => e.display == s)),
                ),
              ],
              if (selected != null) ...[
                gap(16),
                Text(
                  t(
                    '$done / ${lots.length} lots counted',
                    '${lots.length} цувралаас $done тоолсон',
                  ),
                  key: const ValueKey('shelf-progress'),
                  style: txt(14, FontWeight.w700),
                ),
                gap(7),
                LinearProgressIndicator(
                  minHeight: 8,
                  borderRadius: radius(6),
                  backgroundColor: paper,
                  color: teal,
                  value: lots.isEmpty ? 0 : done / lots.length,
                ),
              ],
              gap(10),
              Text(
                t(
                  'Unscanned lots stay unchanged. Count other shelves in the same session before sending.',
                  'Уншуулаагүй цуврал өөрчлөгдөхгүй. Илгээхээс өмнө бусад тавиурыг нэг тооллогод нэмж болно.',
                ),
                style: txt(13, FontWeight.w500, muted),
              ),
            ],
          ),
        ),
        gap(14),
        if (selected == null)
          batchPanel()
        else
          LayoutBuilder(
            builder: (_, bounds) {
              final list = Panel(
                pad: 14,
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      runSpacing: 6,
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        label(
                          _choices != null
                              ? t('Choose the exact lot', 'Цувралаа сонгоно уу')
                              : t('Lots on shelf', 'Тавиур дээрх цувралууд'),
                          weight: FontWeight.w800,
                          size: 17,
                          lines: 2,
                        ),
                        if (_choices != null)
                          TextButton(
                            onPressed: () => setState(() => _choices = null),
                            child: Text(t('Show all', 'Бүгдийг харах')),
                          )
                        else
                          FilterChip(
                            key: const ValueKey('shelf-unseen'),
                            selected: _unseen,
                            label: Text(
                              '${t("Not counted", "Тоолоогүй")} · ${lots.length - done}',
                            ),
                            onSelected: (v) => setState(() => _unseen = v),
                          ),
                      ],
                    ),
                    if (visible.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Text(
                          lots.isEmpty
                              ? t(
                                  'No lots recorded here.',
                                  'Энд бүртгэлтэй цуврал алга.',
                                )
                              : t(
                                  'No remaining lots.',
                                  'Бүх цувралыг тоолсон.',
                                ),
                          style: txt(14, FontWeight.w500, muted),
                        ),
                      )
                    else
                      _countRows(
                        w,
                        'shelf-lots',
                        visible,
                        (i) => _row(i, entries[i.id]),
                        resetKey: (_locked, _unseen, _choices),
                      ),
                  ],
                ),
              );
              final session = batchPanel();
              return bounds.maxWidth >= 940
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 11, child: list),
                        gap(14),
                        Expanded(flex: 10, child: session),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (pending != null || countError != null)
                          session
                        else
                          list,
                        gap(14),
                        if (pending != null || countError != null)
                          list
                        else
                          session,
                      ],
                    );
            },
          ),
      ],
    );
  }

  Widget _row(Item item, CountEntry? entry) {
    final missing = entry != null && entry.quantity == 0 && item.qty > 0;
    final difference = entry != null && entry.delta != 0;
    final color = missing
        ? red
        : difference
        ? amber
        : entry == null
        ? muted
        : teal;
    final status = missing
        ? t('Missing', 'Дутуу')
        : entry == null
        ? t('Not counted', 'Тоолоогүй')
        : t('Counted', 'Тоолсон');
    return Column(
      children: [
        const Divider(height: 1),
        InkWell(
          key: ValueKey('shelf-item-${item.id}'),
          borderRadius: radius(9),
          onTap: _allowed ? () => _count(item) : null,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 3),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      label(
                        [
                          item.name,
                          item.variant,
                        ].where((v) => v.isNotEmpty).join(' · '),
                        size: 15,
                        weight: FontWeight.w700,
                        lines: 3,
                      ),
                      gap(4),
                      label(
                        [
                          item.ref,
                          item.lot,
                          if (item.expiry != null) date(item.expiry),
                        ].where((v) => v.isNotEmpty).join(' · '),
                        color: muted,
                        size: 13,
                        lines: 3,
                      ),
                      gap(5),
                      Text(
                        '$status · ${entry == null ? nf.format(item.qty) : "${nf.format(entry.before)} → ${nf.format(entry.quantity)}"}',
                        style: txt(13, FontWeight.w700, color),
                      ),
                    ],
                  ),
                ),
                gap(8),
                Icon(
                  entry == null
                      ? Icons.add_circle_outline_rounded
                      : Icons.check_circle_outline_rounded,
                  color: entry == null ? indigo : color,
                  size: 25,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
